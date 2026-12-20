const fs = require('fs');
const path = require('path');
const Fastify = require('fastify');
const cors = require('@fastify/cors');
const multipart = require('@fastify/multipart');
const rateLimit = require('@fastify/rate-limit');
const fastifyStatic = require('@fastify/static');
const websocket = require('@fastify/websocket');
const jwt = require('jsonwebtoken');

const config = require('./config');
const PKG_VERSION = require('../package.json').version || '5.1.0';
const { initDatabase, getDb, closeDatabase } = require('./db/database');
const {
  incrementRequestCounter,
  getServerHealth,
  runMaintenanceCleanup,
  sendNightlyTelegramSummary,
  sendBackupFileToTelegram,
} = require('./services/health');
const { reloadCustomBannedWords } = require('./moderation/engine');
const { registerSocket, startHeartbeat, emitToAll } = require('./services/realtime');
const { pushLog } = require('./services/logBuffer');
const { syncCanakkaleMenus } = require('./services/menuScraper');
const { notifyUser } = require('./services/fcm');
const { getTurkeyDateKey, nowIso } = require('./utils/time');
const authRoutes = require('./modules/authRoutes');
const { socialRoutes } = require('./modules/socialRoutes');
const campusRoutes = require('./modules/campusRoutes');
const v3Routes = require('./modules/v3Routes');
const adminRoutes = require('./modules/adminRoutes');
const { laundryMgmtRoutes, checkLaundryBookingNotifications } = require('./modules/laundryMgmtRoutes');
const { v26Routes, checkFavoriteMealNotifications } = require('./modules/v26Routes');
const { dormAdminRoutes } = require('./modules/dormAdminRoutes');
const { v4FeaturesRoutes } = require('./modules/v4FeaturesRoutes');
const { v5Routes } = require('./modules/v5Routes');

const LAUNDRY_PANEL_HTML = fs.readFileSync(path.join(__dirname, 'views', 'laundryStaffPanel.html'), 'utf8');
const DORM_MGMT_PANEL_HTML = fs.readFileSync(path.join(__dirname, 'views', 'dormManagementPanel.html'), 'utf8');
const MERCHANT_VERIFY_HTML = fs.readFileSync(path.join(__dirname, 'views', 'merchantVerifyPanel.html'), 'utf8');

function handleRealtimeSocket(socket, req) {
  try {
    const token = (req.query && req.query.token) || '';
    const payload = jwt.verify(token, config.jwtAccessSecret);
    const tokType = payload.typ || payload.type;
    const role = tokType === 'LAUNDRY_STAFF' ? 'LAUNDRY_STAFF' : (tokType === 'DORM_ADMIN' ? 'DORM_ADMIN' : (tokType === 'PERSONEL' ? (payload.staffRole || 'PERSONEL') : (payload.role || 'STUDENT')));
    registerSocket({ userId: payload.sub, role, socket });
    socket.send(JSON.stringify({ type: 'CONNECTED', userId: payload.sub, role, serverTime: nowIso() }));
  } catch {
    socket.close(1008, 'Yetkisiz');
  }
}

async function buildServer({ dbPath = null, logger = false } = {}) {
  initDatabase(dbPath);
  reloadCustomBannedWords(getDb());

  const fastify = Fastify({
    logger,
    trustProxy: true,
    bodyLimit: 10 * 1024 * 1024,
  });

  await fastify.register(cors, {
    origin: (origin, cb) => {
      if (!origin) return cb(null, true); // Mobil APK / curl
      if (config.nodeEnv !== 'production') return cb(null, true);
      try {
        const u = new URL(origin);
        const exactAllowed = new Set([
          'https://kyktagram.duckdns.org',
          'https://m4nyax.github.io',
        ]);
        if (exactAllowed.has(u.origin) || u.hostname === 'localhost' || u.hostname === '127.0.0.1') {
          return cb(null, true);
        }
      } catch (_) {}
      return cb(null, false);
    },
  });
  await fastify.register(rateLimit, {
    max: 240,
    timeWindow: '1 minute',
    keyGenerator: (request) => {
      const authHeader = request.headers && request.headers.authorization;
      if (authHeader && authHeader.startsWith('Bearer ')) {
        try {
          const decoded = jwt.verify(authHeader.slice(7).trim(), config.jwtAccessSecret);
          if (decoded && decoded.sub) return `u:${decoded.sub}`;
        } catch (_) {}
      }
      return `ip:${request.ip}`;
    },
  });
  await fastify.register(multipart, {
    limits: {
      fileSize: config.storage.maxImageBytes,
      files: 4,
    },
  });
  await fastify.register(websocket);

  await fastify.register(fastifyStatic, {
    root: config.paths.publicStudioDir,
    prefix: '/static/studio/',
    decorateReply: false,
  });

  await fastify.register(fastifyStatic, {
    root: config.paths.mediaDir,
    prefix: '/media/',
    decorateReply: false,
  });

  fastify.addHook('onRequest', async () => {
    incrementRequestCounter();
  });

  // HTTP Güvenlik Başlıkları
  fastify.addHook('onSend', async (request, reply, payload) => {
    reply.header('X-Frame-Options', 'DENY');
    reply.header('X-Content-Type-Options', 'nosniff');
    reply.header('Referrer-Policy', 'strict-origin-when-cross-origin');
    reply.header('Permissions-Policy', 'camera=(self), microphone=(), geolocation=()');
    reply.header('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
    reply.header('Content-Security-Policy', "default-src 'self' https: data: blob: 'unsafe-inline' 'unsafe-eval'; frame-ancestors 'none';");
    return payload;
  });

  fastify.addHook('onResponse', async (request, reply) => {
    if (reply.statusCode >= 400 || request.url.startsWith('/api/v1/admin')) {
      pushLog({
        level: reply.statusCode >= 500 ? 'ERROR' : (reply.statusCode >= 400 ? 'WARN' : 'INFO'),
        method: request.method,
        url: request.url,
        statusCode: reply.statusCode,
      });
    }
  });

  fastify.addHook('onClose', async () => {
    closeDatabase();
  });

  fastify.setErrorHandler((error, request, reply) => {
    const code = error.statusCode || 500;
    pushLog({
      level: 'ERROR',
      method: request.method,
      url: request.url,
      statusCode: code,
      message: error.message || 'Sunucu hatası',
    });
    const publicMessage =
      code >= 500 && config.nodeEnv === 'production'
        ? 'Beklenmeyen sunucu hatası. Lütfen daha sonra tekrar deneyin.'
        : (error.message || 'Beklenmeyen sunucu hatası.');
    return reply.code(code).send({ error: publicMessage });
  });

  fastify.get('/health', async () => ({
    ok: true,
    version: PKG_VERSION,
    service: 'kyktagram-backend',
    dorm: config.defaultDorm,
  }));

  // İstemci Hata Telemetrisi (0 TL, hafif SQLite kayıt)
  fastify.post('/api/v1/client-errors', { config: { rateLimit: { max: 30, timeWindow: '1 minute' } } }, async (request, reply) => {
    const body = request.body || {};
    const msg = String(body.errorMessage || body.message || '').trim().slice(0, 600);
    if (!msg) return reply.code(400).send({ error: 'errorMessage zorunludur.' });
    let userId = null;
    const authHeader = request.headers && request.headers.authorization;
    if (authHeader && authHeader.startsWith('Bearer ')) {
      try {
        const decoded = jwt.verify(authHeader.slice(7).trim(), config.jwtAccessSecret);
        userId = decoded.sub || null;
      } catch (_) {}
    }
    const { generateId } = require('./utils/crypto');
    getDb().prepare(`
      INSERT INTO client_error_logs (id, user_id, app_name, app_version, platform, screen, error_message, stack_trace, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      generateId('cerr'),
      userId,
      String(body.appName || 'kyktagram').slice(0, 40),
      String(body.appVersion || '').slice(0, 30),
      String(body.platform || 'android').slice(0, 30),
      String(body.screen || '').slice(0, 80),
      msg,
      String(body.stackTrace || '').slice(0, 2000),
      nowIso()
    );
    return reply.code(201).send({ ok: true });
  });

  fastify.get('/camasirhane-ekrani', async (request, reply) => {
    return reply.type('text/html; charset=utf-8').send(LAUNDRY_PANEL_HTML);
  });

  fastify.get('/yurt-yonetimi', async (request, reply) => {
    return reply.type('text/html; charset=utf-8').send(DORM_MGMT_PANEL_HTML);
  });

  fastify.get('/esnaf-dogrulama', async (request, reply) => {
    return reply.type('text/html; charset=utf-8').send(MERCHANT_VERIFY_HTML);
  });

  fastify.get('/local-status', async (request, reply) => {
    const ip = String(request.ip || '');
    const isLoopback = ip === '127.0.0.1' || ip === '::1' || ip === '::ffff:127.0.0.1';
    if (!isLoopback && config.nodeEnv === 'production') {
      let authorized = false;
      const authHeader = request.headers && request.headers.authorization;
      if (authHeader && authHeader.startsWith('Bearer ')) {
        try {
          const decoded = jwt.verify(authHeader.slice(7).trim(), config.jwtAccessSecret);
          if (decoded && ['SUPER_ADMIN', 'MODERATOR'].includes(decoded.role)) authorized = true;
        } catch (_) {}
      }
      if (!authorized) {
        return reply.code(403).send({ error: 'Yerel durum sayfası yalnızca sunucu cihazından veya yönetici yetkisiyle görüntülenebilir.' });
      }
    }
    const h = getServerHealth(getDb());
    return reply.type('text/html; charset=utf-8').send(`<!DOCTYPE html>
<html lang="tr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>KYKTagram Sunucu Durumu v${PKG_VERSION}</title>
<style>body{background:#000;color:#fff;font-family:monospace;padding:20px;max-width:560px;margin:auto}
.card{border:1px solid #26262b;background:#0e0e11;padding:14px;margin-bottom:12px;border-radius:10px}h1{font-size:18px;letter-spacing:1px;color:#c8ff00}
.k{color:#a1a1aa}.v{font-weight:bold;color:#fff}</style></head><body>
<h1>SAYIN STUDIO // SUNUCU v${PKG_VERSION}</h1>
<div class="card"><div class="k">Yurt:</div><div class="v">${config.defaultDorm}</div>
<div class="k">Uptime / Çevrimiçi:</div><div class="v">${h.uptimeSeconds} sn · ${h.stats.onlineUsers} çevrimiçi</div>
<div class="k">RAM (Node RSS):</div><div class="v">${h.memory.processRssMb} MB / Sistem ${h.memory.systemUsedMb}/${h.memory.systemTotalMb} MB</div>
<div class="k">Depolama:</div><div class="v">${h.storage.usedMb} MB / ${h.storage.quotaGb} GB (%${h.storage.usedPercent} - ${h.storage.level})</div>
<div class="k">Pil / Sıcaklık:</div><div class="v">${h.battery.available ? `%${h.battery.percentage} · ${h.battery.temperatureC}°C (${h.battery.status})` : 'Termux dışı host'}</div>
<div class="k">Onay Bekleyen İlan / Moderasyon / Şikayet:</div><div class="v">${h.stats.pendingListings} / ${h.stats.pendingModeration} / ${h.stats.openReports}</div></div>
</body></html>`);
  });

  // Merkezi canlı WebSocket kanalı (/ws/realtime ve geriye dönük /ws/dm)
  fastify.get('/ws/realtime', { websocket: true }, handleRealtimeSocket);
  fastify.get('/ws/dm', { websocket: true }, handleRealtimeSocket);

  await fastify.register(authRoutes);
  await fastify.register(socialRoutes);
  await fastify.register(campusRoutes);
  await fastify.register(v3Routes);
  await fastify.register(adminRoutes);
  await fastify.register(laundryMgmtRoutes);
  await fastify.register(v26Routes);
  await fastify.register(dormAdminRoutes);
  await fastify.register(v4FeaturesRoutes);
  await fastify.register(v5Routes);

  return fastify;
}

function checkNightly0400Schedule(db) {
  const trNow = new Date(Date.now() + 3 * 60 * 60 * 1000);
  const trHour = trNow.getUTCHours();
  if (trHour !== 4) return;
  const todayKey = getTurkeyDateKey();
  const last = db.prepare("SELECT value FROM server_settings WHERE key = 'last_nightly_summary_date'").get();
  if (last && last.value === todayKey) return;

  db.prepare('INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)')
    .run('last_nightly_summary_date', todayKey, nowIso());
  sendBackupFileToTelegram(db)
    .then((bk) => sendNightlyTelegramSummary(db, bk))
    .catch(() => {
      try { const { runBackup } = require('./services/health'); runBackup(db); } catch (_) {}
      sendNightlyTelegramSummary(db).catch(() => {});
    });
}

function checkAutoMenuSyncSchedule(db) {
  const enabled = db.prepare("SELECT value FROM server_settings WHERE key = 'menu_auto_sync_enabled'").get();
  if (enabled && enabled.value === 'false') return;
  const trNow = new Date(Date.now() + 3 * 60 * 60 * 1000);
  if (trNow.getUTCHours() !== 0) return;
  const todayKey = getTurkeyDateKey();
  const last = db.prepare("SELECT value FROM server_settings WHERE key = 'last_auto_menu_date'").get();
  if (last && last.value === todayKey) return;
  db.prepare('INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)')
    .run('last_auto_menu_date', todayKey, nowIso());
  syncCanakkaleMenus(db, { days: 7, force: false, notifyOnFail: true }).catch(() => {});
}

async function checkFinishedLaundryMachines(db) {
  const now = nowIso();
  const finished = db.prepare("SELECT * FROM laundry_machines WHERE status IN ('RUNNING', 'DONE') AND ends_at <= ? AND notified_done = 0").all(now);
  for (const m of finished) {
    db.prepare("UPDATE laundry_machines SET status = 'DONE', notified_done = 1, updated_at = ? WHERE id = ?").run(now, m.id);
    if (m.user_id) {
      await notifyUser(db, {
        userId: m.user_id,
        type: 'LAUNDRY_DONE',
        groupKey: `lnd:${m.id}`,
        title: `${m.label} Süresi Doldu!`,
        body: 'Çamaşırların hazır. Aldıktan sonra uygulamadan makineyi "Boşalt" yapabilirsin.',
        entityType: 'LAUNDRY',
        entityId: m.id,
      }).catch(() => {});
    }
    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY', machineId: m.id });
  }
}

if (require.main === module) {
  buildServer({ logger: true })
    .then(async (app) => {
      await app.listen({ port: config.port, host: config.host });
      startHeartbeat(25000);
      setInterval(() => runMaintenanceCleanup(getDb()).catch(() => {}), 60 * 60 * 1000);
      setInterval(() => checkNightly0400Schedule(getDb()), 15 * 60 * 1000);
      setInterval(() => checkAutoMenuSyncSchedule(getDb()), 15 * 60 * 1000);
      setInterval(() => checkFinishedLaundryMachines(getDb()).catch(() => {}), 60 * 1000);
      setInterval(() => checkLaundryBookingNotifications(getDb()).catch(() => {}), 60 * 1000);
      setInterval(() => checkFavoriteMealNotifications(getDb()).catch(() => {}), 10 * 60 * 1000);
      syncCanakkaleMenus(getDb(), { days: 7, force: false, notifyOnFail: false }).catch(() => {});
    })
    .catch((err) => {
      console.error(err);
      process.exit(1);
    });
}

module.exports = { buildServer };
