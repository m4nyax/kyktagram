const os = require('os');
const fs = require('fs');
const path = require('path');
const { execSync } = require('child_process');
const config = require('../config');
const { getStorageStats, safeUnlink } = require('../media/processor');
const { nowIso, addDaysIso } = require('../utils/time');
const { notifyAdmins } = require('./fcm');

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
    activeSessions: db.prepare('SELECT COUNT(*) AS c FROM user_sessions WHERE revoked = 0').get().c,
    pendingModeration: db.prepare("SELECT COUNT(*) AS c FROM moderation_queue WHERE status = 'PENDING'").get().c,
    openReports: db.prepare("SELECT COUNT(*) AS c FROM reports WHERE status = 'OPEN'").get().c,
    activeStories: db.prepare("SELECT COUNT(*) AS c FROM stories WHERE moderation_status IN ('PUBLISHED','APPROVED') AND expires_at > ?").get(nowIso()).c,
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

  // Son 14 yedekten eskisini temizle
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

async function runMaintenanceCleanup(db) {
  const now = nowIso();
  const report = { expiredStories: 0, expiredGel: 0, purgedListings: 0, cleanedOtps: 0 };

  // 1. 24 saati dolan hikayelerin dosyalarını ve kayıtlarını temizle
  const expiredStories = db.prepare('SELECT id, file_path FROM stories WHERE expires_at <= ?').all(now);
  for (const s of expiredStories) {
    safeUnlink(s.file_path);
    db.prepare('DELETE FROM stories WHERE id = ?').run(s.id);
    report.expiredStories += 1;
  }

  // 2. Süresi geçen Gel etkinliklerini EXPIRED yap
  const gelRes = db
    .prepare("UPDATE events_gel SET status = 'EXPIRED', updated_at = ? WHERE status IN ('OPEN', 'FULL') AND event_time < ?")
    .run(now, now);
  report.expiredGel = gelRes.changes;

  // 3. 30 günden eski satılmış/kapanmış ilanların medyalarını temizle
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

  // 4. Süresi dolan OTP kayıtlarını sil
  const otpRes = db.prepare('DELETE FROM otp_verifications WHERE expires_at < ?').run(now);
  report.cleanedOtps = otpRes.changes;

  // 5. Disk kotası eşik kontrolü ve otomatik bildirim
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
  runMaintenanceCleanup,
};
