const os = require('os');
const fs = require('fs');
const path = require('path');
const { execSync } = require('child_process');
const config = require('../config');
const { getStorageStats, safeUnlink } = require('../media/processor');
const { encryptBufferAesGcm } = require('../utils/crypto');
const { nowIso, addDaysIso } = require('../utils/time');
const { notifyAdmins, isFcmConfigured } = require('./fcm');
const { sendTelegramText } = require('./authChannels');
const { getOnlineUserCount } = require('./realtime');

let requestCounter = 0;

function incrementRequestCounter() {
  requestCounter += 1;
}

function getTermuxBatteryInfo() {
  try {
    const out = execSync('termux-battery-status', { timeout: 1500, stdio: ['ignore', 'pipe', 'ignore'] }).toString('utf8');
    const parsed = JSON.parse(out);
    return {
      available: true,
      percentage: parsed.percentage ?? null,
      temperatureC: parsed.temperature ?? null,
      status: parsed.status || 'UNKNOWN',
      plugged: parsed.plugged || 'UNKNOWN',
    };
  } catch {
    return {
      available: false,
      percentage: null,
      temperatureC: null,
      status: 'NON_TERMUX_HOST',
      plugged: 'N/A',
    };
  }
}

function getServerHealth(db) {
  const mem = process.memoryUsage();
  const totalMemMb = Math.round(os.totalmem() / (1024 * 1024));
  const freeMemMb = Math.round(os.freemem() / (1024 * 1024));

  const storage = getStorageStats();
  const battery = getTermuxBatteryInfo();

  const stats = {
    totalUsers: db.prepare('SELECT COUNT(*) AS c FROM users').get().c,
    onlineUsers: getOnlineUserCount(),
    activeSessions: db.prepare('SELECT COUNT(*) AS c FROM user_sessions WHERE revoked = 0').get().c,
    pendingModeration: db.prepare("SELECT COUNT(*) AS c FROM moderation_queue WHERE status = 'PENDING'").get().c,
    pendingListings: db.prepare("SELECT COUNT(*) AS c FROM listings WHERE moderation_status = 'PENDING_MODERATION'").get().c,
    openReports: db.prepare("SELECT COUNT(*) AS c FROM reports WHERE status = 'OPEN'").get().c,
    activeStories: db.prepare("SELECT COUNT(*) AS c FROM stories WHERE moderation_status IN ('PUBLISHED','APPROVED') AND expires_at > ?").get(nowIso()).c,
    fcmConfigured: isFcmConfigured(),
    totalRequestsSinceBoot: requestCounter,
  };

  const settingsRows = db.prepare('SELECT key, value FROM server_settings').all();
  const settings = {};
  for (const r of settingsRows) settings[r.key] = r.value;

  return {
    timestamp: nowIso(),
    uptimeSeconds: Math.round(process.uptime()),
    cpuLoad1m: Number(os.loadavg()[0].toFixed(2)),
    memory: {
      processRssMb: Math.round(mem.rss / (1024 * 1024)),
      heapUsedMb: Math.round(mem.heapUsed / (1024 * 1024)),
      systemUsedMb: totalMemMb - freeMemMb,
      systemTotalMb: totalMemMb,
    },
    storage,
    battery,
    stats,
    settings,
  };
}

function runBackup(db) {
  fs.mkdirSync(config.paths.backupDir, { recursive: true });
  const stamp = nowIso().replace(/[:.]/g, '-');
  const dest = path.join(config.paths.backupDir, `kyktagram-${stamp}.db`);
  db.exec(`VACUUM INTO '${dest.replace(/'/g, "''")}'`);

  const files = fs
    .readdirSync(config.paths.backupDir)
    .filter((f) => f.endsWith('.db'))
    .sort()
    .reverse();
  for (const old of files.slice(14)) {
    safeUnlink(path.join(config.paths.backupDir, old));
  }

  const now = nowIso();
  db.prepare("INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES ('last_backup_at', ?, ?)").run(now, now);
  return { backupFile: path.basename(dest), createdAt: now };
}


async function sendBackupFileToTelegram(db) {
  const backupInfo = runBackup(db);
  const fullPath = path.join(config.paths.backupDir, backupInfo.backupFile);
  const sizeKb = fs.existsSync(fullPath) ? Math.round(fs.statSync(fullPath).size / 1024) : 0;

  const row = db.prepare("SELECT value FROM server_settings WHERE key = 'admin_telegram_chat_id'").get();
  const chatId = row && row.value ? row.value.trim() : '';
  const botToken = (config.auth && config.auth.telegramBotToken) || '';
  if (!botToken) {
    return { sent: false, reason: 'telegram_bot_token_missing', ...backupInfo, sizeKb };
  }
  if (!chatId) {
    return { sent: false, reason: 'admin_telegram_chat_id_missing', ...backupInfo, sizeKb };
  }

  try {
    const rawBuf = fs.readFileSync(fullPath);
    const allowPlain = process.env.ALLOW_UNENCRYPTED_BACKUPS === 'true';
    const encKey = config.backupEncryptionKey || config.jwtAccessSecret || '';
    let uploadBuf = rawBuf;
    let uploadName = backupInfo.backupFile;
    let mime = 'application/x-sqlite3';
    let encrypted = false;

    if (!allowPlain && encKey.length >= 16) {
      uploadBuf = encryptBufferAesGcm(rawBuf, encKey);
      uploadName = `${backupInfo.backupFile}.enc`;
      mime = 'application/octet-stream';
      encrypted = true;
    }

    const uploadKb = Math.round(uploadBuf.length / 1024);
    const form = new FormData();
    form.append('chat_id', chatId);
    form.append(
      'caption',
      encrypted
        ? `🔒 KYKTagram Şifreli SQLite Yedeği (AES-256-GCM · ${uploadName} · ${uploadKb} KB)`
        : `KYKTagram SQLite Yedeği (${uploadName} · ${uploadKb} KB)`
    );
    form.append('document', new Blob([uploadBuf], { type: mime }), uploadName);

    const res = await fetch(`https://api.telegram.org/bot${botToken}/sendDocument`, {
      method: 'POST',
      body: form,
    });
    const data = await res.json().catch(() => ({}));
    return {
      sent: Boolean(res.ok && data.ok),
      encrypted,
      ...backupInfo,
      backupFile: uploadName,
      sizeKb: uploadKb,
      telegramResponse: data.description || null,
    };
  } catch (err) {
    return { sent: false, reason: err.message || 'telegram_upload_failed', ...backupInfo, sizeKb };
  }
}

async function sendNightlyTelegramSummary(db, backupInfo = null) {
  const row = db.prepare("SELECT value FROM server_settings WHERE key = 'admin_telegram_chat_id'").get();
  const chatId = row && row.value ? row.value.trim() : '';
  const h = getServerHealth(db);
  const since24h = addDaysIso(-1);
  const newUsers24h = db.prepare('SELECT COUNT(*) AS c FROM users WHERE created_at >= ?').get(since24h).c;
  const newPosts24h = db.prepare('SELECT COUNT(*) AS c FROM posts WHERE created_at >= ?').get(since24h).c;

  const text = [
    'KYKTagram Günlük Sunucu Özeti (04:00)',
    `Yurt: ${config.defaultDorm}`,
    `Toplam Üye: ${h.stats.totalUsers} (+${newUsers24h} son 24s)`,
    `Son 24s Post: ${newPosts24h}`,
    `Bekleyen Moderasyon: ${h.stats.pendingModeration} | İlan Onayı: ${h.stats.pendingListings} | Şikayet: ${h.stats.openReports}`,
    `Disk: ${h.storage.usedMb} MB / ${h.storage.quotaGb} GB (%${h.storage.usedPercent} - ${h.storage.level})`,
    `RAM: ${h.memory.processRssMb} MB | Pil: ${h.battery.available ? `%${h.battery.percentage} (${h.battery.temperatureC}°C)` : 'Termux dışı'}`,
    backupInfo ? `Yedek: ${backupInfo.backupFile}` : 'Yedek: Manuel özet',
  ].join('\n');

  if (!chatId) return { sent: false, reason: 'admin_telegram_chat_id_missing', preview: text };
  const res = await sendTelegramText(chatId, text);
  return { ...res, preview: text };
}

async function runMaintenanceCleanup(db) {
  const now = nowIso();
  const report = { expiredStories: 0, expiredGel: 0, purgedListings: 0, cleanedOtps: 0, expiredLostFound: 0, cleanedSpam: 0 };

  const expiredStories = db.prepare('SELECT id, file_path FROM stories WHERE expires_at <= ?').all(now);
  for (const s of expiredStories) {
    safeUnlink(s.file_path);
    db.prepare('DELETE FROM stories WHERE id = ?').run(s.id);
    report.expiredStories += 1;
  }

  const gelRes = db
    .prepare("UPDATE events_gel SET status = 'EXPIRED', updated_at = ? WHERE status IN ('OPEN', 'FULL') AND event_time < ?")
    .run(now, now);
  report.expiredGel = gelRes.changes;

  // 7 günden eski Kayıp & Buluntu ilanlarını arşivle ve fotoğrafını temizle
  const expiredLf = db.prepare("SELECT id, photo_path FROM lost_found WHERE status = 'OPEN' AND expires_at <= ?").all(now);
  for (const lf of expiredLf) {
    safeUnlink(lf.photo_path);
    db.prepare("UPDATE lost_found SET status = 'ARCHIVED', photo_path = NULL WHERE id = ?").run(lf.id);
    report.expiredLostFound += 1;
  }

  const cutoff30 = addDaysIso(-30);
  const oldListings = db
    .prepare("SELECT id FROM listings WHERE status IN ('SOLD', 'CLOSED') AND updated_at < ?")
    .all(cutoff30);
  for (const l of oldListings) {
    const medias = db.prepare('SELECT file_path, thumb_path FROM listing_media WHERE listing_id = ?').all(l.id);
    for (const m of medias) {
      safeUnlink(m.file_path);
      safeUnlink(m.thumb_path);
    }
    db.prepare('DELETE FROM listing_media WHERE listing_id = ?').run(l.id);
    report.purgedListings += 1;
  }

  const otpRes = db.prepare('DELETE FROM otp_verifications WHERE expires_at < ?').run(now);
  report.cleanedOtps = otpRes.changes;

  // 24 saatten eski spam kayıtlarını temizle
  const cutoff1d = addDaysIso(-1);
  const spmRes = db.prepare('DELETE FROM spam_strikes WHERE created_at < ?').run(cutoff1d);
  report.cleanedSpam = spmRes.changes;

  // 90 günlük KVKK & disk koruma temizliği
  const cutoff90d = addDaysIso(-90);
  report.kvkkCleanedNotifications = 0;
  report.kvkkCleanedSessions = 0;
  report.kvkkCleanedClientErrors = 0;
  report.kvkkCleanedDeadTokens = 0;
  try {
    report.kvkkCleanedNotifications = db.prepare('DELETE FROM notifications WHERE is_read = 1 AND created_at < ?').run(cutoff90d).changes;
    report.kvkkCleanedSessions = db.prepare('DELETE FROM user_sessions WHERE revoked = 1 AND created_at < ?').run(cutoff90d).changes;
    report.kvkkCleanedClientErrors = db.prepare('DELETE FROM client_error_logs WHERE created_at < ?').run(cutoff90d).changes;
    report.kvkkCleanedDeadTokens = db.prepare('DELETE FROM device_tokens WHERE last_error IS NOT NULL AND updated_at < ?').run(cutoff90d).changes;
  } catch (_) {}

  // Yetim medya (orphan file) disk taraması: 24 saatten eski ve DB'de referansı olmayan dosyaları sil (AUD-012)
  report.purgedOrphanFiles = 0;
  try {
    const mediaDir = config.paths.mediaDir;
    if (mediaDir && fs.existsSync(mediaDir)) {
      const referenced = new Set();
      const addRef = (p) => { if (p) referenced.add(path.resolve(String(p))); };
      const safeCollect = (sql) => {
        try {
          for (const row of db.prepare(sql).all()) {
            for (const v of Object.values(row)) addRef(v);
          }
        } catch (_) {}
      };
      safeCollect('SELECT file_path, thumb_path FROM post_media');
      safeCollect('SELECT file_path, thumb_path FROM listing_media');
      safeCollect('SELECT file_path FROM stories');
      safeCollect('SELECT avatar_path FROM users WHERE avatar_path IS NOT NULL');
      safeCollect('SELECT photo_path FROM lost_found WHERE photo_path IS NOT NULL');
      safeCollect('SELECT photo_path FROM laundry_lost_items WHERE photo_path IS NOT NULL');
      safeCollect('SELECT photo_path FROM maintenance_tickets WHERE photo_path IS NOT NULL');
      // URL bazlı medya kayıtlarını (kat kanalı fotoğrafları ve arıza fotoğrafları) da koru
      try {
        const addMediaUrl = (u) => {
          const s = String(u || '').trim();
          if (s.startsWith('/media/')) {
            addRef(path.join(mediaDir, s.slice('/media/'.length)));
          }
        };
        for (const r of db.prepare('SELECT image_url FROM floor_messages WHERE image_url IS NOT NULL').all()) {
          addMediaUrl(r.image_url);
        }
        for (const r of db.prepare('SELECT photo_url FROM maintenance_tickets WHERE photo_url IS NOT NULL').all()) {
          addMediaUrl(r.photo_url);
        }
      } catch (_) {}
      const cutoffMs = Date.now() - 24 * 60 * 60 * 1000;
      const walk = (dir) => {
        for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
          const full = path.join(dir, entry.name);
          if (entry.isDirectory()) walk(full);
          else if (entry.isFile()) {
            const st = fs.statSync(full);
            if (st.mtimeMs < cutoffMs && !referenced.has(path.resolve(full))) {
              safeUnlink(full);
              report.purgedOrphanFiles += 1;
            }
          }
        }
      };
      walk(mediaDir);
    }
    db.pragma('wal_checkpoint(TRUNCATE)');
  } catch (err) {
    console.warn('[HEALTH] Yetim medya / WAL temizlik uyarısı:', err.message);
  }

  const storage = getStorageStats();
  if (storage.level === 'CRITICAL') {
    db.prepare("INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES ('uploads_locked', 'true', ?)").run(now);
    await notifyAdmins(db, {
      title: 'KRİTİK DİSK UYARISI (%92+)',
      body: `Depolama %${storage.usedPercent} seviyesinde. Yeni medya yüklemeleri otomatik kilitlendi.`,
      entityType: 'STORAGE',
      entityId: 'critical',
    });
  } else if (storage.level === 'AGGRESSIVE' || storage.level === 'WARNING') {
    await notifyAdmins(db, {
      title: `Disk Kotası Uyarısı (%${storage.usedPercent})`,
      body: `Kullanılan alan: ${storage.usedMb} MB / ${storage.quotaGb} GB (${storage.level}).`,
      entityType: 'STORAGE',
      entityId: storage.level.toLowerCase(),
    });
  }

  db.prepare("INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES ('last_cleanup_at', ?, ?)").run(now, now);
  return report;
}

module.exports = {
  incrementRequestCounter,
  getServerHealth,
  runBackup,
  sendNightlyTelegramSummary,
  runMaintenanceCleanup,
  sendBackupFileToTelegram,
};
