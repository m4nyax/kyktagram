const fs = require('fs');
const path = require('path');
const Database = require('better-sqlite3');
const config = require('../config');
const { hashPassword, generateId } = require('../utils/crypto');
const { nowIso, getTurkeyDateKey } = require('../utils/time');

let dbInstance = null;

const SCHEMA_SQL = `
PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;
PRAGMA foreign_keys = ON;
PRAGMA busy_timeout = 5000;
PRAGMA cache_size = -16000;
PRAGMA temp_store = MEMORY;

CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  username TEXT NOT NULL UNIQUE COLLATE NOCASE,
  display_name TEXT NOT NULL,
  email TEXT NOT NULL UNIQUE COLLATE NOCASE,
  phone_e164 TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  role TEXT NOT NULL DEFAULT 'STUDENT' CHECK (role IN ('STUDENT', 'MODERATOR', 'SUPER_ADMIN')),
  status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'SUSPENDED', 'BANNED')),
  ban_reason TEXT,
  ban_until TEXT,
  dorm_name TEXT NOT NULL DEFAULT 'Ahmet Bican Erkek KYK',
  bio TEXT DEFAULT '',
  avatar_url TEXT,
  email_verified INTEGER NOT NULL DEFAULT 0,
  phone_verified INTEGER NOT NULL DEFAULT 0,
  telegram_chat_id TEXT,
  fcm_token TEXT,
  notif_prefs_json TEXT NOT NULL DEFAULT '{"likes":true,"comments":true,"gel":true,"listings":true,"dm":true,"announcements":true}',
  theme_mode TEXT NOT NULL DEFAULT 'dark' CHECK (theme_mode IN ('light', 'dark')),
  temp_login_code_hash TEXT,
  temp_login_code_expires TEXT,
  warning_count INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS user_sessions (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  refresh_token_hash TEXT NOT NULL UNIQUE,
  device_id TEXT NOT NULL,
  device_name TEXT,
  revoked INTEGER NOT NULL DEFAULT 0,
  expires_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS otp_verifications (
  id TEXT PRIMARY KEY,
  channel TEXT NOT NULL CHECK (channel IN ('TELEGRAM_PHONE', 'EMAIL_OTP', 'PASSWORD_RESET')),
  target TEXT NOT NULL,
  code_hash TEXT NOT NULL,
  session_token TEXT UNIQUE,
  verified INTEGER NOT NULL DEFAULT 0,
  attempts INTEGER NOT NULL DEFAULT 0,
  verified_phone_e164 TEXT,
  expires_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS device_bans (
  id TEXT PRIMARY KEY,
  ban_type TEXT NOT NULL CHECK (ban_type IN ('PHONE', 'EMAIL', 'DEVICE')),
  identifier_hash TEXT NOT NULL,
  reason TEXT NOT NULL,
  banned_by TEXT REFERENCES users(id),
  expires_at TEXT,
  created_at TEXT NOT NULL,
  UNIQUE(ban_type, identifier_hash)
);

CREATE TABLE IF NOT EXISTS posts (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  caption TEXT NOT NULL DEFAULT '',
  hashtags TEXT NOT NULL DEFAULT '',
  post_date_tr TEXT NOT NULL,
  moderation_status TEXT NOT NULL DEFAULT 'PUBLISHED' CHECK (moderation_status IN ('PUBLISHED', 'PENDING_MODERATION', 'APPROVED', 'REJECTED', 'DELETED_BY_USER', 'REMOVED_BY_ADMIN')),
  risk_score REAL NOT NULL DEFAULT 0,
  risk_reasons_json TEXT DEFAULT '[]',
  likes_count INTEGER NOT NULL DEFAULT 0,
  comments_count INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_posts_daily_limit
  ON posts(user_id, post_date_tr)
  WHERE moderation_status NOT IN ('REJECTED', 'DELETED_BY_USER');

CREATE INDEX IF NOT EXISTS idx_posts_feed ON posts(moderation_status, created_at DESC);

CREATE TABLE IF NOT EXISTS post_media (
  id TEXT PRIMARY KEY,
  post_id TEXT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  file_path TEXT NOT NULL,
  thumb_path TEXT NOT NULL,
  url TEXT NOT NULL,
  thumb_url TEXT NOT NULL,
  size_bytes INTEGER NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS post_likes (
  post_id TEXT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS post_comments (
  id TEXT PRIMARY KEY,
  post_id TEXT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  body TEXT NOT NULL,
  moderation_status TEXT NOT NULL DEFAULT 'PUBLISHED' CHECK (moderation_status IN ('PUBLISHED', 'PENDING_MODERATION', 'APPROVED', 'REJECTED', 'DELETED_BY_USER', 'REMOVED_BY_ADMIN')),
  risk_score REAL NOT NULL DEFAULT 0,
  risk_reasons_json TEXT DEFAULT '[]',
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_comments_post ON post_comments(post_id, moderation_status, created_at ASC);

CREATE TABLE IF NOT EXISTS post_saves (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  post_id TEXT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (user_id, post_id)
);

CREATE TABLE IF NOT EXISTS stories (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  caption TEXT DEFAULT '',
  file_path TEXT NOT NULL,
  url TEXT NOT NULL,
  size_bytes INTEGER NOT NULL,
  moderation_status TEXT NOT NULL DEFAULT 'PUBLISHED' CHECK (moderation_status IN ('PUBLISHED', 'PENDING_MODERATION', 'APPROVED', 'REJECTED', 'DELETED_BY_USER', 'REMOVED_BY_ADMIN')),
  expires_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_stories_active ON stories(moderation_status, expires_at DESC);

CREATE TABLE IF NOT EXISTS listings (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  category TEXT NOT NULL,
  price_try INTEGER NOT NULL,
  condition TEXT NOT NULL CHECK (condition IN ('SIFIR', 'AZ_KULLANILMIS', 'IYI', 'ORTA')),
  description TEXT NOT NULL,
  dorm_location TEXT NOT NULL DEFAULT 'Ahmet Bican Erkek KYK',
  delivery_note TEXT DEFAULT 'Yurt içi elden teslim',
  status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'SOLD', 'CLOSED')),
  moderation_status TEXT NOT NULL DEFAULT 'PUBLISHED' CHECK (moderation_status IN ('PUBLISHED', 'PENDING_MODERATION', 'APPROVED', 'REJECTED', 'DELETED_BY_USER', 'REMOVED_BY_ADMIN')),
  risk_score REAL NOT NULL DEFAULT 0,
  risk_reasons_json TEXT DEFAULT '[]',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_listings_filter ON listings(moderation_status, status, category, price_try, created_at DESC);

CREATE TABLE IF NOT EXISTS listing_media (
  id TEXT PRIMARY KEY,
  listing_id TEXT NOT NULL REFERENCES listings(id) ON DELETE CASCADE,
  file_path TEXT NOT NULL,
  thumb_path TEXT NOT NULL,
  url TEXT NOT NULL,
  thumb_url TEXT NOT NULL,
  size_bytes INTEGER NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS listing_saves (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  listing_id TEXT NOT NULL REFERENCES listings(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (user_id, listing_id)
);

CREATE TABLE IF NOT EXISTS listing_inquiries (
  id TEXT PRIMARY KEY,
  listing_id TEXT NOT NULL REFERENCES listings(id) ON DELETE CASCADE,
  buyer_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  message TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'ACCEPTED', 'DECLINED')),
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS events_gel (
  id TEXT PRIMARY KEY,
  creator_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  category TEXT NOT NULL,
  title TEXT NOT NULL,
  description TEXT NOT NULL,
  event_time TEXT NOT NULL,
  location_text TEXT NOT NULL,
  needed_count INTEGER NOT NULL CHECK (needed_count >= 1 AND needed_count <= 50),
  status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'FULL', 'EXPIRED', 'CANCELLED')),
  moderation_status TEXT NOT NULL DEFAULT 'PUBLISHED' CHECK (moderation_status IN ('PUBLISHED', 'PENDING_MODERATION', 'APPROVED', 'REJECTED', 'DELETED_BY_USER', 'REMOVED_BY_ADMIN')),
  risk_score REAL NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_gel_active ON events_gel(moderation_status, status, event_time ASC);

CREATE TABLE IF NOT EXISTS event_participants (
  event_id TEXT NOT NULL REFERENCES events_gel(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  request_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (request_status IN ('PENDING', 'APPROVED', 'REJECTED')),
  created_at TEXT NOT NULL,
  PRIMARY KEY (event_id, user_id)
);

CREATE TABLE IF NOT EXISTS dm_threads (
  id TEXT PRIMARY KEY,
  user_a_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  user_b_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  last_message_at TEXT NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE(user_a_id, user_b_id)
);

CREATE TABLE IF NOT EXISTS dm_messages (
  id TEXT PRIMARY KEY,
  thread_id TEXT NOT NULL REFERENCES dm_threads(id) ON DELETE CASCADE,
  sender_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  body TEXT NOT NULL,
  is_read INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_dm_thread_msgs ON dm_messages(thread_id, created_at DESC);

CREATE TABLE IF NOT EXISTS daily_menus (
  id TEXT PRIMARY KEY,
  menu_date TEXT NOT NULL UNIQUE,
  breakfast_json TEXT NOT NULL,
  dinner_json TEXT NOT NULL,
  note TEXT DEFAULT '',
  updated_by TEXT REFERENCES users(id),
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS studio_products (
  id TEXT PRIMARY KEY,
  slug TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  tagline TEXT NOT NULL,
  description TEXT NOT NULL,
  icon_url TEXT NOT NULL,
  cta_url TEXT DEFAULT '',
  badge TEXT DEFAULT 'Salyasümükoğulları Studio',
  sort_order INTEGER NOT NULL DEFAULT 0,
  is_active INTEGER NOT NULL DEFAULT 1,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS moderation_queue (
  id TEXT PRIMARY KEY,
  entity_type TEXT NOT NULL CHECK (entity_type IN ('POST', 'COMMENT', 'LISTING', 'GEL', 'STORY', 'PROFILE_BIO', 'REPORT')),
  entity_id TEXT NOT NULL,
  author_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  reason TEXT NOT NULL,
  risk_score REAL NOT NULL DEFAULT 0,
  snapshot_json TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'APPROVED', 'REJECTED')),
  reviewed_by TEXT REFERENCES users(id),
  review_note TEXT,
  reviewed_at TEXT,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_mod_queue_status ON moderation_queue(status, created_at ASC);

CREATE TABLE IF NOT EXISTS reports (
  id TEXT PRIMARY KEY,
  reporter_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  entity_type TEXT NOT NULL CHECK (entity_type IN ('POST', 'COMMENT', 'LISTING', 'GEL', 'USER')),
  entity_id TEXT NOT NULL,
  reason TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'RESOLVED', 'DISMISSED')),
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS user_blocks (
  blocker_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  blocked_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (blocker_id, blocked_id)
);

CREATE TABLE IF NOT EXISTS user_mutes (
  muter_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  muted_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (muter_id, muted_id)
);

CREATE TABLE IF NOT EXISTS notifications (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  actor_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  group_key TEXT NOT NULL,
  type TEXT NOT NULL,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  entity_type TEXT,
  entity_id TEXT,
  is_read INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_notifs_user ON notifications(user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS admin_audit_logs (
  id TEXT PRIMARY KEY,
  admin_id TEXT NOT NULL REFERENCES users(id),
  action TEXT NOT NULL,
  target_type TEXT,
  target_id TEXT,
  details_json TEXT DEFAULT '{}',
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS server_settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
`;

const INITIAL_STUDIO_PRODUCTS = [
  {
    slug: 'vara',
    name: 'Vara',
    tagline: 'Kişisel Kütüphane, Okuma & Vara AI',
    description: 'Kitap, manga ve çizgi roman kütüphanesi; barkod/ISBN ve OCR alıntı tarama, 12 stüdyo ortam sesi, PDF okuyucu, aralıklı tekrar kartları ve çevrimdışı Vara AI asistanı.',
    icon_url: '/static/studio/vara.jpg',
    sort_order: 1,
  },
  {
    slug: 'salyaspotlog',
    name: 'SalyaSpotLog',
    tagline: 'Müzik & Dinleme Günlüğü',
    description: 'Dinleme geçmişinizi ve müzik alışkanlıklarınızı takip edin; favori parçalarınızı ve dinleme istatistiklerinizi sade siyah-beyaz arayüzde görüntüleyin.',
    icon_url: '/static/studio/salyaspotlog.jpg',
    sort_order: 2,
  },
  {
    slug: 'salyakasa',
    name: 'SalyaKasa',
    tagline: 'Gelir, Gider & Bütçe Takibi',
    description: 'Çoklu hesap yönetimi, kategori harcama limitleri, tekrarlayan faturalar, hedef takibi ve canlı grafiklerle cihaz içi gizli finans yöneticisi.',
    icon_url: '/static/studio/salyakasa.jpg',
    sort_order: 3,
  },
  {
    slug: 'salyadpi',
    name: 'SalyaDpi',
    tagline: 'Yerel VPN, DoH & Reklam Engelleyici',
    description: 'Yerel VPN tüneli, şifreli DNS (DoH), DPI yönetimi ve kategorili reklam/izleyici engelleyici ile hızlı ve kesintisiz internet erişimi.',
    icon_url: '/static/studio/salyadpi.jpg',
    sort_order: 4,
  },
  {
    slug: 'salyabelge',
    name: 'SalyaBelge',
    tagline: 'Kişisel Belge Kasası & Dosya Yöneticisi',
    description: 'Önemli kimlik, yurt, okul ve kişisel belgelerinizi kategorize ederek tamamen cihazınızda düzenli ve güvende tutan belge kasası.',
    icon_url: '/static/studio/salyabelge.jpg',
    sort_order: 5,
  },
];

function initDatabase(customDbPath = null) {
  const dbPath = customDbPath || config.paths.dbPath;
  fs.mkdirSync(path.dirname(dbPath), { recursive: true });
  fs.mkdirSync(config.paths.mediaDir, { recursive: true });
  fs.mkdirSync(config.paths.backupDir, { recursive: true });

  const db = new Database(dbPath);
  db.exec(SCHEMA_SQL);
  seedInitialData(db);
  dbInstance = db;
  return db;
}

function seedInitialData(db) {
  const now = nowIso();

  // 1. Varsayılan sunucu ayarları
  const insertSetting = db.prepare(
    'INSERT OR IGNORE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)'
  );
  const defaultSettings = [
    ['maintenance_mode', 'false'],
    ['maintenance_message', 'KYKTagram kısa süreli bakım çalışmasındadır.'],
    ['uploads_locked', 'false'],
    ['webp_quality', String(config.storage.targetWebpQuality)],
    ['default_dorm', config.defaultDorm],
    ['last_backup_at', ''],
    ['last_cleanup_at', ''],
  ];
  for (const [k, v] of defaultSettings) {
    insertSetting.run(k, v, now);
  }

  // 2. İlk Süper Admin
  const existingAdmin = db
    .prepare("SELECT id FROM users WHERE role = 'SUPER_ADMIN' LIMIT 1")
    .get();
  if (!existingAdmin) {
    db.prepare(`
      INSERT INTO users (
        id, username, display_name, email, phone_e164, password_hash,
        role, status, dorm_name, bio, email_verified, phone_verified,
        created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, 'SUPER_ADMIN', 'ACTIVE', ?, ?, 1, 1, ?, ?)
    `).run(
      generateId('usr'),
      config.bootstrapAdmin.username,
      'Salyasümükoğulları Yönetici',
      config.bootstrapAdmin.email,
      config.bootstrapAdmin.phone,
      hashPassword(config.bootstrapAdmin.password),
      config.defaultDorm,
      'KYKTagram Resmi Yönetici Hesabı',
      now,
      now
    );
  }

  // 3. Salyasümükoğulları Studio 5 Ürün Vitrini
  const insertProduct = db.prepare(`
    INSERT OR IGNORE INTO studio_products
      (id, slug, name, tagline, description, icon_url, sort_order, is_active, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?)
  `);
  for (const p of INITIAL_STUDIO_PRODUCTS) {
    insertProduct.run(
      generateId('prd'),
      p.slug,
      p.name,
      p.tagline,
      p.description,
      p.icon_url,
      p.sort_order,
      now
    );
  }

  // 4. Bugünün örnek KYK Menüsü (PanelTagram'dan anında değiştirilebilir)
  const today = getTurkeyDateKey();
  db.prepare(`
    INSERT OR IGNORE INTO daily_menus (id, menu_date, breakfast_json, dinner_json, note, updated_at)
    VALUES (?, ?, ?, ?, ?, ?)
  `).run(
    generateId('mnu'),
    today,
    JSON.stringify([
      'Haşlanmış Yumurta / Omlet',
      'Beyaz Peynir & Siyah Zeytin',
      'Domates - Salatalık Söğüş',
      'Bal - Tereyağı',
      'Çeyrek Ekmek & Sıcak Çay',
    ]),
    JSON.stringify([
      'Mercimek Çorbası',
      'Orman Kebabı / Tavuk Sote',
      'Pirinç Pilavı',
      'Cacık / Mevsim Salata',
      '500 ml Su & Ekmek',
    ]),
    'Ahmet Bican Erkek KYK — Menü PanelTagram üzerinden günlük güncellenir.',
    now
  );
}

function getDb() {
  if (!dbInstance) {
    return initDatabase();
  }
  return dbInstance;
}

module.exports = {
  initDatabase,
  getDb,
};
