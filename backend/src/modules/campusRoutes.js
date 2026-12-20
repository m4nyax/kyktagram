const config = require('../config');
const { getDb } = require('../db/database');
const { generateId } = require('../utils/crypto');
const { nowIso, getTurkeyDateKey } = require('../utils/time');
const { moderateText } = require('../moderation/engine');
const { checkAntiSpam } = require('../moderation/antiSpam');
const { processAndSaveImage, safeUnlink } = require('../media/processor');
const { notifyUser, notifyAdmins } = require('../services/fcm');
const { emitToAdmins, emitToAll } = require('../services/realtime');
const { verifyRequestUser } = require('./authPlugin');
const { enqueueModeration } = require('./socialRoutes');

const PRODUCT_CATEGORIES = [
  'Elektronik',
  'Kitap / Ders',
  'Kıyafet',
  'Eşya / Mobilya',
  'Spor',
  'Kırtasiye',
  'Diğer',
];
const FORBIDDEN_LISTING_RE = /\b(takas|hizmet|berber|sa[çc]\s*kesim|[öo]zel\s*ders|terzi|[üu]t[üu]\s*yap|[çc]eviri\s*yap|tamir\s*yap)\b/i;

function computeTrustProfile(db, user) {
  const approvedPosts = db.prepare("SELECT COUNT(*) AS c FROM posts WHERE user_id = ? AND moderation_status IN ('PUBLISHED','APPROVED')").get(user.id).c;
  const approvedListings = db.prepare("SELECT COUNT(*) AS c FROM listings WHERE user_id = ? AND moderation_status IN ('PUBLISHED','APPROVED')").get(user.id).c;
  const approvedEvents = db.prepare("SELECT COUNT(*) AS c FROM events_gel WHERE creator_id = ? AND moderation_status IN ('PUBLISHED','APPROVED')").get(user.id).c;
  const resolvedLf = db.prepare("SELECT COUNT(*) AS c FROM lost_found WHERE user_id = ? AND status = 'RESOLVED'").get(user.id).c;
  const notesShared = db.prepare("SELECT COUNT(*) AS c FROM note_exchanges WHERE user_id = ? AND kind = 'SHARE'").get(user.id).c;

  let score = 20; // Doğrulanmış öğrenci başlangıç puanı
  score += Math.min(30, approvedPosts * 3);
  score += Math.min(20, approvedListings * 5);
  score += Math.min(15, approvedEvents * 5);
  score += Math.min(10, resolvedLf * 5);
  score += Math.min(15, notesShared * 5);
  score -= (user.warning_count || 0) * 15;
  score = Math.max(0, Math.min(100, score));

  let badge = 'Yeni Üye';
  if (score >= 70 && (user.warning_count || 0) === 0) badge = 'Güvenilir Öğrenci';
  else if (score >= 40 && (user.warning_count || 0) === 0) badge = 'Aktif Yurt Üyesi';
  else if ((user.warning_count || 0) > 0) badge = 'Dikkatli Üye';

  return { reputationScore: score, trustBadge: badge };
}

async function campusRoutes(fastify) {
  // === İLANLAR: GELİŞMİŞ FİLTRELEME (ÜRÜN + HİZMET/İŞ İLANLARI) ===
  fastify.get('/api/v1/listings', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const { listingType, serviceCategory, category, condition, minPrice, maxPrice, q, swapOnly, sort = 'newest' } = request.query || {};

    const where = [
      "l.moderation_status IN ('PUBLISHED', 'APPROVED')",
      "l.status = 'ACTIVE'",
      "u.status = 'ACTIVE'",
      'l.user_id NOT IN (SELECT blocked_id FROM user_blocks WHERE blocker_id = ?)',
      'l.user_id NOT IN (SELECT blocker_id FROM user_blocks WHERE blocked_id = ?)',
    ];
    const params = [uid, uid];

    // v2.7.0 Yasal Temizlik: Yalnızca ürün ilanları listelenir (Hizmet/İş ve Takas kapalı)
    where.push("l.listing_type = 'PRODUCT'");
    where.push('l.is_swap = 0');
    if (category) {
      where.push('l.category = ?');
      params.push(category);
    }
    if (condition) {
      where.push('l.condition = ?');
      params.push(condition);
    }
    if (minPrice !== undefined && minPrice !== '') {
      where.push('l.price_try >= ?');
      params.push(Number(minPrice));
    }
    if (maxPrice !== undefined && maxPrice !== '') {
      where.push('l.price_try <= ?');
      params.push(Number(maxPrice));
    }
    if (q && String(q).trim()) {
      where.push('(LOWER(l.title) LIKE ? OR LOWER(l.description) LIKE ? OR LOWER(l.service_category) LIKE ?)');
      const like = `%${String(q).trim().toLowerCase()}%`;
      params.push(like, like, like);
    }

    let orderBy = 'l.created_at DESC';
    if (sort === 'price_asc') orderBy = 'l.price_try ASC';
    else if (sort === 'price_desc') orderBy = 'l.price_try DESC';

    const rows = db.prepare(`
      SELECT l.*, u.username, u.display_name, u.avatar_url, u.custom_badge, u.block_room,
        EXISTS(SELECT 1 FROM listing_saves ls WHERE ls.listing_id = l.id AND ls.user_id = ?) AS saved_by_me
      FROM listings l
      JOIN users u ON u.id = l.user_id
      WHERE ${where.join(' AND ')}
      ORDER BY ${orderBy}
      LIMIT 60
    `).all(uid, ...params);

    const mediaStmt = db.prepare('SELECT id, url, thumb_url, sort_order FROM listing_media WHERE listing_id = ? ORDER BY sort_order ASC');
    return reply.send({
      serviceCategories: [],
      items: rows.map((r) => ({ ...r, saved_by_me: Boolean(r.saved_by_me), media: mediaStmt.all(r.id) })),
    });
  });

  // P0.7 + P1.1: Kullanıcının kendi ilanları (Beklemede / Yayında / Reddedildi)
  fastify.get('/api/v1/listings/mine', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT l.* FROM listings l
      WHERE l.user_id = ? AND l.moderation_status != 'DELETED_BY_USER'
      ORDER BY l.created_at DESC
      LIMIT 50
    `).all(request.user.id);
    const mediaStmt = db.prepare('SELECT id, url, thumb_url, sort_order FROM listing_media WHERE listing_id = ? ORDER BY sort_order ASC');
    return reply.send({
      items: rows.map((r) => ({ ...r, media: mediaStmt.all(r.id) })),
    });
  });

  // === İLAN OLUŞTURMA (HER ZAMAN PANEL ONAYI BEKLER + HİZMET/İŞ İLANI + ÇOKLU FOTO + ANTI-SPAM) ===
  fastify.post('/api/v1/listings', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    let fields = {};
    const imageBuffers = [];

    if (request.isMultipart()) {
      for await (const part of request.parts()) {
        if (part.type === 'file') {
          if (imageBuffers.length >= 4) {
            return reply.code(400).send({ error: 'Bir ilanda en fazla 4 fotoğraf yükleyebilirsiniz.' });
          }
          imageBuffers.push(await part.toBuffer());
        } else {
          fields[part.fieldname] = part.value;
        }
      }
    } else {
      fields = request.body || {};
    }

    // v2.7.0 Yasal Temizlik: Hizmet / İş ve Takas ilanları reddedilir
    const rawType = String(fields.listingType || 'PRODUCT').toUpperCase();
    const rawCond = String(fields.condition || 'IYI').toUpperCase();
    const rawSwap = fields.isSwap === true || fields.isSwap === 'true' || fields.isSwap === '1' || fields.isSwap === 1;
    if (rawType === 'SERVICE' || rawCond === 'HIZMET') {
      return reply.code(400).send({ error: 'Hizmet / İş ilanları yasal uyumluluk nedeniyle kaldırılmıştır.' });
    }
    if (rawSwap) {
      return reply.code(400).send({ error: 'Takas ilanları yasal uyumluluk nedeniyle kaldırılmıştır.' });
    }
    const listingType = 'PRODUCT';
    const serviceCategory = '';
    const pricingNote = String(fields.pricingNote || '').trim().slice(0, 120);
    const availabilityHours = String(fields.availabilityHours || '').trim().slice(0, 120);
    const title = String(fields.title || '').trim();
    const category = String(fields.category || '').trim();
    if (/^(hizmet|takas|service|swap)$/i.test(category) || (category && !PRODUCT_CATEGORIES.some((c) => c.toLowerCase() === category.toLowerCase()) && /hizmet|takas|berber|ders/i.test(category))) {
      return reply.code(400).send({ error: 'Hizmet ve Takas kategorileri yasal uyumluluk nedeniyle yasaktır. Yalnızca ürün kategorisi seçin.' });
    }
    if (FORBIDDEN_LISTING_RE.test(`${title} ${fields.description || ''}`)) {
      return reply.code(400).send({ error: 'İlan başlığında veya açıklamasında yasaklı Hizmet/Takas ifadesi tespit edildi.' });
    }
    const cleanedPrice = String(fields.priceTry ?? '0').replace(/[^\d]/g, '');
    const priceTry = cleanedPrice ? Math.max(0, parseInt(cleanedPrice, 10) || 0) : 0;
    const condition = ['SIFIR', 'AZ_KULLANILMIS', 'IYI', 'ORTA'].includes(rawCond) ? rawCond : 'IYI';
    const description = String(fields.description || '').trim();
    const dormLocation = String(fields.dormLocation || config.defaultDorm).trim();
    const deliveryNote = String(fields.deliveryNote || 'Yurt içi elden teslim').trim();
    const isSwap = 0;
    const swapWanted = '';

    if (!title || !category || !description) {
      return reply.code(400).send({ error: 'Başlık, kategori ve açıklama zorunludur.' });
    }

    const spam = await checkAntiSpam(db, {
      userId: request.user.id,
      ip: request.ip,
      actionType: 'LISTING',
      contentText: `${title} ${description}`,
    });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    const combinedText = `${title} ${description} ${deliveryNote} ${pricingNote} ${availabilityHours} ${swapWanted}`;
    const textMod = moderateText({ text: combinedText, userId: request.user.id, allowHashtags: false });
    let risk = textMod.riskScore;
    const reasons = [...textMod.reasons];
    const savedMedia = [];

    try {
      for (const buf of imageBuffers) {
        const m = await processAndSaveImage({ buffer: buf, category: 'listings', db });
        savedMedia.push(m);
        if (m.nsfwResult.action === 'QUARANTINE') {
          risk = Math.max(risk, m.nsfwResult.riskScore);
          reasons.push(...m.nsfwResult.reasons);
        }
      }
    } catch (err) {
      for (const m of savedMedia) {
        safeUnlink(m.filePath);
        safeUnlink(m.thumbPath);
      }
      return reply.code(err.statusCode || 400).send({ error: err.message });
    }

    // P1.1: Tüm yeni ilanlar PanelTagram onayına düşer
    const modStatus = 'PENDING_MODERATION';
    const listingId = generateId('lst');
    const now = nowIso();

    db.prepare(`
      INSERT INTO listings (
        id, user_id, listing_type, service_category, pricing_note, availability_hours,
        title, category, price_try, condition, description,
        dorm_location, delivery_note, is_swap, swap_wanted, status, moderation_status, risk_score, risk_reasons_json, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'ACTIVE', ?, ?, ?, ?, ?)
    `).run(
      listingId,
      request.user.id,
      listingType,
      serviceCategory,
      pricingNote,
      availabilityHours,
      title.slice(0, 120),
      category,
      priceTry,
      condition,
      description.slice(0, 1500),
      dormLocation,
      deliveryNote,
      isSwap,
      swapWanted,
      modStatus,
      risk,
      JSON.stringify(reasons),
      now,
      now
    );

    const insMedia = db.prepare(`
      INSERT INTO listing_media (id, listing_id, file_path, thumb_path, url, thumb_url, size_bytes, sort_order, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    savedMedia.forEach((m, idx) => {
      insMedia.run(m.id, listingId, m.filePath, m.thumbPath, m.url, m.thumbUrl, m.sizeBytes, idx, now);
    });

    enqueueModeration(db, {
      entityType: 'LISTING',
      entityId: listingId,
      authorId: request.user.id,
      reasons: reasons.length ? reasons : ['LISTING_APPROVAL_REQUIRED'],
      riskScore: risk,
      snapshot: {
        listingType,
        serviceCategory,
        title,
        priceTry,
        pricingNote,
        availabilityHours,
        description,
        mediaUrls: savedMedia.map((m) => m.url),
      },
    });

    emitToAdmins({ type: 'ADMIN_LISTING_PENDING', listingId, title, listingType });
    await notifyAdmins(db, {
      title: listingType === 'SERVICE' ? 'Onay Bekleyen Hizmet İlanı' : 'Onay Bekleyen İlan',
      body: `@${request.user.username}: "${title.slice(0, 50)}" (${priceTry} TL)`,
      entityType: 'LISTING',
      entityId: listingId,
    });

    return reply.code(201).send({
      id: listingId,
      listingType,
      moderationStatus: modStatus,
      pendingApproval: true,
      reasons,
      media: savedMedia.map((m) => ({ id: m.id, url: m.url, thumb_url: m.thumbUrl })),
    });
  });

  // İlan kaydet & talep
  fastify.post('/api/v1/listings/:listingId/save', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const { listingId } = request.params;
    const listing = db.prepare('SELECT id FROM listings WHERE id = ?').get(listingId);
    if (!listing) return reply.code(404).send({ error: 'İlan bulunamadı.' });
    const ex = db.prepare('SELECT 1 FROM listing_saves WHERE user_id = ? AND listing_id = ?').get(request.user.id, listingId);
    if (ex) {
      db.prepare('DELETE FROM listing_saves WHERE user_id = ? AND listing_id = ?').run(request.user.id, listingId);
      return reply.send({ saved: false });
    }
    db.prepare('INSERT INTO listing_saves (user_id, listing_id, created_at) VALUES (?, ?, ?)').run(request.user.id, listingId, nowIso());
    return reply.send({ saved: true });
  });

  fastify.post('/api/v1/listings/:listingId/inquire', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const listing = db.prepare('SELECT id, user_id, title FROM listings WHERE id = ?').get(request.params.listingId);
    if (!listing) return reply.code(404).send({ error: 'İlan bulunamadı.' });
    const msg = String((request.body && request.body.message) || 'Merhaba, ilanla ilgileniyorum.').trim();
    const mod = moderateText({ text: msg, userId: request.user.id, allowHashtags: false });
    if (mod.action === 'QUARANTINE') {
      return reply.code(422).send({ error: 'Talep mesajında telefon, link veya yasaklı içerik kullanılamaz.', reasons: mod.reasons });
    }
    const inqId = generateId('inq');
    db.prepare("INSERT INTO listing_inquiries (id, listing_id, buyer_id, message, status, created_at) VALUES (?, ?, ?, ?, 'PENDING', ?)")
      .run(inqId, listing.id, request.user.id, msg.slice(0, 400), nowIso());

    await notifyUser(db, {
      userId: listing.user_id,
      actorId: request.user.id,
      type: 'LISTING_INQUIRY',
      groupKey: `inq:${listing.id}`,
      title: 'İlanına Yeni Talep',
      body: `@${request.user.username} "${listing.title}" ilanına mesaj gönderdi.`,
      entityType: 'LISTING',
      entityId: listing.id,
    });
    return reply.code(201).send({ id: inqId, ok: true });
  });

  // === KAYDEDİLENLER ===
  fastify.get('/api/v1/users/me/saved', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const savedPosts = db.prepare(`
      SELECT p.*, u.username, u.display_name, u.avatar_url
      FROM post_saves ps
      JOIN posts p ON p.id = ps.post_id
      JOIN users u ON u.id = p.user_id
      WHERE ps.user_id = ? AND p.moderation_status IN ('PUBLISHED', 'APPROVED')
      ORDER BY ps.created_at DESC
    `).all(uid);

    const savedListings = db.prepare(`
      SELECT l.*, u.username, u.display_name, u.avatar_url
      FROM listing_saves ls
      JOIN listings l ON l.id = ls.listing_id
      JOIN users u ON u.id = l.user_id
      WHERE ls.user_id = ? AND l.moderation_status IN ('PUBLISHED', 'APPROVED')
      ORDER BY ls.created_at DESC
    `).all(uid);

    return reply.send({ posts: savedPosts, listings: savedListings });
  });

  // === GEL (ETKİNLİK & EKİP BULMA) ===
  fastify.get('/api/v1/gel', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const now = nowIso();
    db.prepare("UPDATE events_gel SET status = 'EXPIRED', updated_at = ? WHERE status IN ('OPEN', 'FULL') AND event_time < ?")
      .run(now, now);

    const rows = db.prepare(`
      SELECT g.*, u.username AS creator_username, u.display_name AS creator_name, u.avatar_url AS creator_avatar_url,
        (SELECT COUNT(*) FROM event_participants ep WHERE ep.event_id = g.id AND ep.request_status = 'APPROVED') AS approved_count,
        (SELECT COUNT(*) FROM event_waitlist ew WHERE ew.event_id = g.id) AS waitlist_count,
        (SELECT request_status FROM event_participants ep WHERE ep.event_id = g.id AND ep.user_id = ?) AS my_part_status,
        EXISTS(SELECT 1 FROM event_waitlist ew WHERE ew.event_id = g.id AND ew.user_id = ?) AS in_waitlist
      FROM events_gel g
      JOIN users u ON u.id = g.creator_id
      WHERE g.moderation_status IN ('PUBLISHED', 'APPROVED')
        AND g.status IN ('OPEN', 'FULL')
        AND g.creator_id NOT IN (SELECT blocked_id FROM user_blocks WHERE blocker_id = ?)
      ORDER BY g.event_time ASC
      LIMIT 50
    `).all(request.user.id, request.user.id, request.user.id);
    return reply.send({
      items: rows.map((r) => ({
        ...r,
        my_status: r.my_part_status || (r.in_waitlist ? 'WAITLIST' : null),
      })),
    });
  });

  fastify.post('/api/v1/gel', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { category, title, description, eventTime, locationText, neededCount } = request.body || {};
    if (!category || !title || !eventTime || !locationText || !neededCount) {
      return reply.code(400).send({ error: 'Kategori, başlık, tarih/saat, konum ve kişi sayısı zorunludur.' });
    }
    const cleanNeeded = Number(neededCount);
    if (!Number.isInteger(cleanNeeded) || cleanNeeded < 1 || cleanNeeded > 50) {
      return reply.code(400).send({ error: 'Kişi sayısı 1 ile 50 arasında tam sayı olmalıdır.' });
    }
    const db = getDb();
    const mod = moderateText({ text: `${title} ${description || ''} ${locationText}`, userId: request.user.id });
    const status = mod.action === 'QUARANTINE' ? 'PENDING_MODERATION' : 'PUBLISHED';
    const gId = generateId('gel');
    const now = nowIso();

    db.prepare(`
      INSERT INTO events_gel (id, creator_id, category, title, description, event_time, location_text, needed_count, status, moderation_status, risk_score, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'OPEN', ?, ?, ?, ?)
    `).run(gId, request.user.id, category, title.trim(), String(description || '').trim(), eventTime, locationText.trim(), cleanNeeded, status, mod.riskScore, now, now);

    if (status === 'PENDING_MODERATION') {
      enqueueModeration(db, {
        entityType: 'GEL',
        entityId: gId,
        authorId: request.user.id,
        reasons: mod.reasons,
        riskScore: mod.riskScore,
        snapshot: { category, title, description, locationText },
      });
    } else {
      emitToAll({ type: 'GEL_UPDATED', eventId: gId });
    }
    return reply.code(201).send({ id: gId, moderationStatus: status });
  });

  // Gel V2: Kontenjan müsaitse anında kadroya al, doluysa otomatik Yedek Sırasına (WAITLIST) ekle
  fastify.post('/api/v1/gel/:eventId/join', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const ev = db.prepare('SELECT * FROM events_gel WHERE id = ?').get(request.params.eventId);
    if (!ev || !['OPEN', 'FULL'].includes(ev.status)) {
      return reply.code(400).send({ error: 'Etkinlik katılıma kapalı.' });
    }
    if (ev.creator_id === request.user.id) {
      return reply.code(400).send({ error: 'Kendi açtığın etkinliğe zaten dahilsin.' });
    }

    const now = nowIso();
    const already = db.prepare("SELECT request_status FROM event_participants WHERE event_id = ? AND user_id = ?").get(ev.id, request.user.id);
    if (already && already.request_status === 'APPROVED') {
      return reply.send({ ok: true, status: 'APPROVED' });
    }

    const approvedCount = db
      .prepare("SELECT COUNT(*) AS c FROM event_participants WHERE event_id = ? AND request_status = 'APPROVED'")
      .get(ev.id).c;

    if (approvedCount >= ev.needed_count || ev.status === 'FULL') {
      db.prepare('INSERT OR IGNORE INTO event_waitlist (event_id, user_id, created_at) VALUES (?, ?, ?)')
        .run(ev.id, request.user.id, now);
      const pos = db.prepare('SELECT COUNT(*) AS c FROM event_waitlist WHERE event_id = ?').get(ev.id).c;
      emitToAll({ type: 'GEL_UPDATED', eventId: ev.id });
      return reply.send({ ok: true, status: 'WAITLIST', waitlistPosition: pos });
    }

    db.prepare(`
      INSERT OR REPLACE INTO event_participants (event_id, user_id, request_status, created_at)
      VALUES (?, ?, 'APPROVED', ?)
    `).run(ev.id, request.user.id, now);
    db.prepare('DELETE FROM event_waitlist WHERE event_id = ? AND user_id = ?').run(ev.id, request.user.id);

    const newCount = approvedCount + 1;
    if (newCount >= ev.needed_count) {
      db.prepare("UPDATE events_gel SET status = 'FULL', updated_at = ? WHERE id = ?").run(now, ev.id);
    }

    emitToAll({ type: 'GEL_UPDATED', eventId: ev.id });
    await notifyUser(db, {
      userId: ev.creator_id,
      actorId: request.user.id,
      type: 'GEL_JOIN_REQUEST',
      groupKey: `gel:${ev.id}`,
      title: 'Kadroya Yeni Katılım',
      body: `@${request.user.username} "${ev.title}" kadrosuna katıldı (${newCount}/${ev.needed_count}).`,
      entityType: 'GEL',
      entityId: ev.id,
    });
    return reply.send({ ok: true, status: 'APPROVED', approvedCount: newCount });
  });

  // Gel V2: Etkinlikten ayrıl — boşalan yere yedek sırasındaki ilk kişiyi otomatik terfi ettir!
  fastify.post('/api/v1/gel/:eventId/leave', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const ev = db.prepare('SELECT * FROM events_gel WHERE id = ?').get(request.params.eventId);
    if (!ev) return reply.code(404).send({ error: 'Etkinlik bulunamadı.' });

    const now = nowIso();
    const wasApproved = db
      .prepare("SELECT 1 FROM event_participants WHERE event_id = ? AND user_id = ? AND request_status = 'APPROVED'")
      .get(ev.id, request.user.id);

    db.prepare('DELETE FROM event_participants WHERE event_id = ? AND user_id = ?').run(ev.id, request.user.id);
    db.prepare('DELETE FROM event_waitlist WHERE event_id = ? AND user_id = ?').run(ev.id, request.user.id);

    let promotedUserId = null;
    if (wasApproved) {
      const nextWaiter = db
        .prepare('SELECT user_id FROM event_waitlist WHERE event_id = ? ORDER BY created_at ASC LIMIT 1')
        .get(ev.id);
      if (nextWaiter) {
        promotedUserId = nextWaiter.user_id;
        db.prepare('DELETE FROM event_waitlist WHERE event_id = ? AND user_id = ?').run(ev.id, promotedUserId);
        db.prepare(`
          INSERT OR REPLACE INTO event_participants (event_id, user_id, request_status, created_at)
          VALUES (?, ?, 'APPROVED', ?)
        `).run(ev.id, promotedUserId, now);
        await notifyUser(db, {
          userId: promotedUserId,
          actorId: request.user.id,
          type: 'GEL_PROMOTED',
          groupKey: `gelprom:${ev.id}`,
          title: 'Yedekten Kadroya Alındın!',
          body: `"${ev.title}" etkinliğinde yer açıldı ve otomatik olarak kadroya alındın.`,
          entityType: 'GEL',
          entityId: ev.id,
        });
      }
      const remaining = db
        .prepare("SELECT COUNT(*) AS c FROM event_participants WHERE event_id = ? AND request_status = 'APPROVED'")
        .get(ev.id).c;
      if (remaining < ev.needed_count && ev.status === 'FULL') {
        db.prepare("UPDATE events_gel SET status = 'OPEN', updated_at = ? WHERE id = ?").run(now, ev.id);
      }
    }

    emitToAll({ type: 'GEL_UPDATED', eventId: ev.id });
    return reply.send({ ok: true, promotedUserId });
  });

  fastify.post('/api/v1/gel/:eventId/participants/:userId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { decision } = request.body || {};
    if (!['APPROVED', 'REJECTED'].includes(decision)) return reply.code(400).send({ error: 'Karar APPROVED veya REJECTED olmalıdır.' });
    const db = getDb();
    const ev = db.prepare('SELECT * FROM events_gel WHERE id = ?').get(request.params.eventId);
    if (!ev || ev.creator_id !== request.user.id) return reply.code(403).send({ error: 'Yalnızca etkinlik kurucusu onay verebilir.' });

    const approverName = request.user.display_name || request.user.username || 'Etkinlik Sahibi';
    const approverUsername = request.user.username || '';
    db.prepare('UPDATE event_participants SET request_status = ?, decided_by = ?, decided_by_name = ?, decided_by_username = ? WHERE event_id = ? AND user_id = ?')
      .run(decision, request.user.id, approverName, approverUsername, ev.id, request.params.userId);

    const approvedCount = db
      .prepare("SELECT COUNT(*) AS c FROM event_participants WHERE event_id = ? AND request_status = 'APPROVED'")
      .get(ev.id).c;
    if (approvedCount >= ev.needed_count) {
      db.prepare("UPDATE events_gel SET status = 'FULL', updated_at = ? WHERE id = ?").run(nowIso(), ev.id);
    }

    emitToAll({ type: 'GEL_UPDATED', eventId: ev.id });
    await notifyUser(db, {
      userId: request.params.userId,
      actorId: request.user.id,
      type: 'GEL_DECISION',
      groupKey: `geldec:${ev.id}`,
      title: decision === 'APPROVED' ? 'Gel İlanı Katılımın Onaylandı' : 'Gel İlanı İsteği Reddedildi',
      body: decision === 'APPROVED'
        ? `${approverName} (@${approverUsername}), "${ev.title}" Gel ilanına katılımını onayladı!`
        : `${approverName} (@${approverUsername}), "${ev.title}" Gel ilanına katılım isteğini reddetti.`,
      entityType: 'GEL',
      entityId: ev.id,
    });
    return reply.send({ ok: true, approvedCount, decidedByName: approverName, decidedByUsername: approverUsername });
  });

  // v3.0.0: Gel İlanına Mesaj Gönder -> Doğrudan Normal DM Sohbetine Atar
  fastify.post('/api/v1/gel/:eventId/message', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const ev = db.prepare('SELECT * FROM events_gel WHERE id = ?').get(request.params.eventId);
    if (!ev) return reply.code(404).send({ error: 'Gel ilanı bulunamadı.' });
    if (ev.creator_id === request.user.id) {
      return reply.code(400).send({ error: 'Kendi Gel ilanınıza mesaj gönderemezsiniz.' });
    }
    const rawMsg = String((request.body && request.body.message) || '').trim();
    if (rawMsg.length < 1 || rawMsg.length > 500) {
      return reply.code(400).send({ error: 'Mesaj 1 ile 500 karakter arasında olmalıdır.' });
    }
    const mod = moderateText({ text: rawMsg, userId: request.user.id });
    if (mod.action === 'QUARANTINE' || mod.action === 'BLOCK') {
      return reply.code(400).send({ error: 'Mesajınız topluluk kurallarına aykırı içerik barındırıyor.', reasons: mod.reasons });
    }
    const now = nowIso();
    const [u1, u2] = [request.user.id, ev.creator_id].sort();
    let thread = db.prepare('SELECT * FROM dm_threads WHERE user_a_id = ? AND user_b_id = ?').get(u1, u2);
    if (!thread) {
      const tid = generateId('dmt');
      db.prepare('INSERT INTO dm_threads (id, user_a_id, user_b_id, last_message_at, created_at) VALUES (?, ?, ?, ?, ?)')
        .run(tid, u1, u2, now, now);
      thread = { id: tid, user_a_id: u1, user_b_id: u2 };
    }
    const formattedBody = `[Gel: ${ev.title}] ${rawMsg}`;
    const msgId = generateId('dmm');
    db.prepare('INSERT INTO dm_messages (id, thread_id, sender_id, body, created_at) VALUES (?, ?, ?, ?, ?)')
      .run(msgId, thread.id, request.user.id, formattedBody, now);
    db.prepare('UPDATE dm_threads SET last_message_at = ? WHERE id = ?').run(now, thread.id);

    const peer = db.prepare('SELECT id, username, display_name, avatar_url FROM users WHERE id = ?').get(ev.creator_id);
    const { emitToUser } = require('../services/realtime');
    emitToUser(ev.creator_id, 'DM_NEW', { threadId: thread.id, messageId: msgId, from: request.user.username, body: formattedBody });
    await notifyUser(db, {
      userId: ev.creator_id,
      actorId: request.user.id,
      type: 'DM',
      groupKey: `dm:${thread.id}`,
      title: `${request.user.display_name || request.user.username} (Gel Mesajı)`,
      body: formattedBody.slice(0, 120),
      entityType: 'DM',
      entityId: thread.id,
    });
    return reply.code(201).send({
      ok: true,
      threadId: thread.id,
      peerUser: peer,
      message: { id: msgId, body: formattedBody, created_at: now },
    });
  });

  // === KYK GÜNÜN MENÜSÜ + P1.4 PUANLAMA & YORUM SİSTEMİ ===
  fastify.get('/api/v1/menu/today', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const todayKey = getTurkeyDateKey();
    const tomorrowKey = getTurkeyDateKey(new Date(Date.now() + 86400 * 1000));
    const dateKey = request.query.date || (request.query.day === 'tomorrow' ? tomorrowKey : todayKey);
    const row = db.prepare('SELECT * FROM daily_menus WHERE menu_date = ?').get(dateKey);

    const stats = db.prepare('SELECT COUNT(*) AS cnt, AVG(rating) AS avg FROM menu_ratings WHERE menu_date = ?').get(dateKey);
    const myRow = db.prepare('SELECT rating FROM menu_ratings WHERE menu_date = ? AND user_id = ?').get(dateKey, request.user.id);
    const comments = db.prepare(`
      SELECT mc.id, mc.body, mc.created_at, mc.user_id, u.username, u.display_name, u.avatar_url, u.custom_badge
      FROM menu_comments mc
      JOIN users u ON u.id = mc.user_id
      WHERE mc.menu_date = ? AND mc.moderation_status IN ('PUBLISHED', 'APPROVED')
        AND u.status = 'ACTIVE'
      ORDER BY mc.created_at DESC
      LIMIT 60
    `).all(dateKey);

    return reply.send({
      menuDate: dateKey,
      todayDate: todayKey,
      tomorrowDate: tomorrowKey,
      dormName: config.defaultDorm,
      breakfast: row ? JSON.parse(row.breakfast_json || '[]') : [],
      dinner: row ? JSON.parse(row.dinner_json || '[]') : [],
      breakfastKcal: row ? (row.breakfast_kcal || '') : '',
      dinnerKcal: row ? (row.dinner_kcal || '') : '',
      source: row ? (row.source || 'MANUAL') : 'NONE',
      adminLocked: row ? Boolean(row.admin_locked) : false,
      note: row ? row.note || '' : 'Bu tarih için henüz menü girilmedi.',
      updatedAt: row ? row.updated_at : null,
      avgRating: stats && stats.avg ? Number(Number(stats.avg).toFixed(2)) : 0,
      ratingCount: stats ? Number(stats.cnt) : 0,
      myRating: myRow ? myRow.rating : 0,
      comments,
    });
  });


  // V2.3: 7 Günlük Yemek Takvimi
  fastify.get('/api/v1/menu/week', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const days = [];
    for (let i = 0; i < 7; i++) {
      const dateKey = getTurkeyDateKey(new Date(Date.now() + i * 86400 * 1000));
      const row = db.prepare('SELECT * FROM daily_menus WHERE menu_date = ?').get(dateKey);
      const stats = db.prepare('SELECT COUNT(*) AS cnt, AVG(rating) AS avg FROM menu_ratings WHERE menu_date = ?').get(dateKey);
      days.push({
        menuDate: dateKey,
        breakfast: row ? JSON.parse(row.breakfast_json || '[]') : [],
        dinner: row ? JSON.parse(row.dinner_json || '[]') : [],
        breakfastKcal: row ? (row.breakfast_kcal || '') : '',
        dinnerKcal: row ? (row.dinner_kcal || '') : '',
        source: row ? (row.source || 'MANUAL') : 'NONE',
        avgRating: stats && stats.avg ? Number(Number(stats.avg).toFixed(2)) : 0,
        ratingCount: stats ? Number(stats.cnt) : 0,
      });
    }
    return reply.send({ dormName: config.defaultDorm, days });
  });

  fastify.post('/api/v1/menu/:menuDate/rate', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const rating = Math.round(Number((request.body && request.body.rating) || 0));
    if (rating < 1 || rating > 5) {
      return reply.code(400).send({ error: 'Puan 1 ile 5 arasında olmalıdır.' });
    }
    const db = getDb();
    const menuDate = request.params.menuDate;
    const now = nowIso();
    const existing = db.prepare('SELECT id FROM menu_ratings WHERE menu_date = ? AND user_id = ?').get(menuDate, request.user.id);
    if (existing) {
      db.prepare('UPDATE menu_ratings SET rating = ?, updated_at = ? WHERE id = ?').run(rating, now, existing.id);
    } else {
      db.prepare('INSERT INTO menu_ratings (id, menu_date, user_id, rating, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)')
        .run(generateId('mrt'), menuDate, request.user.id, rating, now, now);
    }
    const stats = db.prepare('SELECT COUNT(*) AS cnt, AVG(rating) AS avg FROM menu_ratings WHERE menu_date = ?').get(menuDate);
    emitToAll({ type: 'MENU_UPDATED', menuDate });
    return reply.send({
      ok: true,
      myRating: rating,
      avgRating: stats && stats.avg ? Number(Number(stats.avg).toFixed(2)) : rating,
      ratingCount: stats ? Number(stats.cnt) : 1,
    });
  });

  fastify.post('/api/v1/menu/:menuDate/review', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const menuDate = request.params.menuDate;
    const rating = Math.round(Number((request.body && request.body.rating) || 0));
    const body = String((request.body && request.body.body) || '').trim();
    if (rating < 1 || rating > 5) {
      return reply.code(400).send({ error: 'Lütfen 1 ile 5 arasında yıldız puanı seçin.' });
    }
    const now = nowIso();
    const existingRating = db.prepare('SELECT id FROM menu_ratings WHERE menu_date = ? AND user_id = ?').get(menuDate, request.user.id);
    if (existingRating) {
      db.prepare('UPDATE menu_ratings SET rating = ?, updated_at = ? WHERE id = ?').run(rating, now, existingRating.id);
    } else {
      db.prepare('INSERT INTO menu_ratings (id, menu_date, user_id, rating, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)')
        .run(generateId('mrt'), menuDate, request.user.id, rating, now, now);
    }

    let quarantined = false;
    if (body) {
      if (body.length > 400) return reply.code(400).send({ error: 'Yorum en fazla 400 karakter olabilir.' });
      const mod = moderateText({ text: body, userId: request.user.id });
      const status = mod.riskScore >= 0.6 ? 'PENDING_MODERATION' : 'PUBLISHED';
      quarantined = status === 'PENDING_MODERATION';
      const existingComment = db.prepare('SELECT id FROM menu_comments WHERE menu_date = ? AND user_id = ? LIMIT 1').get(menuDate, request.user.id);
      let commentId;
      if (existingComment) {
        commentId = existingComment.id;
        db.prepare('UPDATE menu_comments SET body = ?, moderation_status = ?, risk_score = ? WHERE id = ?')
          .run(body, status, mod.riskScore, existingComment.id);
      } else {
        commentId = generateId('mcm');
        db.prepare('INSERT INTO menu_comments (id, menu_date, user_id, body, moderation_status, risk_score, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)')
          .run(commentId, menuDate, request.user.id, body, status, mod.riskScore, now);
      }
      if (quarantined) {
        enqueueModeration(db, {
          entityType: 'MENU_COMMENT',
          entityId: commentId,
          authorId: request.user.id,
          reasons: mod.reasons,
          riskScore: mod.riskScore,
          snapshot: { menuDate, body },
        });
      }
    }

    const stats = db.prepare('SELECT COUNT(*) AS cnt, AVG(rating) AS avg FROM menu_ratings WHERE menu_date = ?').get(menuDate);
    emitToAll({ type: 'MENU_UPDATED', date: menuDate });
    return reply.send({
      ok: true,
      myRating: rating,
      avgRating: stats && stats.avg ? Number(Number(stats.avg).toFixed(2)) : rating,
      ratingCount: stats ? Number(stats.cnt) : 1,
      quarantined,
    });
  });

  fastify.post('/api/v1/menu/:menuDate/comments', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const body = String((request.body && request.body.body) || '').trim();
    if (!body) return reply.code(400).send({ error: 'Yorum boş olamaz.' });
    const db = getDb();
    const menuDate = request.params.menuDate;

    const spam = await checkAntiSpam(db, { userId: request.user.id, ip: request.ip, actionType: 'MENU_COMMENT', contentText: body });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    const mod = moderateText({ text: body, userId: request.user.id, allowHashtags: false });
    const status = mod.action === 'QUARANTINE' ? 'PENDING_MODERATION' : 'PUBLISHED';
    const cId = generateId('mcm');
    const now = nowIso();

    db.prepare(`
      INSERT INTO menu_comments (id, menu_date, user_id, body, moderation_status, risk_score, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `).run(cId, menuDate, request.user.id, body.slice(0, 300), status, mod.riskScore, now);

    if (status === 'PENDING_MODERATION') {
      enqueueModeration(db, {
        entityType: 'MENU_COMMENT',
        entityId: cId,
        authorId: request.user.id,
        reasons: mod.reasons,
        riskScore: mod.riskScore,
        snapshot: { menuDate, body },
      });
    } else {
      emitToAll({ type: 'MENU_UPDATED', menuDate });
    }

    return reply.code(201).send({ id: cId, moderationStatus: status, quarantined: status === 'PENDING_MODERATION' });
  });

  // === SALYASÜMÜKOĞULLARI STUDIO VİTRİNİ ===
  fastify.get('/api/v1/studio/products', async (request, reply) => {
    const db = getDb();
    const products = db
      .prepare('SELECT id, slug, name, tagline, description, icon_url, cta_url, badge, sort_order FROM studio_products WHERE is_active = 1 ORDER BY sort_order ASC')
      .all();
    return reply.send({
      studio: {
        name: 'Salyasümükoğulları Studio',
        logoUrl: '/static/studio/studio_logo.jpg',
        contactEmail: config.studioEmail,
      },
      products,
    });
  });

  // === V2.5 KULLANICI İÇERİK SİLME UÇLARI (İLAN, GEL ETKİNLİĞİ, MENÜ YORUMU) ===
  fastify.delete('/api/v1/listings/:listingId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const l = db.prepare('SELECT id, user_id, moderation_status FROM listings WHERE id = ?').get(request.params.listingId);
    if (!l || l.moderation_status === 'DELETED_BY_USER') {
      return reply.code(404).send({ error: 'İlan bulunamadı.' });
    }
    if (l.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Bu ilanı silme yetkiniz yok.' });
    }
    const medias = db.prepare('SELECT file_path, thumb_path FROM listing_media WHERE listing_id = ?').all(l.id);
    for (const m of medias) {
      safeUnlink(m.file_path);
      safeUnlink(m.thumb_path);
    }
    db.prepare('DELETE FROM listing_media WHERE listing_id = ?').run(l.id);
    db.prepare("UPDATE listings SET moderation_status = 'DELETED_BY_USER', status = 'CLOSED', updated_at = ? WHERE id = ?")
      .run(nowIso(), l.id);
    emitToAll({ type: 'LISTING_UPDATED', listingId: l.id, action: 'DELETED' });
    return reply.send({ ok: true });
  });

  fastify.delete('/api/v1/gel/:eventId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const ev = db.prepare('SELECT id, creator_id, moderation_status FROM events_gel WHERE id = ?').get(request.params.eventId);
    if (!ev || ev.moderation_status === 'DELETED_BY_USER') {
      return reply.code(404).send({ error: 'Etkinlik bulunamadı.' });
    }
    if (ev.creator_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Bu etkinliği silme yetkiniz yok.' });
    }
    db.prepare("UPDATE events_gel SET moderation_status = 'DELETED_BY_USER', status = 'CANCELLED', updated_at = ? WHERE id = ?")
      .run(nowIso(), ev.id);
    emitToAll({ type: 'GEL_UPDATED', eventId: ev.id, action: 'DELETED' });
    return reply.send({ ok: true });
  });

  fastify.delete('/api/v1/menu/comments/:commentId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { isKitchenStaff } = require('../services/rolesAndBuilding');
    if (isKitchenStaff(request.user)) {
      return reply.code(403).send({ error: 'Yemekhane / Aşçıbaşı hesabı yalnızca salt-okunur yetkiye sahiptir.' });
    }
    const db = getDb();
    const mc = db.prepare('SELECT id, user_id, menu_date FROM menu_comments WHERE id = ?').get(request.params.commentId);
    if (!mc) return reply.code(404).send({ error: 'Menü yorumu bulunamadı.' });
    if (mc.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Bu yorumu silme yetkiniz yok.' });
    }
    db.prepare('DELETE FROM menu_comments WHERE id = ?').run(mc.id);
    emitToAll({ type: 'MENU_UPDATED', menuDate: mc.menu_date, action: 'COMMENT_DELETED' });
    return reply.send({ ok: true });
  });

  // === P0.5 + V2.5 PROFİL İNCELEME (USERNAME, @USERNAME VEYA USER_ID İLE AÇILIR — TEL/E-POSTA ASLA DÖNMEZ) ===
  fastify.get('/api/v1/profiles/:identifier', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    let rawIdent = '';
    try {
      rawIdent = decodeURIComponent(String(request.params.identifier || '')).trim();
    } catch {
      rawIdent = String(request.params.identifier || '').trim();
    }
    const cleanIdent = rawIdent.replace(/^@+/, '').trim();
    if (!cleanIdent) return reply.code(400).send({ error: 'Geçersiz kullanıcı bilgisi.' });

    const ident = cleanIdent.toLowerCase() === 'me' ? request.user.id : cleanIdent;
    const u = db
      .prepare(`
        SELECT id, username, display_name, custom_badge, staff_role, dorm_name, block_room, bio, avatar_url, warning_count, status, created_at
        FROM users
        WHERE (LOWER(TRIM(username)) = LOWER(?) OR id = ?) AND status != 'BANNED'
        LIMIT 1
      `)
      .get(ident, ident);
    if (!u) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });

    const isSelf = u.id === request.user.id;
    const posts = db.prepare(`
      SELECT id, caption, likes_count, comments_count, moderation_status, created_at
      FROM posts
      WHERE user_id = ?
        AND moderation_status NOT IN ('DELETED_BY_USER', 'REMOVED_BY_ADMIN', 'REJECTED')
        AND (moderation_status IN ('PUBLISHED','APPROVED') OR ? = 1)
      ORDER BY created_at DESC LIMIT 30
    `).all(u.id, isSelf ? 1 : 0);

    const postMediaStmt = db.prepare('SELECT id, url, thumb_url, sort_order FROM post_media WHERE post_id = ? ORDER BY sort_order ASC');
    const enrichedPosts = posts.map((p) => ({ ...p, media: postMediaStmt.all(p.id) }));

    const listings = db.prepare(`
      SELECT id, listing_type, service_category, title, category, price_try, condition, status, moderation_status, rejection_reason, created_at
      FROM listings
      WHERE user_id = ?
        AND moderation_status NOT IN ('DELETED_BY_USER', 'REMOVED_BY_ADMIN')
        AND (moderation_status IN ('PUBLISHED','APPROVED') OR ? = 1)
      ORDER BY created_at DESC LIMIT 30
    `).all(u.id, isSelf ? 1 : 0);

    const listingMediaStmt = db.prepare('SELECT id, url, thumb_url, sort_order FROM listing_media WHERE listing_id = ? ORDER BY sort_order ASC');
    const enrichedListings = listings.map((l) => ({ ...l, media: listingMediaStmt.all(l.id) }));

    const events = db.prepare(`
      SELECT id, category, title, event_time, location_text, needed_count, status
      FROM events_gel
      WHERE creator_id = ?
        AND moderation_status IN ('PUBLISHED','APPROVED')
      ORDER BY event_time DESC LIMIT 20
    `).all(u.id);

    const isBlocked = Boolean(
      db.prepare('SELECT 1 FROM user_blocks WHERE blocker_id = ? AND blocked_id = ?').get(request.user.id, u.id)
    );
    const isMuted = Boolean(
      db.prepare('SELECT 1 FROM user_mutes WHERE muter_id = ? AND muted_id = ?').get(request.user.id, u.id)
    );

    let trust = { trustScore: 80, trustBadge: 'Doğrulanmış Üye', trustStats: {} };
    try {
      trust = computeTrustProfile(db, u);
    } catch {}
    const { warning_count, status: _uStatus, ...publicUser } = u;

    return reply.send({
      user: { ...publicUser, ...trust },
      isSelf,
      isBlocked,
      isMuted,
      posts: enrichedPosts,
      listings: enrichedListings,
      events,
    });
  });
}

module.exports = campusRoutes;
