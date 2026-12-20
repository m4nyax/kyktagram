const { sha256, generateId } = require('../utils/crypto');
const { nowIso, addMinutesIso } = require('../utils/time');

// Aksiyon bazlı hız limitleri (pencere saniye, maks istek)
const ACTION_LIMITS = {
  OTP: { windowSec: 900, max: 5, label: 'Doğrulama kodu' },
  OTP_EMAIL: { windowSec: 900, max: 6, label: 'E-posta doğrulama kodu' },
  STORY: { windowSec: 3600, max: 10, label: 'Hikaye' },
  POST: { windowSec: 300, max: 3, label: 'Post' },
  COMMENT: { windowSec: 60, max: 8, label: 'Yorum' },
  DM: { windowSec: 60, max: 25, label: 'Mesaj' },
  LISTING: { windowSec: 3600, max: 5, label: 'İlan' },
  REPORT: { windowSec: 600, max: 6, label: 'Şikayet' },
  MENU_COMMENT: { windowSec: 3600, max: 4, label: 'Menü yorumu' },
  BLOCK_MSG: { windowSec: 60, max: 15, label: 'Blok kanalı mesajı' },
  LOST_FOUND: { windowSec: 3600, max: 4, label: 'Kayıp-buluntu ilanı' },
  NOTE_EXCHANGE: { windowSec: 3600, max: 5, label: 'Ders notu ilanı' },
  CROWD: { windowSec: 600, max: 4, label: 'Yoğunluk bildirimi' },
  GROUP_ORDER: { windowSec: 1800, max: 4, label: 'Ortak sipariş' },
  CONFESSION: { windowSec: 3600, max: 4, label: 'İtiraf' },
};

function normalizeForHash(text) {
  return String(text || '')
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .replace(/[^\p{L}\p{N}\s]/gu, '')
    .trim();
}

function checkAntiSpam(db, { userId = null, ip = 'unknown', actionType, text = '', contentText = '' }) {
  const now = nowIso();

  // 1. Kullanıcı geçici kısıtlama altında mı?
  if (userId) {
    const u = db.prepare('SELECT restricted_until, role FROM users WHERE id = ?').get(userId);
    if (u && u.role === 'STUDENT' && u.restricted_until && u.restricted_until > now) {
      return {
        allowed: false,
        statusCode: 429,
        code: 'SPAM_RESTRICTED',
        error: 'Aşırı spam nedeniyle hesabınız geçici olarak kısıtlandı. Lütfen daha sonra tekrar deneyin.',
      };
    }
  }

  const rule = ACTION_LIMITS[actionType] || { windowSec: 60, max: 15, label: 'İşlem' };
  const windowStart = new Date(Date.now() - rule.windowSec * 1000).toISOString();

  // 2. Kullanıcı + IP hız limiti kontrolü
  const count = userId
    ? db
        .prepare('SELECT COUNT(*) AS c FROM spam_strikes WHERE user_id = ? AND action_type = ? AND created_at >= ?')
        .get(userId, actionType, windowStart).c
    : db
        .prepare('SELECT COUNT(*) AS c FROM spam_strikes WHERE ip = ? AND action_type = ? AND created_at >= ?')
        .get(ip, actionType, windowStart).c;

  // 3. Aynı/benzer metin tekrarı (flood / duplicate) — son 120 sn
  const norm = normalizeForHash(text || contentText);
  const contentHash = norm.length >= 4 ? sha256(norm) : null;
  let isDuplicate = false;
  if (contentHash && userId) {
    const dupStart = new Date(Date.now() - 120 * 1000).toISOString();
    const dup = db
      .prepare('SELECT id FROM spam_strikes WHERE user_id = ? AND action_type = ? AND content_hash = ? AND created_at >= ? LIMIT 1')
      .get(userId, actionType, contentHash, dupStart);
    if (dup) isDuplicate = true;
  }

  // Kaydı yaz
  db.prepare(
    'INSERT INTO spam_strikes (id, user_id, ip, action_type, content_hash, created_at) VALUES (?, ?, ?, ?, ?, ?)'
  ).run(generateId('spm'), userId, String(ip || 'unknown'), actionType, contentHash, now);

  if (isDuplicate) {
    return handleViolation(db, userId, `${rule.label} tekrarlandı (aynı metni art arda gönderemezsiniz).`);
  }

  if (count >= rule.max) {
    return handleViolation(db, userId, `Çok hızlı ${rule.label.toLowerCase()} gönderiyorsunuz. Lütfen biraz bekleyin.`);
  }

  return { allowed: true };
}

function handleViolation(db, userId, errorMessage) {
  let autoRestricted = false;
  if (userId) {
    const u = db.prepare('SELECT role FROM users WHERE id = ?').get(userId);
    if (u && u.role === 'STUDENT') {
      const tenMinAgo = new Date(Date.now() - 10 * 60 * 1000).toISOString();
      const recentTotal = db
        .prepare('SELECT COUNT(*) AS c FROM spam_strikes WHERE user_id = ? AND created_at >= ?')
        .get(userId, tenMinAgo).c;
      if (recentTotal >= 35) {
        const until = addMinutesIso(30);
        db.prepare('UPDATE users SET restricted_until = ?, updated_at = ? WHERE id = ?').run(until, nowIso(), userId);
        autoRestricted = true;
      }
    }
  }
  return {
    allowed: false,
    statusCode: 429,
    code: autoRestricted ? 'AUTO_RESTRICTED' : 'RATE_LIMITED',
    autoRestricted,
    error: autoRestricted
      ? 'Aşırı spam tespit edildiği için hesabınız 30 dakika geçici kısıtlamaya alındı.'
      : errorMessage,
  };
}

module.exports = { checkAntiSpam, ACTION_LIMITS };
