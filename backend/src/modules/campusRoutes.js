const config = require('../config');
const { getDb } = require('../db/database');
const { generateId } = require('../utils/crypto');
const { nowIso, getTurkeyDateKey } = require('../utils/time');
const { moderateText } = require('../moderation/engine');
const { processAndSaveImage, safeUnlink } = require('../media/processor');
const { notifyUser, notifyAdmins } = require('../services/fcm');
const { verifyRequestUser } = require('./authPlugin');
const { enqueueModeration } = require('./socialRoutes');

async function campusRoutes(fastify) {
  // === İLANLAR: GELİŞMİŞ FİLTRELEME ===
  fastify.get('/api/v1/listings', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const { category, condition, minPrice, maxPrice, q, sort = 'newest' } = request.query || {};

    const where = [
      "l.moderation_status IN ('PUBLISHED', 'APPROVED')",
      "l.status = 'ACTIVE'",
      "u.status = 'ACTIVE'",
      'l.user_id NOT IN (SELECT blocked_id FROM user_blocks WHERE blocker_id = ?)',
      'l.user_id NOT IN (SELECT blocker_id FROM user_blocks WHERE blocked_id = ?)',
    ];
    const params = [uid, uid];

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
      where.push('(LOWER(l.title) LIKE ? OR LOWER(l.description) LIKE ?)');
      const like = `%${String(q).trim().toLowerCase()}%`;
      params.push(like, like);
    }

    let orderBy = 'l.created_at DESC';
    if (sort === 'price_asc') orderBy = 'l.price_try ASC';
    else if (sort === 'price_desc') orderBy = 'l.price_try DESC';

    const rows = db.prepare(`
      SELECT l.*, u.username, u.display_name,
        EXISTS(SELECT 1 FROM listing_saves ls WHERE ls.listing_id = l.id AND ls.user_id = ?) AS saved_by_me
      FROM listings l
      JOIN users u ON u.id = l.user_id
      WHERE ${where.join(' AND ')}
      ORDER BY ${orderBy}
      LIMIT 50
    `).all(uid, ...params);

    const mediaStmt = db.prepare('SELECT id, url, thumb_url, sort_order FROM listing_media WHERE listing_id = ? ORDER BY sort_order ASC');
    return reply.send({
      items: rows.map((r) => ({ ...r, saved_by_me: Boolean(r.saved_by_me), media: mediaStmt.all(r.id) })),
    });
  });

  // === İLAN OLUŞTURMA (AYRINTILI FORM + ÇOKLU FOTOĞRAF + MODERASYON) ===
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

    const { title, category, priceTry, condition, description, dormLocation, deliveryNote } = fields;
    if (!title || !category || priceTry === undefined || !condition || !description) {
      return reply.code(400).send({ error: 'Başlık, kategori, fiyat, ürün durumu ve açıklama zorunludur.' });
    }

    const combinedText = `${title} ${description} ${deliveryNote || ''}`;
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

    const status = risk >= 0.6 ? 'PENDING_MODERATION' : 'PUBLISHED';
    const listingId = generateId('lst');
    const now = nowIso();

    db.prepare(`
      INSERT INTO listings (
        id, user_id, title, category, price_try, condition, description,
        dorm_location, delivery_note, status, moderation_status, risk_score, risk_reasons_json, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'ACTIVE', ?, ?, ?, ?, ?)
    `).run(
      listingId,
      request.user.id,
      String(title).trim().slice(0, 120),
      String(category).trim(),
      Math.max(0, Math.round(Number(priceTry))),
      String(condition).toUpperCase(),
      String(description).trim().slice(0, 1500),
      String(dormLocation || config.defaultDorm).trim(),
      String(deliveryNote || 'Yurt içi elden teslim').trim(),
      status,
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

    if (status === 'PENDING_MODERATION') {
      enqueueModeration(db, {
        entityType: 'LISTING',
        entityId: listingId,
        authorId: request.user.id,
        reasons,
        riskScore: risk,
        snapshot: { title, priceTry, description, mediaUrls: savedMedia.map((m) => m.url) },
      });
      await notifyAdmins(db, {
        title: 'Karantina İlanı',
        body: `@${request.user.username} ilanı filtreye takıldı (${reasons.join(', ')}).`,
        entityType: 'LISTING',
        entityId: listingId,
      });
    }

    return reply.code(201).send({
      id: listingId,
      moderationStatus: status,
      quarantined: status === 'PENDING_MODERATION',
      reasons: status === 'PENDING_MODERATION' ? reasons : [],
    });
  });

  // === İLAN KAYDET & GÜVENLİ UYGULAMA İÇİ TALEP ===
  fastify.post('/api/v1/listings/:listingId/save', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const { listingId } = request.params;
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
    db.prepare('INSERT INTO listing_inquiries (id, listing_id, buyer_id, message, status, created_at) VALUES (?, ?, ?, ?, \'PENDING\', ?)')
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

  // === KAYDEDİLENLER (POSTLAR & İLANLAR AYRI SEKMELER) ===
  fastify.get('/api/v1/users/me/saved', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const savedPosts = db.prepare(`
      SELECT p.*, u.username, u.display_name
      FROM post_saves ps
      JOIN posts p ON p.id = ps.post_id
      JOIN users u ON u.id = p.user_id
      WHERE ps.user_id = ? AND p.moderation_status IN ('PUBLISHED', 'APPROVED')
      ORDER BY ps.created_at DESC
    `).all(uid);

    const savedListings = db.prepare(`
      SELECT l.*, u.username, u.display_name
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
    // Süresi dolan etkinlikleri otomatik kapat
    db.prepare("UPDATE events_gel SET status = 'EXPIRED', updated_at = ? WHERE status IN ('OPEN', 'FULL') AND event_time < ?")
      .run(now, now);

    const rows = db.prepare(`
      SELECT g.*, u.username AS creator_username, u.display_name AS creator_name,
        (SELECT COUNT(*) FROM event_participants ep WHERE ep.event_id = g.id AND ep.request_status = 'APPROVED') AS approved_count
      FROM events_gel g
      JOIN users u ON u.id = g.creator_id
      WHERE g.moderation_status IN ('PUBLISHED', 'APPROVED')
        AND g.status IN ('OPEN', 'FULL')
        AND g.creator_id NOT IN (SELECT blocked_id FROM user_blocks WHERE blocker_id = ?)
      ORDER BY g.event_time ASC
      LIMIT 50
    `).all(request.user.id);
    return reply.send({ items: rows });
  });

  fastify.post('/api/v1/gel', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { category, title, description, eventTime, locationText, neededCount } = request.body || {};
    if (!category || !title || !eventTime || !locationText || !neededCount) {
      return reply.code(400).send({ error: 'Kategori, başlık, tarih/saat, konum ve kişi sayısı zorunludur.' });
    }
    const db = getDb();
    const mod = moderateText({ text: `${title} ${description || ''} ${locationText}`, userId: request.user.id });
    const status = mod.action === 'QUARANTINE' ? 'PENDING_MODERATION' : 'PUBLISHED';
    const gId = generateId('gel');
    const now = nowIso();

    db.prepare(`
      INSERT INTO events_gel (id, creator_id, category, title, description, event_time, location_text, needed_count, status, moderation_status, risk_score, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'OPEN', ?, ?, ?, ?)
    `).run(gId, request.user.id, category, title.trim(), String(description || '').trim(), eventTime, locationText.trim(), Number(neededCount), status, mod.riskScore, now, now);

    if (status === 'PENDING_MODERATION') {
      enqueueModeration(db, {
        entityType: 'GEL',
        entityId: gId,
        authorId: request.user.id,
        reasons: mod.reasons,
        riskScore: mod.riskScore,
        snapshot: { category, title, description, locationText },
      });
    }
    return reply.code(201).send({ id: gId, moderationStatus: status });
  });

  fastify.post('/api/v1/gel/:eventId/join', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const ev = db.prepare('SELECT * FROM events_gel WHERE id = ?').get(request.params.eventId);
    if (!ev || ev.status !== 'OPEN') return reply.code(400).send({ error: 'Etkinlik katılıma kapalı.' });

    db.prepare(`
      INSERT OR REPLACE INTO event_participants (event_id, user_id, request_status, created_at)
      VALUES (?, ?, 'PENDING', ?)
    `).run(ev.id, request.user.id, nowIso());

    await notifyUser(db, {
      userId: ev.creator_id,
      actorId: request.user.id,
      type: 'GEL_JOIN_REQUEST',
      groupKey: `gel:${ev.id}`,
      title: 'Etkinlik Katılım İsteği',
      body: `@${request.user.username} "${ev.title}" etkinliğine katılmak istiyor.`,
      entityType: 'GEL',
      entityId: ev.id,
    });
    return reply.send({ ok: true, status: 'PENDING' });
  });

  fastify.post('/api/v1/gel/:eventId/participants/:userId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { decision } = request.body || {};
    if (!['APPROVED', 'REJECTED'].includes(decision)) return reply.code(400).send({ error: 'Karar APPROVED veya REJECTED olmalıdır.' });
    const db = getDb();
    const ev = db.prepare('SELECT * FROM events_gel WHERE id = ?').get(request.params.eventId);
    if (!ev || ev.creator_id !== request.user.id) return reply.code(403).send({ error: 'Yalnızca etkinlik kurucusu onay verebilir.' });

    db.prepare('UPDATE event_participants SET request_status = ? WHERE event_id = ? AND user_id = ?')
      .run(decision, ev.id, request.params.userId);

    const approvedCount = db
      .prepare("SELECT COUNT(*) AS c FROM event_participants WHERE event_id = ? AND request_status = 'APPROVED'")
      .get(ev.id).c;
    if (approvedCount >= ev.needed_count) {
      db.prepare("UPDATE events_gel SET status = 'FULL', updated_at = ? WHERE id = ?").run(nowIso(), ev.id);
    }

    await notifyUser(db, {
      userId: request.params.userId,
      actorId: request.user.id,
      type: 'GEL_DECISION',
      groupKey: `geldec:${ev.id}`,
      title: decision === 'APPROVED' ? 'Katılımın Onaylandı' : 'Katılım İsteği Reddedildi',
      body: `"${ev.title}" etkinliği için durumun: ${decision === 'APPROVED' ? 'Onaylandı' : 'Reddedildi'}.`,
      entityType: 'GEL',
      entityId: ev.id,
    });
    return reply.send({ ok: true, approvedCount });
  });

  // === KYK GÜNÜN MENÜSÜ ===
  fastify.get('/api/v1/menu/today', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const dateKey = request.query.date || getTurkeyDateKey();
    const row = db.prepare('SELECT * FROM daily_menus WHERE menu_date = ?').get(dateKey);
    if (!row) {
      return reply.send({
        menuDate: dateKey,
        dormName: config.defaultDorm,
        breakfast: [],
        dinner: [],
        note: 'Bugün için henüz menü girilmedi.',
      });
    }
    return reply.send({
      menuDate: row.menu_date,
      dormName: config.defaultDorm,
      breakfast: JSON.parse(row.breakfast_json || '[]'),
      dinner: JSON.parse(row.dinner_json || '[]'),
      note: row.note || '',
      updatedAt: row.updated_at,
    });
  });

  // === SALYASÜMÜKOĞULLARI STUDIO VİTRİNİ (DİNAMİK) ===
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

  // === PROFİL ÖNİZLEME (KENDİ VEYA BAŞKASI — TEL/E-POSTA ASLA DÖNMEZ) ===
  fastify.get('/api/v1/profiles/:username', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const u = db
      .prepare('SELECT id, username, display_name, dorm_name, bio, avatar_url, created_at FROM users WHERE username = ? AND status = \'ACTIVE\'')
      .get(request.params.username);
    if (!u) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });

    const posts = db.prepare(`
      SELECT id, caption, likes_count, comments_count, moderation_status, created_at
      FROM posts WHERE user_id = ? AND (moderation_status IN ('PUBLISHED','APPROVED') OR user_id = ?)
      ORDER BY created_at DESC LIMIT 30
    `).all(u.id, request.user.id);

    const listings = db.prepare(`
      SELECT id, title, category, price_try, condition, status, moderation_status, created_at
      FROM listings WHERE user_id = ? AND (moderation_status IN ('PUBLISHED','APPROVED') OR user_id = ?)
      ORDER BY created_at DESC LIMIT 30
    `).all(u.id, request.user.id);

    const events = db.prepare(`
      SELECT id, category, title, event_time, location_text, needed_count, status
      FROM events_gel WHERE creator_id = ? AND moderation_status IN ('PUBLISHED','APPROVED')
      ORDER BY event_time DESC LIMIT 20
    `).all(u.id);

    return reply.send({ user: u, posts, listings, events });
  });
}

module.exports = campusRoutes;
