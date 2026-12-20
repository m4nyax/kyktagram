function ensureColumn(db, table, col, ddl) {
  const cols = db.prepare(`PRAGMA table_info(${table})`).all().map((c) => c.name);
  if (!cols.includes(col)) {
    db.exec(`ALTER TABLE ${table} ADD COLUMN ${col} ${ddl}`);
  }
}

const fs = require('fs');
const path = require('path');
const config = require('../config');
const { hashPassword, generateId } = require('../utils/crypto');
const { nowIso, getTurkeyDateKey } = require('../utils/time');

let Database = null;
try {
  const BetterSqlite3 = require('better-sqlite3');
  const testDb = new BetterSqlite3(':memory:');
  testDb.close();
  Database = BetterSqlite3;
} catch {
  Database = require('node:sqlite').DatabaseSync;
}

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
  restricted_until TEXT,
  dorm_name TEXT NOT NULL DEFAULT 'Ahmet Bican Erkek KYK',
  bio TEXT DEFAULT '',
  avatar_url TEXT,
  avatar_path TEXT,
  email_verified INTEGER NOT NULL DEFAULT 0,
  phone_verified INTEGER NOT NULL DEFAULT 0,
  telegram_chat_id TEXT,
  fcm_token TEXT,
  notif_prefs_json TEXT NOT NULL DEFAULT '{"likes":true,"comments":true,"gel":true,"listings":true,"dm":true,"menu":true,"announcements":true}',
  theme_mode TEXT NOT NULL DEFAULT 'dark' CHECK (theme_mode IN ('light', 'dark', 'system')),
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

CREATE TABLE IF NOT EXISTS spam_strikes (
  id TEXT PRIMARY KEY,
  user_id TEXT,
  ip TEXT NOT NULL DEFAULT 'unknown',
  action_type TEXT NOT NULL,
  content_hash TEXT,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_spam_user_action ON spam_strikes(user_id, action_type, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_spam_ip_action ON spam_strikes(ip, action_type, created_at DESC);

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
  listing_type TEXT NOT NULL DEFAULT 'PRODUCT' CHECK (listing_type IN ('PRODUCT', 'SERVICE')),
  service_category TEXT DEFAULT '',
  pricing_note TEXT DEFAULT '',
  availability_hours TEXT DEFAULT '',
  title TEXT NOT NULL,
  category TEXT NOT NULL,
  price_try INTEGER NOT NULL,
  condition TEXT NOT NULL CHECK (condition IN ('SIFIR', 'AZ_KULLANILMIS', 'IYI', 'ORTA', 'HIZMET')),
  description TEXT NOT NULL,
  dorm_location TEXT NOT NULL DEFAULT 'Ahmet Bican Erkek KYK',
  delivery_note TEXT DEFAULT 'Yurt içi elden teslim',
  status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'SOLD', 'CLOSED')),
  moderation_status TEXT NOT NULL DEFAULT 'PENDING_MODERATION' CHECK (moderation_status IN ('PUBLISHED', 'PENDING_MODERATION', 'APPROVED', 'REJECTED', 'DELETED_BY_USER', 'REMOVED_BY_ADMIN')),
  rejection_reason TEXT DEFAULT '',
  reviewed_by TEXT,
  reviewed_at TEXT,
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
CREATE INDEX IF NOT EXISTS idx_dm_thread_msgs ON dm_messages(thread_id, created_at ASC);

CREATE TABLE IF NOT EXISTS daily_menus (
  id TEXT PRIMARY KEY,
  menu_date TEXT NOT NULL UNIQUE,
  breakfast_json TEXT NOT NULL,
  dinner_json TEXT NOT NULL,
  note TEXT DEFAULT '',
  updated_by TEXT REFERENCES users(id),
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS menu_ratings (
  id TEXT PRIMARY KEY,
  menu_date TEXT NOT NULL,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  rating INTEGER NOT NULL CHECK (rating >= 1 AND rating <= 5),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE(menu_date, user_id)
);
CREATE INDEX IF NOT EXISTS idx_menu_ratings_date ON menu_ratings(menu_date);

CREATE TABLE IF NOT EXISTS menu_comments (
  id TEXT PRIMARY KEY,
  menu_date TEXT NOT NULL,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  body TEXT NOT NULL,
  moderation_status TEXT NOT NULL DEFAULT 'PUBLISHED' CHECK (moderation_status IN ('PUBLISHED', 'PENDING_MODERATION', 'APPROVED', 'REJECTED', 'REMOVED_BY_ADMIN')),
  risk_score REAL NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_menu_comments_date ON menu_comments(menu_date, moderation_status, created_at DESC);

CREATE TABLE IF NOT EXISTS studio_products (
  id TEXT PRIMARY KEY,
  slug TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  tagline TEXT NOT NULL,
  description TEXT NOT NULL,
  icon_url TEXT NOT NULL,
  cta_url TEXT DEFAULT '',
  badge TEXT DEFAULT 'Sayın Studio',
  sort_order INTEGER NOT NULL DEFAULT 0,
  is_active INTEGER NOT NULL DEFAULT 1,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS moderation_queue (
  id TEXT PRIMARY KEY,
  entity_type TEXT NOT NULL CHECK (entity_type IN ('POST', 'COMMENT', 'LISTING', 'GEL', 'STORY', 'MENU_COMMENT', 'LOST_FOUND', 'NOTE_EXCHANGE')),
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
  entity_type TEXT NOT NULL CHECK (entity_type IN ('POST', 'COMMENT', 'LISTING', 'GEL', 'USER', 'MENU_COMMENT', 'LOST_FOUND')),
  entity_id TEXT NOT NULL,
  reason TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'RESOLVED', 'DISMISSED')),
  resolved_by TEXT REFERENCES users(id),
  resolution_action TEXT,
  resolution_note TEXT,
  resolved_at TEXT,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS user_blocks (
  blocker_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  blocked_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (blocker_id, blocked_id)
);

CREATE TABLE IF NOT EXISTS user_follows (
  follower_id TEXT NOT NULL,
  following_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (follower_id, following_id)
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
CREATE INDEX IF NOT EXISTS idx_notif_user ON notifications(user_id, is_read, created_at DESC);

CREATE TABLE IF NOT EXISTS server_settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS admin_audit_logs (
  id TEXT PRIMARY KEY,
  admin_id TEXT NOT NULL REFERENCES users(id),
  action TEXT NOT NULL,
  target_type TEXT NOT NULL,
  target_id TEXT NOT NULL,
  details_json TEXT DEFAULT '{}',
  created_at TEXT NOT NULL
);

-- === V3 TABLOLARI ===

CREATE TABLE IF NOT EXISTS lost_found (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('LOST', 'FOUND')),
  title TEXT NOT NULL,
  description TEXT NOT NULL,
  location_text TEXT NOT NULL,
  photo_url TEXT,
  photo_path TEXT,
  status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'RESOLVED', 'ARCHIVED')),
  moderation_status TEXT NOT NULL DEFAULT 'PUBLISHED' CHECK (moderation_status IN ('PUBLISHED', 'PENDING_MODERATION', 'APPROVED', 'REJECTED', 'REMOVED_BY_ADMIN')),
  expires_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_lf_open ON lost_found(status, moderation_status, created_at DESC);

CREATE TABLE IF NOT EXISTS crowd_reports (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  area TEXT NOT NULL CHECK (area IN ('CAMASIRHANE', 'ETUT', 'YEMEKHANE', 'SPOR')),
  level TEXT NOT NULL CHECK (level IN ('BOS', 'ORTA', 'DOLU')),
  note TEXT DEFAULT '',
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_crowd_area_time ON crowd_reports(area, created_at DESC);

CREATE TABLE IF NOT EXISTS dorm_announcements (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  priority TEXT NOT NULL DEFAULT 'NORMAL' CHECK (priority IN ('NORMAL', 'IMPORTANT', 'URGENT')),
  is_pinned INTEGER NOT NULL DEFAULT 1,
  is_active INTEGER NOT NULL DEFAULT 1,
  created_by TEXT REFERENCES users(id),
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS block_channels (
  id TEXT PRIMARY KEY,
  slug TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  description TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS block_messages (
  id TEXT PRIMARY KEY,
  channel_slug TEXT NOT NULL REFERENCES block_channels(slug) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  body TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_block_msgs ON block_messages(channel_slug, created_at DESC);

CREATE TABLE IF NOT EXISTS dorm_polls (
  id TEXT PRIMARY KEY,
  question TEXT NOT NULL,
  options_json TEXT NOT NULL,
  is_active INTEGER NOT NULL DEFAULT 1,
  expires_at TEXT,
  created_by TEXT REFERENCES users(id),
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS dorm_poll_votes (
  poll_id TEXT NOT NULL REFERENCES dorm_polls(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  option_index INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (poll_id, user_id)
);

CREATE TABLE IF NOT EXISTS note_exchanges (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('SHARE', 'REQUEST')),
  department TEXT NOT NULL,
  course_name TEXT NOT NULL,
  title TEXT NOT NULL,
  description TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'CLOSED')),
  moderation_status TEXT NOT NULL DEFAULT 'PUBLISHED' CHECK (moderation_status IN ('PUBLISHED', 'PENDING_MODERATION', 'APPROVED', 'REJECTED', 'REMOVED_BY_ADMIN')),
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_notes_open ON note_exchanges(status, moderation_status, created_at DESC);

-- === V2.1 TABLOLARI (GEL YEDEK SIRASI, ORTAK SİPARİŞ, ÇAMAŞIRHANE, İTİRAF, DERS EŞLEŞME) ===

CREATE TABLE IF NOT EXISTS event_waitlist (
  event_id TEXT NOT NULL REFERENCES events_gel(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (event_id, user_id)
);

CREATE TABLE IF NOT EXISTS group_orders (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  platform TEXT NOT NULL,
  restaurant TEXT NOT NULL,
  block_name TEXT NOT NULL,
  min_note TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'CLOSED', 'EXPIRED')),
  expires_at TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_group_orders_open ON group_orders(status, expires_at DESC);

CREATE TABLE IF NOT EXISTS group_order_members (
  order_id TEXT NOT NULL REFERENCES group_orders(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  note TEXT DEFAULT '',
  created_at TEXT NOT NULL,
  PRIMARY KEY (order_id, user_id)
);

CREATE TABLE IF NOT EXISTS laundry_machines (
  id TEXT PRIMARY KEY,
  machine_no INTEGER NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('WASHER', 'DRYER')),
  label TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'FREE' CHECK (status IN ('FREE', 'RUNNING', 'DONE')),
  user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  duration_min INTEGER DEFAULT 0,
  started_at TEXT,
  ends_at TEXT,
  notified_done INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS confessions (
  id TEXT PRIMARY KEY,
  anon_number INTEGER NOT NULL,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  category TEXT NOT NULL DEFAULT 'İtiraf',
  body TEXT NOT NULL,
  likes_count INTEGER NOT NULL DEFAULT 0,
  moderation_status TEXT NOT NULL DEFAULT 'PENDING_MODERATION' CHECK (moderation_status IN ('PENDING_MODERATION', 'APPROVED', 'REJECTED', 'REMOVED_BY_ADMIN')),
  rejection_reason TEXT DEFAULT '',
  reviewed_by TEXT,
  reviewed_at TEXT,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_confessions_mod ON confessions(moderation_status, created_at DESC);

CREATE TABLE IF NOT EXISTS confession_likes (
  confession_id TEXT NOT NULL REFERENCES confessions(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (confession_id, user_id)
);

CREATE TABLE IF NOT EXISTS study_matches (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  department TEXT NOT NULL,
  course_name TEXT NOT NULL,
  location_text TEXT NOT NULL,
  time_window TEXT NOT NULL,
  note TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'CLOSED')),
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_study_open ON study_matches(status, created_at DESC);

CREATE TABLE IF NOT EXISTS study_match_members (
  match_id TEXT NOT NULL REFERENCES study_matches(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (match_id, user_id)
);

-- === V2.3 TABLOLARI (POST ANKETLERİ & CANLI KELİME KARA LİSTESİ) ===

CREATE TABLE IF NOT EXISTS post_poll_votes (
  post_id TEXT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  option_index INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS custom_banned_words (
  id TEXT PRIMARY KEY,
  word TEXT NOT NULL UNIQUE COLLATE NOCASE,
  note TEXT DEFAULT '',
  created_by TEXT REFERENCES users(id) ON DELETE SET NULL,
  created_at TEXT NOT NULL
);

-- === V2.4 TABLOLARI (ÇAMAŞIRHANE RANDEVU + GÖREVLİ + ARIZA + DUYURU OKUNDU + İDARE ÖNERİ) ===

CREATE TABLE IF NOT EXISTS laundry_staff (
  id TEXT PRIMARY KEY,
  username TEXT NOT NULL UNIQUE COLLATE NOCASE,
  display_name TEXT NOT NULL,
  password_hash TEXT NOT NULL,
  is_active INTEGER NOT NULL DEFAULT 1,
  is_on_duty INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS laundry_bookings (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  machine_id TEXT NOT NULL REFERENCES laundry_machines(id) ON DELETE CASCADE,
  booking_date TEXT NOT NULL,
  start_time TEXT NOT NULL,
  end_time TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('WASH', 'DRY')),
  linked_booking_id TEXT,
  status TEXT NOT NULL DEFAULT 'BOOKED' CHECK (status IN ('BOOKED', 'WASHING', 'WASH_DONE', 'DRYING', 'DONE', 'COMPLETED', 'CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE', 'NO_SHOW')),
  room_no TEXT DEFAULT '',
  notified_pre INTEGER NOT NULL DEFAULT 0,
  notified_start INTEGER NOT NULL DEFAULT 0,
  notified_done INTEGER NOT NULL DEFAULT 0,
  handled_by_staff TEXT DEFAULT '',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_lnd_book_date ON laundry_bookings(booking_date, start_time, status);
CREATE INDEX IF NOT EXISTS idx_lnd_book_user ON laundry_bookings(user_id, booking_date);

CREATE TABLE IF NOT EXISTS laundry_waitlist (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  booking_date TEXT NOT NULL,
  start_time TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('WASH', 'DRY')),
  created_at TEXT NOT NULL,
  UNIQUE(user_id, booking_date, start_time, kind)
);

CREATE TABLE IF NOT EXISTS maintenance_tickets (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  room_no TEXT NOT NULL,
  category TEXT NOT NULL,
  title TEXT NOT NULL,
  description TEXT NOT NULL,
  photo_url TEXT,
  photo_path TEXT,
  status TEXT NOT NULL DEFAULT 'NEW' CHECK (status IN ('OPEN', 'NEW', 'REVIEWING', 'IN_PROGRESS', 'WAITING_PARTS', 'RESOLVED', 'REJECTED')),
  admin_note TEXT DEFAULT '',
  handled_by TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_tickets_status ON maintenance_tickets(status, created_at DESC);

CREATE TABLE IF NOT EXISTS announcement_reads (
  announcement_id TEXT NOT NULL REFERENCES dorm_announcements(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  read_at TEXT NOT NULL,
  PRIMARY KEY (announcement_id, user_id)
);

CREATE TABLE IF NOT EXISTS management_feedback (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  category TEXT NOT NULL,
  subject TEXT NOT NULL,
  body TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'NEW' CHECK (status IN ('NEW', 'READ', 'REPLIED', 'CLOSED')),
  admin_reply TEXT DEFAULT '',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

-- === V2.5 TABLOLARI (DİNAMİK ÇAMAŞIR PERİYOTLARI & UNUTULAN EŞYA BİLDİRİMİ) ===

CREATE TABLE IF NOT EXISTS laundry_periods (
  id TEXT PRIMARY KEY,
  label TEXT NOT NULL,
  start_time TEXT NOT NULL,
  end_time TEXT NOT NULL,
  is_active INTEGER NOT NULL DEFAULT 1,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_laundry_periods_order ON laundry_periods(is_active, sort_order ASC, start_time ASC);

CREATE TABLE IF NOT EXISTS laundry_lost_items (
  id TEXT PRIMARY KEY,
  machine_id TEXT REFERENCES laundry_machines(id) ON DELETE SET NULL,
  machine_label TEXT NOT NULL,
  item_type TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  photo_url TEXT,
  photo_path TEXT,
  target_mode TEXT NOT NULL DEFAULT 'ALL' CHECK (target_mode IN ('USER', 'ALL')),
  target_user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  reported_by TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'DELIVERED')),
  delivered_by TEXT DEFAULT '',
  delivered_at TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_laundry_lost_status ON laundry_lost_items(status, created_at DESC);
`;



const INITIAL_STUDIO_PRODUCTS = [
  {
    slug: 'odakcpt',
    name: 'Odak-CPT',
    tagline: 'Dikkat, Zamanlama & Dürtüsellik Ölçümü',
    description:
      'Görsel ve işitsel çeldiricilerle sürekli performans (CPT) odak testi, 20 hedef uyaran şekli, renk körü dostu mod, detaylı PDF raporlama ve %100 cihaz içi KVKK uyumlu çalışma.',
    icon_url: '/static/studio/odakcpt.jpg',
    sort_order: 0,
  },
  {
    slug: 'vara',
    name: 'Vara',
    tagline: 'Çevrimdışı Kitap, Manga & Çizgi Roman Kütüphanesi',
    description:
      'Barkod/ISBN tarama, OCR alıntı okuma, 12 stüdyo ortam sesi, PDF okuyucu, aralıklı tekrar ve çevrimdışı Vara AI asistanı ile kişisel okuma evreni.',
    icon_url: '/static/studio/vara.jpg',
    sort_order: 1,
  },
  {
    slug: 'salyaspotlog',
    name: 'SalyaSpotLog',
    tagline: 'Müzik Dinleme Geçmişi & Alışkanlık Günlüğü',
    description:
      'Spotify dinleme alışkanlıklarını, en çok çalınan sanatçıları ve saatlik müzik istatistiklerini sade monokrom arayüzde takip eden kişisel müzik günlüğü.',
    icon_url: '/static/studio/salyaspotlog.jpg',
    sort_order: 2,
  },
  {
    slug: 'salyakasa',
    name: 'SalyaKasa',
    tagline: 'Kişisel Gelir, Gider, Bütçe & Hedef Takibi',
    description:
      'Öğrenci bütçesi, çoklu hesap, kategori limitleri, fatura hatırlatıcıları ve canlı harcama grafikleriyle tamamen cihaz içi finans yönetimi.',
    icon_url: '/static/studio/salyakasa.jpg',
    sort_order: 3,
  },
  {
    slug: 'salyadpi',
    name: 'SalyaDpi',
    tagline: 'Yerel VPN Tüneli, Şifreli DNS (DoH) & Reklam Engelleyici',
    description:
      'Cihaz içi yerel VPN mimarisi, şifreli DNS (DoH), operatöre uyumlu bağlantı profilleri ve kategorili reklam/izleyici engelleme motoru.',
    icon_url: '/static/studio/salyadpi.jpg',
    sort_order: 4,
  },
  {
    slug: 'salyabelge',
    name: 'SalyaBelge',
    tagline: 'Kişisel Belge Kasası & Dosya Yöneticisi',
    description:
      'Önemli kimlik, yurt, okul ve kişisel belgelerinizi kategorize ederek tamamen cihazınızda düzenli ve güvende tutan belge kasası.',
    icon_url: '/static/studio/salyabelge.jpg',
    sort_order: 5,
  },
];

function safeAlter(db, sql) {
  try {
    db.exec(sql);
  } catch {}
}

function runMigrations(db) {
  safeAlter(db, 'ALTER TABLE users ADD COLUMN restricted_until TEXT');
  safeAlter(db, 'ALTER TABLE users ADD COLUMN avatar_path TEXT');
  safeAlter(db, "ALTER TABLE listings ADD COLUMN listing_type TEXT NOT NULL DEFAULT 'PRODUCT'");
  safeAlter(db, "ALTER TABLE listings ADD COLUMN service_category TEXT DEFAULT ''");
  safeAlter(db, "ALTER TABLE listings ADD COLUMN pricing_note TEXT DEFAULT ''");
  safeAlter(db, "ALTER TABLE listings ADD COLUMN availability_hours TEXT DEFAULT ''");
  safeAlter(db, "ALTER TABLE listings ADD COLUMN rejection_reason TEXT DEFAULT ''");
  safeAlter(db, 'ALTER TABLE listings ADD COLUMN reviewed_by TEXT');
  safeAlter(db, 'ALTER TABLE listings ADD COLUMN reviewed_at TEXT');
  safeAlter(db, 'ALTER TABLE reports ADD COLUMN resolved_by TEXT');
  safeAlter(db, 'ALTER TABLE reports ADD COLUMN resolution_action TEXT');
  safeAlter(db, 'ALTER TABLE reports ADD COLUMN resolution_note TEXT');
  safeAlter(db, 'ALTER TABLE reports ADD COLUMN resolved_at TEXT');
  safeAlter(db, "ALTER TABLE daily_menus ADD COLUMN breakfast_kcal TEXT DEFAULT ''");
  safeAlter(db, "ALTER TABLE daily_menus ADD COLUMN dinner_kcal TEXT DEFAULT ''");
  safeAlter(db, "ALTER TABLE daily_menus ADD COLUMN source TEXT DEFAULT 'MANUAL'");
  safeAlter(db, 'ALTER TABLE daily_menus ADD COLUMN admin_locked INTEGER NOT NULL DEFAULT 0');
  safeAlter(db, "ALTER TABLE users ADD COLUMN block_room TEXT DEFAULT ''");
  safeAlter(db, "ALTER TABLE users ADD COLUMN approval_status TEXT NOT NULL DEFAULT 'APPROVED'");
  safeAlter(db, "ALTER TABLE posts ADD COLUMN poll_options_json TEXT DEFAULT ''");
  safeAlter(db, 'ALTER TABLE listings ADD COLUMN is_swap INTEGER NOT NULL DEFAULT 0');
  safeAlter(db, "ALTER TABLE listings ADD COLUMN swap_wanted TEXT DEFAULT ''");
  safeAlter(db, "ALTER TABLE users ADD COLUMN custom_badge TEXT DEFAULT ''");
  safeAlter(db, "ALTER TABLE users ADD COLUMN staff_role TEXT DEFAULT ''");
  safeAlter(db, 'ALTER TABLE laundry_machines ADD COLUMN is_out_of_order INTEGER NOT NULL DEFAULT 0');
  safeAlter(db, 'ALTER TABLE laundry_periods ADD COLUMN day_of_week INTEGER NOT NULL DEFAULT -1');
  safeAlter(db, 'ALTER TABLE users ADD COLUMN terms_accepted_at TEXT');
  safeAlter(db, "ALTER TABLE users ADD COLUMN terms_version TEXT DEFAULT ''");
  safeAlter(db, 'ALTER TABLE users ADD COLUMN kvkk_accepted_at TEXT');
  safeAlter(db, "ALTER TABLE users ADD COLUMN kvkk_version TEXT DEFAULT ''");
  db.exec(`
    CREATE TABLE IF NOT EXISTS user_favorite_meals (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      keyword TEXT NOT NULL,
      created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_fav_meals_user ON user_favorite_meals(user_id);
    CREATE TABLE IF NOT EXISTS shuttle_routes (
      id TEXT PRIMARY KEY,
      route_name TEXT NOT NULL,
      direction TEXT DEFAULT '',
      departure_times_json TEXT NOT NULL DEFAULT '[]',
      schedule_json TEXT DEFAULT '',
      note TEXT DEFAULT '',
      is_active INTEGER NOT NULL DEFAULT 1,
      sort_order INTEGER NOT NULL DEFAULT 10,
      updated_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS device_tokens (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      role TEXT NOT NULL DEFAULT 'STUDENT',
      app_name TEXT NOT NULL DEFAULT 'kyktagram',
      token TEXT NOT NULL UNIQUE,
      platform TEXT NOT NULL DEFAULT 'android',
      last_error TEXT,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_device_tokens_user ON device_tokens(user_id);

    CREATE TABLE IF NOT EXISTS laundry_quota_resets (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      week_key TEXT NOT NULL,
      reset_by TEXT NOT NULL,
      reason TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_laundry_quota_resets_user_week ON laundry_quota_resets(user_id, week_key);

  `);
}

function closeDatabase() {
  if (dbInstance) {
    try {
      dbInstance.pragma('wal_checkpoint(PASSIVE)');
    } catch (_) {}
    try {
      dbInstance.close();
    } catch (_) {}
    dbInstance = null;
  }
}

function initDatabase(customDbPath = null) {
  closeDatabase();
  const dbPath = customDbPath || config.paths.dbPath;
  fs.mkdirSync(path.dirname(dbPath), { recursive: true });
  fs.mkdirSync(config.paths.mediaDir, { recursive: true });
  fs.mkdirSync(config.paths.backupDir, { recursive: true });

  const db = new Database(dbPath);
  db.exec(SCHEMA_SQL);
  runMigrations(db);
  seedInitialData(db);
  dbInstance = db;

  // === v3.2.0 MIGRATIONS: Çamaşırhane QR/Kod + Yedek Yarışı + Anti-Suistimal + Duyuru Öncelik + Tekil E-posta/Telefon ===
  ensureColumn(db, 'laundry_bookings', 'checkin_code', "TEXT NOT NULL DEFAULT ''");
  ensureColumn(db, 'laundry_bookings', 'checkin_secret', "TEXT NOT NULL DEFAULT ''");
  ensureColumn(db, 'laundry_bookings', 'checked_in_at', 'TEXT');
  ensureColumn(db, 'laundry_bookings', 'checked_in_by', 'TEXT');
  ensureColumn(db, 'laundry_bookings', 'checkin_method', "TEXT NOT NULL DEFAULT ''");
  ensureColumn(db, 'laundry_bookings', 'started_at', 'TEXT');
  ensureColumn(db, 'laundry_bookings', 'ends_at', 'TEXT');
  ensureColumn(db, 'laundry_bookings', 'from_waitlist', 'INTEGER NOT NULL DEFAULT 0');
  ensureColumn(db, 'laundry_bookings', 'claimed_at', 'TEXT');
  ensureColumn(db, 'laundry_bookings', 'device_fingerprint', "TEXT NOT NULL DEFAULT ''");
  ensureColumn(db, 'laundry_bookings', 'notified_10m_before', 'INTEGER NOT NULL DEFAULT 0');
  ensureColumn(db, 'laundry_bookings', 'notified_5m_before', 'INTEGER NOT NULL DEFAULT 0');
  ensureColumn(db, 'laundry_bookings', 'rejection_reason', "TEXT NOT NULL DEFAULT ''");
  ensureColumn(db, 'dorm_announcements', 'priority', "TEXT NOT NULL DEFAULT 'NORMAL'");
  ensureColumn(db, 'users', 'canonical_email', "TEXT NOT NULL DEFAULT ''");
  ensureColumn(db, 'users', 'room_code', "TEXT NOT NULL DEFAULT ''");
  ensureColumn(db, 'users', 'bed_no', "TEXT NOT NULL DEFAULT ''");
  ensureColumn(db, 'users', 'canonical_phone', "TEXT NOT NULL DEFAULT ''");

  db.exec(`
    CREATE TABLE IF NOT EXISTS laundry_weekly_penalties (
      week_key TEXT NOT NULL,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      mode TEXT NOT NULL CHECK (mode IN ('WAITLIST_ONLY', 'BLOCKED_WEEK')),
      reason TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      PRIMARY KEY (week_key, user_id)
    );

    CREATE TABLE IF NOT EXISTS laundry_waitlist_offers (
      id TEXT PRIMARY KEY,
      machine_id TEXT NOT NULL,
      machine_label TEXT NOT NULL DEFAULT '',
      booking_date TEXT NOT NULL,
      start_time TEXT NOT NULL,
      end_time TEXT NOT NULL DEFAULT '',
      kind TEXT NOT NULL DEFAULT 'WASH',
      status TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'CLAIMED', 'EXPIRED')),
      claimed_by_user_id TEXT,
      claimed_booking_id TEXT,
      expires_at TEXT NOT NULL,
      created_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS laundry_abuse_logs (
      id TEXT PRIMARY KEY,
      booking_id TEXT,
      user_id TEXT,
      staff_id TEXT,
      staff_name TEXT NOT NULL DEFAULT '',
      reason TEXT NOT NULL,
      device_fingerprint TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL
    );

    CREATE INDEX IF NOT EXISTS idx_lnd_bookings_code ON laundry_bookings(checkin_code);
    CREATE INDEX IF NOT EXISTS idx_lnd_offers_status ON laundry_waitlist_offers(status, booking_date);
    CREATE INDEX IF NOT EXISTS idx_users_canonical_email ON users(canonical_email);
    CREATE INDEX IF NOT EXISTS idx_users_canonical_phone ON users(canonical_phone);
  `);

  return db;
}

function seedInitialData(db) {
  const now = nowIso();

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
    ['github_repo', 'm4nyax/kyktagram'],
    ['min_required_version_kyktagram', '1.0.0'],
    ['min_required_version_paneltagram', '1.0.0'],
    ['admin_telegram_chat_id', ''],
    ['menu_auto_sync_enabled', 'true'],
    ['menu_source_city', 'canakkale'],
    ['last_menu_sync_at', ''],
    ['last_menu_sync_status', ''],
    ['require_admin_approval_for_signup', 'false'],
    ['laundry_open_hour', '08:00'],
    ['laundry_close_hour', '22:00'],
    ['laundry_wash_min', '60'],
    ['laundry_dry_min', '45'],
    ['laundry_weekly_quota', '1'],
    ['laundry_is_closed', 'false'],
    ['laundry_closed_reason', ''],
  ];
  for (const [k, v] of defaultSettings) {
    insertSetting.run(k, v, now);
  }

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
      'Sayın Studio Yönetici',
      config.bootstrapAdmin.email,
      config.bootstrapAdmin.phone,
      hashPassword(config.bootstrapAdmin.password),
      config.defaultDorm,
      'KYKTagram Resmi Yönetici Hesabı',
      now,
      now
    );
  }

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
  db.prepare("UPDATE studio_products SET badge = 'Sayın Studio' WHERE badge = 'Salyasümükoğulları Studio'").run();

  const insertChannel = db.prepare(
    'INSERT OR IGNORE INTO block_channels (id, slug, name, description, sort_order) VALUES (?, ?, ?, ?, ?)'
  );
  const defaultChannels = [
    ['chn_a', 'a-blok', 'A Blok', 'A Blok öğrenci sohbeti ve hızlı yardımlaşma', 1],
    ['chn_b', 'b-blok', 'B Blok', 'B Blok öğrenci sohbeti ve hızlı yardımlaşma', 2],
    ['chn_ortak', 'ortak-alan', 'Ortak Alan & Bahçe', 'Tüm yurt genel duyuru, soru ve sohbet kanalı', 3],
  ];
  for (const c of defaultChannels) insertChannel.run(...c);

  const insertMachine = db.prepare(`
    INSERT OR IGNORE INTO laundry_machines (id, machine_no, kind, label, status, updated_at)
    VALUES (?, ?, ?, ?, 'FREE', ?)
  `);
  for (let i = 1; i <= 8; i++) {
    insertMachine.run(`wsh_${i}`, i, 'WASHER', `Çamaşır #${i}`, now);
  }
  for (let i = 1; i <= 4; i++) {
    insertMachine.run(`dry_${i}`, i, 'DRYER', `Kurutma #${i}`, now);
  }



  const existingPeriod = db.prepare('SELECT id FROM laundry_periods LIMIT 1').get();
  if (!existingPeriod) {
    const insertPeriod = db.prepare(`
      INSERT INTO laundry_periods (id, label, start_time, end_time, is_active, sort_order, created_at, updated_at)
      VALUES (?, ?, ?, ?, 1, ?, ?, ?)
    `);
    for (let h = 8; h < 22; h++) {
      const s = `${String(h).padStart(2, '0')}:00`;
      const e = `${String(h + 1).padStart(2, '0')}:00`;
      insertPeriod.run(`lpr_${String(h).padStart(2, '0')}`, `${s} - ${e} Seansı`, s, e, h - 7, now, now);
    }
  }

  safeAlter(db, "ALTER TABLE shuttle_routes ADD COLUMN schedule_json TEXT DEFAULT ''");
  const existingShuttle = db.prepare('SELECT id FROM shuttle_routes LIMIT 1').get();
  if (!existingShuttle) {
    const insS = db.prepare(`
      INSERT INTO shuttle_routes (id, route_name, direction, departure_times_json, note, is_active, sort_order, updated_at)
      VALUES (?, ?, ?, ?, ?, 1, ?, ?)
    `);
    insS.run(
      'sht_kampus',
      'KYK → Kampüs (İİBF / Müh.)',
      'Ahmet Bican Erkek KYK Kalkış',
      JSON.stringify(['07:45', '08:15', '08:45', '09:30', '10:30', '11:30', '12:30', '13:30', '14:30', '15:30', '16:30', '17:30', '18:30', '19:30']),
      'Başlangıç örnek saatleridir — PanelTagram üzerinden güncel saatlere göre düzenlenebilir.',
      1,
      now
    );
    insS.run(
      'sht_biga',
      'KYK → Biga Merkez',
      'Ahmet Bican Erkek KYK Kalkış',
      JSON.stringify(['08:00', '09:00', '10:00', '11:00', '12:00', '13:00', '14:00', '15:00', '16:00', '17:00', '18:00', '19:00', '20:00', '21:00', '22:00']),
      'Başlangıç örnek saatleridir — PanelTagram üzerinden güncel saatlere göre düzenlenebilir.',
      2,
      now
    );
  }

  // v3.0.0 Tablo ve Sütun Migrasyonları (Story Views, Post Views, 5dk Post Kotası, Çamaşır Waitlist, Gel Onaylayan)
  db.exec(`
    CREATE TABLE IF NOT EXISTS story_views (
      story_id TEXT NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
      viewer_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      viewed_at TEXT NOT NULL,
      PRIMARY KEY (story_id, viewer_id)
    );
    CREATE TABLE IF NOT EXISTS post_views (
      post_id TEXT NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
      viewer_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      viewed_at TEXT NOT NULL,
      PRIMARY KEY (post_id, viewer_id)
    );
    CREATE TABLE IF NOT EXISTS daily_post_usage (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      post_id TEXT NOT NULL,
      date_key TEXT NOT NULL,
      created_at TEXT NOT NULL,
      refunded INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX IF NOT EXISTS idx_daily_post_usage_user_date ON daily_post_usage(user_id, date_key, refunded);
    CREATE INDEX IF NOT EXISTS idx_dm_thread_unread ON dm_messages(thread_id, is_read, created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_lnd_book_machine_date ON laundry_bookings(booking_date, machine_id, status);
    CREATE INDEX IF NOT EXISTS idx_story_views_lookup ON story_views(story_id, viewer_id);
    CREATE TABLE IF NOT EXISTS client_error_logs (
      id TEXT PRIMARY KEY,
      user_id TEXT,
      app_name TEXT NOT NULL DEFAULT 'kyktagram',
      app_version TEXT,
      platform TEXT,
      screen TEXT,
      error_message TEXT NOT NULL,
      stack_trace TEXT,
      created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_client_errors_created ON client_error_logs(created_at DESC);
    CREATE TABLE IF NOT EXISTS dorm_blocks (
      id TEXT PRIMARY KEY,
      code TEXT UNIQUE NOT NULL,
      label TEXT NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS dorm_floors (
      id TEXT PRIMARY KEY,
      floor_number INTEGER UNIQUE NOT NULL,
      label TEXT NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS floor_rep_assignments (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      floor_numbers_json TEXT NOT NULL DEFAULT '[]',
      block_codes_json TEXT NOT NULL DEFAULT '[]',
      label TEXT DEFAULT '',
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_floor_rep_user ON floor_rep_assignments(user_id, is_active);
  `);
  ensureColumn(db, 'laundry_waitlist', 'notified', 'INTEGER NOT NULL DEFAULT 0');
  safeAlter(db, 'ALTER TABLE posts ADD COLUMN view_count INTEGER NOT NULL DEFAULT 0');
  safeAlter(db, "ALTER TABLE dorm_announcements ADD COLUMN expires_at TEXT DEFAULT ''");
  safeAlter(db, "ALTER TABLE dorm_polls ADD COLUMN expires_at TEXT DEFAULT ''");
  safeAlter(db, 'ALTER TABLE event_participants ADD COLUMN decided_by TEXT');
  safeAlter(db, 'ALTER TABLE event_participants ADD COLUMN decided_by_name TEXT');
  safeAlter(db, "ALTER TABLE events_gel ADD COLUMN decided_by_name TEXT DEFAULT ''");
  safeAlter(db, "ALTER TABLE events_gel ADD COLUMN decided_by_username TEXT DEFAULT ''");
  safeAlter(db, 'ALTER TABLE event_participants ADD COLUMN decided_by_username TEXT');
  safeAlter(db, "ALTER TABLE maintenance_tickets ADD COLUMN block_code TEXT DEFAULT ''");
  safeAlter(db, 'ALTER TABLE maintenance_tickets ADD COLUMN floor_number INTEGER');
  safeAlter(db, "ALTER TABLE maintenance_tickets ADD COLUMN assigned_rep_ids_json TEXT DEFAULT '[]'");
  safeAlter(db, "ALTER TABLE maintenance_tickets ADD COLUMN assigned_tech_id TEXT DEFAULT ''");
  // Eski SQLite veritabanlarında maintenance_tickets CHECK kısıtını sıfır veri kaybıyla yükselt
  try {
    const tblSql = db.prepare("SELECT sql FROM sqlite_master WHERE type='table' AND name='maintenance_tickets'").get()?.sql || '';
    if (tblSql && !tblSql.includes('WAITING_PARTS')) {
      db.exec(`
        PRAGMA foreign_keys = OFF;
        BEGIN TRANSACTION;
        CREATE TABLE maintenance_tickets_v4 (
          id TEXT PRIMARY KEY,
          user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
          room_no TEXT NOT NULL,
          category TEXT NOT NULL,
          title TEXT NOT NULL,
          description TEXT NOT NULL,
          photo_url TEXT,
          photo_path TEXT,
          status TEXT NOT NULL DEFAULT 'NEW' CHECK (status IN ('OPEN', 'NEW', 'REVIEWING', 'IN_PROGRESS', 'WAITING_PARTS', 'RESOLVED', 'REJECTED')),
          admin_note TEXT DEFAULT '',
          handled_by TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          block_code TEXT DEFAULT '',
          floor_number INTEGER,
          assigned_rep_ids_json TEXT DEFAULT '[]',
          assigned_tech_id TEXT DEFAULT ''
        );
        INSERT INTO maintenance_tickets_v4 (id, user_id, room_no, category, title, description, photo_url, photo_path, status, admin_note, handled_by, created_at, updated_at, block_code, floor_number, assigned_rep_ids_json, assigned_tech_id)
        SELECT id, user_id, room_no, category, title, description, photo_url, photo_path, status, admin_note, handled_by, created_at, updated_at, COALESCE(block_code, ''), floor_number, COALESCE(assigned_rep_ids_json, '[]'), COALESCE(assigned_tech_id, '')
        FROM maintenance_tickets;
        DROP TABLE maintenance_tickets;
        ALTER TABLE maintenance_tickets_v4 RENAME TO maintenance_tickets;
        CREATE INDEX IF NOT EXISTS idx_tickets_status ON maintenance_tickets(status, created_at DESC);
        COMMIT;
        PRAGMA foreign_keys = ON;
      `);
    }
  } catch (err) {
    console.warn('[DB] maintenance_tickets migrasyon uyarısı:', err.message);
  }
  const { ensureBuildingDefaults } = require('../services/rolesAndBuilding');
  ensureBuildingDefaults(db);
  db.exec(`
    CREATE TABLE IF NOT EXISTS meal_attendance_votes (
      id TEXT PRIMARY KEY,
      menu_date TEXT NOT NULL,
      meal_type TEXT NOT NULL CHECK (meal_type IN ('BREAKFAST', 'DINNER')),
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      will_eat INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      UNIQUE(menu_date, meal_type, user_id)
    );
    CREATE INDEX IF NOT EXISTS idx_meal_att_date ON meal_attendance_votes(menu_date, meal_type);

    CREATE TABLE IF NOT EXISTS emergency_broadcasts (
      id TEXT PRIMARY KEY,
      alert_type TEXT NOT NULL DEFAULT 'GENERAL',
      title TEXT NOT NULL,
      body TEXT NOT NULL,
      severity TEXT NOT NULL DEFAULT 'HIGH',
      is_active INTEGER NOT NULL DEFAULT 1,
      created_by TEXT DEFAULT '',
      created_at TEXT NOT NULL,
      resolved_at TEXT
    );
    CREATE INDEX IF NOT EXISTS idx_emerg_active ON emergency_broadcasts(is_active, created_at DESC);

    CREATE TABLE IF NOT EXISTS academic_notes (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      department TEXT NOT NULL,
      course_name TEXT NOT NULL,
      term_type TEXT NOT NULL DEFAULT 'DERS_NOTU',
      title TEXT NOT NULL,
      description TEXT DEFAULT '',
      file_url TEXT DEFAULT '',
      upvotes_count INTEGER NOT NULL DEFAULT 0,
      moderation_status TEXT NOT NULL DEFAULT 'PUBLISHED',
      created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_acad_notes_dept ON academic_notes(department, created_at DESC);

    CREATE TABLE IF NOT EXISTS academic_note_votes (
      note_id TEXT NOT NULL REFERENCES academic_notes(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      PRIMARY KEY (note_id, user_id)
    );

    CREATE TABLE IF NOT EXISTS dorm_tournaments (
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      sport_type TEXT NOT NULL DEFAULT 'Satranç',
      description TEXT DEFAULT '',
      max_participants INTEGER NOT NULL DEFAULT 16,
      start_date TEXT DEFAULT '',
      status TEXT NOT NULL DEFAULT 'OPEN',
      created_by TEXT DEFAULT '',
      created_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS tournament_participants (
      id TEXT PRIMARY KEY,
      tournament_id TEXT NOT NULL REFERENCES dorm_tournaments(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      team_name TEXT NOT NULL,
      points INTEGER NOT NULL DEFAULT 0,
      played INTEGER NOT NULL DEFAULT 0,
      won INTEGER NOT NULL DEFAULT 0,
      drawn INTEGER NOT NULL DEFAULT 0,
      lost INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      UNIQUE(tournament_id, user_id)
    );

    CREATE TABLE IF NOT EXISTS tournament_matches (
      id TEXT PRIMARY KEY,
      tournament_id TEXT NOT NULL REFERENCES dorm_tournaments(id) ON DELETE CASCADE,
      player_a_id TEXT NOT NULL,
      player_b_id TEXT NOT NULL,
      score_a INTEGER NOT NULL DEFAULT 0,
      score_b INTEGER NOT NULL DEFAULT 0,
      round_label TEXT DEFAULT '1. Tur',
      created_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS bican_ai_faq (
      id TEXT PRIMARY KEY,
      category TEXT NOT NULL DEFAULT 'Genel',
      question TEXT NOT NULL,
      keywords_json TEXT NOT NULL DEFAULT '[]',
      answer TEXT NOT NULL,
      action_route TEXT DEFAULT '',
      action_label TEXT DEFAULT '',
      priority INTEGER NOT NULL DEFAULT 5,
      hit_count INTEGER NOT NULL DEFAULT 0,
      is_active INTEGER NOT NULL DEFAULT 1,
      updated_by TEXT DEFAULT '',
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS bican_ai_logs (
      id TEXT PRIMARY KEY,
      user_id TEXT,
      query_text TEXT NOT NULL,
      intent TEXT NOT NULL DEFAULT 'UNANSWERED',
      matched_faq_id TEXT,
      response_text TEXT NOT NULL,
      confidence REAL NOT NULL DEFAULT 0,
      helpful INTEGER,
      created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_bican_logs_intent ON bican_ai_logs(intent, created_at DESC);

    CREATE TABLE IF NOT EXISTS home_leave_statuses (
      user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      is_on_leave INTEGER NOT NULL DEFAULT 0,
      return_date TEXT DEFAULT '',
      note TEXT DEFAULT '',
      updated_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS merchant_partners (
      id TEXT PRIMARY KEY,
      username TEXT UNIQUE NOT NULL,
      name TEXT NOT NULL,
      category TEXT NOT NULL DEFAULT 'Kafe / Yeme-İçme',
      address TEXT DEFAULT 'Biga Merkez',
      phone TEXT DEFAULT '',
      discount_title TEXT NOT NULL,
      discount_detail TEXT DEFAULT '',
      terms TEXT DEFAULT '',
      pin_hash TEXT NOT NULL,
      is_active INTEGER NOT NULL DEFAULT 1,
      total_redemptions INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS merchant_coupons (
      id TEXT PRIMARY KEY,
      merchant_id TEXT NOT NULL REFERENCES merchant_partners(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      code_6digit TEXT NOT NULL,
      hmac_secret TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'REDEEMED', 'EXPIRED')),
      expires_at TEXT NOT NULL,
      redeemed_at TEXT,
      redeemed_by_merchant_id TEXT,
      created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_merchant_coupons_lookup ON merchant_coupons(merchant_id, code_6digit, status);
  `);

  // === v5.0.0 Şema Göçleri (Idempotent) ===
  const safeAddCol = (table, colDef) => {
    try { db.exec(`ALTER TABLE ${table} ADD COLUMN ${colDef}`); } catch (_) {}
  };
  safeAddCol('dm_messages', 'reply_to_id TEXT');
  safeAddCol('dm_messages', 'deleted_at TEXT');
  safeAddCol('bican_ai_logs', "status TEXT DEFAULT 'LOGGED'");
  safeAddCol('bican_ai_logs', 'admin_answer TEXT');
  safeAddCol('bican_ai_logs', 'answered_by TEXT');
  safeAddCol('bican_ai_logs', 'answered_at TEXT');
  safeAddCol('dorm_tournaments', "format TEXT DEFAULT 'KNOCKOUT'");
  safeAddCol('dorm_tournaments', 'team_size INTEGER DEFAULT 1');
  safeAddCol('dorm_tournaments', 'registration_end TEXT');
  safeAddCol('dorm_tournaments', "rules TEXT DEFAULT ''");
  safeAddCol('dorm_tournaments', "prize TEXT DEFAULT ''");
  safeAddCol('dorm_tournaments', "venue TEXT DEFAULT ''");
  safeAddCol('crowd_reports', "source TEXT DEFAULT 'STUDENT'");
  safeAddCol('crowd_reports', 'weight REAL DEFAULT 1.0');
  safeAddCol('laundry_staff', "staff_category TEXT DEFAULT 'LAUNDRY'");
  safeAddCol('laundry_staff', "assigned_floors_json TEXT DEFAULT '[]'");

  db.exec(`
    CREATE TABLE IF NOT EXISTS floor_channels (
      slug TEXT PRIMARY KEY,
      floor_number INTEGER NOT NULL,
      title TEXT NOT NULL,
      description TEXT DEFAULT '',
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS floor_messages (
      id TEXT PRIMARY KEY,
      channel_slug TEXT NOT NULL,
      sender_id TEXT NOT NULL,
      sender_username TEXT NOT NULL,
      sender_name TEXT NOT NULL,
      sender_role TEXT NOT NULL DEFAULT 'STAFF',
      body TEXT NOT NULL DEFAULT '',
      image_url TEXT,
      reply_to_id TEXT,
      deleted_at TEXT,
      created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_floor_messages_slug ON floor_messages(channel_slug, created_at DESC);
  `);

  const defaultFloors = [
    ['kat-0', 0, 'Kat 0 (Zemin) Kanalı', 'Zemin kat görevlileri, kat sorumluları ve idare iletişim kanalı'],
    ['kat-1', 1, 'Kat 1 Kanalı', '1. Kat görevlileri, kat sorumluları ve idare iletişim kanalı'],
    ['kat-2', 2, 'Kat 2 Kanalı', '2. Kat görevlileri, kat sorumluları ve idare iletişim kanalı'],
    ['kat-3', 3, 'Kat 3 Kanalı', '3. Kat görevlileri, kat sorumluları ve idare iletişim kanalı'],
  ];
  const insertFloorCh = db.prepare(`
    INSERT OR IGNORE INTO floor_channels (slug, floor_number, title, description, is_active, created_at)
    VALUES (?, ?, ?, ?, 1, ?)
  `);
  for (const [slug, fnum, title, desc] of defaultFloors) {
    insertFloorCh.run(slug, fnum, title, desc, now);
  }

  const { ensureDefaultBicanFaqs } = require('../modules/bicanAiService');
  ensureDefaultBicanFaqs(db);

  const existingStaff = db.prepare('SELECT id FROM laundry_staff LIMIT 1').get();
  if (!existingStaff) {
    const stf = config.bootstrapLaundryStaff || {};
    db.prepare(`
      INSERT INTO laundry_staff (id, username, display_name, password_hash, is_active, is_on_duty, created_at)
      VALUES (?, ?, ?, ?, 1, 1, ?)
    `).run(
      generateId('lstf'),
      stf.username || 'camasir1',
      stf.displayName || 'Çamaşırhane Görevlisi',
      hashPassword(stf.password || 'SalyaCamasir2026!'),
      now
    );
  }


  // v5.1.0: laundry_bookings CHECK constraint + partial UNIQUE index idempotent migration
  try {
    const tbl = db.prepare("SELECT sql FROM sqlite_master WHERE type='table' AND name='laundry_bookings'").get();
    if (tbl && tbl.sql && (!tbl.sql.includes('CANCELLED_BY_STAFF') || !tbl.sql.includes('CANCELLED_MAINTENANCE'))) {
      const cols = db.prepare("PRAGMA table_info(laundry_bookings)").all().map((c) => c.name);
      const colList = cols.join(', ');
      const newSql = tbl.sql
        .replace(/CREATE TABLE\s+(?:IF NOT EXISTS\s+)?["`]?laundry_bookings["`]?/i, 'CREATE TABLE laundry_bookings_v51')
        .replace(
          /CHECK\s*\(\s*status\s+IN\s*\([^)]+\)\s*\)/i,
          "CHECK (status IN ('BOOKED', 'WASHING', 'WASH_DONE', 'DRYING', 'DONE', 'COMPLETED', 'CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE', 'NO_SHOW'))"
        );
      db.pragma('foreign_keys = OFF');
      db.exec('BEGIN IMMEDIATE');
      try {
        db.exec('DROP TABLE IF EXISTS laundry_bookings_v51');
        db.exec(newSql);
        db.exec(`INSERT INTO laundry_bookings_v51 (${colList}) SELECT ${colList} FROM laundry_bookings`);
        db.exec('DROP TABLE laundry_bookings');
        db.exec('ALTER TABLE laundry_bookings_v51 RENAME TO laundry_bookings');
        db.exec('CREATE INDEX IF NOT EXISTS idx_lnd_book_date ON laundry_bookings(booking_date, start_time, status)');
        db.exec('CREATE INDEX IF NOT EXISTS idx_lnd_book_user ON laundry_bookings(user_id, booking_date)');
        db.exec('COMMIT');
      } catch (migErr) {
        db.exec('ROLLBACK');
        throw migErr;
      } finally {
        db.pragma('foreign_keys = ON');
      }
    }
    db.exec(`
      /* ends_at check handled below */
      CREATE UNIQUE INDEX IF NOT EXISTS idx_lnd_active_slot
      ON laundry_bookings(machine_id, booking_date, start_time)
      WHERE status IN ('BOOKED', 'WASHING', 'WASH_DONE', 'DRYING')
    `);
    const bCols = db.prepare('PRAGMA table_info(laundry_bookings)').all().map((c) => c.name);
    if (!bCols.includes('ends_at')) {
      db.exec('ALTER TABLE laundry_bookings ADD COLUMN ends_at TEXT');
    }
  } catch (e) {
    console.warn('[DB MIGRATION v5.1 laundry_bookings]', e.message);
  }

  // v5.1.1: Mevcut DB'lerde CHECK kısıt göçleri (dorm_announcements.priority, lost_found.moderation_status, users.theme_mode)
  const migrateTableCheck = (tableName, mustContain, regex, replacement, rebuildIndexes = []) => {
    try {
      const tbl = db.prepare("SELECT sql FROM sqlite_master WHERE type='table' AND name=?").get(tableName);
      if (tbl && tbl.sql && !tbl.sql.includes(mustContain)) {
        const cols = db.prepare(`PRAGMA table_info(${tableName})`).all().map((c) => c.name);
        const colList = cols.join(', ');
        const tmpName = `${tableName}_v511`;
        const newSql = tbl.sql
          .replace(new RegExp(`CREATE TABLE\\s+(?:IF NOT EXISTS\\s+)?["\`]?${tableName}["\`]?`, 'i'), `CREATE TABLE ${tmpName}`)
          .replace(regex, replacement);
        db.pragma('foreign_keys = OFF');
        db.exec('BEGIN IMMEDIATE');
        try {
          db.exec(`DROP TABLE IF EXISTS ${tmpName}`);
          db.exec(newSql);
          db.exec(`INSERT INTO ${tmpName} (${colList}) SELECT ${colList} FROM ${tableName}`);
          db.exec(`DROP TABLE ${tableName}`);
          db.exec(`ALTER TABLE ${tmpName} RENAME TO ${tableName}`);
          for (const idxSql of rebuildIndexes) db.exec(idxSql);
          db.exec('COMMIT');
        } catch (err) {
          db.exec('ROLLBACK');
          throw err;
        } finally {
          db.pragma('foreign_keys = ON');
        }
      }
    } catch (e) {
      console.warn(`[DB MIGRATION v5.1.1 ${tableName}]`, e.message);
    }
  };
  migrateTableCheck(
    'dorm_announcements',
    'IMPORTANT',
    /CHECK\s*\(\s*priority\s+IN\s*\([^)]+\)\s*\)/i,
    "CHECK (priority IN ('NORMAL', 'IMPORTANT', 'URGENT'))"
  );
  migrateTableCheck(
    'lost_found',
    'REMOVED_BY_ADMIN',
    /CHECK\s*\(\s*moderation_status\s+IN\s*\([^)]+\)\s*\)/i,
    "CHECK (moderation_status IN ('PUBLISHED', 'PENDING_MODERATION', 'APPROVED', 'REJECTED', 'REMOVED_BY_ADMIN'))",
    ['CREATE INDEX IF NOT EXISTS idx_lf_open ON lost_found(status, moderation_status, created_at DESC)']
  );
  migrateTableCheck(
    'users',
    "'system'",
    /CHECK\s*\(\s*theme_mode\s+IN\s*\([^)]+\)\s*\)/i,
    "CHECK (theme_mode IN ('light', 'dark', 'system'))"
  );

  db.exec(`
    CREATE TABLE IF NOT EXISTS cargo_notifications (
      id TEXT PRIMARY KEY,
      room_no TEXT NOT NULL,
      recipient_user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
      carrier TEXT DEFAULT '',
      note TEXT DEFAULT '',
      status TEXT NOT NULL DEFAULT 'WAITING' CHECK (status IN ('WAITING', 'DELIVERED')),
      created_by TEXT NOT NULL,
      created_by_name TEXT DEFAULT '',
      created_at TEXT NOT NULL,
      delivered_at TEXT
    );
    CREATE INDEX IF NOT EXISTS idx_cargo_room_status ON cargo_notifications(room_no, status, created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_cargo_user_status ON cargo_notifications(recipient_user_id, status, created_at DESC);
  `);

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
  closeDatabase,
};
