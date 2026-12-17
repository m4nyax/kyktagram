const jwt = require('jsonwebtoken');
const config = require('../config');
const { getDb } = require('../db/database');
const { hashPassword, verifyPassword, sha256, randomCode, randomToken, generateId } = require('../utils/crypto');
const { nowIso, addMinutesIso, addDaysIso } = require('../utils/time');
const {
  sendEmailOtp,
  buildTelegramDeepLink,
  parseTelegramContactUpdate,
  sendTelegramRequestContactPrompt,
} = require('../services/authChannels');
const { moderateText } = require('../moderation/engine');
const { verifyRequestUser } = require('./authPlugin');

function issueSessionTokens(db, user, deviceId, deviceName = 'Android') {
  const sid = generateId('ses');
  const refreshRaw = randomToken(32);
  const refreshHash = sha256(refreshRaw);
  const now = nowIso();
  const expiresAt = addDaysIso(30);

  db.prepare(`
    INSERT INTO user_sessions (id, user_id, refresh_token_hash, device_id, device_name, revoked, expires_at, created_at)
    VALUES (?, ?, ?, ?, ?, 0, ?, ?)
  `).run(sid, user.id, refreshHash, deviceId || 'unknown', deviceName, expiresAt, now);

  const accessToken = jwt.sign(
    { sub: user.id, sid, role: user.role },
    config.jwtAccessSecret,
    { expiresIn: config.jwtAccessExpires }
  );

  return { accessToken, refreshToken: refreshRaw, sessionId: sid };
}

function checkDeviceOrContactBanned(db, { phoneE164, email, deviceId }) {
  const checks = [
    ['PHONE', phoneE164 ? sha256(phoneE164.trim()) : null],
    ['EMAIL', email ? sha256(email.trim().toLowerCase()) : null],
    ['DEVICE', deviceId ? sha256(deviceId.trim()) : null],
  ];
  const now = nowIso();
  for (const [banType, hash] of checks) {
    if (!hash) continue;
    const row = db
      .prepare('SELECT reason, expires_at FROM device_bans WHERE ban_type = ? AND identifier_hash = ?')
      .get(banType, hash);
    if (row && (!row.expires_at || row.expires_at > now)) {
      return row.reason;
    }
  }
  return null;
}

async function authRoutes(fastify) {
  // 1. Seçenek B (0 TL): Telegram request_contact doğrulama oturumu başlat
  fastify.post('/api/v1/auth/otp/telegram/start', async (request, reply) => {
    const db = getDb();
    const sessionToken = randomToken(16);
    const id = generateId('otp');
    const now = nowIso();

    db.prepare(`
      INSERT INTO otp_verifications (id, channel, target, code_hash, session_token, verified, attempts, expires_at, created_at)
      VALUES (?, 'TELEGRAM_PHONE', 'pending', ?, ?, 0, 0, ?, ?)
    `).run(id, sha256(sessionToken), sessionToken, addMinutesIso(15), now);

    return reply.send({
      sessionToken,
      telegramDeepLink: buildTelegramDeepLink(sessionToken),
      expiresInSeconds: 900,
      note: 'Telegram botuna dokunun ve telefon numaranızı tek dokunuşla paylaşın (0 TL).',
    });
  });

  // Telegram Bot Webhook (request_contact ile doğrulanmış gerçek telefon numarasını kaydeder)
  fastify.post('/api/v1/auth/otp/telegram/webhook', async (request, reply) => {
    const db = getDb();
    const parsed = parseTelegramContactUpdate(request.body);
    if (!parsed) return reply.send({ ok: true });

    if (parsed.kind === 'START_VERIFY') {
      db.prepare("UPDATE otp_verifications SET target = ? WHERE session_token = ? AND channel = 'TELEGRAM_PHONE'")
        .run(parsed.chatId, parsed.sessionToken);
      await sendTelegramRequestContactPrompt(parsed.chatId);
      return reply.send({ ok: true });
    }

    if (parsed.kind === 'CONTACT_SHARED') {
      const otp = db
        .prepare("SELECT id FROM otp_verifications WHERE channel = 'TELEGRAM_PHONE' AND target = ? AND verified = 0 ORDER BY created_at DESC LIMIT 1")
        .get(parsed.chatId);
      if (otp) {
        db.prepare('UPDATE otp_verifications SET verified = 1, verified_phone_e164 = ? WHERE id = ?')
          .run(parsed.phoneE164, otp.id);
      }
      return reply.send({ ok: true });
    }
    return reply.send({ ok: true });
  });

  // Telegram doğrulama durumu sorgula
  fastify.get('/api/v1/auth/otp/telegram/status/:sessionToken', async (request, reply) => {
    const db = getDb();
    const row = db
      .prepare("SELECT verified, verified_phone_e164, expires_at FROM otp_verifications WHERE session_token = ? AND channel = 'TELEGRAM_PHONE'")
      .get(request.params.sessionToken);
    if (!row) return reply.code(404).send({ error: 'Doğrulama oturumu bulunamadı.' });
    return reply.send({
      verified: row.verified === 1,
      phoneE164: row.verified === 1 ? row.verified_phone_e164 : null,
      expired: row.expires_at < nowIso(),
    });
  });

  // 2. Seçenek B (0 TL): Gmail SMTP E-posta OTP gönder
  fastify.post('/api/v1/auth/otp/email/send', async (request, reply) => {
    const { email } = request.body || {};
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return reply.code(400).send({ error: 'Geçerli bir e-posta adresi girin.' });
    }
    const db = getDb();
    const normalized = email.trim().toLowerCase();
    const code = randomCode(6);
    const id = generateId('otp');

    db.prepare(`
      INSERT INTO otp_verifications (id, channel, target, code_hash, verified, attempts, expires_at, created_at)
      VALUES (?, 'EMAIL_OTP', ?, ?, 0, 0, ?, ?)
    `).run(id, normalized, sha256(code), addMinutesIso(10), nowIso());

    const mailRes = await sendEmailOtp({ to: normalized, code });
    return reply.send({
      sent: true,
      mode: mailRes.mode,
      // Yalnızca SMTP yapılandırılmamış yerel geliştirme/test modunda önizleme döner
      ...(config.nodeEnv !== 'production' && mailRes.previewCode ? { devPreviewCode: mailRes.previewCode } : {}),
    });
  });

  // 3. Kayıt Ol (Telefon + E-posta zorunlu, gizli tutulur)
  fastify.post('/api/v1/auth/register', async (request, reply) => {
    const {
      username,
      displayName,
      email,
      phoneE164,
      password,
      emailOtpCode,
      telegramSessionToken,
      deviceId,
      deviceName,
    } = request.body || {};

    if (!username || !displayName || !email || !phoneE164 || !password) {
      return reply.code(400).send({ error: 'Kullanıcı adı, ad, e-posta, telefon ve şifre zorunludur.' });
    }
    if (!/^[a-zA-Z0-9._]{3,24}$/.test(username)) {
      return reply.code(400).send({ error: 'Kullanıcı adı 3-24 karakter arası harf, rakam, nokta veya alt çizgi olabilir.' });
    }
    if (String(password).length < 8) {
      return reply.code(400).send({ error: 'Şifre en az 8 karakter olmalıdır.' });
    }

    const db = getDb();
    const normEmail = email.trim().toLowerCase();
    const normPhone = phoneE164.trim();

    // Yasaklı telefon/e-posta/cihaz kontrolü
    const banReason = checkDeviceOrContactBanned(db, { phoneE164: normPhone, email: normEmail, deviceId });
    if (banReason) {
      return reply.code(403).send({ error: `Kayıt engellendi: ${banReason}` });
    }

    // E-posta OTP doğrulaması
    let emailVerified = 0;
    if (emailOtpCode) {
      const otp = db
        .prepare("SELECT id, code_hash, expires_at FROM otp_verifications WHERE channel = 'EMAIL_OTP' AND target = ? AND verified = 0 ORDER BY created_at DESC LIMIT 1")
        .get(normEmail);
      if (!otp || otp.expires_at < nowIso() || otp.code_hash !== sha256(String(emailOtpCode).trim())) {
        return reply.code(400).send({ error: 'E-posta doğrulama kodu geçersiz veya süresi dolmuş.' });
      }
      db.prepare('UPDATE otp_verifications SET verified = 1 WHERE id = ?').run(otp.id);
      emailVerified = 1;
    }

    // Telegram telefon doğrulaması
    let phoneVerified = 0;
    if (telegramSessionToken) {
      const tg = db
        .prepare("SELECT id, verified, verified_phone_e164 FROM otp_verifications WHERE channel = 'TELEGRAM_PHONE' AND session_token = ?")
        .get(telegramSessionToken);
      if (!tg || tg.verified !== 1 || tg.verified_phone_e164 !== normPhone) {
        return reply.code(400).send({ error: 'Telegram telefon doğrulaması tamamlanmadı veya numara eşleşmiyor.' });
      }
      phoneVerified = 1;
    }

    if (config.nodeEnv === 'production' && (!emailVerified || !phoneVerified)) {
      return reply.code(400).send({ error: 'Üretim modunda hem Telegram telefon hem de e-posta OTP doğrulaması zorunludur.' });
    }

    const exists = db
      .prepare('SELECT id FROM users WHERE username = ? OR email = ? OR phone_e164 = ?')
      .get(username.trim(), normEmail, normPhone);
    if (exists) {
      return reply.code(409).send({ error: 'Bu kullanıcı adı, e-posta veya telefon numarası zaten kayıtlı.' });
    }

    const now = nowIso();
    const userId = generateId('usr');
    db.prepare(`
      INSERT INTO users (
        id, username, display_name, email, phone_e164, password_hash,
        role, status, dorm_name, email_verified, phone_verified, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, 'STUDENT', 'ACTIVE', ?, ?, ?, ?, ?)
    `).run(
      userId,
      username.trim(),
      displayName.trim(),
      normEmail,
      normPhone,
      hashPassword(password),
      config.defaultDorm,
      emailVerified,
      phoneVerified,
      now,
      now
    );

    const user = db
      .prepare('SELECT id, username, display_name, role, dorm_name, theme_mode FROM users WHERE id = ?')
      .get(userId);
    const tokens = issueSessionTokens(db, user, deviceId, deviceName);

    return reply.code(201).send({ user, ...tokens });
  });

  // 4. Giriş (Şifre veya PanelTagram tarafından üretilen tek kullanımlık geçici giriş kodu)
  fastify.post('/api/v1/auth/login', async (request, reply) => {
    const { identifier, password, tempCode, deviceId, deviceName } = request.body || {};
    if (!identifier || (!password && !tempCode)) {
      return reply.code(400).send({ error: 'Kullanıcı adı/e-posta ve şifre (veya geçici kod) gereklidir.' });
    }

    const db = getDb();
    const idTrim = String(identifier).trim();
    const user = db
      .prepare('SELECT * FROM users WHERE username = ? OR email = ? OR phone_e164 = ?')
      .get(idTrim, idTrim.toLowerCase(), idTrim);

    if (!user) {
      return reply.code(401).send({ error: 'Kimlik bilgileri hatalı.' });
    }

    if (user.status === 'BANNED' && (!user.ban_until || user.ban_until > nowIso())) {
      return reply.code(403).send({
        error: 'Hesabınız yasaklandı.',
        banReason: user.ban_reason || 'Topluluk kuralları ihlali',
      });
    }

    const deviceBan = checkDeviceOrContactBanned(db, { deviceId });
    if (deviceBan && user.role === 'STUDENT') {
      return reply.code(403).send({ error: `Bu cihaz yasaklandı: ${deviceBan}` });
    }

    let ok = false;
    if (tempCode) {
      if (
        user.temp_login_code_hash &&
        user.temp_login_code_expires &&
        user.temp_login_code_expires > nowIso() &&
        user.temp_login_code_hash === sha256(String(tempCode).trim())
      ) {
        ok = true;
        db.prepare('UPDATE users SET temp_login_code_hash = NULL, temp_login_code_expires = NULL WHERE id = ?')
          .run(user.id);
      }
    } else {
      ok = verifyPassword(password, user.password_hash);
    }

    if (!ok) {
      return reply.code(401).send({ error: 'Kimlik bilgileri hatalı.' });
    }

    const tokens = issueSessionTokens(db, user, deviceId, deviceName);
    return reply.send({
      user: {
        id: user.id,
        username: user.username,
        display_name: user.display_name,
        role: user.role,
        dorm_name: user.dorm_name,
        bio: user.bio,
        theme_mode: user.theme_mode,
      },
      ...tokens,
    });
  });

  // 5. Çıkış
  fastify.post('/api/v1/auth/logout', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    db.prepare('UPDATE user_sessions SET revoked = 1 WHERE id = ?').run(request.sessionId);
    return reply.send({ ok: true });
  });

  // 6. Kendi Profil & Ayarlar (Ayarlar Sayfası)
  fastify.get('/api/v1/users/me', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const u = db
      .prepare('SELECT id, username, display_name, email, phone_e164, role, dorm_name, bio, avatar_url, theme_mode, notif_prefs_json, created_at FROM users WHERE id = ?')
      .get(request.user.id);
    return reply.send({
      ...u,
      notif_prefs: JSON.parse(u.notif_prefs_json || '{}'),
    });
  });

  fastify.patch('/api/v1/users/me/settings', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { displayName, bio, themeMode, notifPrefs, fcmToken, newPassword, currentPassword } = request.body || {};
    const db = getDb();
    const now = nowIso();

    if (bio !== undefined) {
      const mod = moderateText({ text: bio, userId: request.user.id, allowHashtags: false });
      if (mod.action === 'QUARANTINE') {
        return reply.code(422).send({
          error: 'Biyografi topluluk kurallarına aykırı içerik (link, telefon numarası, reklam veya küfür) barındırıyor.',
          reasons: mod.reasons,
        });
      }
      db.prepare('UPDATE users SET bio = ?, updated_at = ? WHERE id = ?').run(String(bio).slice(0, 180), now, request.user.id);
    }

    if (displayName) {
      db.prepare('UPDATE users SET display_name = ?, updated_at = ? WHERE id = ?').run(String(displayName).slice(0, 50), now, request.user.id);
    }
    if (themeMode && ['light', 'dark'].includes(themeMode)) {
      db.prepare('UPDATE users SET theme_mode = ?, updated_at = ? WHERE id = ?').run(themeMode, now, request.user.id);
    }
    if (notifPrefs && typeof notifPrefs === 'object') {
      db.prepare('UPDATE users SET notif_prefs_json = ?, updated_at = ? WHERE id = ?').run(JSON.stringify(notifPrefs), now, request.user.id);
    }
    if (fcmToken !== undefined) {
      db.prepare('UPDATE users SET fcm_token = ?, updated_at = ? WHERE id = ?').run(String(fcmToken), now, request.user.id);
    }
    if (newPassword) {
      if (String(newPassword).length < 8) {
        return reply.code(400).send({ error: 'Yeni şifre en az 8 karakter olmalıdır.' });
      }
      const row = db.prepare('SELECT password_hash FROM users WHERE id = ?').get(request.user.id);
      if (!currentPassword || !verifyPassword(currentPassword, row.password_hash)) {
        return reply.code(400).send({ error: 'Mevcut şifre doğrulanamadı.' });
      }
      db.prepare('UPDATE users SET password_hash = ?, updated_at = ? WHERE id = ?').run(hashPassword(newPassword), now, request.user.id);
    }

    return reply.send({ ok: true });
  });
}

module.exports = authRoutes;
