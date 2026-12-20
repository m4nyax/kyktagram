const { getDb } = require('../db/database');
const { generateId } = require('../utils/crypto');
const { nowIso, addDaysIso, addMinutesIso } = require('../utils/time');
const { moderateText } = require('../moderation/engine');
const { checkAntiSpam } = require('../moderation/antiSpam');
const { processAndSaveImage, safeUnlink } = require('../media/processor');
const { emitToAll, emitToAdmins } = require('../services/realtime');
const { notifyUser, notifyAdmins } = require('../services/fcm');
const { verifyRequestUser } = require('./authPlugin');
const { enqueueModeration } = require('./socialRoutes');

const CROWD_AREAS = [
  { key: 'CAMASIRHANE', label: 'Çamaşırhane' },
  { key: 'ETUT', label: 'Etüt Salonu' },
  { key: 'YEMEKHANE', label: 'Yemekhane' },
  { key: 'SPOR', label: 'Spor Salonu' },
];

async function v3Routes(fastify) {
  // === V3.1 KAYIP & BULUNTU PANOSU (7 GÜN TTL) ===
  fastify.get('/api/v1/v3/lost-found', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const kind = request.query.kind ? String(request.query.kind).toUpperCase() : null;
    const where = ["lf.status != 'ARCHIVED'", "lf.moderation_status IN ('PUBLISHED','APPROVED')", 'lf.expires_at > ?'];
    const params = [nowIso()];
    if (kind && ['LOST', 'FOUND'].includes(kind)) {
      where.push('lf.kind = ?');
      params.push(kind);
    }
    const items = db.prepare(`
      SELECT lf.*, u.username, u.display_name, u.avatar_url
      FROM lost_found lf
      JOIN users u ON u.id = lf.user_id
      WHERE ${where.join(' AND ')}
      ORDER BY lf.status ASC, lf.created_at DESC
      LIMIT 60
    `).all(...params);
    return reply.send({ items });
  });

  fastify.post('/api/v1/v3/lost-found', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    let fields = {};
    let photoBuf = null;

    if (request.isMultipart()) {
      for await (const part of request.parts()) {
        if (part.type === 'file' && !photoBuf) photoBuf = await part.toBuffer();
        else if (part.type !== 'file') fields[part.fieldname] = part.value;
      }
    } else {
      fields = request.body || {};
    }

    const kind = String(fields.kind || 'LOST').toUpperCase() === 'FOUND' ? 'FOUND' : 'LOST';
    const title = String(fields.title || '').trim();
    const description = String(fields.description || '').trim();
    const locationText = String(fields.locationText || '').trim();
    if (!title || !description || !locationText) {
      return reply.code(400).send({ error: 'Başlık, açıklama ve konum zorunludur.' });
    }

    const spam = await checkAntiSpam(db, {
      userId: request.user.id,
      ip: request.ip,
      actionType: 'LOST_FOUND',
      contentText: `${title} ${description}`,
    });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    const mod = moderateText({ text: `${title} ${description} ${locationText}`, userId: request.user.id, allowHashtags: false });
    let savedImg = null;
    if (photoBuf) {
      try {
        savedImg = await processAndSaveImage({ buffer: photoBuf, category: 'lost_found', db });
      } catch (err) {
        return reply.code(err.statusCode || 400).send({ error: err.message });
      }
    }

    const imgFlagged = savedImg && savedImg.nsfwResult && savedImg.nsfwResult.action === 'QUARANTINE';
    const status = (mod.action === 'QUARANTINE' || imgFlagged) ? 'PENDING_MODERATION' : 'PUBLISHED';
    const reasons = [...(mod.reasons || []), ...(imgFlagged ? (savedImg.nsfwResult.reasons || ['NSFW_IMAGE']) : [])];
    const riskScore = Math.max(mod.riskScore || 0, imgFlagged ? (savedImg.nsfwResult.riskScore || 0.8) : 0);
    const id = generateId('lfd');
    const now = nowIso();
    const expiresAt = addDaysIso(7);

    db.prepare(`
      INSERT INTO lost_found (id, user_id, kind, title, description, location_text, photo_url, photo_path, status, moderation_status, expires_at, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'OPEN', ?, ?, ?)
    `).run(
      id,
      request.user.id,
      kind,
      title.slice(0, 100),
      description.slice(0, 600),
      locationText.slice(0, 120),
      savedImg ? savedImg.url : null,
      savedImg ? savedImg.filePath : null,
      status,
      expiresAt,
      now
    );

    if (status === 'PENDING_MODERATION') {
      enqueueModeration(db, {
        entityType: 'LOST_FOUND',
        entityId: id,
        authorId: request.user.id,
        reasons,
        riskScore,
        snapshot: { kind, title, description, locationText },
      });
    } else {
      emitToAll({ type: 'V3_UPDATED', section: 'LOST_FOUND' });
    }

    return reply.code(201).send({ id, moderationStatus: status, expiresAt });
  });

  fastify.post('/api/v1/v3/lost-found/:id/resolve', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const row = db.prepare('SELECT * FROM lost_found WHERE id = ?').get(request.params.id);
    if (!row) return reply.code(404).send({ error: 'Kayıt bulunamadı.' });
    if (row.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Yalnızca ilan sahibi veya yönetici kapatabilir.' });
    }
    db.prepare("UPDATE lost_found SET status = 'RESOLVED' WHERE id = ?").run(row.id);
    if (row.photo_path) safeUnlink(row.photo_path);
    emitToAll({ type: 'V3_UPDATED', section: 'LOST_FOUND' });
    return reply.send({ ok: true });
  });

  // === V5.0 CANLI YOĞUNLUK MOTORU (HİBRİT CANLI SİNYAL + ÜSTEL ZAMAN AZALIMI + SPAM KORUMASI) ===
  fastify.get('/api/v1/v3/crowd', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const nowMs = Date.now();
    const sinceIso = new Date(nowMs - 90 * 60 * 1000).toISOString();
    const trNow = new Date(nowMs + 3 * 3600 * 1000);
    const trHour = trNow.getUTCHours() + trNow.getUTCMinutes() / 60;
    const todayKey = trNow.toISOString().slice(0, 10);

    // Canlı sistem sinyalleri (0 TL — hem makine hem aktif çamaşır randevularından türetilir)
    const machines = db.prepare('SELECT id, status, is_out_of_order FROM laundry_machines').all();
    const activeMachines = machines.filter((m) => !m.is_out_of_order);
    const activeBookingMachineIds = new Set(
      db.prepare("SELECT DISTINCT machine_id FROM laundry_bookings WHERE booking_date = ? AND status IN ('WASHING', 'DRYING', 'WASH_DONE')").all(todayKey).map((b) => b.machine_id)
    );
    const busyMachines = activeMachines.filter((m) => m.status === 'RUNNING' || m.status === 'DONE' || activeBookingMachineIds.has(m.id)).length;
    const laundryRatio = activeMachines.length > 0 ? busyMachines / activeMachines.length : 0;

    const mealVotes = db.prepare('SELECT COUNT(*) AS c FROM meal_attendance_votes WHERE menu_date = ? AND will_eat = 1').get(todayKey)?.c || 0;
    const inMealPeak = (trHour >= 7.0 && trHour <= 10.5) || (trHour >= 17.0 && trHour <= 20.5);

    const activeStudy = db.prepare("SELECT COUNT(*) AS c FROM study_matches WHERE status = 'OPEN'").get()?.c || 0;

    const areas = CROWD_AREAS.map((a) => {
      const reports = db.prepare(`
        SELECT level, note, created_at FROM crowd_reports
        WHERE area = ? AND created_at > ?
        ORDER BY created_at DESC LIMIT 40
      `).all(a.key, sinceIso);

      const counts = { BOS: 0, ORTA: 0, DOLU: 0 };
      let weightedSum = 0;
      let weightTotal = 0;
      const halfLifeMin = 25;

      for (const r of reports) {
        counts[r.level] = (counts[r.level] || 0) + 1;
        const ageMin = Math.max(0, (nowMs - Date.parse(r.created_at)) / 60000);
        const w = Math.exp((-Math.LN2 * ageMin) / halfLifeMin);
        const val = r.level === 'DOLU' ? 92 : (r.level === 'ORTA' ? 52 : 14);
        weightedSum += val * w;
        weightTotal += w;
      }

      // Sistem sinyali taban puanı (0–100)
      let signalScore = 20;
      let signalWeight = 0.35;
      let liveSignalSummary = 'Sakin seyir';

      if (a.key === 'CAMASIRHANE') {
        signalScore = Math.round(laundryRatio * 100);
        signalWeight = 1.2; // Gerçek makine doluluğu güçlü sinyal
        liveSignalSummary = `${busyMachines}/${activeMachines.length} makine aktif`;
      } else if (a.key === 'YEMEKHANE') {
        signalScore = inMealPeak ? Math.min(88, 45 + Math.round(mealVotes * 0.4)) : 12;
        signalWeight = inMealPeak ? 0.65 : 0.4;
        liveSignalSummary = inMealPeak
          ? `Yemek saati aktif (${mealVotes} öğrenci katılım bildirimi)`
          : 'Yemek saati dışı / sakin';
      } else if (a.key === 'ETUT') {
        signalScore = Math.min(85, 18 + activeStudy * 12);
        signalWeight = 0.45;
        liveSignalSummary = activeStudy > 0 ? `${activeStudy} aktif etüt/çalışma grubu` : 'Sakin çalışma ortamı';
      } else if (a.key === 'SPOR') {
        signalScore = (trHour >= 16 && trHour <= 22) ? 45 : 15;
        signalWeight = 0.35;
        liveSignalSummary = (trHour >= 16 && trHour <= 22) ? 'Akşam spor yoğunluğu saati' : 'Sakin';
      }

      const finalScore = Math.round((weightedSum + signalScore * signalWeight) / (weightTotal + signalWeight));
      let currentLevel = 'BOS';
      if (finalScore >= 68) currentLevel = 'DOLU';
      else if (finalScore >= 36) currentLevel = 'ORTA';

      const confidence = reports.length >= 3 || a.key === 'CAMASIRHANE'
        ? 'Yüksek'
        : (reports.length >= 1 ? 'Orta' : 'Tahmini');

      return {
        area: a.key,
        label: a.label,
        currentLevel,
        score: Math.max(5, Math.min(99, finalScore)),
        confidence,
        liveSignalSummary,
        reportCount: reports.length,
        counts,
        lastNote: reports[0]?.note || '',
        lastUpdatedAt: reports[0]?.created_at || nowIso(),
      };
    });
    return reply.send({ areas, algorithm: 'HYBRID_DECAY_V5' });
  });

  fastify.post('/api/v1/v3/crowd', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { area, level, note = '' } = request.body || {};
    const areaUp = String(area || '').toUpperCase();
    const levelUp = String(level || '').toUpperCase();
    if (!['CAMASIRHANE', 'ETUT', 'YEMEKHANE', 'SPOR'].includes(areaUp)) {
      return reply.code(400).send({ error: 'Geçersiz alan.' });
    }
    if (!['BOS', 'ORTA', 'DOLU'].includes(levelUp)) {
      return reply.code(400).send({ error: 'Yoğunluk BOS, ORTA veya DOLU olmalıdır.' });
    }
    const db = getDb();
    // 10 dakika kullanıcı-alan bazlı spam koruması
    const tenMinAgo = new Date(Date.now() - 10 * 60 * 1000).toISOString();
    const recent = db.prepare('SELECT id FROM crowd_reports WHERE user_id = ? AND area = ? AND created_at > ? LIMIT 1')
      .get(request.user.id, areaUp, tenMinAgo);
    if (recent) {
      return reply.code(429).send({ error: 'Bu alan için 10 dakika içinde zaten bildirim yaptınız. Kısa süre sonra tekrar güncelleyebilirsiniz.' });
    }
    const spam = await checkAntiSpam(db, { userId: request.user.id, ip: request.ip, actionType: 'CROWD' });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }
    const mod = moderateText({ text: String(note || ''), userId: request.user.id, allowHashtags: false });
    const cleanNote = mod.action === 'QUARANTINE' ? '' : String(note || '').trim().slice(0, 100);

    db.prepare('INSERT INTO crowd_reports (id, user_id, area, level, note, source, weight, created_at) VALUES (?, ?, ?, ?, ?, ?, 1.0, ?)')
      .run(generateId('crd'), request.user.id, areaUp, levelUp, cleanNote, 'STUDENT', nowIso());
    emitToAll({ type: 'V3_UPDATED', section: 'CROWD', area: areaUp });
    return reply.code(201).send({ ok: true });
  });

  // === V3.3 SABİTLENMİŞ YURT DUYURULARI ===
  fastify.get('/api/v1/v3/announcements', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const now = nowIso();
    const items = db.prepare(`
      SELECT id, title, body, priority, is_pinned, expires_at, created_at, (SELECT COUNT(*) FROM announcement_reads ar WHERE ar.announcement_id = dorm_announcements.id) AS read_count
      FROM dorm_announcements
      WHERE is_active = 1 AND (expires_at IS NULL OR expires_at = '' OR expires_at > ?)
      ORDER BY is_pinned DESC, created_at DESC
      LIMIT 25
    `).all(now);
    return reply.send({ items });
  });

  // === V3.4 BLOK KANALLARI (METİN TABANLI CANLI SOHBET) ===
  fastify.get('/api/v1/v3/channels', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT c.*,
        (SELECT COUNT(*) FROM block_messages m WHERE m.channel_slug = c.slug) AS message_count,
        (SELECT body FROM block_messages m WHERE m.channel_slug = c.slug ORDER BY m.created_at DESC LIMIT 1) AS last_message
      FROM block_channels c
      ORDER BY c.sort_order ASC
    `).all();
    return reply.send({ items });
  });

  fastify.get('/api/v1/v3/channels/:slug/messages', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT m.id, m.channel_slug, m.user_id, m.body, m.created_at, u.username, u.display_name, u.avatar_url, u.custom_badge
      FROM block_messages m
      JOIN users u ON u.id = m.user_id
      WHERE m.channel_slug = ? AND u.status = 'ACTIVE'
      ORDER BY m.created_at DESC
      LIMIT 80
    `).all(request.params.slug).reverse();
    return reply.send({ items });
  });

  fastify.post('/api/v1/v3/channels/:slug/messages', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const body = String((request.body && request.body.body) || '').trim();
    if (!body) return reply.code(400).send({ error: 'Mesaj boş olamaz.' });
    const db = getDb();
    const channel = db.prepare('SELECT slug FROM block_channels WHERE slug = ?').get(request.params.slug);
    if (!channel) return reply.code(404).send({ error: 'Kanal bulunamadı.' });

    const spam = await checkAntiSpam(db, { userId: request.user.id, ip: request.ip, actionType: 'BLOCK_MSG', contentText: body });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    const mod = moderateText({ text: body, userId: request.user.id, allowHashtags: false });
    if (mod.action === 'QUARANTINE') {
      return reply.code(422).send({ error: 'Mesaj topluluk kurallarına aykırı içerik barındırıyor.', reasons: mod.reasons });
    }

    const id = generateId('blm');
    const now = nowIso();
    db.prepare('INSERT INTO block_messages (id, channel_slug, user_id, body, created_at) VALUES (?, ?, ?, ?, ?)')
      .run(id, channel.slug, request.user.id, body.slice(0, 400), now);

    const msg = {
      id,
      channel_slug: channel.slug,
      user_id: request.user.id,
      username: request.user.username,
      display_name: request.user.display_name,
      body: body.slice(0, 400),
      created_at: now,
    };
    emitToAll({ type: 'BLOCK_MSG_NEW', channelSlug: channel.slug, message: msg });
    return reply.code(201).send(msg);
  });

  // === V3.6 HIZLI YURT ANKETLERİ ===
  fastify.get('/api/v1/v3/polls', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const now = nowIso();
    const polls = db.prepare(`
      SELECT * FROM dorm_polls WHERE is_active = 1 ORDER BY created_at DESC LIMIT 25
    `).all();

    const voteStmt = db.prepare('SELECT option_index, COUNT(*) AS c FROM dorm_poll_votes WHERE poll_id = ? GROUP BY option_index');
    const myVoteStmt = db.prepare('SELECT option_index FROM dorm_poll_votes WHERE poll_id = ? AND user_id = ?');

    const items = polls.map((p) => {
      const options = JSON.parse(p.options_json || '[]');
      const rawCounts = voteStmt.all(p.id);
      const countMap = new Map(rawCounts.map((r) => [r.option_index, r.c]));
      const totalVotes = rawCounts.reduce((acc, r) => acc + r.c, 0);
      const my = myVoteStmt.get(p.id, request.user.id);
      const isExpired = Boolean(p.expires_at && p.expires_at <= now);
      return {
        id: p.id,
        question: p.question,
        expires_at: p.expires_at || '',
        isExpired,
        created_at: p.created_at,
        totalVotes,
        myVote: my ? my.option_index : null,
        options: options.map((text, idx) => {
          const votes = countMap.get(idx) || 0;
          return { index: idx, text, votes, percent: totalVotes > 0 ? Math.round((votes / totalVotes) * 100) : 0 };
        }),
      };
    });
    return reply.send({ items });
  });

  fastify.post('/api/v1/v3/polls/:pollId/vote', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const optionIndex = Number(request.body && request.body.optionIndex);
    const db = getDb();
    const now = nowIso();
    const poll = db.prepare('SELECT * FROM dorm_polls WHERE id = ? AND is_active = 1').get(request.params.pollId);
    if (!poll) return reply.code(404).send({ error: 'Anket bulunamadı veya kapandı.' });
    if (poll.expires_at && poll.expires_at <= now) {
      return reply.code(410).send({ error: 'Bu anketin oylama süresi sona ermiştir.' });
    }
    const existingVote = db.prepare('SELECT option_index FROM dorm_poll_votes WHERE poll_id = ? AND user_id = ?').get(poll.id, request.user.id);
    if (existingVote) {
      return reply.code(409).send({ error: 'Bu ankette daha önce oy kullandınız (her öğrenci 1 kez oy verebilir).', myVote: existingVote.option_index });
    }
    const options = JSON.parse(poll.options_json || '[]');
    if (!Number.isInteger(optionIndex) || optionIndex < 0 || optionIndex >= options.length) {
      return reply.code(400).send({ error: 'Geçersiz seçenek.' });
    }
    db.prepare('INSERT INTO dorm_poll_votes (poll_id, user_id, option_index, created_at) VALUES (?, ?, ?, ?)')
      .run(poll.id, request.user.id, optionIndex, now);

    const rawCounts = db.prepare('SELECT option_index, COUNT(*) AS c FROM dorm_poll_votes WHERE poll_id = ? GROUP BY option_index').all(poll.id);
    const countMap = new Map(rawCounts.map((r) => [r.option_index, r.c]));
    const totalVotes = rawCounts.reduce((acc, r) => acc + r.c, 0);
    const updatedOptions = options.map((text, idx) => {
      const votes = countMap.get(idx) || 0;
      return { index: idx, text, votes, percent: totalVotes > 0 ? Math.round((votes / totalVotes) * 100) : 0 };
    });

    emitToAll({ type: 'V3_UPDATED', section: 'POLLS', pollId: poll.id });
    return reply.send({ ok: true, optionIndex, totalVotes, options: updatedOptions });
  });

  // === V3.7 DERS NOTU & ÇIKMIŞ SORU TAKASI (METİN TABANLI) ===
  fastify.get('/api/v1/v3/notes', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const { kind, q } = request.query || {};
    const where = ["n.status = 'OPEN'", "n.moderation_status IN ('PUBLISHED','APPROVED')"];
    const params = [];
    if (kind && ['SHARE', 'REQUEST'].includes(String(kind).toUpperCase())) {
      where.push('n.kind = ?');
      params.push(String(kind).toUpperCase());
    }
    if (q && String(q).trim()) {
      where.push('(LOWER(n.department) LIKE ? OR LOWER(n.course_name) LIKE ? OR LOWER(n.title) LIKE ?)');
      const like = `%${String(q).trim().toLowerCase()}%`;
      params.push(like, like, like);
    }
    const items = db.prepare(`
      SELECT n.*, u.username, u.display_name, u.avatar_url
      FROM note_exchanges n
      JOIN users u ON u.id = n.user_id
      WHERE ${where.join(' AND ')}
      ORDER BY n.created_at DESC
      LIMIT 60
    `).all(...params);
    return reply.send({ items });
  });

  fastify.post('/api/v1/v3/notes', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { kind = 'SHARE', department, courseName, title, description } = request.body || {};
    if (!department || !courseName || !title || !description) {
      return reply.code(400).send({ error: 'Bölüm, ders adı, başlık ve açıklama zorunludur.' });
    }
    const db = getDb();
    const spam = await checkAntiSpam(db, {
      userId: request.user.id,
      ip: request.ip,
      actionType: 'NOTE_EXCHANGE',
      contentText: `${title} ${description}`,
    });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    const mod = moderateText({ text: `${department} ${courseName} ${title} ${description}`, userId: request.user.id, allowHashtags: false });
    const status = mod.action === 'QUARANTINE' ? 'PENDING_MODERATION' : 'PUBLISHED';
    const id = generateId('nte');
    db.prepare(`
      INSERT INTO note_exchanges (id, user_id, kind, department, course_name, title, description, status, moderation_status, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, 'OPEN', ?, ?)
    `).run(
      id,
      request.user.id,
      String(kind).toUpperCase() === 'REQUEST' ? 'REQUEST' : 'SHARE',
      String(department).trim().slice(0, 80),
      String(courseName).trim().slice(0, 80),
      String(title).trim().slice(0, 120),
      String(description).trim().slice(0, 600),
      status,
      nowIso()
    );

    if (status === 'PENDING_MODERATION') {
      enqueueModeration(db, {
        entityType: 'NOTE_EXCHANGE',
        entityId: id,
        authorId: request.user.id,
        reasons: mod.reasons,
        riskScore: mod.riskScore,
        snapshot: { department, courseName, title, description },
      });
    } else {
      emitToAll({ type: 'V3_UPDATED', section: 'NOTES' });
    }
    return reply.code(201).send({ id, moderationStatus: status });
  });

  fastify.post('/api/v1/v3/notes/:id/close', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const row = db.prepare('SELECT id, user_id FROM note_exchanges WHERE id = ?').get(request.params.id);
    if (!row) return reply.code(404).send({ error: 'Kayıt bulunamadı.' });
    if (row.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Yetkiniz yok.' });
    }
    db.prepare("UPDATE note_exchanges SET status = 'CLOSED' WHERE id = ?").run(row.id);
    emitToAll({ type: 'V3_UPDATED', section: 'NOTES' });
    return reply.send({ ok: true });
  });

  // === V2.1.1 ORTAK SİPARİŞ / SEPET BİRLEŞTİRME (15-60 DK TTL) ===
  fastify.get('/api/v1/v3/group-orders', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const now = nowIso();
    db.prepare("UPDATE group_orders SET status = 'EXPIRED' WHERE status = 'OPEN' AND expires_at < ?").run(now);
    const rows = db.prepare(`
      SELECT go.*, u.username, u.display_name, u.avatar_url,
        (SELECT COUNT(*) FROM group_order_members m WHERE m.order_id = go.id) AS member_count,
        EXISTS(SELECT 1 FROM group_order_members m WHERE m.order_id = go.id AND m.user_id = ?) AS joined_by_me
      FROM group_orders go
      JOIN users u ON u.id = go.user_id
      WHERE go.status = 'OPEN' AND go.expires_at > ?
      ORDER BY go.created_at DESC
      LIMIT 40
    `).all(request.user.id, now);
    return reply.send({ items: rows.map((r) => ({ ...r, joined_by_me: Boolean(r.joined_by_me) })) });
  });

  fastify.post('/api/v1/v3/group-orders', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { platform = 'Yemeksepeti', restaurant, blockName = 'A Blok', minNote = '', durationMin = 25 } = request.body || {};
    if (!restaurant || !String(restaurant).trim()) {
      return reply.code(400).send({ error: 'Restoran / market adı zorunludur.' });
    }
    const db = getDb();
    const spam = await checkAntiSpam(db, {
      userId: request.user.id,
      ip: request.ip,
      actionType: 'GROUP_ORDER',
      contentText: `${platform} ${restaurant} ${minNote}`,
    });
    if (!spam.allowed) return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });

    const mod = moderateText({ text: `${platform} ${restaurant} ${minNote}`, userId: request.user.id, allowHashtags: false });
    if (mod.action === 'QUARANTINE') {
      return reply.code(422).send({ error: 'Sipariş metninde telefon, link veya yasaklı içerik kullanılamaz.' });
    }

    const mins = Math.max(10, Math.min(90, Number(durationMin) || 25));
    const id = generateId('ord');
    const now = nowIso();
    const expiresAt = addMinutesIso(mins);

    db.prepare(`
      INSERT INTO group_orders (id, user_id, platform, restaurant, block_name, min_note, status, expires_at, created_at)
      VALUES (?, ?, ?, ?, ?, ?, 'OPEN', ?, ?)
    `).run(id, request.user.id, String(platform).slice(0, 40), String(restaurant).trim().slice(0, 100), String(blockName).slice(0, 40), String(minNote).trim().slice(0, 200), expiresAt, now);

    emitToAll({ type: 'V3_UPDATED', section: 'GROUP_ORDERS' });
    return reply.code(201).send({ id, expiresAt });
  });

  fastify.post('/api/v1/v3/group-orders/:id/join', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const ord = db.prepare("SELECT * FROM group_orders WHERE id = ? AND status = 'OPEN'").get(request.params.id);
    if (!ord) return reply.code(404).send({ error: 'Aktif ortak sipariş bulunamadı.' });
    const note = String((request.body && request.body.note) || '').trim().slice(0, 120);
    const exists = db.prepare('SELECT 1 FROM group_order_members WHERE order_id = ? AND user_id = ?').get(ord.id, request.user.id);
    if (exists) {
      db.prepare('DELETE FROM group_order_members WHERE order_id = ? AND user_id = ?').run(ord.id, request.user.id);
      emitToAll({ type: 'V3_UPDATED', section: 'GROUP_ORDERS' });
      return reply.send({ ok: true, joined: false });
    }
    db.prepare('INSERT INTO group_order_members (order_id, user_id, note, created_at) VALUES (?, ?, ?, ?)').run(ord.id, request.user.id, note, nowIso());
    if (ord.user_id !== request.user.id) {
      await notifyUser(db, {
        userId: ord.user_id,
        actorId: request.user.id,
        type: 'GROUP_ORDER_JOIN',
        groupKey: `gord:${ord.id}`,
        title: 'Ortak Siparişe Katılım',
        body: `@${request.user.username} "${ord.restaurant}" sepetine katılmak istiyor.`,
        entityType: 'GROUP_ORDER',
        entityId: ord.id,
      });
    }
    emitToAll({ type: 'V3_UPDATED', section: 'GROUP_ORDERS' });
    return reply.send({ ok: true, joined: true });
  });

  fastify.post('/api/v1/v3/group-orders/:id/close', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const ord = db.prepare('SELECT id, user_id FROM group_orders WHERE id = ?').get(request.params.id);
    if (!ord) return reply.code(404).send({ error: 'Sipariş bulunamadı.' });
    if (ord.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Yetkiniz yok.' });
    }
    db.prepare("UPDATE group_orders SET status = 'CLOSED' WHERE id = ?").run(ord.id);
    emitToAll({ type: 'V3_UPDATED', section: 'GROUP_ORDERS' });
    return reply.send({ ok: true });
  });

  // === V2.1.2 ÇAMAŞIRHANE SIRA & MAKİNE SAYACI ===
  fastify.get('/api/v1/v3/laundry', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const now = nowIso();
    const rows = db.prepare(`
      SELECT lm.*, u.username AS owner_username
      FROM laundry_machines lm
      LEFT JOIN users u ON u.id = lm.user_id
      ORDER BY lm.kind DESC, lm.machine_no ASC
    `).all();

    const nowMs = Date.now();
    const todayKey = new Date(nowMs + 3 * 3600 * 1000).toISOString().slice(0, 10);
    const liveBookings = db.prepare(`
      SELECT b.machine_id, b.user_id, b.status, b.ends_at, u.username AS owner_username
      FROM laundry_bookings b
      LEFT JOIN users u ON u.id = b.user_id
      WHERE b.booking_date = ? AND b.status IN ('WASHING', 'DRYING', 'WASH_DONE')
    `).all(todayKey);
    const liveByMachine = new Map(liveBookings.map((b) => [b.machine_id, b]));

    return reply.send({
      items: rows.map((r) => {
        const lb = liveByMachine.get(r.id);
        const effStatus = lb ? (lb.status === 'WASH_DONE' ? 'DONE' : 'RUNNING') : r.status;
        const effUserId = lb ? lb.user_id : r.user_id;
        const effEndsAt = lb ? (lb.ends_at || r.ends_at) : r.ends_at;
        const effOwner = lb ? lb.owner_username : r.owner_username;
        return {
          ...r,
          status: effStatus,
          user_id: effUserId,
          ends_at: effEndsAt,
          owner_username: effOwner,
          isMine: effUserId === request.user.id,
          remainingMin: effStatus === 'RUNNING' && effEndsAt
            ? Math.max(0, Math.ceil((new Date(effEndsAt).getTime() - nowMs) / 60000))
            : 0,
        };
      }),
    });
  });

  // v5.1.0: Eski kotasız / QR'sız doğrudan başlatma uçları güvenlik nedeniyle kapatıldı
  fastify.post('/api/v1/v3/laundry/:id/start', { preHandler: [verifyRequestUser] }, async (_request, reply) => {
    return reply.code(410).send({
      error: 'Eski çamaşırhane başlatma ucu kaldırıldı. Lütfen güncel randevu ve QR onay sistemini (/api/v1/laundry/book) kullanın.',
      code: 'LEGACY_LAUNDRY_ENDPOINT_RETIRED',
    });
  });

  fastify.post('/api/v1/v3/laundry/:id/release', { preHandler: [verifyRequestUser] }, async (_request, reply) => {
    return reply.code(410).send({
      error: 'Eski çamaşırhane boşaltma ucu kaldırıldı. İşlemler görevli QR/durum paneli üzerinden yapılır.',
      code: 'LEGACY_LAUNDRY_ENDPOINT_RETIRED',
    });
  });

  // === V2.1.3 PANEL ONAYLI ANONİM İTİRAF / ÖNERİ PANOSU ===
  fastify.get('/api/v1/v3/confessions', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT c.id, c.anon_number, c.category, c.body, c.likes_count, c.created_at,
        EXISTS(SELECT 1 FROM confession_likes cl WHERE cl.confession_id = c.id AND cl.user_id = ?) AS liked_by_me
      FROM confessions c
      WHERE c.moderation_status = 'APPROVED'
      ORDER BY c.created_at DESC
      LIMIT 60
    `).all(request.user.id);
    // Gizlilik: user_id ve username kesinlikle dönmez!
    return reply.send({ items: rows.map((r) => ({ ...r, liked_by_me: Boolean(r.liked_by_me) })) });
  });

  fastify.post('/api/v1/v3/confessions', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { category = 'İtiraf', body } = request.body || {};
    const text = String(body || '').trim();
    if (text.length < 6) return reply.code(400).send({ error: 'İtiraf/öneri en az 6 karakter olmalıdır.' });

    const db = getDb();
    const spam = await checkAntiSpam(db, {
      userId: request.user.id,
      ip: request.ip,
      actionType: 'CONFESSION',
      contentText: text,
    });
    if (!spam.allowed) return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });

    const mod = moderateText({ text, userId: request.user.id, allowHashtags: false });
    if (mod.action === 'QUARANTINE' && mod.reasons.some((r) => r.includes('PROFANITY') || r.includes('PHONE'))) {
      return reply.code(422).send({ error: 'İtiraf/öneride küfür, telefon numarası veya link kullanılamaz.' });
    }

    const lastNum = db.prepare('SELECT COALESCE(MAX(anon_number), 100) AS m FROM confessions').get().m;
    const anonNumber = Number(lastNum) + 1;
    const id = generateId('cnf');
    const now = nowIso();

    db.prepare(`
      INSERT INTO confessions (id, anon_number, user_id, category, body, likes_count, moderation_status, created_at)
      VALUES (?, ?, ?, ?, ?, 0, 'PENDING_MODERATION', ?)
    `).run(id, anonNumber, request.user.id, String(category).slice(0, 30), text.slice(0, 500), now);

    emitToAdmins({ type: 'ADMIN_CONFESSION_PENDING', confessionId: id, anonNumber });
    await notifyAdmins(db, {
      title: `Onay Bekleyen İtiraf #${anonNumber}`,
      body: `@${request.user.username}: "${text.slice(0, 60)}"`,
      entityType: 'CONFESSION',
      entityId: id,
    });

    return reply.code(201).send({ id, anonNumber, moderationStatus: 'PENDING_MODERATION' });
  });

  fastify.post('/api/v1/v3/confessions/:id/like', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const c = db.prepare("SELECT id FROM confessions WHERE id = ? AND moderation_status = 'APPROVED'").get(request.params.id);
    if (!c) return reply.code(404).send({ error: 'İtiraf bulunamadı.' });
    const ex = db.prepare('SELECT 1 FROM confession_likes WHERE confession_id = ? AND user_id = ?').get(c.id, request.user.id);
    if (ex) {
      db.prepare('DELETE FROM confession_likes WHERE confession_id = ? AND user_id = ?').run(c.id, request.user.id);
      db.prepare('UPDATE confessions SET likes_count = MAX(0, likes_count - 1) WHERE id = ?').run(c.id);
      return reply.send({ ok: true, liked: false });
    }
    db.prepare('INSERT INTO confession_likes (confession_id, user_id, created_at) VALUES (?, ?, ?)').run(c.id, request.user.id, nowIso());
    db.prepare('UPDATE confessions SET likes_count = likes_count + 1 WHERE id = ?').run(c.id);
    return reply.send({ ok: true, liked: true });
  });

  // === V2.1.4 AYNI BÖLÜM / DERS ÇALIŞMA EŞLEŞMESİ ===
  fastify.get('/api/v1/v3/study-matches', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const q = String((request.query && request.query.q) || '').trim().toLowerCase();
    const where = ["sm.status = 'OPEN'"];
    const params = [request.user.id];
    if (q) {
      where.push('(LOWER(sm.department) LIKE ? OR LOWER(sm.course_name) LIKE ? OR LOWER(sm.note) LIKE ?)');
      params.push(`%${q}%`, `%${q}%`, `%${q}%`);
    }
    const rows = db.prepare(`
      SELECT sm.*, u.username, u.display_name, u.avatar_url,
        (SELECT COUNT(*) FROM study_match_members m WHERE m.match_id = sm.id) AS member_count,
        EXISTS(SELECT 1 FROM study_match_members m WHERE m.match_id = sm.id AND m.user_id = ?) AS joined_by_me
      FROM study_matches sm
      JOIN users u ON u.id = sm.user_id
      WHERE ${where.join(' AND ')}
      ORDER BY sm.created_at DESC
      LIMIT 50
    `).all(...params);
    return reply.send({ items: rows.map((r) => ({ ...r, joined_by_me: Boolean(r.joined_by_me) })) });
  });

  fastify.post('/api/v1/v3/study-matches', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { department, courseName, locationText = 'Etüt Salonu', timeWindow = 'Bu Akşam', note = '' } = request.body || {};
    if (!department || !courseName) {
      return reply.code(400).send({ error: 'Bölüm ve ders adı zorunludur.' });
    }
    const db = getDb();
    const mod = moderateText({ text: `${department} ${courseName} ${locationText} ${note}`, userId: request.user.id, allowHashtags: false });
    if (mod.action === 'QUARANTINE') {
      return reply.code(422).send({ error: 'İlanda telefon numarası, link veya yasaklı içerik kullanılamaz.' });
    }
    const id = generateId('std');
    db.prepare(`
      INSERT INTO study_matches (id, user_id, department, course_name, location_text, time_window, note, status, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, 'OPEN', ?)
    `).run(id, request.user.id, String(department).trim().slice(0, 80), String(courseName).trim().slice(0, 80), String(locationText).trim().slice(0, 80), String(timeWindow).trim().slice(0, 60), String(note).trim().slice(0, 300), nowIso());
    emitToAll({ type: 'V3_UPDATED', section: 'STUDY' });
    return reply.code(201).send({ id });
  });

  fastify.post('/api/v1/v3/study-matches/:id/join', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const sm = db.prepare("SELECT * FROM study_matches WHERE id = ? AND status = 'OPEN'").get(request.params.id);
    if (!sm) return reply.code(404).send({ error: 'Etüt eşleşmesi bulunamadı.' });
    const ex = db.prepare('SELECT 1 FROM study_match_members WHERE match_id = ? AND user_id = ?').get(sm.id, request.user.id);
    if (ex) {
      db.prepare('DELETE FROM study_match_members WHERE match_id = ? AND user_id = ?').run(sm.id, request.user.id);
      emitToAll({ type: 'V3_UPDATED', section: 'STUDY' });
      return reply.send({ ok: true, joined: false });
    }
    db.prepare('INSERT INTO study_match_members (match_id, user_id, created_at) VALUES (?, ?, ?)').run(sm.id, request.user.id, nowIso());
    if (sm.user_id !== request.user.id) {
      await notifyUser(db, {
        userId: sm.user_id,
        actorId: request.user.id,
        type: 'STUDY_JOIN',
        groupKey: `std:${sm.id}`,
        title: 'Etüt Arkadaşı Katıldı',
        body: `@${request.user.username} "${sm.course_name}" çalışma eşleşmene katıldı.`,
        entityType: 'STUDY',
        entityId: sm.id,
      });
    }
    emitToAll({ type: 'V3_UPDATED', section: 'STUDY' });
    return reply.send({ ok: true, joined: true });
  });

  fastify.post('/api/v1/v3/study-matches/:id/close', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const sm = db.prepare('SELECT id, user_id FROM study_matches WHERE id = ?').get(request.params.id);
    if (!sm) return reply.code(404).send({ error: 'Kayıt bulunamadı.' });
    if (sm.user_id !== request.user.id && request.user.role === 'STUDENT') return reply.code(403).send({ error: 'Yetkiniz yok.' });
    db.prepare("UPDATE study_matches SET status = 'CLOSED' WHERE id = ?").run(sm.id);
    emitToAll({ type: 'V3_UPDATED', section: 'STUDY' });
    return reply.send({ ok: true });
  });
}

module.exports = v3Routes;
