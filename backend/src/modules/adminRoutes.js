const { getDb } = require('../db/database');
const { sha256, randomCode, generateId } = require('../utils/crypto');
const { nowIso, addMinutesIso, addDaysIso, getTurkeyDateKey } = require('../utils/time');
const { notifyUser, isFcmConfigured, getFcmDiagnostics } = require('../services/fcm');
const { syncCanakkaleMenus, parseBulkMenuText } = require('../services/menuScraper');
const { safeUnlink } = require('../media/processor');
const { getRecentLogs } = require('../services/logBuffer');
const { getServerHealth, runBackup, runMaintenanceCleanup, sendNightlyTelegramSummary, sendBackupFileToTelegram } = require('../services/health');
const { reloadCustomBannedWords } = require('../moderation/engine');
const { emitToUser, emitToAdmins, emitToAll } = require('../services/realtime');
const { requireAdmin, requireSuperAdmin } = require('./authPlugin');

function logAudit(db, adminId, action, targetType, targetId, details = {}) {
  db.prepare(`
    INSERT INTO admin_audit_logs (id, admin_id, action, target_type, target_id, details_json, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `).run(generateId('aud'), adminId, action, targetType, targetId, JSON.stringify(details), nowIso());
}

// P0.1: Şikayet edilen içeriği tam önizleme + yazar bilgisi ile zenginleştirir
function enrichReport(db, report) {
  let targetPreview = null;
  const t = report.entity_type;
  const id = report.entity_id;

  if (t === 'POST') {
    const p = db.prepare(`
      SELECT p.id, p.caption, p.moderation_status, p.created_at, p.user_id,
             u.username, u.display_name, u.status AS user_status, u.warning_count
      FROM posts p JOIN users u ON u.id = p.user_id WHERE p.id = ?
    `).get(id);
    if (p) {
      const media = db.prepare('SELECT url, thumb_url FROM post_media WHERE post_id = ? ORDER BY sort_order ASC').all(id);
      targetPreview = {
        exists: true,
        title: `Gönderi (@${p.username})`,
        text: p.caption || '(Sadece fotoğraf)',
        status: p.moderation_status,
        mediaUrls: media.map((m) => m.url),
        authorId: p.user_id,
        authorUsername: p.username,
        authorDisplayName: p.display_name,
        authorStatus: p.user_status,
        authorWarnings: p.warning_count,
        createdAt: p.created_at,
      };
    }
  } else if (t === 'COMMENT') {
    const c = db.prepare(`
      SELECT c.id, c.body, c.post_id, c.moderation_status, c.created_at, c.user_id,
             u.username, u.display_name, u.status AS user_status, u.warning_count
      FROM post_comments c JOIN users u ON u.id = c.user_id WHERE c.id = ?
    `).get(id);
    if (c) {
      targetPreview = {
        exists: true,
        title: `Yorum (@${c.username})`,
        text: c.body,
        status: c.moderation_status,
        mediaUrls: [],
        authorId: c.user_id,
        authorUsername: c.username,
        authorDisplayName: c.display_name,
        authorStatus: c.user_status,
        authorWarnings: c.warning_count,
        createdAt: c.created_at,
      };
    }
  } else if (t === 'LISTING') {
    const l = db.prepare(`
      SELECT l.id, l.title, l.description, l.price_try, l.moderation_status, l.created_at, l.user_id,
             u.username, u.display_name, u.status AS user_status, u.warning_count
      FROM listings l JOIN users u ON u.id = l.user_id WHERE l.id = ?
    `).get(id);
    if (l) {
      const media = db.prepare('SELECT url FROM listing_media WHERE listing_id = ? ORDER BY sort_order ASC').all(id);
      targetPreview = {
        exists: true,
        title: `İlan: ${l.title} (${l.price_try} TL)`,
        text: l.description,
        status: l.moderation_status,
        mediaUrls: media.map((m) => m.url),
        authorId: l.user_id,
        authorUsername: l.username,
        authorDisplayName: l.display_name,
        authorStatus: l.user_status,
        authorWarnings: l.warning_count,
        createdAt: l.created_at,
      };
    }
  } else if (t === 'GEL') {
    const g = db.prepare(`
      SELECT g.id, g.title, g.description, g.location_text, g.moderation_status, g.created_at, g.creator_id,
             u.username, u.display_name, u.status AS user_status, u.warning_count
      FROM events_gel g JOIN users u ON u.id = g.creator_id WHERE g.id = ?
    `).get(id);
    if (g) {
      targetPreview = {
        exists: true,
        title: `Gel: ${g.title}`,
        text: `${g.description} (${g.location_text})`,
        status: g.moderation_status,
        mediaUrls: [],
        authorId: g.creator_id,
        authorUsername: g.username,
        authorDisplayName: g.display_name,
        authorStatus: g.user_status,
        authorWarnings: g.warning_count,
        createdAt: g.created_at,
      };
    }
  } else if (t === 'USER') {
    const u = db.prepare('SELECT id, username, display_name, bio, avatar_url, status, warning_count, created_at FROM users WHERE id = ?').get(id);
    if (u) {
      targetPreview = {
        exists: true,
        title: `Kullanıcı: @${u.username}`,
        text: u.bio || u.display_name,
        status: u.status,
        mediaUrls: u.avatar_url ? [u.avatar_url] : [],
        authorId: u.id,
        authorUsername: u.username,
        authorDisplayName: u.display_name,
        authorStatus: u.status,
        authorWarnings: u.warning_count,
        createdAt: u.created_at,
      };
    }
  } else if (t === 'MENU_COMMENT') {
    const mc = db.prepare(`
      SELECT mc.id, mc.body, mc.menu_date, mc.moderation_status, mc.created_at, mc.user_id,
             u.username, u.display_name, u.status AS user_status, u.warning_count
      FROM menu_comments mc JOIN users u ON u.id = mc.user_id WHERE mc.id = ?
    `).get(id);
    if (mc) {
      targetPreview = {
        exists: true,
        title: `Menü Yorumu (${mc.menu_date})`,
        text: mc.body,
        status: mc.moderation_status,
        mediaUrls: [],
        authorId: mc.user_id,
        authorUsername: mc.username,
        authorDisplayName: mc.display_name,
        authorStatus: mc.user_status,
        authorWarnings: mc.warning_count,
        createdAt: mc.created_at,
      };
    }
  } else if (t === 'LOST_FOUND') {
    const lf = db.prepare(`
      SELECT lf.id, lf.title, lf.description, lf.photo_url, lf.moderation_status, lf.created_at, lf.user_id,
             u.username, u.display_name, u.status AS user_status, u.warning_count
      FROM lost_found lf JOIN users u ON u.id = lf.user_id WHERE lf.id = ?
    `).get(id);
    if (lf) {
      targetPreview = {
        exists: true,
        title: `Kayıp/Buluntu: ${lf.title}`,
        text: lf.description,
        status: lf.moderation_status,
        mediaUrls: lf.photo_url ? [lf.photo_url] : [],
        authorId: lf.user_id,
        authorUsername: lf.username,
        authorDisplayName: lf.display_name,
        authorStatus: lf.user_status,
        authorWarnings: lf.warning_count,
        createdAt: lf.created_at,
      };
    }
  }

  return {
    ...report,
    targetPreview: targetPreview || { exists: false, title: `${t} #${id}`, text: 'İçerik silinmiş veya bulunamadı.', mediaUrls: [] },
  };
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
      MENU_COMMENT: 'menu_comments',
      LOST_FOUND: 'lost_found',
      NOTE_EXCHANGE: 'note_exchanges',
    };
    const tbl = tableMap[q.entity_type];
    if (tbl) {
      db.prepare(`UPDATE ${tbl} SET moderation_status = ? WHERE id = ?`).run(nextEntityStatus, q.entity_id);
      if (q.entity_type === 'LISTING') {
        db.prepare('UPDATE listings SET rejection_reason = ?, reviewed_by = ?, reviewed_at = ?, updated_at = ? WHERE id = ?')
          .run(isApprove ? '' : note || 'Yönetici tarafından reddedildi', request.user.id, now, now, q.entity_id);
      }
      if (q.entity_type === 'COMMENT' && isApprove) {
        const c = db.prepare('SELECT post_id FROM post_comments WHERE id = ?').get(q.entity_id);
        if (c) db.prepare('UPDATE posts SET comments_count = comments_count + 1 WHERE id = ?').run(c.post_id);
      }
    }

    db.prepare('UPDATE moderation_queue SET status = ?, reviewed_by = ?, review_note = ?, reviewed_at = ? WHERE id = ?')
      .run(isApprove ? 'APPROVED' : 'REJECTED', request.user.id, note, now, q.id);

    if (q.entity_type === 'LISTING') {
      await notifyUser(db, {
        userId: q.author_id,
        type: 'LISTING_DECISION',
        groupKey: `lstdec:${q.entity_id}`,
        title: isApprove ? 'İlanın Yayınlandı!' : 'İlanın Reddedildi',
        body: isApprove ? 'İlanın yönetici tarafından onaylandı ve yayına alındı.' : `Reddedilme nedeni: ${note || 'Kurallara uygun değil.'}`,
        entityType: 'LISTING',
        entityId: q.entity_id,
      });
      emitToAll({ type: 'LISTING_UPDATED', listingId: q.entity_id });
    } else if (q.entity_type === 'GEL') {
      const approverName = request.user.display_name || request.user.username || 'Yönetici';
      const approverUsername = request.user.username || 'admin';
      const gelEv = db.prepare('SELECT title FROM events_gel WHERE id = ?').get(q.entity_id);
      db.prepare('UPDATE events_gel SET decided_by_name = ?, decided_by_username = ?, updated_at = ? WHERE id = ?')
        .run(approverName, approverUsername, now, q.entity_id);
      await notifyUser(db, {
        userId: q.author_id,
        actorId: request.user.id,
        type: 'GEL_DECISION',
        groupKey: `geldec:${q.entity_id}`,
        title: isApprove ? 'Gel İlanın Onaylandı!' : 'Gel İlanın Reddedildi',
        body: isApprove
          ? `"${gelEv ? gelEv.title : 'Etkinlik'}" ilanın ${approverName} (@${approverUsername}) tarafından onaylandı ve yayına alındı.`
          : `"${gelEv ? gelEv.title : 'Etkinlik'}" ilanın ${approverName} (@${approverUsername}) tarafından reddedildi: ${note || 'Kurallara uygun değil.'}`,
        entityType: 'GEL',
        entityId: q.entity_id,
      });
      emitToAll({ type: 'GEL_UPDATED', eventId: q.entity_id });
    } else if (q.entity_type === 'POST' && isApprove) {
      emitToAll({ type: 'FEED_UPDATED', postId: q.entity_id });
    }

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
      const targetAuthor = db.prepare('SELECT id, role FROM users WHERE id = ?').get(q.author_id);
      if (targetAuthor && targetAuthor.role === 'SUPER_ADMIN') {
        return reply.code(403).send({ error: 'Süper yönetici hesabı yasaklanamaz.' });
      }
      if (targetAuthor && targetAuthor.role === 'MODERATOR' && request.user.role !== 'SUPER_ADMIN') {
        return reply.code(403).send({ error: 'Moderatör hesabını yalnızca Süper Yönetici yasaklayabilir.' });
      }
      const banUntil = banDays ? addDaysIso(Number(banDays)) : null;
      db.prepare("UPDATE users SET status = 'BANNED', ban_reason = ?, ban_until = ?, updated_at = ? WHERE id = ?")
        .run(note || q.reason, banUntil, now, q.author_id);
      db.prepare('UPDATE user_sessions SET revoked = 1 WHERE user_id = ?').run(q.author_id);
      emitToUser(q.author_id, { type: 'USER_BANNED', reason: note || q.reason });
    }

    emitToAdmins({ type: 'ADMIN_QUEUE_UPDATED' });
    logAudit(db, request.user.id, `MOD_${action}`, q.entity_type, q.entity_id, { note, banDays });
    return reply.send({ ok: true, status: isApprove ? 'APPROVED' : 'REJECTED' });
  });

  // === P1.1: İLAN ONAY KUYRUĞU (AYRI ÖZEL EKRAN İÇİN) ===
  fastify.get('/api/v1/admin/listings/pending', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT l.*, u.username, u.display_name, u.warning_count
      FROM listings l
      JOIN users u ON u.id = l.user_id
      WHERE l.moderation_status = 'PENDING_MODERATION'
      ORDER BY l.created_at ASC
      LIMIT 100
    `).all();
    const mediaStmt = db.prepare('SELECT id, url, thumb_url FROM listing_media WHERE listing_id = ? ORDER BY sort_order ASC');
    return reply.send({
      items: rows.map((r) => ({ ...r, media: mediaStmt.all(r.id) })),
    });
  });

  fastify.post('/api/v1/admin/listings/:listingId/review', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { decision, reason = '' } = request.body || {};
    if (!['APPROVE', 'REJECT'].includes(decision)) {
      return reply.code(400).send({ error: 'Karar APPROVE veya REJECT olmalıdır.' });
    }
    const db = getDb();
    const listing = db.prepare('SELECT * FROM listings WHERE id = ?').get(request.params.listingId);
    if (!listing) return reply.code(404).send({ error: 'İlan bulunamadı.' });

    const now = nowIso();
    const isApprove = decision === 'APPROVE';
    db.prepare(`
      UPDATE listings
      SET moderation_status = ?, rejection_reason = ?, reviewed_by = ?, reviewed_at = ?, updated_at = ?
      WHERE id = ?
    `).run(isApprove ? 'APPROVED' : 'REJECTED', isApprove ? '' : String(reason).slice(0, 240), request.user.id, now, now, listing.id);

    db.prepare(`
      UPDATE moderation_queue
      SET status = ?, reviewed_by = ?, review_note = ?, reviewed_at = ?
      WHERE entity_type = 'LISTING' AND entity_id = ? AND status = 'PENDING'
    `).run(isApprove ? 'APPROVED' : 'REJECTED', request.user.id, String(reason), now, listing.id);

    await notifyUser(db, {
      userId: listing.user_id,
      actorId: request.user.id,
      type: 'LISTING_DECISION',
      groupKey: `lstrev:${listing.id}`,
      title: isApprove ? 'İlanın Onaylandı' : 'İlanın Reddedildi',
      body: isApprove
        ? `"${listing.title}" ilanın onaylandı ve yayına alındı!`
        : `"${listing.title}" ilanın reddedildi. Neden: ${reason || 'Topluluk kurallarına uygun değil.'}`,
      entityType: 'LISTING',
      entityId: listing.id,
    });

    emitToAll({ type: 'LISTING_UPDATED', listingId: listing.id, decision });
    emitToAdmins({ type: 'ADMIN_QUEUE_UPDATED' });
    logAudit(db, request.user.id, `LISTING_${decision}`, 'LISTING', listing.id, { reason });
    return reply.send({ ok: true, moderationStatus: isApprove ? 'APPROVED' : 'REJECTED' });
  });

  // === P0.1: ZENGİNLEŞTİRİLMİŞ ŞİKAYETLER & ÇÖZÜM AKSİYONLARI ===
  fastify.get('/api/v1/admin/reports', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const status = request.query.status || 'OPEN';
    const raw = db.prepare(`
      SELECT r.*, u.username AS reporter_username, u.display_name AS reporter_display_name
      FROM reports r JOIN users u ON u.id = r.reporter_id
      WHERE r.status = ?
      ORDER BY r.created_at DESC LIMIT 100
    `).all(status);

    return reply.send({ items: raw.map((r) => enrichReport(db, r)) });
  });

  fastify.post('/api/v1/admin/reports/:reportId/resolve', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { action = 'DISMISS', note = '', banDays = null } = request.body || {};
    // action: DISMISS | DELETE_CONTENT | WARN_AUTHOR | BAN_AUTHOR
    if (!['DISMISS', 'DELETE_CONTENT', 'WARN_AUTHOR', 'BAN_AUTHOR'].includes(action)) {
      return reply.code(400).send({ error: 'Geçersiz şikayet aksiyonu.' });
    }
    const db = getDb();
    const report = db.prepare('SELECT * FROM reports WHERE id = ?').get(request.params.reportId);
    if (!report) return reply.code(404).send({ error: 'Şikayet bulunamadı.' });

    const enriched = enrichReport(db, report);
    const authorId = enriched.targetPreview?.authorId;
    const now = nowIso();

    if (['DELETE_CONTENT', 'WARN_AUTHOR', 'BAN_AUTHOR'].includes(action)) {
      const tableMap = {
        POST: 'posts',
        COMMENT: 'post_comments',
        LISTING: 'listings',
        GEL: 'events_gel',
        MENU_COMMENT: 'menu_comments',
        LOST_FOUND: 'lost_found',
      };
      const tbl = tableMap[report.entity_type];
      if (tbl) {
        db.prepare(`UPDATE ${tbl} SET moderation_status = 'REMOVED_BY_ADMIN' WHERE id = ?`).run(report.entity_id);
        if (report.entity_type === 'POST') emitToAll({ type: 'FEED_UPDATED', postId: report.entity_id });
        if (report.entity_type === 'LISTING') emitToAll({ type: 'LISTING_UPDATED', listingId: report.entity_id });
        if (report.entity_type === 'MENU_COMMENT') emitToAll({ type: 'MENU_UPDATED' });
      }
    }

    if (action === 'WARN_AUTHOR' && authorId) {
      db.prepare('UPDATE users SET warning_count = warning_count + 1, updated_at = ? WHERE id = ?').run(now, authorId);
      await notifyUser(db, {
        userId: authorId,
        type: 'WARNING',
        groupKey: `repwarn:${report.id}`,
        title: 'Yönetici Uyarısı',
        body: note || 'Şikayet edilen içeriğiniz topluluk kurallarına aykırı bulunduğu için kaldırıldı ve uyarı aldınız.',
      });
    } else if (action === 'BAN_AUTHOR' && authorId) {
      const targetAuthor = db.prepare('SELECT id, role FROM users WHERE id = ?').get(authorId);
      if (targetAuthor && targetAuthor.role === 'SUPER_ADMIN') {
        return reply.code(403).send({ error: 'Süper yönetici hesabı yasaklanamaz.' });
      }
      if (targetAuthor && targetAuthor.role === 'MODERATOR' && request.user.role !== 'SUPER_ADMIN') {
        return reply.code(403).send({ error: 'Moderatör hesabını yalnızca Süper Yönetici yasaklayabilir.' });
      }
      const banUntil = banDays ? addDaysIso(Number(banDays)) : null;
      db.prepare("UPDATE users SET status = 'BANNED', ban_reason = ?, ban_until = ?, updated_at = ? WHERE id = ?")
        .run(note || report.reason, banUntil, now, authorId);
      db.prepare('UPDATE user_sessions SET revoked = 1 WHERE user_id = ?').run(authorId);
      emitToUser(authorId, { type: 'USER_BANNED', reason: note || report.reason });
    }

    const nextStatus = action === 'DISMISS' ? 'DISMISSED' : 'RESOLVED';
    db.prepare(`
      UPDATE reports
      SET status = ?, resolved_by = ?, resolution_action = ?, resolution_note = ?, resolved_at = ?
      WHERE id = ?
    `).run(nextStatus, request.user.id, action, String(note).slice(0, 240), now, report.id);

    emitToAdmins({ type: 'ADMIN_REPORT_UPDATED', reportId: report.id });
    logAudit(db, request.user.id, `REPORT_${action}`, report.entity_type, report.entity_id, { reportId: report.id, note });
    return reply.send({ ok: true, status: nextStatus, action });
  });

  // === 3. KULLANICILAR, BANLAMA VE GEÇİCİ GİRİŞ KODU ===
  fastify.get('/api/v1/admin/users', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const q = String(request.query.q || '').trim().toLowerCase();
    const rows = q
      ? db.prepare(`
          SELECT id, username, display_name, email, phone_e164, role, custom_badge, staff_role, status, ban_reason, ban_until, restricted_until, dorm_name, warning_count, created_at
          FROM users WHERE LOWER(username) LIKE ? OR LOWER(email) LIKE ? OR phone_e164 LIKE ?
          ORDER BY created_at DESC LIMIT 100
        `).all(`%${q}%`, `%${q}%`, `%${q}%`)
      : db.prepare(`
          SELECT id, username, display_name, email, phone_e164, role, custom_badge, staff_role, status, ban_reason, ban_until, restricted_until, dorm_name, warning_count, created_at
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
    if (target.role === 'MODERATOR' && request.user.role !== 'SUPER_ADMIN') {
      return reply.code(403).send({ error: 'Moderatör hesabını yalnızca Süper Yönetici banlayabilir.' });
    }

    const now = nowIso();
    const banUntil = days ? addDaysIso(Number(days)) : null;

    db.prepare("UPDATE users SET status = 'BANNED', ban_reason = ?, ban_until = ?, updated_at = ? WHERE id = ?")
      .run(reason, banUntil, now, target.id);

    const sessions = db.prepare('SELECT device_id FROM user_sessions WHERE user_id = ?').all(target.id);
    db.prepare('UPDATE user_sessions SET revoked = 1 WHERE user_id = ?').run(target.id);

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

    emitToUser(target.id, { type: 'USER_BANNED', reason, banUntil });
    logAudit(db, request.user.id, 'BAN_USER', 'USER', target.id, { reason, days, blockReRegister });
    return reply.send({ ok: true, banUntil });
  });

  fastify.post('/api/v1/admin/users/:userId/unban', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const target = db.prepare('SELECT id, email, phone_e164 FROM users WHERE id = ?').get(request.params.userId);
    if (!target) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    db.prepare("UPDATE users SET status = 'ACTIVE', ban_reason = NULL, ban_until = NULL, restricted_until = NULL, updated_at = ? WHERE id = ?")
      .run(nowIso(), target.id);
    db.prepare('DELETE FROM device_bans WHERE identifier_hash IN (?, ?)').run(sha256(target.phone_e164), sha256(target.email.toLowerCase()));
    const userDevices = db.prepare('SELECT DISTINCT device_id FROM user_sessions WHERE user_id = ? AND device_id IS NOT NULL').all(target.id);
    for (const d of userDevices) {
      if (d.device_id && d.device_id !== 'unknown') {
        db.prepare("DELETE FROM device_bans WHERE ban_type = 'DEVICE' AND identifier_hash = ?").run(sha256(d.device_id));
      }
    }
    logAudit(db, request.user.id, 'UNBAN_USER', 'USER', target.id);
    return reply.send({ ok: true });
  });

  fastify.post('/api/v1/admin/users/:userId/temp-login-code', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const target = db.prepare('SELECT id, username, role FROM users WHERE id = ?').get(request.params.userId);
    if (!target) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    if (['SUPER_ADMIN', 'MODERATOR'].includes(target.role) && request.user.role !== 'SUPER_ADMIN') {
      return reply.code(403).send({ error: 'Yönetici hesapları için geçici giriş kodu yalnızca Süper Yönetici tarafından üretilebilir.' });
    }

    const code = randomCode(8);
    const expiresAt = addMinutesIso(15);
    db.prepare('UPDATE users SET temp_login_code_hash = ?, temp_login_code_expires = ?, updated_at = ? WHERE id = ?')
      .run(sha256(code), expiresAt, nowIso(), target.id);

    logAudit(db, request.user.id, 'ISSUE_TEMP_LOGIN_CODE', 'USER', target.id);
    return reply.send({
      username: target.username,
      tempLoginCode: code,
      expiresAt,
      note: 'Bu tek kullanımlık kod 15 dakika geçerlidir.',
    });
  });

  // === 4. KYK MENÜ YÖNETİMİ + P1.4 PUAN İSTATİSTİKLERİ & YORUM MODERASYONU ===
  fastify.put('/api/v1/admin/menu/:menuDate', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { breakfast = [], dinner = [], note = '' } = request.body || {};
    const db = getDb();
    const now = nowIso();
    const existing = db.prepare('SELECT id FROM daily_menus WHERE menu_date = ?').get(request.params.menuDate);
    if (existing) {
      db.prepare("UPDATE daily_menus SET id = COALESCE(id, ?), breakfast_json = ?, dinner_json = ?, note = ?, source = 'MANUAL', admin_locked = 1, updated_by = ?, updated_at = ? WHERE menu_date = ?")
        .run(generateId('mnu'), JSON.stringify(breakfast), JSON.stringify(dinner), note, request.user.id, now, request.params.menuDate);
    } else {
      db.prepare("INSERT INTO daily_menus (id, menu_date, breakfast_json, dinner_json, note, source, admin_locked, updated_by, updated_at) VALUES (?, ?, ?, ?, ?, 'MANUAL', 1, ?, ?)")
        .run(generateId('mnu'), request.params.menuDate, JSON.stringify(breakfast), JSON.stringify(dinner), note, request.user.id, now);
    }
    emitToAll({ type: 'MENU_UPDATED', menuDate: request.params.menuDate });
    logAudit(db, request.user.id, 'UPDATE_MENU', 'MENU', request.params.menuDate);
    return reply.send({ ok: true, menuDate: request.params.menuDate });
  });

  fastify.get('/api/v1/admin/menu/:menuDate/stats', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const menuDate = request.params.menuDate;
    const agg = db.prepare('SELECT COUNT(*) AS cnt, AVG(rating) AS avg FROM menu_ratings WHERE menu_date = ?').get(menuDate);
    const distRows = db.prepare('SELECT rating, COUNT(*) AS c FROM menu_ratings WHERE menu_date = ? GROUP BY rating').all(menuDate);
    const distribution = { 1: 0, 2: 0, 3: 0, 4: 0, 5: 0 };
    for (const r of distRows) distribution[r.rating] = r.c;

    const comments = db.prepare(`
      SELECT mc.id, mc.body, mc.moderation_status, mc.created_at, u.username, u.display_name
      FROM menu_comments mc JOIN users u ON u.id = mc.user_id
      WHERE mc.menu_date = ?
      ORDER BY mc.created_at DESC LIMIT 80
    `).all(menuDate);

    return reply.send({
      menuDate,
      avgRating: agg && agg.avg ? Number(Number(agg.avg).toFixed(2)) : 0,
      ratingCount: agg ? Number(agg.cnt) : 0,
      distribution,
      comments,
    });
  });

  fastify.delete('/api/v1/admin/menu/comments/:commentId', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    db.prepare("UPDATE menu_comments SET moderation_status = 'REMOVED_BY_ADMIN' WHERE id = ?").run(request.params.commentId);
    emitToAll({ type: 'MENU_UPDATED' });
    logAudit(db, request.user.id, 'REMOVE_MENU_COMMENT', 'MENU_COMMENT', request.params.commentId);
    return reply.send({ ok: true });
  });


  // === V2.1: OTOMATİK ÇANAKKALE KYK MENÜ ÇEKİCİ & TOPLU AYLIK MENÜ ===
  fastify.post('/api/v1/admin/menu/sync', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { days = 2, force = false } = request.body || {};
    const db = getDb();
    const res = await syncCanakkaleMenus(db, { days, force, notifyOnFail: false });
    logAudit(db, request.user.id, 'SYNC_CANAKKALE_MENU', 'MENU', 'yurtmenu', { days, force, syncedCount: res.synced.length });
    return reply.send(res);
  });

  fastify.post('/api/v1/admin/menu/bulk', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { text = '' } = request.body || {};
    const entries = parseBulkMenuText(text);
    if (!entries.length) {
      return reply.code(400).send({ error: 'Geçerli satır bulunamadı. Format: YYYY-MM-DD | Kahvaltı1, Kahvaltı2 | Akşam1, Akşam2' });
    }
    const db = getDb();
    const now = nowIso();
    let count = 0;
    for (const e of entries) {
      const existing = db.prepare('SELECT id FROM daily_menus WHERE menu_date = ?').get(e.dateKey);
      if (existing) {
        db.prepare("UPDATE daily_menus SET id = COALESCE(id, ?), breakfast_json = ?, dinner_json = ?, note = ?, source = 'BULK', admin_locked = 1, updated_by = ?, updated_at = ? WHERE menu_date = ?")
          .run(generateId('mnu'), JSON.stringify(e.breakfast), JSON.stringify(e.dinner), e.note, request.user.id, now, e.dateKey);
      } else {
        db.prepare("INSERT INTO daily_menus (id, menu_date, breakfast_json, dinner_json, note, source, admin_locked, updated_by, updated_at) VALUES (?, ?, ?, ?, ?, 'BULK', 1, ?, ?)")
          .run(generateId('mnu'), e.dateKey, JSON.stringify(e.breakfast), JSON.stringify(e.dinner), e.note, request.user.id, now);
      }
      count++;
    }
    emitToAll({ type: 'MENU_UPDATED' });
    logAudit(db, request.user.id, 'BULK_IMPORT_MENU', 'MENU', 'bulk', { count });
    return reply.send({ ok: true, importedCount: count });
  });

  // === V2.1: PANEL ONAYLI İTİRAF / ÖNERİ KUYRUĞU (GERÇEK YAZAR SADECE ADMİNE GÖRÜNÜR) ===
  fastify.get('/api/v1/admin/confessions/pending', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT c.*, u.username, u.display_name, u.warning_count
      FROM confessions c
      JOIN users u ON u.id = c.user_id
      WHERE c.moderation_status = 'PENDING_MODERATION'
      ORDER BY c.created_at ASC
      LIMIT 100
    `).all();
    return reply.send({ items });
  });

  fastify.post('/api/v1/admin/confessions/:id/review', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { decision, reason = '' } = request.body || {};
    if (!['APPROVE', 'REJECT'].includes(decision)) {
      return reply.code(400).send({ error: 'Karar APPROVE veya REJECT olmalıdır.' });
    }
    const db = getDb();
    const c = db.prepare('SELECT * FROM confessions WHERE id = ?').get(request.params.id);
    if (!c) return reply.code(404).send({ error: 'İtiraf bulunamadı.' });
    const now = nowIso();
    const isApprove = decision === 'APPROVE';
    db.prepare('UPDATE confessions SET moderation_status = ?, rejection_reason = ?, reviewed_by = ?, reviewed_at = ? WHERE id = ?')
      .run(isApprove ? 'APPROVED' : 'REJECTED', isApprove ? '' : String(reason).slice(0, 200), request.user.id, now, c.id);

    await notifyUser(db, {
      userId: c.user_id,
      actorId: request.user.id,
      type: 'CONFESSION_DECISION',
      groupKey: `cnf:${c.id}`,
      title: isApprove ? `İtirafın (#${c.anon_number}) Yayınlandı` : 'İtiraf/Önerin Reddedildi',
      body: isApprove ? 'Anonim paylaşımın onaylandı ve Yurt Merkezi panosunda yayında.' : (reason || 'Topluluk kurallarına uygun bulunmadı.'),
      entityType: 'CONFESSION',
      entityId: c.id,
    });

    if (isApprove) emitToAll({ type: 'V3_UPDATED', section: 'CONFESSIONS' });
    emitToAdmins({ type: 'ADMIN_QUEUE_UPDATED' });
    logAudit(db, request.user.id, `CONFESSION_${decision}`, 'CONFESSION', c.id, { reason });
    return reply.send({ ok: true, moderationStatus: isApprove ? 'APPROVED' : 'REJECTED' });
  });

  // === V3.3 SABİTLENMİŞ DUYURU YÖNETİMİ ===
  fastify.post('/api/v1/admin/announcements', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { title, body, priority = 'NORMAL', isPinned = true, sendPush = true } = request.body || {};
    if (!title || !body) return reply.code(400).send({ error: 'Başlık ve içerik zorunludur.' });
    const db = getDb();
    const id = generateId('ann');
    const now = nowIso();
    db.prepare(`
      INSERT INTO dorm_announcements (id, title, body, priority, is_pinned, is_active, created_by, created_at)
      VALUES (?, ?, ?, ?, ?, 1, ?, ?)
    `).run(id, String(title).trim().slice(0, 120), String(body).trim().slice(0, 600), priority === 'URGENT' ? 'URGENT' : 'NORMAL', isPinned ? 1 : 0, request.user.id, now);

    emitToAll({ type: 'ANNOUNCEMENT_UPDATED', announcementId: id });
    if (sendPush) {
      const users = db.prepare("SELECT id FROM users WHERE status = 'ACTIVE'").all();
      for (const u of users) {
        await notifyUser(db, {
          userId: u.id,
          actorId: request.user.id,
          type: 'ANNOUNCEMENT',
          groupKey: `ann:${id}`,
          title: `Duyuru: ${String(title).slice(0, 60)}`,
          body: String(body).slice(0, 120),
          entityType: 'ANNOUNCEMENT',
          entityId: id,
        });
      }
    }
    logAudit(db, request.user.id, 'CREATE_ANNOUNCEMENT', 'ANNOUNCEMENT', id);
    return reply.code(201).send({ ok: true, id });
  });

  fastify.delete('/api/v1/admin/announcements/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    db.prepare('UPDATE dorm_announcements SET is_active = 0 WHERE id = ?').run(request.params.id);
    emitToAll({ type: 'ANNOUNCEMENT_UPDATED' });
    return reply.send({ ok: true });
  });

  // === V3.6 HIZLI YURT ANKETİ YÖNETİMİ ===
  fastify.post('/api/v1/admin/polls', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { question, options = [] } = request.body || {};
    const cleanOpts = Array.isArray(options) ? options.map((o) => String(o).trim()).filter(Boolean) : [];
    if (!question || cleanOpts.length < 2 || cleanOpts.length > 6) {
      return reply.code(400).send({ error: 'Soru ve en az 2, en fazla 6 seçenek gereklidir.' });
    }
    const db = getDb();
    const id = generateId('pol');
    db.prepare(`
      INSERT INTO dorm_polls (id, question, options_json, is_active, created_by, created_at)
      VALUES (?, ?, ?, 1, ?, ?)
    `).run(id, String(question).trim().slice(0, 200), JSON.stringify(cleanOpts), request.user.id, nowIso());
    emitToAll({ type: 'V3_UPDATED', section: 'POLLS', pollId: id });
    logAudit(db, request.user.id, 'CREATE_POLL', 'POLL', id);
    return reply.code(201).send({ ok: true, id });
  });

  fastify.post('/api/v1/admin/polls/:id/close', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    db.prepare('UPDATE dorm_polls SET is_active = 0 WHERE id = ?').run(request.params.id);
    emitToAll({ type: 'V3_UPDATED', section: 'POLLS' });
    return reply.send({ ok: true });
  });

  // === 5. STUDIO VİTRİNİ ===
  fastify.post('/api/v1/admin/studio/products', { preHandler: [requireSuperAdmin] }, async (request, reply) => {
    const { slug, name, tagline, description, iconUrl, ctaUrl = '', sortOrder = 10, isActive = true } = request.body || {};
    if (!slug || !name || !description) return reply.code(400).send({ error: 'slug, name ve description zorunludur.' });
    const db = getDb();
    const now = nowIso();
    const existing = db.prepare('SELECT id FROM studio_products WHERE slug = ?').get(slug);
    if (existing) {
      db.prepare('UPDATE studio_products SET name = ?, tagline = ?, description = ?, icon_url = ?, cta_url = ?, sort_order = ?, is_active = ?, updated_at = ? WHERE id = ?')
        .run(name, tagline || '', description, iconUrl || '/static/studio/studio_logo.jpg', ctaUrl, sortOrder, isActive ? 1 : 0, now, existing.id);
      emitToAll({ type: 'STUDIO_UPDATED' });
      return reply.send({ ok: true, id: existing.id, updated: true });
    }
    const id = generateId('prd');
    db.prepare('INSERT INTO studio_products (id, slug, name, tagline, description, icon_url, cta_url, sort_order, is_active, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)')
      .run(id, slug, name, tagline || '', description, iconUrl || '/static/studio/studio_logo.jpg', ctaUrl, sortOrder, isActive ? 1 : 0, now);
    emitToAll({ type: 'STUDIO_UPDATED' });
    return reply.code(201).send({ ok: true, id });
  });

  // === 6. ANLIK BİLDİRİM PANELİ (P0.8: WS + FCM TELEMETRİLİ) ===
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

    let wsDelivered = 0;
    let fcmDelivered = 0;
    let skippedByPrefs = 0;

    for (const uid of recipients) {
      const res = await notifyUser(db, {
        userId: uid,
        actorId: request.user.id,
        type: 'ADMIN_BROADCAST',
        groupKey: `broadcast:${Date.now()}`,
        title,
        body,
      });
      if (res.wsDelivered) wsDelivered++;
      if (res.fcmDelivered) fcmDelivered++;
      if (res.skippedByPrefs) skippedByPrefs++;
    }

    logAudit(db, request.user.id, 'FCM_BROADCAST', 'NOTIFICATION', targetType, {
      totalTargets: recipients.length,
      wsDelivered,
      fcmDelivered,
      skippedByPrefs,
      title,
    });
    return reply.send({
      ok: true,
      deliveredCount: recipients.length,
      totalTargets: recipients.length,
      wsDelivered,
      fcmDelivered,
      skippedByPrefs,
      fcmConfigured: isFcmConfigured(),
    });
  });

  // === 7. SUNUCU SAĞLIK, OTA AYARLARI, YEDEKLEME, TELEGRAM ÖZETİ ===
  fastify.get('/api/v1/admin/server/health', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const health = getServerHealth(db);
    const settingsRows = db.prepare('SELECT key, value FROM server_settings').all();
    const settings = Object.fromEntries(settingsRows.map((r) => [r.key, r.value]));
    return reply.send({ ...health, settings });
  });

  fastify.patch('/api/v1/admin/server/settings', { preHandler: [requireSuperAdmin] }, async (request, reply) => {
    const allowed = [
      'maintenance_mode',
      'maintenance_message',
      'uploads_locked',
      'webp_quality',
      'github_repo',
      'min_required_version_kyktagram',
      'min_required_version_paneltagram',
      'admin_telegram_chat_id',
      'require_admin_approval_for_signup',
    ];
    const db = getDb();
    const now = nowIso();
    for (const [k, v] of Object.entries(request.body || {})) {
      if (allowed.includes(k)) {
        db.prepare('INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)').run(k, String(v), now);
      }
    }
    emitToAll({ type: 'SETTINGS_UPDATED', settings: request.body || {} });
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

  // V3.8: Manuel Telegram Özet Raporu Gönder
  fastify.post('/api/v1/admin/server/telegram-summary', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const res = await sendNightlyTelegramSummary(db);
    return reply.send({ ok: res.sent, ...res });
  });

  fastify.post('/api/v1/admin/server/restart', { preHandler: [requireSuperAdmin] }, async (request, reply) => {
    logAudit(getDb(), request.user.id, 'RESTART_SERVICE', 'SERVER', 'pm2');
    setTimeout(() => process.exit(0), 1000);
    return reply.send({ ok: true, message: 'Sunucu 1 saniye içinde pm2/watchdog tarafından yeniden başlatılacak.' });
  });

  // === 8. TAM YETKİLİ SÜPER YÖNETİCİ İÇERİK YÖNETİMİ VE DİSK TEMİZLİKLİ SİLME ===

  // Tüm Postları Listele & Ara
  fastify.get('/api/v1/admin/content/posts', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const q = String((request.query && request.query.q) || '').trim().toLowerCase();
    const rows = q
      ? db.prepare(`
          SELECT p.*, u.username, u.display_name, u.avatar_url
          FROM posts p JOIN users u ON u.id = p.user_id
          WHERE p.moderation_status != 'REMOVED_BY_ADMIN'
            AND (LOWER(p.caption) LIKE ? OR LOWER(u.username) LIKE ?)
          ORDER BY p.created_at DESC LIMIT 80
        `).all(`%${q}%`, `%${q}%`)
      : db.prepare(`
          SELECT p.*, u.username, u.display_name, u.avatar_url
          FROM posts p JOIN users u ON u.id = p.user_id
          WHERE p.moderation_status != 'REMOVED_BY_ADMIN'
          ORDER BY p.created_at DESC LIMIT 80
        `).all();
    const mStmt = db.prepare('SELECT id, url, thumb_url FROM post_media WHERE post_id = ? ORDER BY sort_order ASC');
    return reply.send({ items: rows.map((r) => ({ ...r, media: mStmt.all(r.id) })) });
  });

  // Post Sil (Medya + Thumbnail diskten temizlenir)
  fastify.delete('/api/v1/admin/posts/:postId', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const post = db.prepare('SELECT id, user_id FROM posts WHERE id = ?').get(request.params.postId);
    if (!post) return reply.code(404).send({ error: 'Post bulunamadı.' });
    const media = db.prepare('SELECT file_path, thumb_path FROM post_media WHERE post_id = ?').all(post.id);
    for (const m of media) {
      safeUnlink(m.file_path);
      safeUnlink(m.thumb_path);
    }
    db.prepare('DELETE FROM post_media WHERE post_id = ?').run(post.id);
    db.prepare('DELETE FROM post_comments WHERE post_id = ?').run(post.id);
    db.prepare('DELETE FROM post_likes WHERE post_id = ?').run(post.id);
    db.prepare('DELETE FROM post_saves WHERE post_id = ?').run(post.id);
    db.prepare('UPDATE daily_post_usage SET refunded = 1 WHERE post_id = ?').run(post.id);
    db.prepare('DELETE FROM posts WHERE id = ?').run(post.id);
    emitToAll({ type: 'FEED_UPDATED', postId: post.id });
    logAudit(db, request.user.id, 'ADMIN_DELETE_POST', 'POST', post.id);
    return reply.send({ ok: true, deletedFiles: media.length });
  });

  // Tüm Post Yorumlarını Listele & Sil
  fastify.get('/api/v1/admin/content/comments', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT c.*, u.username, u.display_name, p.caption AS post_caption
      FROM post_comments c
      JOIN users u ON u.id = c.user_id
      LEFT JOIN posts p ON p.id = c.post_id
      WHERE c.moderation_status != 'REMOVED_BY_ADMIN'
      ORDER BY c.created_at DESC LIMIT 80
    `).all();
    return reply.send({ items: rows });
  });

  fastify.delete('/api/v1/admin/comments/:commentId', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const c = db.prepare('SELECT id, post_id, moderation_status FROM post_comments WHERE id = ?').get(request.params.commentId);
    if (!c) return reply.code(404).send({ error: 'Yorum bulunamadı.' });
    db.prepare('DELETE FROM post_comments WHERE id = ?').run(c.id);
    if (['PUBLISHED', 'APPROVED'].includes(c.moderation_status)) {
      db.prepare('UPDATE posts SET comments_count = MAX(0, comments_count - 1) WHERE id = ?').run(c.post_id);
    }
    emitToAll({ type: 'FEED_UPDATED', postId: c.post_id });
    logAudit(db, request.user.id, 'ADMIN_DELETE_COMMENT', 'COMMENT', c.id);
    return reply.send({ ok: true });
  });

  // Tüm Hikayeleri Listele & Sil (Disk temizlikli)
  fastify.get('/api/v1/admin/content/stories', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT s.*, u.username, u.display_name
      FROM stories s JOIN users u ON u.id = s.user_id
      ORDER BY s.created_at DESC LIMIT 80
    `).all();
    return reply.send({ items: rows });
  });

  fastify.delete('/api/v1/admin/stories/:storyId', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const st = db.prepare('SELECT id, file_path FROM stories WHERE id = ?').get(request.params.storyId);
    if (!st) return reply.code(404).send({ error: 'Hikaye bulunamadı.' });
    safeUnlink(st.file_path);
    db.prepare('DELETE FROM stories WHERE id = ?').run(st.id);
    emitToAll({ type: 'STORY_UPDATED', storyId: st.id });
    logAudit(db, request.user.id, 'ADMIN_DELETE_STORY', 'STORY', st.id);
    return reply.send({ ok: true });
  });

  // Tüm İlanları Listele & Sil (Disk temizlikli)
  fastify.get('/api/v1/admin/content/listings', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT l.*, u.username, u.display_name
      FROM listings l JOIN users u ON u.id = l.user_id
      ORDER BY l.created_at DESC LIMIT 100
    `).all();
    const mStmt = db.prepare('SELECT id, url, thumb_url FROM listing_media WHERE listing_id = ? ORDER BY sort_order ASC');
    return reply.send({ items: rows.map((r) => ({ ...r, media: mStmt.all(r.id) })) });
  });

  fastify.delete('/api/v1/admin/listings/:listingId', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const l = db.prepare('SELECT id FROM listings WHERE id = ?').get(request.params.listingId);
    if (!l) return reply.code(404).send({ error: 'İlan bulunamadı.' });
    const media = db.prepare('SELECT file_path, thumb_path FROM listing_media WHERE listing_id = ?').all(l.id);
    for (const m of media) {
      safeUnlink(m.file_path);
      safeUnlink(m.thumb_path);
    }
    db.prepare('DELETE FROM listing_media WHERE listing_id = ?').run(l.id);
    db.prepare('DELETE FROM listing_saves WHERE listing_id = ?').run(l.id);
    db.prepare('DELETE FROM listing_inquiries WHERE listing_id = ?').run(l.id);
    db.prepare('DELETE FROM listings WHERE id = ?').run(l.id);
    emitToAll({ type: 'LISTING_UPDATED', listingId: l.id });
    logAudit(db, request.user.id, 'ADMIN_DELETE_LISTING', 'LISTING', l.id);
    return reply.send({ ok: true, deletedFiles: media.length });
  });

  // === 9. PANELTagram GEL ETKİNLİKLERİ & KATILIM İSTEKLERİ YÖNETİMİ ===
  fastify.get('/api/v1/admin/gel', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const events = db.prepare(`
      SELECT g.*, u.username AS creator_username, u.display_name AS creator_name
      FROM events_gel g JOIN users u ON u.id = g.creator_id
      ORDER BY g.created_at DESC LIMIT 80
    `).all();
    const partStmt = db.prepare(`
      SELECT ep.event_id, ep.user_id, ep.request_status, ep.created_at, u.username, u.display_name
      FROM event_participants ep JOIN users u ON u.id = ep.user_id
      WHERE ep.event_id = ? ORDER BY ep.created_at ASC
    `);
    const waitStmt = db.prepare(`
      SELECT ew.event_id, ew.user_id, 'WAITLIST' AS request_status, ew.created_at, u.username, u.display_name
      FROM event_waitlist ew JOIN users u ON u.id = ew.user_id
      WHERE ew.event_id = ? ORDER BY ew.created_at ASC
    `);
    return reply.send({
      items: events.map((ev) => ({
        ...ev,
        participants: partStmt.all(ev.id),
        waitlist: waitStmt.all(ev.id),
      })),
    });
  });

  fastify.delete('/api/v1/admin/gel/:eventId', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const ev = db.prepare('SELECT id FROM events_gel WHERE id = ?').get(request.params.eventId);
    if (!ev) return reply.code(404).send({ error: 'Gel etkinliği bulunamadı.' });
    db.prepare('DELETE FROM event_participants WHERE event_id = ?').run(ev.id);
    db.prepare('DELETE FROM event_waitlist WHERE event_id = ?').run(ev.id);
    db.prepare('DELETE FROM events_gel WHERE id = ?').run(ev.id);
    emitToAll({ type: 'GEL_UPDATED', eventId: ev.id });
    logAudit(db, request.user.id, 'ADMIN_DELETE_GEL', 'GEL', ev.id);
    return reply.send({ ok: true });
  });

  fastify.post('/api/v1/admin/gel/:eventId/participants/:userId/action', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { action } = request.body || {}; // APPROVE | REJECT | REMOVE
    if (!['APPROVE', 'REJECT', 'REMOVE'].includes(action)) {
      return reply.code(400).send({ error: 'Aksiyon APPROVE, REJECT veya REMOVE olmalıdır.' });
    }
    const db = getDb();
    const ev = db.prepare('SELECT * FROM events_gel WHERE id = ?').get(request.params.eventId);
    if (!ev) return reply.code(404).send({ error: 'Etkinlik bulunamadı.' });
    const targetUid = request.params.userId;
    const now = nowIso();

    if (action === 'REMOVE') {
      db.prepare('DELETE FROM event_participants WHERE event_id = ? AND user_id = ?').run(ev.id, targetUid);
      db.prepare('DELETE FROM event_waitlist WHERE event_id = ? AND user_id = ?').run(ev.id, targetUid);
    } else if (action === 'APPROVE') {
      const aName = request.user.display_name || request.user.username || 'Yönetici';
      const aUser = request.user.username || 'admin';
      db.prepare('DELETE FROM event_waitlist WHERE event_id = ? AND user_id = ?').run(ev.id, targetUid);
      db.prepare('INSERT OR REPLACE INTO event_participants (event_id, user_id, request_status, created_at, decided_by, decided_by_name, decided_by_username) VALUES (?, ?, ?, ?, ?, ?, ?)')
        .run(ev.id, targetUid, 'APPROVED', now, request.user.id, aName, aUser);
      await notifyUser(db, {
        userId: targetUid,
        actorId: request.user.id,
        type: 'GEL_DECISION',
        groupKey: `geldec:${ev.id}`,
        title: 'Gel İlanı Katılımın Onaylandı',
        body: `${aName} (@${aUser}), "${ev.title}" Gel ilanına katılımını onayladı!`,
        entityType: 'GEL',
        entityId: ev.id,
      });
    } else if (action === 'REJECT') {
      const aName = request.user.display_name || request.user.username || 'Yönetici';
      const aUser = request.user.username || 'admin';
      db.prepare('DELETE FROM event_waitlist WHERE event_id = ? AND user_id = ?').run(ev.id, targetUid);
      db.prepare('INSERT OR REPLACE INTO event_participants (event_id, user_id, request_status, created_at, decided_by, decided_by_name, decided_by_username) VALUES (?, ?, ?, ?, ?, ?, ?)')
        .run(ev.id, targetUid, 'REJECTED', now, request.user.id, aName, aUser);
    }

    const approvedCount = db.prepare("SELECT COUNT(*) AS c FROM event_participants WHERE event_id = ? AND request_status = 'APPROVED'").get(ev.id).c;
    const nextStatus = approvedCount >= ev.needed_count ? 'FULL' : 'OPEN';
    db.prepare('UPDATE events_gel SET status = ?, updated_at = ? WHERE id = ?').run(nextStatus, now, ev.id);

    emitToAll({ type: 'GEL_UPDATED', eventId: ev.id });
    logAudit(db, request.user.id, `ADMIN_GEL_${action}`, 'GEL', ev.id, { targetUid });
    return reply.send({ ok: true, approvedCount, status: nextStatus });
  });

  // === 10. KULLANICI 360° KONTROL, PP/BİYO SIFIRLAMA, UYARI & SUSTURMA ===
  fastify.get('/api/v1/admin/users/:userId/full', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const u = db.prepare(`
      SELECT id, username, display_name, email, phone_e164, role, custom_badge, staff_role, status, approval_status, ban_reason, ban_until,
             restricted_until, dorm_name, block_room, bio, avatar_url, warning_count, created_at
      FROM users WHERE id = ?
    `).get(request.params.userId);
    if (!u) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });

    const posts = db.prepare('SELECT id, caption, likes_count, comments_count, moderation_status, created_at FROM posts WHERE user_id = ? ORDER BY created_at DESC LIMIT 40').all(u.id);
    const pmStmt = db.prepare('SELECT url FROM post_media WHERE post_id = ? ORDER BY sort_order ASC');
    const comments = db.prepare('SELECT id, post_id, body, moderation_status, created_at FROM post_comments WHERE user_id = ? ORDER BY created_at DESC LIMIT 40').all(u.id);
    const listings = db.prepare('SELECT id, title, price_try, listing_type, status, moderation_status, created_at FROM listings WHERE user_id = ? ORDER BY created_at DESC LIMIT 40').all(u.id);
    const gelEvents = db.prepare('SELECT id, category, title, location_text, status, created_at FROM events_gel WHERE creator_id = ? ORDER BY created_at DESC LIMIT 30').all(u.id);
    const gelParticipations = db.prepare(`
      SELECT ep.event_id, ep.request_status, ep.created_at, g.title
      FROM event_participants ep JOIN events_gel g ON g.id = ep.event_id
      WHERE ep.user_id = ? ORDER BY ep.created_at DESC LIMIT 30
    `).all(u.id);
    const stories = db.prepare('SELECT id, caption, url, created_at FROM stories WHERE user_id = ? ORDER BY created_at DESC LIMIT 20').all(u.id);
    const reportsFiled = db.prepare('SELECT id, entity_type, entity_id, reason, status, created_at FROM reports WHERE reporter_id = ? ORDER BY created_at DESC LIMIT 30').all(u.id);

    return reply.send({
      user: u,
      posts: posts.map((p) => ({ ...p, media: pmStmt.all(p.id) })),
      comments,
      listings,
      gelEvents,
      gelParticipations,
      stories,
      reportsFiled,
    });
  });

  fastify.delete('/api/v1/admin/users/:userId/avatar', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const u = db.prepare('SELECT id, avatar_path FROM users WHERE id = ?').get(request.params.userId);
    if (!u) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    if (u.avatar_path) safeUnlink(u.avatar_path);
    db.prepare("UPDATE users SET avatar_url = '', avatar_path = NULL, updated_at = ? WHERE id = ?").run(nowIso(), u.id);
    emitToAll({ type: 'PROFILE_UPDATED', userId: u.id });
    logAudit(db, request.user.id, 'ADMIN_RESET_AVATAR', 'USER', u.id);
    return reply.send({ ok: true });
  });

  fastify.delete('/api/v1/admin/users/:userId/bio', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const u = db.prepare('SELECT id FROM users WHERE id = ?').get(request.params.userId);
    if (!u) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    db.prepare("UPDATE users SET bio = '', updated_at = ? WHERE id = ?").run(nowIso(), u.id);
    emitToAll({ type: 'PROFILE_UPDATED', userId: u.id });
    logAudit(db, request.user.id, 'ADMIN_CLEAR_BIO', 'USER', u.id);
    return reply.send({ ok: true });
  });

  fastify.post('/api/v1/admin/users/:userId/warn', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { note = 'Topluluk kurallarına aykırı davranış nedeniyle uyarı aldınız.' } = request.body || {};
    const db = getDb();
    const u = db.prepare('SELECT id FROM users WHERE id = ?').get(request.params.userId);
    if (!u) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    db.prepare('UPDATE users SET warning_count = warning_count + 1, updated_at = ? WHERE id = ?').run(nowIso(), u.id);
    await notifyUser(db, {
      userId: u.id,
      actorId: request.user.id,
      type: 'WARNING',
      groupKey: `warn:${Date.now()}`,
      title: 'Yönetici Uyarısı',
      body: String(note).slice(0, 240),
    });
    logAudit(db, request.user.id, 'ADMIN_WARN_USER', 'USER', u.id, { note });
    return reply.send({ ok: true });
  });

  fastify.post('/api/v1/admin/users/:userId/restrict', { preHandler: [requireAdmin] }, async (request, reply) => {
    const hours = Math.max(1, Math.min(720, Number((request.body && request.body.hours) || 24)));
    const db = getDb();
    const u = db.prepare('SELECT id FROM users WHERE id = ?').get(request.params.userId);
    if (!u) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    const until = addMinutesIso(hours * 60);
    db.prepare('UPDATE users SET restricted_until = ?, updated_at = ? WHERE id = ?').run(until, nowIso(), u.id);
    await notifyUser(db, {
      userId: u.id,
      actorId: request.user.id,
      type: 'WARNING',
      groupKey: `restrict:${Date.now()}`,
      title: 'Geçici Susturma',
      body: `Hesabınız ${hours} saat boyunca geçici kısıtlamaya alındı.`,
    });
    logAudit(db, request.user.id, 'ADMIN_RESTRICT_USER', 'USER', u.id, { hours, until });
    return reply.send({ ok: true, restrictedUntil: until });
  });


  // === 11. V2.3: YENİ ÜYE ONAY KUYRUĞU, CANLI KELİME KARA LİSTESİ, İSTATİSTİK GRAFİKLERİ & TELEGRAM YEDEK ===
  fastify.get('/api/v1/admin/users/pending-approval', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT id, username, display_name, email, phone_e164, block_room, approval_status, created_at
      FROM users WHERE approval_status = 'PENDING'
      ORDER BY created_at ASC LIMIT 100
    `).all();
    return reply.send({ items });
  });

  fastify.post('/api/v1/admin/users/:userId/approve-signup', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { decision = 'APPROVE', note = '' } = request.body || {};
    if (!['APPROVE', 'REJECT'].includes(decision)) {
      return reply.code(400).send({ error: 'Karar APPROVE veya REJECT olmalıdır.' });
    }
    const db = getDb();
    const u = db.prepare('SELECT id, username FROM users WHERE id = ?').get(request.params.userId);
    if (!u) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    const now = nowIso();
    const nextApproval = decision === 'APPROVE' ? 'APPROVED' : 'REJECTED';
    if (decision === 'APPROVE') {
      db.prepare("UPDATE users SET approval_status = 'APPROVED', status = 'ACTIVE', updated_at = ? WHERE id = ?").run(now, u.id);
    } else {
      db.prepare("UPDATE users SET approval_status = 'REJECTED', status = 'SUSPENDED', ban_reason = ?, updated_at = ? WHERE id = ?")
        .run(note || 'Üyelik başvurusu reddedildi', now, u.id);
    }
    logAudit(db, request.user.id, `SIGNUP_${decision}`, 'USER', u.id, { note });
    return reply.send({ ok: true, approvalStatus: nextApproval });
  });

  fastify.get('/api/v1/admin/moderation/banned-words', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT w.id, w.word, w.note, w.created_at, u.username AS added_by
      FROM custom_banned_words w LEFT JOIN users u ON u.id = w.created_by
      ORDER BY w.created_at DESC LIMIT 300
    `).all();
    return reply.send({ items });
  });

  fastify.post('/api/v1/admin/moderation/banned-words', { preHandler: [requireAdmin] }, async (request, reply) => {
    const word = String((request.body && request.body.word) || '').trim().toLowerCase();
    const note = String((request.body && request.body.note) || '').trim().slice(0, 120);
    if (word.length < 2 || word.length > 40) {
      return reply.code(400).send({ error: 'Yasaklı kelime 2 ile 40 karakter arasında olmalıdır.' });
    }
    const db = getDb();
    const existing = db.prepare('SELECT id FROM custom_banned_words WHERE LOWER(word) = LOWER(?)').get(word);
    if (existing) return reply.code(409).send({ error: 'Bu kelime zaten kara listede.' });
    const id = generateId('bwd');
    db.prepare('INSERT INTO custom_banned_words (id, word, note, created_by, created_at) VALUES (?, ?, ?, ?, ?)')
      .run(id, word, note, request.user.id, nowIso());
    const count = reloadCustomBannedWords(db);
    logAudit(db, request.user.id, 'ADD_BANNED_WORD', 'MODERATION', id, { word });
    return reply.code(201).send({ ok: true, id, word, activeCustomWords: count });
  });

  fastify.delete('/api/v1/admin/moderation/banned-words/:wordId', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const row = db.prepare('SELECT id, word FROM custom_banned_words WHERE id = ?').get(request.params.wordId);
    if (!row) return reply.code(404).send({ error: 'Kelime bulunamadı.' });
    db.prepare('DELETE FROM custom_banned_words WHERE id = ?').run(row.id);
    const count = reloadCustomBannedWords(db);
    logAudit(db, request.user.id, 'DELETE_BANNED_WORD', 'MODERATION', row.id, { word: row.word });
    return reply.send({ ok: true, activeCustomWords: count });
  });

  fastify.get('/api/v1/admin/analytics', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const days = [];
    for (let i = 6; i >= 0; i--) {
      const dateKey = getTurkeyDateKey(new Date(Date.now() - i * 86400 * 1000));
      const dayStartUtc = new Date(`${dateKey}T00:00:00+03:00`).toISOString();
      const dayEndUtc = new Date(`${dateKey}T23:59:59.999+03:00`).toISOString();
      const newUsers = db.prepare('SELECT COUNT(*) AS c FROM users WHERE created_at >= ? AND created_at <= ?').get(dayStartUtc, dayEndUtc).c;
      const newPosts = db.prepare("SELECT COUNT(*) AS c FROM posts WHERE post_date_tr = ? AND moderation_status NOT IN ('REJECTED','DELETED_BY_USER')").get(dateKey).c;
      const newComments = db.prepare('SELECT COUNT(*) AS c FROM post_comments WHERE created_at >= ? AND created_at <= ?').get(dayStartUtc, dayEndUtc).c;
      days.push({ date: dateKey, newUsers, newPosts, newComments });
    }
    const menuStats = db.prepare(`
      SELECT menu_date, ROUND(AVG(rating), 2) AS avg_rating, COUNT(*) AS votes
      FROM menu_ratings
      GROUP BY menu_date
      HAVING votes >= 1
      ORDER BY avg_rating DESC, votes DESC
      LIMIT 10
    `).all();
    const totals = {
      totalUsers: db.prepare('SELECT COUNT(*) AS c FROM users').get().c,
      pendingSignups: db.prepare("SELECT COUNT(*) AS c FROM users WHERE approval_status = 'PENDING'").get().c,
      totalPosts: db.prepare("SELECT COUNT(*) AS c FROM posts WHERE moderation_status IN ('PUBLISHED','APPROVED')").get().c,
      totalListings: db.prepare("SELECT COUNT(*) AS c FROM listings WHERE moderation_status IN ('PUBLISHED','APPROVED')").get().c,
      totalSwapListings: db.prepare("SELECT COUNT(*) AS c FROM listings WHERE is_swap = 1 AND moderation_status IN ('PUBLISHED','APPROVED')").get().c,
      customBannedWords: db.prepare('SELECT COUNT(*) AS c FROM custom_banned_words').get().c,
    };
    return reply.send({ days, topRatedMenus: menuStats.slice(0, 5), totals });
  });

  fastify.post('/api/v1/admin/server/backup-telegram', { preHandler: [requireSuperAdmin] }, async (request, reply) => {
    const db = getDb();
    const res = await sendBackupFileToTelegram(db);
    logAudit(db, request.user.id, 'BACKUP_TELEGRAM_FILE', 'SERVER', res.backupFile || 'backup', { sent: res.sent });
    return reply.send({ ok: true, ...res });
  });

  // Canlı İstek / Hata Logları
  fastify.get('/api/v1/admin/server/logs', { preHandler: [requireAdmin] }, async (request, reply) => {
    return reply.send({ items: getRecentLogs(80) });
  });

  // P0: PanelTagram Canlı Bildirim Teşhis & Test Bildirimi (Gerçek messageId / tam hata döner)
  fastify.post('/api/v1/admin/notifications/test-push', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const { targetUserId, title, body } = request.body || {};
    const uid = targetUserId || request.user.id;
    const targetUser = db.prepare('SELECT id, username, display_name FROM users WHERE id = ?').get(uid);
    if (!targetUser) {
      return reply.code(404).send({ error: 'Hedef kullanıcı bulunamadı.' });
    }
    const diag = getFcmDiagnostics(db, uid);
    const res = await notifyUser(db, {
      userId: uid,
      actorId: request.user.id,
      type: 'ADMIN_BROADCAST',
      groupKey: `test_push:${Date.now()}`,
      title: String(title || 'KYKTagram Test Bildirimi').trim(),
      body: String(body || `Canlı bildirim testi (${nowIso().slice(11, 19)} UTC)`).trim(),
      entityType: 'TEST_PUSH',
      entityId: uid,
    });
    let diagnosis = '';
    if (res.fcmDelivered) {
      const firstId = (res.fcmResults.find((r) => r.delivered) || {}).messageId || 'ok';
      diagnosis = `FCM BAŞARILI — messageId: ${firstId}`;
    } else if (!diag.fcmConfigured) {
      diagnosis = 'FCM PASİF: Sunucuda geçerli firebase-service-account.json yok. (WebSocket yerel teslim: ' + (res.wsDelivered ? 'BAŞARILI' : 'Çevrimdışı') + ')';
    } else if (diag.activeTokenCount === 0) {
      diagnosis = 'TOKEN YOK: Kullanıcının kayıtlı FCM cihaz tokenı 0. (Uygulamada google-services.json ile derlenip giriş yapılmalı.)';
    } else {
      const firstErr = (res.fcmResults[0] && res.fcmResults[0].error) || 'Bilinmeyen FCM hatası';
      diagnosis = `FCM HATASI: ${firstErr}`;
    }
    return reply.send({
      ok: Boolean(res.fcmDelivered || res.wsDelivered),
      targetUser: { id: targetUser.id, username: targetUser.username, fullName: targetUser.display_name },
      notificationId: res.id,
      wsDelivered: res.wsDelivered,
      fcmDelivered: res.fcmDelivered,
      fcmConfigured: diag.fcmConfigured,
      activeTokenCount: diag.activeTokenCount,
      fcmResults: res.fcmResults,
      diagnosis,
    });
  });

  fastify.get('/api/v1/admin/users/:userId/push-status', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    return reply.send(getFcmDiagnostics(db, request.params.userId));
  });

  fastify.get('/api/v1/admin/audit-logs', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const limit = Math.min(500, Math.max(10, Number(request.query.limit || 150)));
    const items = db.prepare(`
      SELECT a.id, a.admin_id, u.username AS admin_username, a.action, a.target_type, a.target_id, a.details_json, a.created_at
      FROM admin_audit_logs a
      LEFT JOIN users u ON u.id = a.admin_id
      ORDER BY a.created_at DESC
      LIMIT ?
    `).all(limit);
    return reply.send({ items });
  });

  fastify.get('/api/v1/admin/audit-logs/export', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const limit = Math.min(2000, Math.max(10, Number(request.query.limit || 1000)));
    const rows = db.prepare(`
      SELECT a.id, a.created_at, COALESCE(u.username, a.admin_id) AS admin_user, a.action, a.target_type, a.target_id, a.details_json
      FROM admin_audit_logs a
      LEFT JOIN users u ON u.id = a.admin_id
      ORDER BY a.created_at DESC
      LIMIT ?
    `).all(limit);
    const esc = (v) => `"${String(v ?? '').replace(/"/g, '""')}"`;
    const header = ['ID', 'Tarih', 'Yönetici', 'İşlem', 'Hedef Türü', 'Hedef ID', 'Detay'].join(',');
    const lines = rows.map((r) => [r.id, r.created_at, r.admin_user, r.action, r.target_type, r.target_id, r.details_json].map(esc).join(','));
    const csv = '\uFEFF' + [header, ...lines].join('\r\n');
    return reply
      .header('Content-Type', 'text/csv; charset=utf-8')
      .header('Content-Disposition', 'attachment; filename="kyktagram-denetim-gunlugu.csv"')
      .send(csv);
  });

  fastify.get('/api/v1/admin/client-errors', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const limit = Math.min(200, Math.max(10, Number(request.query.limit || 80)));
    const items = db.prepare(`
      SELECT id, user_id, app_name, app_version, platform, screen, error_message, stack_trace, created_at
      FROM client_error_logs ORDER BY created_at DESC LIMIT ?
    `).all(limit);
    return reply.send({ items });
  });

}

module.exports = adminRoutes;
