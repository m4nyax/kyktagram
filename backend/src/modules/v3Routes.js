const { getDb } = require('../db/database');
const { generateId } = require('../utils/crypto');
const { nowIso, addDaysIso } = require('../utils/time');
const { moderateText } = require('../moderation/engine');
const { checkAntiSpam } = require('../moderation/antiSpam');
const { processAndSaveImage, safeUnlink } = require('../media/processor');
const { emitToAll } = require('../services/realtime');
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

    const status = mod.action === 'QUARANTINE' ? 'PENDING_MODERATION' : 'PUBLISHED';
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
        reasons: mod.reasons,
        riskScore: mod.riskScore,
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

  // === V3.2 ÇAMAŞIRHANE / ETÜT / YEMEKHANE / SPOR CANLI YOĞUNLUK ===
  fastify.get('/api/v1/v3/crowd', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const sinceIso = new Date(Date.now() - 30 * 60 * 1000).toISOString();
    const areas = CROWD_AREAS.map((a) => {
      const reports = db.prepare(`
        SELECT level, note, created_at FROM crowd_reports
        WHERE area = ? AND created_at > ?
        ORDER BY created_at DESC LIMIT 30
      `).all(a.key, sinceIso);
      const counts = { BOS: 0, ORTA: 0, DOLU: 0 };
      for (const r of reports) counts[r.level] = (counts[r.level] || 0) + 1;
      let currentLevel = 'BILINMIYOR';
      if (reports.length > 0) {
        currentLevel = Object.entries(counts).sort((x, y) => y[1] - x[1])[0][0];
      }
      return {
        area: a.key,
        label: a.label,
        currentLevel,
        reportCount: reports.length,
        counts,
        lastNote: reports[0]?.note || '',
        lastUpdatedAt: reports[0]?.created_at || null,
      };
    });
    return reply.send({ areas });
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
    const spam = await checkAntiSpam(db, { userId: request.user.id, ip: request.ip, actionType: 'CROWD' });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }
    const mod = moderateText({ text: String(note || ''), userId: request.user.id, allowHashtags: false });
    const cleanNote = mod.action === 'QUARANTINE' ? '' : String(note || '').trim().slice(0, 100);

    db.prepare('INSERT INTO crowd_reports (id, user_id, area, level, note, created_at) VALUES (?, ?, ?, ?, ?, ?)')
      .run(generateId('crd'), request.user.id, areaUp, levelUp, cleanNote, nowIso());
    emitToAll({ type: 'V3_UPDATED', section: 'CROWD', area: areaUp });
    return reply.code(201).send({ ok: true });
  });

  // === V3.3 SABİTLENMİŞ YURT DUYURULARI ===
  fastify.get('/api/v1/v3/announcements', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT id, title, body, priority, is_pinned, created_at
      FROM dorm_announcements
      WHERE is_active = 1
      ORDER BY is_pinned DESC, created_at DESC
      LIMIT 20
    `).all();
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
      SELECT m.id, m.channel_slug, m.user_id, m.body, m.created_at, u.username, u.display_name, u.avatar_url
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
    const polls = db.prepare(`
      SELECT * FROM dorm_polls WHERE is_active = 1 ORDER BY created_at DESC LIMIT 20
    `).all();

    const voteStmt = db.prepare('SELECT option_index, COUNT(*) AS c FROM dorm_poll_votes WHERE poll_id = ? GROUP BY option_index');
    const myVoteStmt = db.prepare('SELECT option_index FROM dorm_poll_votes WHERE poll_id = ? AND user_id = ?');

    const items = polls.map((p) => {
      const options = JSON.parse(p.options_json || '[]');
      const rawCounts = voteStmt.all(p.id);
      const countMap = new Map(rawCounts.map((r) => [r.option_index, r.c]));
      const totalVotes = rawCounts.reduce((acc, r) => acc + r.c, 0);
      const my = myVoteStmt.get(p.id, request.user.id);
      return {
        id: p.id,
        question: p.question,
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
    const poll = db.prepare('SELECT * FROM dorm_polls WHERE id = ? AND is_active = 1').get(request.params.pollId);
    if (!poll) return reply.code(404).send({ error: 'Anket bulunamadı veya kapandı.' });
    const options = JSON.parse(poll.options_json || '[]');
    if (Number.isNaN(optionIndex) || optionIndex < 0 || optionIndex >= options.length) {
      return reply.code(400).send({ error: 'Geçersiz seçenek.' });
    }
    db.prepare('INSERT OR REPLACE INTO dorm_poll_votes (poll_id, user_id, option_index, created_at) VALUES (?, ?, ?, ?)')
      .run(poll.id, request.user.id, optionIndex, nowIso());
    emitToAll({ type: 'V3_UPDATED', section: 'POLLS', pollId: poll.id });
    return reply.send({ ok: true, optionIndex });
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
}

module.exports = v3Routes;
