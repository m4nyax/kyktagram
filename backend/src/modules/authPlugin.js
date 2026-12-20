const jwt = require('jsonwebtoken');
const config = require('../config');
const { getDb } = require('../db/database');
const { nowIso } = require('../utils/time');

async function verifyRequestUser(request, reply) {
  const authHeader = request.headers.authorization || '';
  const token = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : '';
  if (!token) {
    return reply.code(401).send({ error: 'Oturum gerekli (Bearer token eksik).' });
  }

  let payload;
  try {
    payload = jwt.verify(token, config.jwtAccessSecret);
  } catch {
    return reply.code(401).send({ error: 'Geçersiz veya süresi dolmuş oturum.' });
  }

  const db = getDb();
  const session = db
    .prepare('SELECT id, revoked, expires_at FROM user_sessions WHERE id = ? AND user_id = ?')
    .get(payload.sid, payload.sub);

  if (!session || session.revoked === 1 || session.expires_at < nowIso()) {
    return reply.code(401).send({ error: 'Oturum sonlandırılmış.' });
  }

  const user = db
    .prepare('SELECT id, username, display_name, email, phone_e164, role, staff_role, approval_status, status, ban_reason, ban_until, dorm_name FROM users WHERE id = ?')
    .get(payload.sub);

  if (!user) {
    return reply.code(401).send({ error: 'Kullanıcı bulunamadı.' });
  }

  if (user.status === 'SUSPENDED') {
    return reply.code(403).send({
      error: 'Hesabınız geçici olarak askıya alınmıştır.',
      banReason: user.ban_reason || 'Hesap askıya alındı',
    });
  }

  if (user.status === 'BANNED') {
    if (!user.ban_until || user.ban_until > nowIso()) {
      return reply.code(403).send({
        error: 'Hesabınız yasaklandı.',
        banReason: user.ban_reason || 'Topluluk kuralları ihlali',
        banUntil: user.ban_until || null,
      });
    }
    // Geçici ban süresi dolduysa hesabı otomatik aktif et
    db.prepare("UPDATE users SET status = 'ACTIVE', ban_reason = NULL, ban_until = NULL WHERE id = ?").run(user.id);
    user.status = 'ACTIVE';
  }

  // Bakım modu kontrolü (yöneticiler hariç)
  if (user.role === 'STUDENT') {
    const maint = db.prepare("SELECT value FROM server_settings WHERE key = 'maintenance_mode'").get();
    if (maint && maint.value === 'true') {
      const msg = db.prepare("SELECT value FROM server_settings WHERE key = 'maintenance_message'").get();
      return reply.code(503).send({
        error: (msg && msg.value) || 'Sistem bakım modunda.',
        maintenanceMode: true,
      });
    }
  }

  request.user = user;
  request.sessionId = session.id;
}

async function requireAdmin(request, reply) {
  await verifyRequestUser(request, reply);
  if (reply.sent) return;
  if (!['MODERATOR', 'SUPER_ADMIN'].includes(request.user.role)) {
    return reply.code(403).send({ error: 'Bu işlem için PanelTagram yönetici yetkisi gerekir.' });
  }
}

async function requireSuperAdmin(request, reply) {
  await verifyRequestUser(request, reply);
  if (reply.sent) return;
  if (request.user.role !== 'SUPER_ADMIN') {
    return reply.code(403).send({ error: 'Bu işlem için Süper Yönetici yetkisi gerekir.' });
  }
}

module.exports = {
  verifyRequestUser,
  requireAdmin,
  requireSuperAdmin,
};
