const fs = require('fs');
const path = require('path');
const jwt = require('jsonwebtoken');
const { processAndSaveImage } = require('../media/processor');
const config = require('../config');
const { getDb } = require('../db/database');
const { generateId, hashPassword, verifyPassword } = require('../utils/crypto');
const { nowIso, getTurkeyDateKey } = require('../utils/time');
const { verifyRequestUser } = require('./authPlugin');
const { verifyDormAdmin } = require('./dormAdminRoutes');
const { askKykAi, ensureDefaultKykFaqs, syncKykAiFts } = require('./bicanAiService');
const { emitToStaff, emitToUser } = require('../services/realtime');
const { notifyUser } = require('../services/fcm');
const { normalizeStaffRole, getAssignmentsForUser, isDormManager } = require('../services/rolesAndBuilding');

function safeParseJsonArray(raw) {
  try {
    const a = JSON.parse(raw || '[]');
    return Array.isArray(a) ? a : [];
  } catch {
    return [];
  }
}

// PersonelPanel + İdare + PanelTagram ortak token doğrulayıcı (Floor Channels & Personel endpoints)
async function verifyPersonelOrAdmin(request, reply) {
  const authHeader = request.headers.authorization || '';
  const token = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : '';
  if (!token) return reply.code(401).send({ error: 'Personel oturumu gerekli.' });

  let payload;
  try {
    payload = jwt.verify(token, config.jwtAccessSecret);
  } catch {
    return reply.code(401).send({ error: 'Geçersiz veya süresi dolmuş personel oturumu.' });
  }

  const db = getDb();
  const tokType = payload.typ || payload.type || '';

  // 1) laundry_staff tablosundaki görevliler
  if (tokType === 'LAUNDRY_STAFF' || tokType === 'PERSONEL_LAUNDRY') {
    const st = db
      .prepare('SELECT id, username, display_name, is_active, is_on_duty, staff_category, assigned_floors_json FROM laundry_staff WHERE id = ?')
      .get(payload.sub);
    if (!st || !st.is_active) return reply.code(401).send({ error: 'Görevli hesabı pasif veya bulunamadı.' });
    const assignedFloors = safeParseJsonArray(st.assigned_floors_json).map(Number).filter((n) => !Number.isNaN(n));
    request.personel = {
      id: st.id,
      username: st.username,
      displayName: st.display_name,
      roleCategory: st.staff_category || 'LAUNDRY',
      isFullAccess: false,
      isOnDuty: Boolean(st.is_on_duty),
      assignedFloors,
      assignedBlocks: [],
      source: 'laundry_staff',
    };
    return;
  }

  // 2) users tablosundaki tüm personel, idare ve süper admin hesapları
  const u = db
    .prepare("SELECT id, username, display_name, role, staff_role, status, block_room FROM users WHERE id = ? AND status = 'ACTIVE'")
    .get(payload.sub);
  if (!u) return reply.code(401).send({ error: 'Aktif kullanıcı bulunamadı.' });

  const normRole = normalizeStaffRole(u);
  const isLaundryStaffUser = String(u.staff_role || '').toUpperCase() === 'LAUNDRY_STAFF';
  const isFullAccess = ['SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER'].includes(normRole);

  if (normRole === 'STUDENT' && !isLaundryStaffUser) {
    return reply.code(403).send({ error: 'Bu alana yalnızca yurt personeli ve yöneticiler erişebilir.' });
  }

  let roleCategory = 'DORM_OFFICER';
  if (normRole === 'SUPER_ADMIN') roleCategory = 'SUPER_ADMIN';
  else if (normRole === 'MODERATOR') roleCategory = 'SUPER_ADMIN';
  else if (isLaundryStaffUser) roleCategory = 'LAUNDRY';
  else if (normRole === 'FLOOR_REP') roleCategory = 'FLOOR_REP';
  else if (normRole === 'technical_staff') roleCategory = 'TECHNICAL';
  else if (normRole === 'kitchen_staff') roleCategory = 'KITCHEN';
  else if (normRole === 'DORM_OFFICER') roleCategory = 'DORM_OFFICER';

  const assignments = getAssignmentsForUser(db, u.id);
  const assignedFloors = isFullAccess
    ? [0, 1, 2, 3]
    : [...new Set(assignments.flatMap((a) => a.floors))].sort((a, b) => a - b);
  const assignedBlocks = isFullAccess
    ? ['A', 'B', 'C', 'D']
    : [...new Set(assignments.flatMap((a) => a.blocks))];

  request.personel = {
    id: u.id,
    username: u.username,
    displayName: u.display_name,
    role: u.role,
    staffRole: u.staff_role || normRole,
    roleCategory,
    isFullAccess,
    isOnDuty: true,
    assignedFloors,
    assignedBlocks,
    source: 'users',
  };
}

function buildMerchantStats(db, merchantId) {
  const now = new Date();
  const trNow = new Date(now.getTime() + 3 * 3600 * 1000);
  const todayKey = trNow.toISOString().slice(0, 10);
  const weekAgoIso = new Date(now.getTime() - 7 * 86400 * 1000).toISOString();
  const monthAgoIso = new Date(now.getTime() - 30 * 86400 * 1000).toISOString();

  const whereClause = merchantId ? 'WHERE c.merchant_id = ? AND c.status = \'REDEEMED\'' : 'WHERE c.status = \'REDEEMED\'';
  const params = merchantId ? [merchantId] : [];

  const allRedeemed = db
    .prepare(`
      SELECT c.id, c.merchant_id, c.user_id, c.code_6digit, c.status, c.redeemed_at, c.created_at,
             u.username, u.display_name, u.block_room,
             m.name AS merchant_name, m.category AS merchant_category, m.discount_title
      FROM merchant_coupons c
      JOIN users u ON u.id = c.user_id
      JOIN merchant_partners m ON m.id = c.merchant_id
      ${whereClause}
      ORDER BY c.redeemed_at DESC
    `)
    .all(...params);

  let todayCount = 0;
  let weekCount = 0;
  let monthCount = 0;
  const uniqueStudents = new Set();
  const hourly = Array(24).fill(0);
  const dailyMap = {};

  for (let i = 13; i >= 0; i--) {
    const d = new Date(trNow.getTime() - i * 86400 * 1000).toISOString().slice(0, 10);
    dailyMap[d] = 0;
  }

  for (const r of allRedeemed) {
    uniqueStudents.add(r.user_id);
    const ts = r.redeemed_at || r.created_at || '';
    const d = new Date(ts);
    if (!Number.isNaN(d.getTime())) {
      const trD = new Date(d.getTime() + 3 * 3600 * 1000);
      const dayKey = trD.toISOString().slice(0, 10);
      const hr = trD.getUTCHours();
      hourly[hr] = (hourly[hr] || 0) + 1;
      if (dayKey === todayKey) todayCount++;
      if (ts >= weekAgoIso) weekCount++;
      if (ts >= monthAgoIso) monthCount++;
      if (Object.prototype.hasOwnProperty.call(dailyMap, dayKey)) {
        dailyMap[dayKey] += 1;
      }
    }
  }

  let peakHour = 0;
  let peakHourCount = 0;
  hourly.forEach((c, h) => {
    if (c > peakHourCount) {
      peakHourCount = c;
      peakHour = h;
    }
  });

  const activeCoupons = db
    .prepare(
      merchantId
        ? "SELECT COUNT(*) AS c FROM merchant_coupons WHERE merchant_id = ? AND status = 'ACTIVE' AND expires_at > ?"
        : "SELECT COUNT(*) AS c FROM merchant_coupons WHERE status = 'ACTIVE' AND expires_at > ?"
    )
    .get(...(merchantId ? [merchantId, nowIso()] : [nowIso()])).c;

  const dailyTrend = Object.entries(dailyMap).map(([date, count]) => ({ date, count }));
  const peakHours = hourly
    .map((count, hour) => ({ hour, label: `${String(hour).padStart(2, '0')}:00`, count }))
    .filter((x) => x.count > 0)
    .sort((a, b) => b.count - a.count)
    .slice(0, 6);

  return {
    totalRedemptions: allRedeemed.length,
    todayRedemptions: todayCount,
    weekRedemptions: weekCount,
    monthRedemptions: monthCount,
    uniqueStudents: uniqueStudents.size,
    activePendingCoupons: activeCoupons,
    peakHour: peakHourCount > 0 ? `${String(peakHour).padStart(2, '0')}:00–${String((peakHour + 1) % 24).padStart(2, '0')}:00` : 'Henüz veri yok',
    peakHourCount,
    peakHours,
    dailyTrend,
    recentRedemptions: allRedeemed.slice(0, 50),
  };
}

async function v5Routes(fastify) {
  // =========================================================================
  // 1. BİRLEŞİK PERSONELPANEL GİRİŞİ (Tüm Görevli Kategorileri + Süper Admin)
  // =========================================================================
  fastify.post('/api/v1/personel/auth/login', { config: { rateLimit: { max: config.nodeEnv === 'test' ? 1000 : 15, timeWindow: '5 minutes' } } }, async (request, reply) => {
    const { username, password } = request.body || {};
    if (!username || !password) {
      return reply.code(400).send({ error: 'Kullanıcı adı ve şifre zorunludur.' });
    }
    const db = getDb();
    const cleanUser = String(username).trim();

    // Önce laundry_staff tablosuna bak
    const st = db
      .prepare('SELECT * FROM laundry_staff WHERE LOWER(username) = LOWER(?) AND is_active = 1')
      .get(cleanUser);
    if (st && verifyPassword(String(password), st.password_hash)) {
      const roleCategory = st.staff_category || 'LAUNDRY';
      const assignedFloors = safeParseJsonArray(st.assigned_floors_json).map(Number).filter((n) => !Number.isNaN(n));
      const token = jwt.sign(
        { sub: st.id, username: st.username, typ: 'LAUNDRY_STAFF', staffRole: roleCategory },
        config.jwtAccessSecret,
        { expiresIn: '7d' }
      );
      return reply.send({
        token,
        personel: {
          id: st.id,
          username: st.username,
          displayName: st.display_name,
          roleCategory,
          roleLabel: roleCategory === 'LAUNDRY' ? 'Çamaşırhane Görevlisi' : roleCategory,
          isOnDuty: st.is_on_duty === 1,
          isFullAccess: false,
          assignedFloors,
          assignedBlocks: [],
        },
        // Geriye dönük uyumluluk
        staff: {
          id: st.id,
          username: st.username,
          displayName: st.display_name,
          isOnDuty: st.is_on_duty === 1,
          roleCategory,
        },
      });
    }

    // Ardından users tablosu (Kat Sorumlusu, Teknik Bakım, Yemekhane, İdare, Süper Admin)
    const u = db
      .prepare("SELECT * FROM users WHERE (LOWER(username) = LOWER(?) OR LOWER(email) = LOWER(?)) AND status = 'ACTIVE'")
      .get(cleanUser, cleanUser);
    if (!u || !verifyPassword(String(password), u.password_hash)) {
      return reply.code(401).send({ error: 'Geçersiz personel kullanıcı adı veya şifre.' });
    }

    const normRole = normalizeStaffRole(u);
    const isLaundryUser = String(u.staff_role || '').toUpperCase() === 'LAUNDRY_STAFF';
    if (normRole === 'STUDENT' && !isLaundryUser) {
      return reply.code(403).send({ error: 'Bu hesap PersonelPanel için yetkilendirilmemiş.' });
    }

    const isFullAccess = ['SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER'].includes(normRole);
    let roleCategory = 'DORM_OFFICER';
    let roleLabel = 'Yurt Görevlisi';
    if (normRole === 'SUPER_ADMIN' || normRole === 'MODERATOR') {
      roleCategory = 'SUPER_ADMIN';
      roleLabel = 'Süper Yönetici';
    } else if (isLaundryUser) {
      roleCategory = 'LAUNDRY';
      roleLabel = 'Çamaşırhane Görevlisi';
    } else if (normRole === 'FLOOR_REP') {
      roleCategory = 'FLOOR_REP';
      roleLabel = 'Kat Sorumlusu';
    } else if (normRole === 'technical_staff') {
      roleCategory = 'TECHNICAL';
      roleLabel = 'Teknik Bakım Ekibi';
    } else if (normRole === 'kitchen_staff') {
      roleCategory = 'KITCHEN';
      roleLabel = 'Yemekhane / Aşçıbaşı';
    } else if (normRole === 'DORM_OFFICER') {
      roleCategory = 'DORM_OFFICER';
      roleLabel = 'Yurt İdare Memuru';
    }

    const assignments = getAssignmentsForUser(db, u.id);
    const assignedFloors = isFullAccess
      ? [0, 1, 2, 3]
      : [...new Set(assignments.flatMap((a) => a.floors))].sort((a, b) => a - b);
    const assignedBlocks = isFullAccess
      ? ['A', 'B', 'C', 'D']
      : [...new Set(assignments.flatMap((a) => a.blocks))];

    const token = jwt.sign(
      { sub: u.id, username: u.username, role: u.role, staffRole: roleCategory, typ: 'PERSONEL' },
      config.jwtAccessSecret,
      { expiresIn: '7d' }
    );

    return reply.send({
      token,
      personel: {
        id: u.id,
        username: u.username,
        displayName: u.display_name,
        role: u.role,
        staffRole: u.staff_role || normRole,
        roleCategory,
        roleLabel,
        isOnDuty: true,
        isFullAccess,
        assignedFloors,
        assignedBlocks,
      },
      staff: {
        id: u.id,
        username: u.username,
        displayName: u.display_name,
        isOnDuty: true,
        isAdmin: isFullAccess,
        roleCategory,
      },
    });
  });

  fastify.get('/api/v1/personel/me', { preHandler: [verifyPersonelOrAdmin] }, async (request, reply) => {
    return reply.send({ personel: request.personel });
  });

  // =========================================================================
  // 2. KAT KANALLARI (Kat 0, 1, 2, 3) — SIKI RBAC + RESİMLİ SOHBET + SİLME + ALINTI
  // =========================================================================
  fastify.get('/api/v1/v5/floor-channels', { preHandler: [verifyPersonelOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const p = request.personel;
    let channels = db
      .prepare(`
        SELECT c.*,
          (SELECT COUNT(*) FROM floor_messages m WHERE m.channel_slug = c.slug AND m.deleted_at IS NULL) AS message_count,
          (SELECT COALESCE(NULLIF(m.body, ''), '[Fotoğraf]') FROM floor_messages m WHERE m.channel_slug = c.slug AND m.deleted_at IS NULL ORDER BY m.created_at DESC LIMIT 1) AS last_message,
          (SELECT m.created_at FROM floor_messages m WHERE m.channel_slug = c.slug AND m.deleted_at IS NULL ORDER BY m.created_at DESC LIMIT 1) AS last_message_at
        FROM floor_channels c
        WHERE c.is_active = 1
        ORDER BY c.floor_number ASC
      `)
      .all();

    if (!p.isFullAccess) {
      channels = channels.filter((c) => p.assignedFloors.includes(Number(c.floor_number)));
    }
    return reply.send({ items: channels, assignedFloors: p.assignedFloors, isFullAccess: p.isFullAccess });
  });

  fastify.get('/api/v1/v5/floor-channels/:slug/messages', { preHandler: [verifyPersonelOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const p = request.personel;
    const ch = db.prepare('SELECT * FROM floor_channels WHERE slug = ? AND is_active = 1').get(request.params.slug);
    if (!ch) return reply.code(404).send({ error: 'Kat kanalı bulunamadı.' });
    if (!p.isFullAccess && !p.assignedFloors.includes(Number(ch.floor_number))) {
      return reply.code(403).send({ error: `Bu kat kanalına (${ch.title}) erişim yetkiniz yok.` });
    }

    const items = db
      .prepare(`
        SELECT m.id, m.channel_slug, m.sender_id, m.sender_username, m.sender_name, m.sender_role,
               m.body, m.image_url, m.reply_to_id, m.created_at,
               rm.body AS reply_body, rm.sender_name AS reply_sender_name, rm.image_url AS reply_image_url
        FROM floor_messages m
        LEFT JOIN floor_messages rm ON rm.id = m.reply_to_id AND rm.deleted_at IS NULL
        WHERE m.channel_slug = ? AND m.deleted_at IS NULL
        ORDER BY m.created_at DESC
        LIMIT 100
      `)
      .all(ch.slug)
      .reverse();

    return reply.send({ channel: ch, items });
  });

  fastify.post('/api/v1/v5/floor-channels/:slug/messages', { preHandler: [verifyPersonelOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const p = request.personel;
    const ch = db.prepare('SELECT * FROM floor_channels WHERE slug = ? AND is_active = 1').get(request.params.slug);
    if (!ch) return reply.code(404).send({ error: 'Kat kanalı bulunamadı.' });
    if (!p.isFullAccess && !p.assignedFloors.includes(Number(ch.floor_number))) {
      return reply.code(403).send({ error: `Bu kat kanalına (${ch.title}) mesaj gönderme yetkiniz yok.` });
    }

    let bodyText = '';
    let replyToId = null;
    let imageUrl = null;

    if (request.isMultipart && request.isMultipart()) {
      const parts = request.parts();
      for await (const part of parts) {
        if (part.type === 'field') {
          if (part.fieldname === 'body') bodyText = String(part.value || '').trim();
          if (part.fieldname === 'replyToId' || part.fieldname === 'reply_to_id') {
            replyToId = String(part.value || '').trim() || null;
          }
        } else if (part.type === 'file') {
          const buf = await part.toBuffer();
          if (buf && buf.length > 0) {
            try {
              const saved = await processAndSaveImage({
                buffer: buf,
                category: 'floor_chat',
                db,
                maxDimOverride: 1280,
                qualityOverride: 78,
              });
              imageUrl = saved.url;
            } catch (err) {
              return reply.code(err.statusCode || 400).send({ error: err.message || 'Görsel işlenemedi. Lütfen bozuk olmayan bir fotoğraf seçin.' });
            }
          }
        }
      }
    } else {
      const payload = request.body || {};
      bodyText = String(payload.body || '').trim();
      replyToId = payload.replyToId || payload.reply_to_id || null;
      if (payload.imageBase64) {
        const b64 = String(payload.imageBase64).replace(/^data:image\/\w+;base64,/, '');
        const buf = Buffer.from(b64, 'base64');
        if (buf.length > 0) {
          try {
            const saved = await processAndSaveImage({
              buffer: buf,
              category: 'floor_chat',
              db,
              maxDimOverride: 1280,
              qualityOverride: 78,
            });
            imageUrl = saved.url;
          } catch (err) {
            return reply.code(err.statusCode || 400).send({ error: err.message || 'Görsel işlenemedi. Lütfen geçerli bir fotoğraf gönderin.' });
          }
        }
      }
    }

    if (!bodyText && !imageUrl) {
      return reply.code(400).send({ error: 'Mesaj metni veya fotoğraf eklemelisiniz.' });
    }
    bodyText = bodyText.slice(0, 800);

    let replyPreview = null;
    if (replyToId) {
      const orig = db
        .prepare('SELECT id, body, sender_name, image_url FROM floor_messages WHERE id = ? AND channel_slug = ? AND deleted_at IS NULL')
        .get(replyToId, ch.slug);
      if (orig) {
        replyPreview = { id: orig.id, body: orig.body, senderName: orig.sender_name, imageUrl: orig.image_url };
      } else {
        replyToId = null;
      }
    }

    const id = generateId('fmsg');
    const createdAt = nowIso();
    db.prepare(`
      INSERT INTO floor_messages (id, channel_slug, sender_id, sender_username, sender_name, sender_role, body, image_url, reply_to_id, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(id, ch.slug, p.id, p.username, p.displayName, p.roleCategory, bodyText, imageUrl, replyToId, createdAt);

    const msg = {
      id,
      channel_slug: ch.slug,
      sender_id: p.id,
      sender_username: p.username,
      sender_name: p.displayName,
      sender_role: p.roleCategory,
      body: bodyText,
      image_url: imageUrl,
      reply_to_id: replyToId,
      reply_body: replyPreview ? replyPreview.body : null,
      reply_sender_name: replyPreview ? replyPreview.senderName : null,
      reply_image_url: replyPreview ? replyPreview.imageUrl : null,
      created_at: createdAt,
    };

    emitToStaff({ type: 'FLOOR_MSG', channelSlug: ch.slug, message: msg });
    return reply.code(201).send(msg);
  });

  fastify.delete('/api/v1/v5/floor-channels/:slug/messages/:messageId', { preHandler: [verifyPersonelOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const p = request.personel;
    const msg = db
      .prepare('SELECT * FROM floor_messages WHERE id = ? AND channel_slug = ? AND deleted_at IS NULL')
      .get(request.params.messageId, request.params.slug);
    if (!msg) return reply.code(404).send({ error: 'Mesaj bulunamadı.' });
    if (msg.sender_id !== p.id && !p.isFullAccess) {
      return reply.code(403).send({ error: 'Yalnızca kendi mesajınızı silebilirsiniz.' });
    }
    db.prepare('UPDATE floor_messages SET deleted_at = ? WHERE id = ?').run(nowIso(), msg.id);
    emitToStaff({ type: 'FLOOR_MSG_DELETED', channelSlug: msg.channel_slug, messageId: msg.id });
    return reply.send({ ok: true, id: msg.id });
  });

  // =========================================================================
  // 3. KYK AI v5 ROTALARI + SESSİZ YEDEK SORU HAVUZU
  // =========================================================================
  fastify.get('/api/v1/v5/kyk-ai/suggestions', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    if (!db.prepare('SELECT id FROM bican_ai_faq LIMIT 1').get()) ensureDefaultKykFaqs(db);
    return reply.send({
      suggestions: [
        'Bugün yemekhanede ne var?',
        'Sıradaki otobüs kaçta?',
        'Çamaşırhanede boş makine var mı?',
        'Kargom gelmiş mi?',
        'Yemekhane şu an kalabalık mı?',
        'Son duyurular neler?',
        'Yurda son giriş saati kaç?',
        'Biga esnaf indirimleri neler?',
        'Arıza nasıl bildiririm?',
      ],
    });
  });

  fastify.post('/api/v1/v5/kyk-ai/ask', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { query } = request.body || {};
    if (!query || String(query).trim().length < 2) {
      return reply.code(400).send({ error: 'Lütfen en az 2 karakterlik bir soru yazın.' });
    }
    const result = await askKykAi(getDb(), { userId: request.user.id, query });
    return reply.send(result);
  });

  fastify.post('/api/v1/v5/kyk-ai/feedback', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { logId, helpful } = request.body || {};
    if (!logId) return reply.code(400).send({ error: 'logId zorunludur.' });
    getDb().prepare('UPDATE bican_ai_logs SET helpful = ? WHERE id = ? AND user_id = ?')
      .run(helpful ? 1 : 0, String(logId), request.user.id);
    return reply.send({ ok: true });
  });

  // İdare: KYK AI Sessiz Soru Havuzu (Soran kullanıcı bilgisi + soru + durum)
  fastify.get('/api/v1/idare/kyk-ai/question-pool', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Bu işlem için yurt idaresi yönetici yetkisi gerekir.' });
    const db = getDb();
    const filter = String(request.query?.filter || 'ALL').toUpperCase();
    let where = '';
    if (filter === 'UNANSWERED') where = "WHERE l.intent = 'UNANSWERED' AND (l.status IS NULL OR l.status != 'PROMOTED')";
    else if (filter === 'ANSWERED') where = "WHERE l.intent != 'UNANSWERED' OR l.status = 'PROMOTED'";

    const items = db
      .prepare(`
        SELECT l.id, l.user_id, l.query_text, l.intent, l.response_text, l.confidence,
               l.helpful, l.status, l.admin_answer, l.answered_by, l.answered_at, l.created_at,
               u.username, u.display_name, u.block_room, u.phone_e164 AS phone
        FROM bican_ai_logs l
        LEFT JOIN users u ON u.id = l.user_id
        ${where}
        ORDER BY l.created_at DESC
        LIMIT 150
      `)
      .all();

    const stats = db
      .prepare(`
        SELECT
          COUNT(*) AS total,
          SUM(CASE WHEN intent = 'UNANSWERED' AND (status IS NULL OR status != 'PROMOTED') THEN 1 ELSE 0 END) AS unanswered,
          SUM(CASE WHEN status = 'PROMOTED' THEN 1 ELSE 0 END) AS promoted
        FROM bican_ai_logs
      `)
      .get();

    const faqs = db.prepare('SELECT * FROM bican_ai_faq ORDER BY priority DESC, hit_count DESC').all();
    return reply.send({ items, stats, faqs });
  });

  fastify.post('/api/v1/idare/kyk-ai/question-pool/:id/answer', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Bu işlem için yurt idaresi yönetici yetkisi gerekir.' });
    const db = getDb();
    const logRow = db.prepare('SELECT * FROM bican_ai_logs WHERE id = ?').get(request.params.id);
    if (!logRow) return reply.code(404).send({ error: 'Havuz kaydı bulunamadı.' });

    const { answer, category = 'Yurt Bilgisi', keywords = [], actionRoute = '', actionLabel = '', priority = 8 } = request.body || {};
    if (!answer || String(answer).trim().length < 5) {
      return reply.code(400).send({ error: 'En az 5 karakterlik resmi yanıt yazmalısınız.' });
    }
    const cleanAnswer = String(answer).trim();
    const kwArr = Array.isArray(keywords) && keywords.length > 0
      ? keywords
      : String(logRow.query_text || '')
          .toLowerCase()
          .split(/\s+/)
          .filter((w) => w.length >= 3)
          .slice(0, 8);

    const faqId = generateId('faq');
    const now = nowIso();
    db.prepare(`
      INSERT INTO bican_ai_faq (id, category, question, keywords_json, answer, action_route, action_label, priority, hit_count, is_active, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, 1, ?, ?)
    `).run(
      faqId,
      String(category).trim().slice(0, 40),
      logRow.query_text,
      JSON.stringify(kwArr),
      cleanAnswer,
      String(actionRoute || '').trim(),
      String(actionLabel || '').trim(),
      Number(priority) || 8,
      now,
      now
    );

    db.prepare(`
      UPDATE bican_ai_logs
      SET status = 'PROMOTED', admin_answer = ?, matched_faq_id = ?, answered_by = ?, answered_at = ?
      WHERE id = ?
    `).run(cleanAnswer, faqId, request.user.display_name || request.user.username, now, logRow.id);

    syncKykAiFts(db);
    return reply.code(201).send({ ok: true, faqId, logId: logRow.id });
  });

  fastify.delete('/api/v1/idare/kyk-ai/question-pool/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Bu işlem için yurt idaresi yönetici yetkisi gerekir.' });
    getDb().prepare('DELETE FROM bican_ai_logs WHERE id = ?').run(request.params.id);
    return reply.send({ ok: true });
  });

  // =========================================================================
  // 4. MERKEZİ EKİP, İDARE & ESNAF YÖNETİMİ (PanelTagram + İdare)
  // =========================================================================
  fastify.get('/api/v1/admin/team-directory', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Bu işlem için yönetici yetkisi gerekir.' });
    const db = getDb();
    const laundryStaff = db
      .prepare('SELECT id, username, display_name, is_active, is_on_duty, staff_category, assigned_floors_json, created_at FROM laundry_staff ORDER BY created_at DESC')
      .all()
      .map((s) => ({
        ...s,
        source: 'laundry_staff',
        roleCategory: s.staff_category || 'LAUNDRY',
        assignedFloors: safeParseJsonArray(s.assigned_floors_json).map(Number),
      }));

    const dormStaff = db
      .prepare(`
        SELECT id, username, display_name, email, phone_e164 AS phone, role, staff_role, status, block_room, created_at
        FROM users
        WHERE role IN ('SUPER_ADMIN', 'MODERATOR') OR (staff_role IS NOT NULL AND staff_role != '')
        ORDER BY CASE WHEN role = 'SUPER_ADMIN' THEN 0 WHEN role = 'MODERATOR' THEN 1 ELSE 2 END, created_at DESC
      `)
      .all()
      .map((u) => {
        const assigns = getAssignmentsForUser(db, u.id);
        return {
          ...u,
          source: 'users',
          effectiveRole: normalizeStaffRole(u),
          isActive: u.status === 'ACTIVE',
          assignedFloors: [...new Set(assigns.flatMap((a) => a.floors))].sort((a, b) => a - b),
          assignedBlocks: [...new Set(assigns.flatMap((a) => a.blocks))],
        };
      });

    const merchants = db
      .prepare(`
        SELECT id, username, name, category, discount_title, discount_detail, address, phone,
               total_redemptions, is_active, created_at, updated_at
        FROM merchant_partners
        ORDER BY is_active DESC, total_redemptions DESC, created_at DESC
      `)
      .all();

    return reply.send({ laundryStaff, dormStaff, merchants });
  });

  fastify.patch('/api/v1/admin/team-directory/staff/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Bu işlem için yönetici yetkisi gerekir.' });
    const db = getDb();
    const { source = 'users', isActive, staffRole, staffCategory, assignedFloors, assignedBlocks, displayName, password } = request.body || {};
    const now = nowIso();

    if (source === 'laundry_staff') {
      const st = db.prepare('SELECT * FROM laundry_staff WHERE id = ?').get(request.params.id);
      if (!st) return reply.code(404).send({ error: 'Görevli bulunamadı.' });
      const nextActive = isActive !== undefined ? (isActive ? 1 : 0) : st.is_active;
      const nextDuty = nextActive === 0 ? 0 : st.is_on_duty;
      const nextName = displayName ? String(displayName).trim().slice(0, 60) : st.display_name;
      const nextCat = staffCategory ? String(staffCategory).trim().toUpperCase() : (st.staff_category || 'LAUNDRY');
      const nextFloors = Array.isArray(assignedFloors)
        ? JSON.stringify(assignedFloors.map(Number).filter((n) => !Number.isNaN(n)))
        : (st.assigned_floors_json || '[]');
      if (password && String(password).trim().length >= 6) {
        db.prepare('UPDATE laundry_staff SET display_name = ?, is_active = ?, is_on_duty = ?, staff_category = ?, assigned_floors_json = ?, password_hash = ? WHERE id = ?')
          .run(nextName, nextActive, nextDuty, nextCat, nextFloors, hashPassword(String(password).trim()), st.id);
      } else {
        db.prepare('UPDATE laundry_staff SET display_name = ?, is_active = ?, is_on_duty = ?, staff_category = ?, assigned_floors_json = ? WHERE id = ?')
          .run(nextName, nextActive, nextDuty, nextCat, nextFloors, st.id);
      }
      return reply.send({ ok: true, id: st.id, isActive: Boolean(nextActive), staffCategory: nextCat });
    }

    const u = db.prepare('SELECT * FROM users WHERE id = ?').get(request.params.id);
    if (!u) return reply.code(404).send({ error: 'Personel hesabı bulunamadı.' });
    if (u.role === 'SUPER_ADMIN' && request.user.role !== 'SUPER_ADMIN') {
      return reply.code(403).send({ error: 'Süper Yönetici hesabında değişiklik yapamazsınız.' });
    }
    const nextStatus = isActive !== undefined ? (isActive ? 'ACTIVE' : 'SUSPENDED') : u.status;
    const nextRole = staffRole !== undefined ? (String(staffRole).trim() || null) : u.staff_role;
    const nextName = displayName ? String(displayName).trim().slice(0, 60) : u.display_name;
    db.prepare('UPDATE users SET display_name = ?, status = ?, staff_role = ?, updated_at = ? WHERE id = ?')
      .run(nextName, nextStatus, nextRole, now, u.id);

    if (Array.isArray(assignedFloors) || Array.isArray(assignedBlocks)) {
      const fl = (Array.isArray(assignedFloors) ? assignedFloors : []).map(Number).filter((n) => !Number.isNaN(n));
      const bl = (Array.isArray(assignedBlocks) ? assignedBlocks : []).map((b) => String(b).trim().toUpperCase()).filter(Boolean);
      db.prepare('DELETE FROM floor_rep_assignments WHERE user_id = ?').run(u.id);
      if (fl.length > 0 || bl.length > 0) {
        db.prepare(`
          INSERT INTO floor_rep_assignments (id, user_id, floor_numbers_json, block_codes_json, label, is_active, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, 1, ?, ?)
        `).run(generateId('fas'), u.id, JSON.stringify(fl), JSON.stringify(bl), `${bl.join('+')} Kat ${fl.join(',')}`, now, now);
      }
    }

    return reply.send({ ok: true, id: u.id, status: nextStatus, staffRole: nextRole });
  });

  // =========================================================================
  // 5. ESNAF ONAYLANAN KODLAR & AYRINTILI İSTATİSTİKLER
  // =========================================================================
  fastify.get('/api/v1/merchant/stats', async (request, reply) => {
    const authHeader = request.headers.authorization || '';
    const token = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : '';
    if (!token) return reply.code(401).send({ error: 'Esnaf oturumu gerekli.' });
    let payload;
    try {
      payload = jwt.verify(token, config.jwtAccessSecret);
    } catch {
      return reply.code(401).send({ error: 'Geçersiz oturum.' });
    }
    const db = getDb();
    let merchantId = null;
    let merchant = null;

    if (payload.typ === 'MERCHANT_PARTNER') {
      merchant = db.prepare('SELECT id, name, category, discount_title, total_redemptions FROM merchant_partners WHERE id = ? AND is_active = 1').get(payload.sub);
      if (!merchant) return reply.code(401).send({ error: 'İşletme bulunamadı veya pasif.' });
      merchantId = merchant.id;
    } else {
      const u = db.prepare("SELECT id, role FROM users WHERE id = ? AND status = 'ACTIVE'").get(payload.sub);
      if (!u || !['SUPER_ADMIN', 'MODERATOR'].includes(u.role)) {
        return reply.code(403).send({ error: 'Esnaf istatistik yetkisi yok.' });
      }
      merchantId = request.query?.merchantId || null;
      if (merchantId) {
        merchant = db.prepare('SELECT id, name, category, discount_title, total_redemptions FROM merchant_partners WHERE id = ?').get(merchantId);
      }
    }

    const stats = buildMerchantStats(db, merchantId);
    return reply.send({ merchant, ...stats });
  });

  fastify.get('/api/v1/idare/merchants/:id/redemptions', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Bu işlem için yurt idaresi yönetici yetkisi gerekir.' });
    const db = getDb();
    const m = db.prepare('SELECT id, name, category, discount_title, total_redemptions, is_active FROM merchant_partners WHERE id = ?').get(request.params.id);
    if (!m) return reply.code(404).send({ error: 'Esnaf işletmesi bulunamadı.' });

    const items = db
      .prepare(`
        SELECT c.id, c.code_6digit, c.status, c.redeemed_at, c.created_at,
               u.id AS user_id, u.username, u.display_name, u.block_room, u.phone_e164 AS phone
        FROM merchant_coupons c
        JOIN users u ON u.id = c.user_id
        WHERE c.merchant_id = ? AND c.status = 'REDEEMED'
        ORDER BY c.redeemed_at DESC
        LIMIT 200
      `)
      .all(m.id);

    return reply.send({ merchant: m, total: items.length, items });
  });

  fastify.get('/api/v1/idare/merchants/:id/stats', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Bu işlem için yurt idaresi yönetici yetkisi gerekir.' });
    const db = getDb();
    const m = db.prepare('SELECT id, name, category, discount_title, discount_detail, address, phone, total_redemptions, is_active FROM merchant_partners WHERE id = ?').get(request.params.id);
    if (!m) return reply.code(404).send({ error: 'Esnaf işletmesi bulunamadı.' });
    const stats = buildMerchantStats(db, m.id);
    return reply.send({ merchant: m, ...stats });
  });

  fastify.patch('/api/v1/idare/merchants/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Bu işlem için yurt idaresi yönetici yetkisi gerekir.' });
    const db = getDb();
    const m = db.prepare('SELECT * FROM merchant_partners WHERE id = ?').get(request.params.id);
    if (!m) return reply.code(404).send({ error: 'Esnaf işletmesi bulunamadı.' });
    const b = request.body || {};
    const nextName = b.name ? String(b.name).trim() : m.name;
    const nextCat = b.category ? String(b.category).trim() : m.category;
    const nextTitle = b.discountTitle ? String(b.discountTitle).trim() : m.discount_title;
    const nextDetail = b.discountDetail !== undefined ? String(b.discountDetail).trim() : m.discount_detail;
    const nextAddr = b.address !== undefined ? String(b.address).trim() : m.address;
    const nextPhone = b.phone !== undefined ? String(b.phone).trim() : m.phone;
    const nextActive = b.isActive !== undefined ? (b.isActive ? 1 : 0) : (b.is_active !== undefined ? (b.is_active ? 1 : 0) : m.is_active);
    const now = nowIso();

    if ((b.pin || b.password) && String((b.pin || b.password)).trim().length >= 6) {
      db.prepare(`
        UPDATE merchant_partners
        SET name = ?, category = ?, discount_title = ?, discount_detail = ?, address = ?, phone = ?,
            is_active = ?, pin_hash = ?, updated_at = ?
        WHERE id = ?
      `).run(nextName, nextCat, nextTitle, nextDetail, nextAddr, nextPhone, nextActive, hashPassword(String((b.pin || b.password)).trim()), now, m.id);
    } else {
      db.prepare(`
        UPDATE merchant_partners
        SET name = ?, category = ?, discount_title = ?, discount_detail = ?, address = ?, phone = ?,
            is_active = ?, updated_at = ?
        WHERE id = ?
      `).run(nextName, nextCat, nextTitle, nextDetail, nextAddr, nextPhone, nextActive, now, m.id);
    }
    return reply.send({ ok: true, id: m.id, isActive: Boolean(nextActive) });
  });

  // =========================================================================
  // 5. v5.2.0 — CANLI YURT ÖZET ŞERİDİ + KARGO & DANIŞMA BİLDİRİMİ
  // =========================================================================
  fastify.get('/api/v1/v5/live-summary', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const today = getTurkeyDateKey();
    const trNow = new Date(Date.now() + 3 * 3600 * 1000);
    const curHHMM = trNow.toISOString().slice(11, 16);
    const curMins = trNow.getUTCHours() * 60 + trNow.getUTCMinutes();
    const dow = trNow.getUTCDay();
    const dayKey = dow === 0 ? 'sunday' : (dow === 6 ? 'saturday' : 'weekday');

    // 1) Sıradaki otobüs
    let nextBus = null;
    try {
      const routes = db.prepare('SELECT route_name, direction, departure_times_json, schedule_json FROM shuttle_routes WHERE is_active = 1 ORDER BY sort_order ASC').all();
      const upcoming = [];
      for (const r of routes) {
        let times = [];
        try {
          const sched = r.schedule_json ? JSON.parse(r.schedule_json) : null;
          if (sched && Array.isArray(sched[dayKey]) && sched[dayKey].length) times = sched[dayKey];
          else times = safeParseJsonArray(r.departure_times_json);
        } catch {}
        for (const rawT of times) {
          const t = String(rawT || '').trim();
          if (/^\d{2}:\d{2}$/.test(t) && t >= curHHMM) {
            const [hh, mm] = t.split(':').map(Number);
            upcoming.push({ time: t, route: r.route_name, direction: r.direction || '', minutesLeft: Math.max(0, (hh * 60 + mm) - curMins) });
          }
        }
      }
      upcoming.sort((a, b) => a.time.localeCompare(b.time));
      if (upcoming.length) nextBus = upcoming[0];
    } catch {}

    // 2) Günün menüsü (öğlen/akşam ana yemek özeti)
    let dinnerSummary = 'Menü';
    try {
      const m = db.prepare('SELECT breakfast_json, dinner_json FROM daily_menus WHERE menu_date = ?').get(today);
      if (m) {
        const list = trNow.getUTCHours() < 12 ? safeParseJsonArray(m.breakfast_json) : safeParseJsonArray(m.dinner_json);
        const pick = list.length >= 2 ? list[1] : (list[0] || 'Günün Menüsü');
        dinnerSummary = String(pick).slice(0, 26);
      }
    } catch {}

    // 3) Çamaşırhane çalışan & boş makine sayısı
    let freeWashing = 0;
    let totalWashing = 0;
    try {
      const totalRow = db.prepare("SELECT COUNT(*) AS c FROM laundry_machines WHERE kind = 'WASHING' AND is_out_of_order = 0").get();
      totalWashing = totalRow ? totalRow.c : 0;
      const busyRow = db.prepare(`
        SELECT COUNT(DISTINCT b.machine_id) AS c
        FROM laundry_bookings b
        JOIN laundry_machines m ON m.id = b.machine_id
        WHERE m.kind = 'WASHING' AND b.booking_date = ? AND b.status IN ('WASHING', 'BOOKED')
          AND b.start_time <= ? AND b.end_time > ?
      `).get(today, curHHMM, curHHMM);
      freeWashing = Math.max(0, totalWashing - (busyRow ? busyRow.c : 0));
    } catch {}

    // 4) Öğrencinin danışmada bekleyen kargosu
    let pendingCargoCount = 0;
    try {
      const u = db.prepare('SELECT block_room FROM users WHERE id = ?').get(request.user.id);
      const roomNorm = String(u?.block_room || '').trim().toUpperCase();
      const cRow = db.prepare(`
        SELECT COUNT(*) AS c FROM cargo_notifications
        WHERE status = 'WAITING' AND (recipient_user_id = ? OR (? != '' AND UPPER(room_no) = ?))
      `).get(request.user.id, roomNorm, roomNorm);
      pendingCargoCount = cRow ? cRow.c : 0;
    } catch {}

    return reply.send({ nextBus, dinnerSummary, freeWashing, totalWashing, pendingCargoCount, updatedAt: nowIso() });
  });

  fastify.get('/api/v1/cargo/my', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const u = db.prepare('SELECT block_room FROM users WHERE id = ?').get(request.user.id);
    const roomNorm = String(u?.block_room || '').trim().toUpperCase();
    const items = db.prepare(`
      SELECT id, room_no, carrier, note, status, created_by_name, created_at, delivered_at
      FROM cargo_notifications
      WHERE recipient_user_id = ? OR (? != '' AND UPPER(room_no) = ?)
      ORDER BY CASE WHEN status = 'WAITING' THEN 0 ELSE 1 END, created_at DESC
      LIMIT 30
    `).all(request.user.id, roomNorm, roomNorm);
    return reply.send({ items });
  });

  fastify.get('/api/v1/staff/cargo/list', { preHandler: [verifyPersonelOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT c.*, u.username AS recipient_username, u.display_name AS recipient_name
      FROM cargo_notifications c
      LEFT JOIN users u ON u.id = c.recipient_user_id
      ORDER BY CASE WHEN c.status = 'WAITING' THEN 0 ELSE 1 END, c.created_at DESC
      LIMIT 60
    `).all();
    return reply.send({ items });
  });

  fastify.post('/api/v1/staff/cargo/notify', { preHandler: [verifyPersonelOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const b = request.body || {};
    const roomNo = String(b.roomNo || b.room_no || '').trim().toUpperCase();
    const username = String(b.username || '').trim().replace(/^@/, '');
    const carrier = String(b.carrier || 'Kargo').trim().slice(0, 48);
    const note = String(b.note || '').trim().slice(0, 160);
    if (!roomNo && !username) {
      return reply.code(400).send({ error: 'Oda numarası veya öğrenci kullanıcı adı girin.' });
    }
    const now = nowIso();
    let targets = [];
    if (username) {
      const u = db.prepare('SELECT id, block_room FROM users WHERE LOWER(username) = LOWER(?) AND status = \'ACTIVE\'').get(username);
      if (u) targets.push(u);
    }
    if (targets.length === 0 && roomNo) {
      targets = db.prepare(`
        SELECT id, block_room FROM users
        WHERE status = 'ACTIVE' AND (UPPER(TRIM(block_room)) = ? OR UPPER(REPLACE(TRIM(block_room), ' ', '')) = ?)
      `).all(roomNo, roomNo.replace(/\s+/g, ''));
    }

    const createdIds = [];
    if (targets.length > 0) {
      for (const t of targets) {
        const cid = generateId('crg');
        db.prepare(`
          INSERT INTO cargo_notifications (id, room_no, recipient_user_id, carrier, note, status, created_by, created_by_name, created_at)
          VALUES (?, ?, ?, ?, ?, 'WAITING', ?, ?, ?)
        `).run(cid, roomNo || (t.block_room || '-'), t.id, carrier, note, request.user.id, request.user.display_name || request.user.username || 'Danışma', now);
        createdIds.push(cid);
        const bodyTxt = `${carrier} paketiniz danışmaya ulaştı${note ? ` (${note})` : ''}. Kimliğinizle teslim alabilirsiniz.`;
        try {
          await notifyUser(db, { userId: t.id, type: 'CARGO', title: '📦 Kargonuz Danışmada!', body: bodyTxt, entityType: 'CARGO', entityId: cid });
          emitToUser(t.id, { type: 'CARGO_UPDATED', cargoId: cid });
        } catch (_) {}
      }
    } else {
      // Oda eşleşmese bile kayıt oluştur (öğrenci profiline oda ekleyince otomatik görür)
      const cid = generateId('crg');
      db.prepare(`
        INSERT INTO cargo_notifications (id, room_no, recipient_user_id, carrier, note, status, created_by, created_by_name, created_at)
        VALUES (?, ?, NULL, ?, ?, 'WAITING', ?, ?, ?)
      `).run(cid, roomNo || username, carrier, note, request.user.id, request.user.display_name || request.user.username || 'Danışma', now);
      createdIds.push(cid);
    }

    try {
      db.prepare(`
        INSERT INTO admin_audit_logs (id, admin_id, action, target_type, target_id, details_json, created_at)
        VALUES (?, ?, 'CARGO_NOTIFY', 'CARGO', ?, ?, ?)
      `).run(
        generateId('aud'),
        request.user.id,
        createdIds[0] || roomNo || username,
        JSON.stringify({ roomNo, carrier, count: createdIds.length, notifiedUsers: targets.length }),
        now
      );
    } catch (_) {}

    emitToStaff({ type: 'CARGO_UPDATED' });
    return reply.send({ ok: true, count: createdIds.length, notifiedUsers: targets.length, ids: createdIds });
  });

  fastify.post('/api/v1/staff/cargo/:id/delivered', { preHandler: [verifyPersonelOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const row = db.prepare('SELECT * FROM cargo_notifications WHERE id = ?').get(request.params.id);
    if (!row) return reply.code(404).send({ error: 'Kargo kaydı bulunamadı.' });
    const now = nowIso();
    db.prepare("UPDATE cargo_notifications SET status = 'DELIVERED', delivered_at = ? WHERE id = ?").run(now, row.id);
    try {
      db.prepare(`
        INSERT INTO admin_audit_logs (id, admin_id, action, target_type, target_id, details_json, created_at)
        VALUES (?, ?, 'CARGO_DELIVERED', 'CARGO', ?, ?, ?)
      `).run(
        generateId('aud'),
        request.user.id,
        row.id,
        JSON.stringify({ roomNo: row.room_no, carrier: row.carrier }),
        now
      );
    } catch (_) {}
    if (row.recipient_user_id) {
      try {
        await notifyUser(db, {
          userId: row.recipient_user_id,
          type: 'CARGO',
          title: '📦 Kargo Teslim Edildi',
          body: `${row.carrier || 'Kargo'} paketiniz danışmadan teslim alındı.`,
          entityType: 'CARGO',
          entityId: row.id,
        });
        emitToUser(row.recipient_user_id, { type: 'CARGO_UPDATED', cargoId: row.id });
      } catch (_) {}
    }
    emitToStaff({ type: 'CARGO_UPDATED' });
    return reply.send({ ok: true, id: row.id });
  });
}

module.exports = {
  v5Routes,
  verifyPersonelOrAdmin,
};
