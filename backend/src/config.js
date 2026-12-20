const path = require('path');
require('dotenv').config({ path: path.resolve(__dirname, '..', '.env') });

const DATA_DIR = path.resolve(__dirname, '..', process.env.DATA_DIR || './data');
const MEDIA_DIR = path.resolve(__dirname, '..', process.env.MEDIA_DIR || './data/media');
const BACKUP_DIR = path.resolve(__dirname, '..', process.env.BACKUP_DIR || './data/backups');

module.exports = {
  port: Number(process.env.PORT || 3000),
  host: process.env.HOST || '0.0.0.0',
  nodeEnv: process.env.NODE_ENV || 'development',
  jwtAccessSecret: process.env.JWT_ACCESS_SECRET || 'dev_kyktagram_access_secret_change_in_prod_48chars',
  jwtRefreshSecret: process.env.JWT_REFRESH_SECRET || 'dev_kyktagram_refresh_secret_change_in_prod_48chars',
  jwtAccessExpires: process.env.JWT_ACCESS_EXPIRES || '2h',
  jwtRefreshExpires: process.env.JWT_REFRESH_EXPIRES || '30d',
  defaultDorm: process.env.DEFAULT_DORM || 'Ahmet Bican Erkek KYK',
  studioEmail: 'sayinenes66123@gmail.com',
  bootstrapAdmin: {
    username: process.env.BOOTSTRAP_ADMIN_USERNAME || 'salyayonetici',
    email: process.env.BOOTSTRAP_ADMIN_EMAIL || 'sayinenes66123@gmail.com',
    phone: process.env.BOOTSTRAP_ADMIN_PHONE || '+905000000000',
    password: process.env.BOOTSTRAP_ADMIN_PASSWORD || 'Degistir!Admin2026',
  },
  bootstrapLaundryStaff: {
    username: process.env.BOOTSTRAP_LAUNDRY_STAFF_USERNAME || 'camasir1',
    displayName: process.env.BOOTSTRAP_LAUNDRY_STAFF_NAME || 'Çamaşırhane Görevlisi',
    password: process.env.BOOTSTRAP_LAUNDRY_STAFF_PASSWORD || 'SalyaCamasir2026!',
  },
  qrHmacSecret: process.env.QR_HMAC_SECRET || process.env.JWT_ACCESS_SECRET || 'dev_kyktagram_qr_secret_change_in_prod',
  mediaSignSecret: process.env.MEDIA_SIGN_SECRET || process.env.JWT_ACCESS_SECRET || 'dev_kyktagram_media_secret_change_in_prod',
  requireSignedMedia: process.env.REQUIRE_SIGNED_MEDIA === 'true',
  backupEncryptionKey: process.env.BACKUP_ENCRYPTION_KEY || '',
  allowedCorsOrigins: (process.env.ALLOWED_CORS_ORIGINS || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean),
  paths: {
    dataDir: DATA_DIR,
    dbPath: path.join(DATA_DIR, 'kyktagram.db'),
    mediaDir: MEDIA_DIR,
    backupDir: BACKUP_DIR,
    publicStudioDir: path.resolve(__dirname, '..', 'public', 'studio'),
  },
  storage: {
    quotaGb: Number(process.env.STORAGE_QUOTA_GB || 45),
    warnPercent: Number(process.env.DISK_WARN_PERCENT || 75),
    aggressivePercent: Number(process.env.DISK_AGGRESSIVE_PERCENT || 85),
    criticalPercent: Number(process.env.DISK_CRITICAL_PERCENT || 92),
    maxImageBytes: 8 * 1024 * 1024, // 8 MB ham yükleme tavanı (sıkıştırma öncesi)
    targetWebpQuality: 78,
    aggressiveWebpQuality: 68,
    maxDimensionPx: 1080,
    thumbDimensionPx: 360,
  },
  auth: {
    telegramBotToken: process.env.TELEGRAM_BOT_TOKEN || '',
    telegramBotUsername: process.env.TELEGRAM_BOT_USERNAME || 'KYKTagramAuthBot',
    telegramWebhookSecret: process.env.TELEGRAM_WEBHOOK_SECRET || '',
    telegramAdminBindSecret: process.env.TELEGRAM_ADMIN_BIND_SECRET || '',
    gmailUser: process.env.GMAIL_SMTP_USER || '',
    gmailAppPassword: process.env.GMAIL_SMTP_APP_PASSWORD || '',
  },
  fcm: {
    serviceAccountPath: process.env.FCM_SERVICE_ACCOUNT_PATH
      ? path.resolve(__dirname, '..', process.env.FCM_SERVICE_ACCOUNT_PATH)
      : '',
  },
  publicBaseUrl: process.env.PUBLIC_BASE_URL || 'http://127.0.0.1:3000',
};

// Üretim ortamında varsayılan veya zayıf geliştirici anahtarlarıyla başlama koruması (v5.2.1 Fail-Closed)
if (
  module.exports.nodeEnv === 'production' &&
  process.env.ALLOW_INSECURE_DEFAULTS !== 'true'
) {
  const problems = [];
  const isWeakSecret = (val) =>
    !val ||
    val.length < 32 ||
    val.includes('dev_kyktagram') ||
    val.includes('CHANGE_ME_');

  if (isWeakSecret(module.exports.jwtAccessSecret)) {
    problems.push('JWT_ACCESS_SECRET eksik, 32 karakterden kısa veya varsayılan değerde.');
  }
  if (isWeakSecret(module.exports.jwtRefreshSecret)) {
    problems.push('JWT_REFRESH_SECRET eksik, 32 karakterden kısa veya varsayılan değerde.');
  }
  if (isWeakSecret(module.exports.qrHmacSecret)) {
    problems.push('QR_HMAC_SECRET eksik, 32 karakterden kısa veya varsayılan değerde.');
  }
  if (
    module.exports.bootstrapAdmin.password === 'Degistir!Admin2026' ||
    module.exports.bootstrapAdmin.password.includes('CHANGE_ME_')
  ) {
    problems.push('BOOTSTRAP_ADMIN_PASSWORD varsayılan değerde.');
  }
  if (
    module.exports.bootstrapLaundryStaff.password === 'SalyaCamasir2026!' ||
    module.exports.bootstrapLaundryStaff.password.includes('CHANGE_ME_')
  ) {
    problems.push('BOOTSTRAP_LAUNDRY_STAFF_PASSWORD varsayılan değerde.');
  }
  if (problems.length > 0) {
    throw new Error(
      `[GÜVENLİK ENGELİ] Üretim ortamı güvensiz anahtarlarla başlatılamaz:\n- ${problems.join('\n- ')}\n` +
      'Çözüm: backend/.env dosyasında güçlü rastgele anahtarlar tanımlayın (veya yalnızca geçici geçiş için ALLOW_INSECURE_DEFAULTS=true kullanın).'
    );
  }
}
