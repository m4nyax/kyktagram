const crypto = require('crypto');
const { registerDeviceToken, getFcmDiagnostics } = require('../services/fcm');
const PKG_VERSION = require('../../package.json').version || '5.2.0';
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
  sendTelegramText,
} = require('../services/authChannels');
const { moderateText } = require('../moderation/engine');
const { checkAntiSpam } = require('../moderation/antiSpam');
const { processAndSaveAvatar, safeUnlink } = require('../media/processor');
const { emitToAll, emitToAdmins } = require('../services/realtime');
const { notifyAdmins } = require('../services/fcm');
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


function normalizeEmailCanonical(raw) {
  const s = String(raw || '').trim().toLowerCase();
  const at = s.indexOf('@');
  if (at === -1) return s;
  let local = s.slice(0, at);
  let domain = s.slice(at + 1);
  if (domain === 'googlemail.com') domain = 'gmail.com';
  if (domain === 'gmail.com') {
    const plus = local.indexOf('+');
    if (plus !== -1) local = local.slice(0, plus);
    local = local.replace(/\./g, '');
  }
  return `${local}@${domain}`;
}

function normalizePhoneCanonical(raw) {
  const digits = String(raw || '').replace(/\D+/g, '');
  if (!digits) return '';
  if (digits.startsWith('0090') && digits.length >= 14) return '+' + digits.slice(2, 14);
  if (digits.startsWith('90') && digits.length === 12) return '+' + digits;
  if (digits.startsWith('0') && digits.length === 11) return '+90' + digits.slice(1);
  if (digits.length === 10 && digits.startsWith('5')) return '+90' + digits;
  return '+' + digits;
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


function normalizeRoomAndBed({ roomCode, bedNo, blockRoom }) {
  let cleanRoom = String(roomCode || '').trim().toUpperCase().replace(/[^A-Z0-9ÇĞİÖŞÜ\-\/]/g, '').slice(0, 16);
  let cleanBed = String(bedNo || '').trim().replace(/[^1-4]/g, '').slice(0, 1);
  if (!cleanRoom && blockRoom) {
    const raw = String(blockRoom).trim().toUpperCase().replace(/[^A-Z0-9ÇĞİÖŞÜ\s\-\/]/g, '').slice(0, 24);
    const m = raw.match(/^(.+?)\s+([1-4])$/);
    if (m) {
      cleanRoom = m[1].trim().slice(0, 16);
      cleanBed = m[2];
    } else {
      cleanRoom = raw.slice(0, 16);
    }
  }
  const combined = cleanRoom ? (cleanBed ? `${cleanRoom} ${cleanBed}` : cleanRoom) : '';
  return { roomCode: cleanRoom, bedNo: cleanBed, blockRoom: combined };
}

async function authRoutes(fastify) {
  // 0. Uygulama OTA Güncelleme & Genel Yapılandırma
  fastify.get('/api/v1/app/update-config', async (request, reply) => {
    const db = getDb();
    const getVal = (k, def) => {
      const r = db.prepare('SELECT value FROM server_settings WHERE key = ?').get(k);
      return r ? r.value : def;
    };
    return reply.send({
      serverVersion: PKG_VERSION,
      githubRepo: getVal('github_repo', 'm4nyax/kyktagram'),
      minRequiredVersionKyktagram: getVal('min_required_version_kyktagram', '1.0.0'),
      minRequiredVersionPaneltagram: getVal('min_required_version_paneltagram', '1.0.0'),
      maintenanceMode: getVal('maintenance_mode', 'false') === 'true',
      maintenanceMessage: getVal('maintenance_message', ''),
    });
  });

  // 1. Seçenek B (0 TL): Telegram request_contact doğrulama oturumu başlat (sıkı hız limiti)
  const tgOtpStartLimit = { config: { rateLimit: { max: config.nodeEnv === 'test' ? 500 : 6, timeWindow: '5 minutes' } } };
  const tgOtpStatusLimit = { config: { rateLimit: { max: config.nodeEnv === 'test' ? 1000 : 40, timeWindow: '1 minute' } } };
  const emailOtpLimit = { config: { rateLimit: { max: config.nodeEnv === 'test' ? 500 : 4, timeWindow: '10 minutes' } } };
  const registerLimit = { config: { rateLimit: { max: config.nodeEnv === 'test' ? 500 : 6, timeWindow: '15 minutes' } } };

  fastify.post('/api/v1/auth/otp/telegram/start', tgOtpStartLimit, async (request, reply) => {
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

  // Telegram Bot Webhook (request_contact + /adminbagla desteği)
  fastify.post('/api/v1/auth/otp/telegram/webhook', async (request, reply) => {
    const webhookSecret = (config.auth && config.auth.telegramWebhookSecret) || '';
    if (webhookSecret) {
      const incoming = String(request.headers['x-telegram-bot-api-secret-token'] || '');
      const a = Buffer.from(incoming);
      const b = Buffer.from(webhookSecret);
      if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) {
        return reply.code(403).send({ error: 'Geçersiz Telegram webhook imzası.' });
      }
    } else if (config.nodeEnv === 'production') {
      return reply.code(403).send({ error: 'TELEGRAM_WEBHOOK_SECRET yapılandırılmadan webhook kabul edilmez.' });
    }

    const db = getDb();
    const parsed = parseTelegramContactUpdate(request.body);
    if (!parsed) return reply.send({ ok: true });

    if (parsed.kind === 'ADMIN_BIND') {
      const bindSecret = (config.auth && config.auth.telegramAdminBindSecret) || '';
      if (bindSecret) {
        const a = Buffer.from(String(parsed.bindSecret || ''));
        const b = Buffer.from(bindSecret);
        if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) {
          await sendTelegramText(parsed.chatId, 'Yetkisiz yönetici bağlama kodu.');
          return reply.send({ ok: true });
        }
      } else if (config.nodeEnv === 'production') {
        await sendTelegramText(parsed.chatId, 'TELEGRAM_ADMIN_BIND_SECRET .env içinde tanımlı değil.');
        return reply.send({ ok: true });
      }
      db.prepare('INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)')
        .run('admin_telegram_chat_id', parsed.chatId, nowIso());
      await sendTelegramText(
        parsed.chatId,
        '✅ <b>PanelTagram Yönetici Bildirimleri Bağlandı!</b>\nHer gece 04:00 (TR) sunucu sağlık ve yedekleme özeti bu sohbete otomatik gönderilecektir.',
        { parseMode: 'HTML' }
      );
      return reply.send({ ok: true });
    }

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
        await sendTelegramText(
          parsed.chatId,
          '✅ <b>Telefon numaranız doğrulandı!</b>\nŞimdi KYKTagram uygulamasına dönüp "Doğrulamayı Kontrol Et" butonuna basabilirsiniz.'
        );
      }
      return reply.send({ ok: true });
    }
    return reply.send({ ok: true });
  });

  // Telegram doğrulama durumu sorgula
  fastify.get('/api/v1/auth/otp/telegram/status/:sessionToken', tgOtpStatusLimit, async (request, reply) => {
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

  // 2. Seçenek B (0 TL): Gmail SMTP E-posta OTP gönder (15 dk geçerli + 45 sn cooldown + anti-spam + hız limiti)
  fastify.post('/api/v1/auth/otp/email/send', emailOtpLimit, async (request, reply) => {
    const { email } = request.body || {};
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return reply.code(400).send({ error: 'Geçerli bir e-posta adresi girin.' });
    }
    const db = getDb();
    const normalized = email.trim().toLowerCase();
    const canonEmailOtp = normalizeEmailCanonical(normalized);
    const existingEmailUser = getDb().prepare("SELECT id FROM users WHERE LOWER(email) = LOWER(?) OR (canonical_email != '' AND canonical_email = ?) LIMIT 1").get(normalized, canonEmailOtp);
    if (existingEmailUser) {
      return reply.code(409).send({ error: 'Bu e-posta adresiyle zaten kayıtlı bir hesap var. İkinci hesap açılamaz.' });
    }

    // Anti-spam kontrolü
    const spam = await checkAntiSpam(db, {
      userId: null,
      ip: request.ip,
      actionType: 'OTP_EMAIL',
    });
    if (!spam.allowed) {
      return reply.code(429).send({ error: spam.error, retryAfterSeconds: spam.retryAfterSeconds });
    }

    // 45 saniye yeniden gönderim bekleme süresi (production'da)
    const recent = db.prepare(`
      SELECT created_at FROM otp_verifications
      WHERE channel = 'EMAIL_OTP' AND target = ?
      ORDER BY created_at DESC LIMIT 1
    `).get(normalized);
    if (recent && config.nodeEnv === 'production') {
      const elapsedSec = Math.floor((Date.now() - Date.parse(recent.created_at)) / 1000);
      if (elapsedSec < 45) {
        return reply.code(429).send({
          error: `Yeni kod istemek için ${45 - elapsedSec} saniye bekleyin.`,
          cooldownSeconds: 45 - elapsedSec,
        });
      }
    }

    const code = randomCode(6);
    const id = generateId('otp');
    const expiresAt = addMinutesIso(15);

    db.prepare(`
      INSERT INTO otp_verifications (id, channel, target, code_hash, verified, attempts, expires_at, created_at)
      VALUES (?, 'EMAIL_OTP', ?, ?, 0, 0, ?, ?)
    `).run(id, normalized, sha256(code), expiresAt, nowIso());

    const mailRes = await sendEmailOtp({ to: normalized, code });
    return reply.send({
      sent: true,
      mode: mailRes.mode,
      expiresInSeconds: 900,
      cooldownSeconds: 45,
      serverTime: nowIso(),
      ...(config.nodeEnv !== 'production' && mailRes.previewCode ? { devPreviewCode: mailRes.previewCode } : {}),
    });
  });

  // 3. Kayıt Ol (Telefon + E-posta zorunlu, gizli tutulur + hız limiti)
  fastify.post('/api/v1/auth/register', registerLimit, async (request, reply) => {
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
      blockRoom = '',
      roomCode = '',
      bedNo = '',
      termsAccepted = false,
      kvkkAccepted = false,
      legalVersion = '2026-12-18-v1',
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
    const canonEmail = normalizeEmailCanonical(normEmail);
    const normPhone = normalizePhoneCanonical(phoneE164) || phoneE164.trim();
    const canonPhone = normalizePhoneCanonical(phoneE164);

    const banReason = checkDeviceOrContactBanned(db, { phoneE164: normPhone, email: normEmail, deviceId });
    if (banReason) {
      return reply.code(403).send({ error: `Kayıt engellendi: ${banReason}` });
    }

    // P0.2: E-posta OTP doğrulaması (son 2 aktif kod kabul edilir + 1 dk saat toleransı)
    let emailVerified = 0;
    if (emailOtpCode) {
      const toleranceIso = new Date(Date.now() - 60 * 1000).toISOString();
      const recentOtps = db
        .prepare(`
          SELECT id, code_hash, expires_at FROM otp_verifications
          WHERE channel = 'EMAIL_OTP' AND target = ? AND verified = 0
          ORDER BY created_at DESC LIMIT 2
        `)
        .all(normEmail);
      const inputHash = sha256(String(emailOtpCode).trim());
      const matched = recentOtps.find((o) => o.code_hash === inputHash && o.expires_at >= toleranceIso);
      if (!matched) {
        return reply.code(400).send({ error: 'E-posta doğrulama kodu geçersiz veya 15 dakikalık süresi dolmuş.' });
      }
      db.prepare('UPDATE otp_verifications SET verified = 1 WHERE id = ?').run(matched.id);
      emailVerified = 1;
    }

    // Telegram telefon doğrulaması
    let phoneVerified = 0;
    let verifiedTgOtpId = null;
    if (telegramSessionToken) {
      const tg = db
        .prepare("SELECT id, verified, verified_phone_e164, expires_at FROM otp_verifications WHERE channel = 'TELEGRAM_PHONE' AND session_token = ?")
        .get(telegramSessionToken);
      if (!tg || tg.verified !== 1 || tg.verified_phone_e164 !== normPhone || (tg.expires_at && tg.expires_at < nowIso())) {
        return reply.code(400).send({ error: 'Telegram telefon doğrulaması tamamlanmadı, süresi doldu veya numara eşleşmiyor.' });
      }
      phoneVerified = 1;
      verifiedTgOtpId = tg.id;
    }

    if (config.nodeEnv === 'production' && (!emailVerified || !phoneVerified)) {
      return reply.code(400).send({ error: 'Üretim modunda hem Telegram telefon hem de e-posta OTP doğrulaması zorunludur.' });
    }

    const exists = db
      .prepare(`
        SELECT id, username, email, phone_e164, canonical_email, canonical_phone
        FROM users
        WHERE LOWER(username) = LOWER(?)
           OR LOWER(email) = LOWER(?)
           OR (canonical_email != '' AND canonical_email = ?)
           OR phone_e164 = ?
           OR (canonical_phone != '' AND canonical_phone = ?)
        LIMIT 1
      `)
      .get(username.trim(), normEmail, canonEmail, normPhone, canonPhone);
    if (exists) {
      let msg = 'Bu kullanıcı adı, e-posta veya telefon numarası zaten kayıtlı. İkinci hesap açılamaz.';
      if (exists.email && (exists.email.toLowerCase() === normEmail || exists.canonical_email === canonEmail)) {
        msg = 'Bu e-posta adresiyle zaten kayıtlı bir hesap var. Aynı e-posta ile ikinci hesap açılamaz.';
      } else if (exists.phone_e164 === normPhone || exists.canonical_phone === canonPhone) {
        msg = 'Bu telefon numarasıyla zaten kayıtlı bir hesap var. Aynı numara ile ikinci hesap açılamaz.';
      }
      return reply.code(409).send({ error: msg, code: 'DUPLICATE_ACCOUNT' });
    }

    const reqApprovalRow = db.prepare("SELECT value FROM server_settings WHERE key = 'require_admin_approval_for_signup'").get();
    const requireApproval = Boolean(reqApprovalRow && reqApprovalRow.value === 'true');
    const approvalStatus = requireApproval ? 'PENDING' : 'APPROVED';
    const rb = normalizeRoomAndBed({ roomCode, bedNo, blockRoom });
    if (!rb.roomCode || !rb.bedNo) {
      return reply.code(400).send({ error: 'Oda numarası (örn: A-415) ve yatak numarası (1-4 arası) zorunludur.' });
    }
    const cleanBlockRoom = rb.blockRoom;

    const now = nowIso();
    const userId = generateId('usr');
    const acceptedAt = (termsAccepted && kvkkAccepted) ? now : null;
    db.prepare(`
      INSERT INTO users (
        id, username, display_name, email, phone_e164, password_hash,
        role, status, approval_status, dorm_name, block_room, email_verified, phone_verified,
        terms_accepted_at, terms_version, kvkk_accepted_at, kvkk_version, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, 'STUDENT', 'ACTIVE', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      userId,
      username.trim(),
      displayName.trim(),
      normEmail,
      normPhone,
      hashPassword(password),
      approvalStatus,
      config.defaultDorm,
      cleanBlockRoom,
      emailVerified,
      phoneVerified,
      acceptedAt,
      acceptedAt ? String(legalVersion).slice(0, 40) : '',
      acceptedAt,
      acceptedAt ? String(legalVersion).slice(0, 40) : '',
      now,
      now
    );

    db.prepare('UPDATE users SET canonical_email = ?, canonical_phone = ?, room_code = ?, bed_no = ? WHERE id = ?').run(canonEmail, canonPhone, rb.roomCode, rb.bedNo, userId);

    const user = db
      .prepare('SELECT id, username, display_name, role, custom_badge, staff_role, dorm_name, block_room, room_code, bed_no, approval_status, avatar_url, theme_mode FROM users WHERE id = ?')
      .get(userId);

    if (requireApproval) {
      emitToAdmins({ type: 'ADMIN_QUEUE_UPDATED', entityType: 'USER_SIGNUP', entityId: userId });
      await notifyAdmins(db, {
        title: 'Yeni Üye Onay Bekliyor',
        body: `@${user.username} (${user.display_name}) kayıt oldu. PanelTagram'dan onay bekliyor.`,
        entityType: 'USER_SIGNUP',
        entityId: userId,
      }).catch(() => {});
      return reply.code(201).send({
        pendingApproval: true,
        message: 'Kaydınız alındı. Yurt yöneticisi (PanelTagram) onayladıktan sonra giriş yapabilirsiniz.',
        user,
      });
    }

    if (verifiedTgOtpId) {
      db.prepare('DELETE FROM otp_verifications WHERE id = ?').run(verifiedTgOtpId);
    }
    const tokens = issueSessionTokens(db, user, deviceId, deviceName);
    return reply.code(201).send({ user, ...tokens });
  });

  // 4. Giriş
  const loginRateLimit = { config: { rateLimit: { max: config.nodeEnv === 'test' ? 1000 : 15, timeWindow: '5 minutes' } } };
  fastify.post('/api/v1/auth/login', loginRateLimit, async (request, reply) => {
    const { identifier, password, tempCode, deviceId, deviceName } = request.body || {};
    if (!identifier || (!password && !tempCode)) {
      return reply.code(400).send({ error: 'Kullanıcı adı/e-posta ve şifre (veya geçici kod) gereklidir.' });
    }

    const db = getDb();
    const idTrim = String(identifier).trim();
    const user = db
      .prepare(`
        SELECT id, username, display_name, email, phone_e164, password_hash, role, staff_role, status,
               ban_until, ban_reason, restricted_until, dorm_name, block_room, room_code, bed_no,
               bio, avatar_url, custom_badge, email_verified, phone_verified, approval_status,
               theme_mode, notif_prefs_json, temp_login_code_hash, temp_login_code_expires,
               warning_count, terms_accepted_at, terms_version, kvkk_accepted_at, kvkk_version, created_at
        FROM users WHERE username = ? OR email = ? OR phone_e164 = ?
      `)
      .get(idTrim, idTrim.toLowerCase(), idTrim);

    if (!user) {
      return reply.code(401).send({ error: 'Kimlik bilgileri hatalı.' });
    }

    if (user.status === 'SUSPENDED') {
      return reply.code(403).send({
        error: 'Hesabınız geçici olarak askıya alınmıştır.',
        banReason: user.ban_reason || 'Hesap askıya alındı',
      });
    }

    if (user.status === 'BANNED' && (!user.ban_until || user.ban_until > nowIso())) {
      return reply.code(403).send({
        error: 'Hesabınız yasaklandı.',
        banReason: user.ban_reason || 'Topluluk kuralları ihlali',
      });
    }

    if (user.role === 'STUDENT' && user.approval_status === 'PENDING') {
      return reply.code(403).send({
        error: 'Hesabınız henüz yönetici (PanelTagram) tarafından onaylanmadı. Onaylandıktan sonra giriş yapabilirsiniz.',
        code: 'PENDING_ADMIN_APPROVAL',
      });
    }
    if (user.role === 'STUDENT' && user.approval_status === 'REJECTED') {
      return reply.code(403).send({
        error: 'Üyelik başvurunuz yönetici tarafından reddedildi.',
        code: 'SIGNUP_REJECTED',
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
      if (['SUPER_ADMIN', 'MODERATOR', 'DORM_ADMIN', 'STAFF', 'PERSONEL'].includes(user.role)) {
        try {
          db.prepare(`
            INSERT INTO admin_audit_logs (id, admin_id, action, target_type, target_id, details_json, created_at)
            VALUES (?, ?, 'PRIVILEGED_LOGIN_FAILED', 'USER', ?, ?, ?)
          `).run(
            generateId('aud'),
            user.id,
            user.id,
            JSON.stringify({ username: user.username, role: user.role, ip: request.ip }),
            nowIso()
          );
        } catch (_) {}
      }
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
        block_room: user.block_room || '',
        bio: user.bio,
        avatar_url: user.avatar_url,
        theme_mode: user.theme_mode,
      },
      ...tokens,
    });
  });

  // 4b. Oturum Yenileme (Refresh Token Rotation — 2 saatlik access token otomatik yenileme)
  fastify.post('/api/v1/auth/refresh', loginRateLimit, async (request, reply) => {
    const rawRefresh = String((request.body && request.body.refreshToken) || '').trim();
    if (!rawRefresh || rawRefresh.length < 16) {
      return reply.code(400).send({ error: 'Geçerli bir refreshToken gereklidir.' });
    }
    const db = getDb();
    const hash = sha256(rawRefresh);
    const now = nowIso();
    const session = db
      .prepare('SELECT id, user_id, revoked, expires_at FROM user_sessions WHERE refresh_token_hash = ?')
      .get(hash);
    if (!session || session.revoked === 1 || session.expires_at < now) {
      return reply.code(401).send({ error: 'Oturum yenileme belirteci geçersiz veya süresi dolmuş.' });
    }
    const user = db
      .prepare('SELECT id, role, status, ban_until, approval_status FROM users WHERE id = ?')
      .get(session.user_id);
    if (!user || user.status === 'SUSPENDED' || (user.status === 'BANNED' && (!user.ban_until || user.ban_until > now))) {
      db.prepare('UPDATE user_sessions SET revoked = 1 WHERE id = ?').run(session.id);
      return reply.code(403).send({ error: 'Hesabınız aktif değil.' });
    }
    const nextRefreshRaw = randomToken(32);
    const nextRefreshHash = sha256(nextRefreshRaw);
    const nextExpiresAt = addDaysIso(30);
    db.prepare('UPDATE user_sessions SET refresh_token_hash = ?, expires_at = ? WHERE id = ?')
      .run(nextRefreshHash, nextExpiresAt, session.id);

    const accessToken = jwt.sign(
      { sub: user.id, sid: session.id, role: user.role },
      config.jwtAccessSecret,
      { expiresIn: config.jwtAccessExpires }
    );
    return reply.send({ accessToken, refreshToken: nextRefreshRaw, sessionId: session.id });
  });

  // 5. Çıkış
  fastify.post('/api/v1/auth/logout', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    db.prepare('UPDATE user_sessions SET revoked = 1 WHERE id = ?').run(request.sessionId);
    return reply.send({ ok: true });
  });

  // 6. Kendi Profil & Ayarlar
  fastify.get('/api/v1/users/me', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const u = db
      .prepare('SELECT id, username, display_name, email, phone_e164, role, custom_badge, staff_role, dorm_name, block_room, approval_status, bio, avatar_url, theme_mode, notif_prefs_json, warning_count, restricted_until, created_at FROM users WHERE id = ?')
      .get(request.user.id);
    return reply.send({
      ...u,
      notif_prefs: JSON.parse(u.notif_prefs_json || '{}'),
    });
  });

  // P1.3: Profil Fotoğrafı Yükleme (400x400 agresif sıkıştırma + eski avatar otomatik silinir)
  fastify.post('/api/v1/users/me/avatar', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    if (!request.isMultipart()) {
      return reply.code(400).send({ error: 'Profil fotoğrafı için görsel yüklemelisiniz.' });
    }
    let buf = null;
    for await (const part of request.parts()) {
      if (part.type === 'file' && !buf) {
        buf = await part.toBuffer();
      }
    }
    if (!buf) return reply.code(400).send({ error: 'Fotoğraf dosyası bulunamadı.' });

    const current = db.prepare('SELECT avatar_path FROM users WHERE id = ?').get(request.user.id);
    let saved;
    try {
      saved = await processAndSaveAvatar({ buffer: buf, db });
    } catch (err) {
      return reply.code(err.statusCode || 400).send({ error: err.message });
    }

    const now = nowIso();
    db.prepare('UPDATE users SET avatar_url = ?, avatar_path = ?, updated_at = ? WHERE id = ?')
      .run(saved.url, saved.filePath, now, request.user.id);

    // Eski avatar dosyasını diskten sil (eski telefon depolaması korunur)
    if (current && current.avatar_path && current.avatar_path !== saved.filePath) {
      safeUnlink(current.avatar_path);
    }

    emitToAll({ type: 'PROFILE_UPDATED', userId: request.user.id, avatarUrl: saved.url });
    return reply.send({ ok: true, avatarUrl: saved.url, sizeBytes: saved.sizeBytes });
  });

  fastify.delete('/api/v1/users/me/avatar', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const current = db.prepare('SELECT avatar_path FROM users WHERE id = ?').get(request.user.id);
    if (current && current.avatar_path) safeUnlink(current.avatar_path);
    db.prepare('UPDATE users SET avatar_url = NULL, avatar_path = NULL, updated_at = ? WHERE id = ?')
      .run(nowIso(), request.user.id);
    emitToAll({ type: 'PROFILE_UPDATED', userId: request.user.id, avatarUrl: null });
    return reply.send({ ok: true });
  });

  fastify.patch('/api/v1/users/me/settings', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { displayName, bio, blockRoom, roomCode, bedNo, themeMode, notifPrefs, fcmToken, newPassword, currentPassword } = request.body || {};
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

    if (roomCode !== undefined || bedNo !== undefined || blockRoom !== undefined) {
      const rb = normalizeRoomAndBed({ roomCode, bedNo, blockRoom });
      if (!rb.roomCode || !rb.bedNo) {
        return reply.code(400).send({ error: 'Oda numarası (örn: A-415) ve yatak numarası (1-4) zorunludur.' });
      }
      db.prepare('UPDATE users SET block_room = ?, room_code = ?, bed_no = ?, updated_at = ? WHERE id = ?')
        .run(rb.blockRoom, rb.roomCode, rb.bedNo, now, request.user.id);
    }
    if (displayName) {
      db.prepare('UPDATE users SET display_name = ?, updated_at = ? WHERE id = ?').run(String(displayName).slice(0, 50), now, request.user.id);
    }
    if (themeMode && ['light', 'dark', 'system'].includes(themeMode)) {
      db.prepare('UPDATE users SET theme_mode = ?, updated_at = ? WHERE id = ?').run(themeMode, now, request.user.id);
    }
    if (notifPrefs && typeof notifPrefs === 'object') {
      const curRow = db.prepare('SELECT notif_prefs_json FROM users WHERE id = ?').get(request.user.id);
      const merged = {
        likes: true,
        comments: true,
        gel: true,
        listings: true,
        dm: true,
        menu: true,
        announcements: true,
        ...(curRow ? JSON.parse(curRow.notif_prefs_json || '{}') : {}),
        ...notifPrefs,
      };
      db.prepare('UPDATE users SET notif_prefs_json = ?, updated_at = ? WHERE id = ?').run(JSON.stringify(merged), now, request.user.id);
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

  // P0: FCM Cihaz Token Kaydı (Giriş / Açılış / onTokenRefresh)
  fastify.post('/api/v1/notifications/register-token', async (request, reply) => {
    const authHeader = request.headers.authorization || '';
    const bearer = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : '';
    if (!bearer) return reply.code(401).send({ error: 'Oturum gerekli (Bearer token eksik).' });
    let actorId = null;
    let actorRole = 'STUDENT';
    const db = getDb();
    try {
      const jwt = require('jsonwebtoken');
      const payload = jwt.verify(bearer, config.jwtAccessSecret);
      const tokType = payload.typ || payload.type;
      if (tokType === 'LAUNDRY_STAFF') {
        const st = db.prepare('SELECT id, is_active FROM laundry_staff WHERE id = ?').get(payload.sub);
        if (!st || st.is_active !== 1) return reply.code(401).send({ error: 'Görevli oturumu geçersiz.' });
        actorId = st.id;
        actorRole = 'LAUNDRY_STAFF';
      } else {
        const u = db.prepare("SELECT id, role, staff_role, status FROM users WHERE id = ? AND status = 'ACTIVE'").get(payload.sub);
        if (!u) return reply.code(401).send({ error: 'Kullanıcı bulunamadı.' });
        actorId = u.id;
        actorRole = tokType === 'DORM_ADMIN' ? 'DORM_ADMIN' : (u.role || 'STUDENT');
      }
    } catch (_) {
      return reply.code(401).send({ error: 'Geçersiz veya süresi dolmuş oturum.' });
    }
    const { token, appName = 'kyktagram', platform = 'android' } = request.body || {};
    if (!token || String(token).trim().length < 16) {
      return reply.code(400).send({ error: 'Geçerli bir FCM cihaz tokenı zorunludur.' });
    }
    const res = registerDeviceToken(db, {
      userId: actorId,
      role: actorRole,
      appName: String(appName || 'kyktagram').slice(0, 32),
      token: String(token).trim(),
      platform: String(platform || 'android').slice(0, 16),
    });
    return reply.send(res);
  });

  fastify.get('/api/v1/notifications/diagnostics', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    return reply.send(getFcmDiagnostics(db, request.user.id));
  });

}

module.exports = authRoutes;
