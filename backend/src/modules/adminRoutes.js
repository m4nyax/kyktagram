const { getDb } = require('../db/database');
const { sha256, randomCode, generateId } = require('../utils/crypto');
const { nowIso, addMinutesIso, addDaysIso } = require('../utils/time');
const { notifyUser } = require('../services/fcm');
const { getServerHealth, runBackup, runMaintenanceCleanup } = require('../services/health');
const { requireAdmin, requireSuperAdmin } = require('./authPlugin');

function logAudit(db, adminId, action, targetType, targetId, details = {}) {
  db.prepare(`
    INSERT INTO admin_audit_logs (id, admin_id, action, target_type, target_id, details_json, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `).run(generateId('aud'), adminId, action, targetType, targetId, JSON.stringify(details), nowIso());
}

async function adminRoutes(fastify) {
  // === 1. MODERASYON KUYRUĞU ===
  fastify.get('/api/v1/admin/moderation', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const status = request.query.status || 'PENDING';
    const items = db.prepare(`
      SELECT mq.*, u.username, u.display_name, u.warning_count, u.status AS user_status
      FROM moderation_queue mq
      JOIN users u ON u.id = mq.author_id
      WHERE mq.status = ?
      ORDER BY mq.created_at ASC
      LIMIT 100
    `).all(status);

    return reply.send({
      items: items.map((i) => ({ ...i, snapshot: JSON.parse(i.snapshot_json || '{}') })),
    });
  });

  fastify.post('/api/v1/admin/moderation/:queueId/decide', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { action, note = '', banDays = null } = request.body || {};
    // action: APPROVE | REJECT | REJECT_AND_WARN | REJECT_AND_BAN
    if (!['APPROVE', 'REJECT', 'REJECT_AND_WARN', 'REJECT_AND_BAN'].includes(action)) {
      return reply.code(400).send({ error: 'Geçersiz moderasyon aksiyonu.' });
    }

    const db = getDb();
    const q = db.prepare('SELECT * FROM moderation_queue WHERE id = ?').get(request.params.queueId);
    if (!q) return reply.code(404).send({ error: 'Kuyruk kaydı bulunamadı.' });

    const now = nowIso();
    const isApprove = action === 'APPROVE';
    const nextEntityStatus = isApprove ? 'APPROVED' : 'REJECTED';

    const tableMap = {
      POST: 'posts',
      COMMENT: 'post_comments',
      LISTING: 'listings',
      GEL: 'events_gel',
      STORY: 'stories',
    };
    const tbl = tableMap[q.entity_type];
    if (tbl) {
      db.prepare(`UPDATE ${tbl} SET moderation_status = ? WHERE id = ?`).run(nextEntityStatus, q.entity_id);
      if (q.entity_type === 'COMMENT' && isApprove) {
        const c = db.prepare('SELECT post_id FROM post_comments WHERE id = ?').get(q.entity_id);
        if (c) db.prepare('UPDATE posts SET comments_count = comments_count + 1 WHERE id = ?').run(c.post_id);
      }
    }

    db.prepare('UPDATE moderation_queue SET status = ?, reviewed_by = ?, review_note = ?, reviewed_at = ? WHERE id = ?')
      .run(isApprove ? 'APPROVED' : 'REJECTED', request.user.id, note, now, q.id);

    if (action === 'REJECT_AND_WARN') {
      db.prepare('UPDATE users SET warning_count = warning_count + 1, updated_at = ? WHERE id = ?').run(now, q.author_id);
      await notifyUser(db, {
        userId: q.author_id,
        type: 'WARNING',
        groupKey: `warn:${q.id}`,
        title: 'Topluluk Kuralı Uyarısı',
        body: note || 'Paylaşımınız topluluk kurallarına aykırı bulunduğu için kaldırıldı.',
      });
    } else if (action === 'REJECT_AND_BAN') {
      const banUntil = banDays ? addDaysIso(Number(banDays)) : null;
      db.prepare("UPDATE users SET status = 'BANNED', ban_reason = ?, ban_until = ?, updated_at = ? WHERE id = ?")
        .run(note || q.reason, banUntil, now, q.author_id);
      db.prepare('UPDATE user_sessions SET revoked = 1 WHERE user_id = ?').run(q.author_id);
    }

    logAudit(db, request.user.id, `MOD_${action}`, q.entity_type, q.entity_id, { note, banDays });
    return reply.send({ ok: true, status: isApprove ? 'APPROVED' : 'REJECTED' });
  });

  // === 2. ŞİKAYETLER ===
  fastify.get('/api/v1/admin/reports', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT r.*, u.username AS reporter_username
      FROM reports r JOIN users u ON u.id = r.reporter_id
      WHERE r.status = 'OPEN'
      ORDER BY r.created_at DESC LIMIT 100
    `).all();
    return reply.send({ items });
  });

  // === 3. KULLANICILAR, BANLAMA VE GEÇİCİ GİRİŞ KODU (GİZLİ TEL & E-POSTA YALNIZCA PANELTAGRAM'DA) ===
  fastify.get('/api/v1/admin/users', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const q = String(request.query.q || '').trim().toLowerCase();
    const rows = q
      ? db.prepare(`
          SELECT id, username, display_name, email, phone_e164, role, status, ban_reason, ban_until, dorm_name, warning_count, created_at
          FROM users WHERE LOWER(username) LIKE ? OR LOWER(email) LIKE ? OR phone_e164 LIKE ?
          ORDER BY created_at DESC LIMIT 100
        `).all(`%${q}%`, `%${q}%`, `%${q}%`)
      : db.prepare(`
          SELECT id, username, display_name, email, phone_e164, role, status, ban_reason, ban_until, dorm_name, warning_count, created_at
          FROM users ORDER BY created_at DESC LIMIT 100
        `).all();
    return reply.send({ items: rows });
  });

  fastify.post('/api/v1/admin/users/:userId/ban', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { reason = 'Topluluk kuralları ihlali', days = null, blockReRegister = true } = request.body || {};
    const db = getDb();
    const target = db.prepare('SELECT id, email, phone_e164, role FROM users WHERE id = ?').get(request.params.userId);
    if (!target) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    if (target.role === 'SUPER_ADMIN') return reply.code(403).send({ error: 'Süper yönetici banlanamaz.' });

    const now = nowIso();
    const banUntil = days ? addDaysIso(Number(days)) : null;

    // 1. Hesabı banla
    db.prepare("UPDATE users SET status = 'BANNED', ban_reason = ?, ban_until = ?, updated_at = ? WHERE id = ?")
      .run(reason, banUntil, now, target.id);

    // 2. Aktif tüm oturumları anında düşür
    const sessions = db.prepare('SELECT device_id FROM user_sessions WHERE user_id = ?').all(target.id);
    db.prepare('UPDATE user_sessions SET revoked = 1 WHERE user_id = ?').run(target.id);

    // 3. Aynı telefon/e-posta/cihaz ile yeniden kayıt engeli
    if (blockReRegister) {
      const insBan = db.prepare(`
        INSERT OR REPLACE INTO device_bans (id, ban_type, identifier_hash, reason, banned_by, expires_at, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
      `);
      insBan.run(generateId('ban'), 'PHONE', sha256(target.phone_e164), reason, request.user.id, banUntil, now);
      insBan.run(generateId('ban'), 'EMAIL', sha256(target.email.toLowerCase()), reason, request.user.id, banUntil, now);
      for (const s of sessions) {
        if (s.device_id && s.device_id !== 'unknown') {
          insBan.run(generateId('ban'), 'DEVICE', sha256(s.device_id), reason, request.user.id, banUntil, now);
        }
      }
    }

    logAudit(db, request.user.id, 'BAN_USER', 'USER', target.id, { reason, days, blockReRegister });
    return reply.send({ ok: true, banUntil });
  });

  fastify.post('/api/v1/admin/users/:userId/unban', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const target = db.prepare('SELECT id, email, phone_e164 FROM users WHERE id = ?').get(request.params.userId);
    if (!target) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    db.prepare("UPDATE users SET status = 'ACTIVE', ban_reason = NULL, ban_until = NULL, updated_at = ? WHERE id = ?")
      .run(nowIso(), target.id);
    db.prepare('DELETE FROM device_bans WHERE identifier_hash IN (?, ?)').run(sha256(target.phone_e164), sha256(target.email.toLowerCase()));
    logAudit(db, request.user.id, 'UNBAN_USER', 'USER', target.id);
    return reply.send({ ok: true });
  });

  // Tek tıkla geçici giriş kodu üret (düz metin şifre tutmadan güvenli hesap kurtarma)
  fastify.post('/api/v1/admin/users/:userId/temp-login-code', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const target = db.prepare('SELECT id, username FROM users WHERE id = ?').get(request.params.userId);
    if (!target) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });

    const code = randomCode(8);
    const expiresAt = addMinutesIso(15);
    db.prepare('UPDATE users SET temp_login_code_hash = ?, temp_login_code_expires = ?, updated_at = ? WHERE id = ?')
      .run(sha256(code), expiresAt, nowIso(), target.id);

    logAudit(db, request.user.id, 'ISSUE_TEMP_LOGIN_CODE', 'USER', target.id);
    return reply.send({
      username: target.username,
      tempLoginCode: code,
      expiresAt,
      note: 'Bu tek kullanımlık kod 15 dakika geçerlidir. Öğrenci giriş yaptıktan sonra yeni şifre belirleyebilir.',
    });
  });

  // === 4. KYK GÜNLÜK / PLANLI MENÜ YÖNETİMİ ===
  fastify.put('/api/v1/admin/menu/:menuDate', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { breakfast = [], dinner = [], note = '' } = request.body || {};
    const db = getDb();
    const now = nowIso();
    const existing = db.prepare('SELECT id FROM daily_menus WHERE menu_date = ?').get(request.params.menuDate);
    if (existing) {
      db.prepare('UPDATE daily_menus SET breakfast_json = ?, dinner_json = ?, note = ?, updated_by = ?, updated_at = ? WHERE id = ?')
        .run(JSON.stringify(breakfast), JSON.stringify(dinner), note, request.user.id, now, existing.id);
    } else {
      db.prepare('INSERT INTO daily_menus (id, menu_date, breakfast_json, dinner_json, note, updated_by, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)')
        .run(generateId('mnu'), request.params.menuDate, JSON.stringify(breakfast), JSON.stringify(dinner), note, request.user.id, now);
    }
    logAudit(db, request.user.id, 'UPDATE_MENU', 'MENU', request.params.menuDate);
    return reply.send({ ok: true, menuDate: request.params.menuDate });
  });

  // === 5. STUDIO VİTRİNİ DİNAMİK YÖNETİMİ ===
  fastify.post('/api/v1/admin/studio/products', { preHandler: [requireSuperAdmin] }, async (request, reply) => {
    const { slug, name, tagline, description, iconUrl, ctaUrl = '', sortOrder = 10, isActive = true } = request.body || {};
    if (!slug || !name || !description) return reply.code(400).send({ error: 'slug, name ve description zorunludur.' });
    const db = getDb();
    const now = nowIso();
    const existing = db.prepare('SELECT id FROM studio_products WHERE slug = ?').get(slug);
    if (existing) {
      db.prepare('UPDATE studio_products SET name = ?, tagline = ?, description = ?, icon_url = ?, cta_url = ?, sort_order = ?, is_active = ?, updated_at = ? WHERE id = ?')
        .run(name, tagline || '', description, iconUrl || '/static/studio/studio_logo.jpg', ctaUrl, sortOrder, isActive ? 1 : 0, now, existing.id);
      return reply.send({ ok: true, id: existing.id, updated: true });
    }
    const id = generateId('prd');
    db.prepare('INSERT INTO studio_products (id, slug, name, tagline, description, icon_url, cta_url, sort_order, is_active, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)')
      .run(id, slug, name, tagline || '', description, iconUrl || '/static/studio/studio_logo.jpg', ctaUrl, sortOrder, isActive ? 1 : 0, now);
    return reply.code(201).send({ ok: true, id });
  });

  // === 6. FCM ANLIK BİLDİRİM PANELİ ===
  fastify.post('/api/v1/admin/notifications/broadcast', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { targetType = 'ALL', userIds = [], title, body } = request.body || {};
    if (!title || !body) return reply.code(400).send({ error: 'Başlık ve mesaj zorunludur.' });
    const db = getDb();

    let recipients = [];
    if (targetType === 'ALL') {
      recipients = db.prepare("SELECT id FROM users WHERE status = 'ACTIVE'").all().map((r) => r.id);
    } else if (Array.isArray(userIds)) {
      recipients = userIds;
    }

    for (const uid of recipients) {
      await notifyUser(db, {
        userId: uid,
        actorId: request.user.id,
        type: 'ADMIN_BROADCAST',
        groupKey: `broadcast:${Date.now()}`,
        title,
        body,
      });
    }
    logAudit(db, request.user.id, 'FCM_BROADCAST', 'NOTIFICATION', targetType, { count: recipients.length, title });
    return reply.send({ ok: true, deliveredCount: recipients.length });
  });

  // === 7. SUNUCU SAĞLIK, AYARLAR, YEDEKLEME VE YENİDEN BAŞLATMA ===
  fastify.get('/api/v1/admin/server/health', { preHandler: [requireAdmin] }, async (request, reply) => {
    return reply.send(getServerHealth(getDb()));
  });

  fastify.patch('/api/v1/admin/server/settings', { preHandler: [requireSuperAdmin] }, async (request, reply) => {
    const allowed = ['maintenance_mode', 'maintenance_message', 'uploads_locked', 'webp_quality'];
    const db = getDb();
    const now = nowIso();
    for (const [k, v] of Object.entries(request.body || {})) {
      if (allowed.includes(k)) {
        db.prepare('INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)').run(k, String(v), now);
      }
    }
    logAudit(db, request.user.id, 'UPDATE_SERVER_SETTINGS', 'SERVER', 'settings', request.body || {});
    return reply.send({ ok: true });
  });

  fastify.post('/api/v1/admin/server/backup', { preHandler: [requireSuperAdmin] }, async (request, reply) => {
    const db = getDb();
    const res = runBackup(db);
    logAudit(db, request.user.id, 'MANUAL_BACKUP', 'SERVER', res.backupFile);
    return reply.send({ ok: true, ...res });
  });

  fastify.post('/api/v1/admin/server/cleanup', { preHandler: [requireSuperAdmin] }, async (request, reply) => {
    const db = getDb();
    const res = await runMaintenanceCleanup(db);
    logAudit(db, request.user.id, 'MANUAL_CLEANUP', 'SERVER', 'ttl', res);
    return reply.send({ ok: true, report: res });
  });

  fastify.post('/api/v1/admin/server/restart', { preHandler: [requireSuperAdmin] }, async (request, reply) => {
    logAudit(getDb( ), request.user.id, 'RESTART_SERVICE', 'SERVER', 'pm2');
    reply.send({ ok: true, message: 'Sunucu 1 saniye içinde pm2/watchdog tarafından yeniden başlatılacak.' });
    setTimeout(() => process.exit(0), 1000);
  });
}

module.exports = adminRoutes;
