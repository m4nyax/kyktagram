const Fastify = require('fastify');
const cors = require('@fastify/cors');
const multipart = require('@fastify/multipart');
const rateLimit = require('@fastify/rate-limit');
const fastifyStatic = require('@fastify/static');
const websocket = require('@fastify/websocket');
const jwt = require('jsonwebtoken');

const config = require('./config');
const { initDatabase, getDb } = require('./db/database');
const {
  incrementRequestCounter,
  getServerHealth,
  runBackup,
  runMaintenanceCleanup,
  sendNightlyTelegramSummary,
} = require('./services/health');
const { registerSocket, startHeartbeat } = require('./services/realtime');
const { getTurkeyDateKey, nowIso } = require('./utils/time');
const authRoutes = require('./modules/authRoutes');
const { socialRoutes } = require('./modules/socialRoutes');
const campusRoutes = require('./modules/campusRoutes');
const v3Routes = require('./modules/v3Routes');
const adminRoutes = require('./modules/adminRoutes');

function handleRealtimeSocket(socket, req) {
  try {
    const token = (req.query && req.query.token) || '';
    const payload = jwt.verify(token, config.jwtAccessSecret);
    registerSocket({ userId: payload.sub, role: payload.role || 'STUDENT', socket });
    socket.send(JSON.stringify({ type: 'CONNECTED', userId: payload.sub, role: payload.role, serverTime: nowIso() }));
  } catch {
    socket.close(1008, 'Yetkisiz');
  }
}

async function buildServer({ dbPath = null, logger = false } = {}) {
  initDatabase(dbPath);

  const fastify = Fastify({
    logger,
    bodyLimit: 10 * 1024 * 1024,
  });

  await fastify.register(cors, { origin: true });
  await fastify.register(rateLimit, {
    max: 240,
    timeWindow: '1 minute',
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

  fastify.get('/health', async () => ({
    ok: true,
    version: '2.0.0',
    service: 'kyktagram-backend',
    dorm: config.defaultDorm,
  }));

  fastify.get('/local-status', async (request, reply) => {
    const h = getServerHealth(getDb());
    reply.type('text/html; charset=utf-8').send(`<!DOCTYPE html>
<html lang="tr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>KYKTagram Sunucu Durumu v2.0</title>
<style>body{background:#000;color:#fff;font-family:monospace;padding:20px;max-width:560px;margin:auto}
.card{border:1px solid #333;padding:14px;margin-bottom:12px;border-radius:8px}h1{font-size:18px;letter-spacing:1px}
.k{color:#999}.v{font-weight:bold}</style></head><body>
<h1>SALYASÜMÜKOĞULLARI STUDIO // SUNUCU v2.0</h1>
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

  return fastify;
}

function checkNightly0400Schedule(db) {
  const trNow = new Date(Date.now() + 3 * 60 * 60 * 1000);
  const trHour = trNow.getUTCHours();
  if (trHour !== 4) return;
  const todayKey = getTurkeyDateKey();
  const last = db.prepare("SELECT value FROM server_settings WHERE key = 'last_nightly_summary_date'").get();
  if (last && last.value === todayKey) return;

  try {
    runBackup(db);
  } catch {}
  sendNightlyTelegramSummary(db).catch(() => {});
  db.prepare('INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)')
    .run('last_nightly_summary_date', todayKey, nowIso());
}

if (require.main === module) {
  buildServer({ logger: true })
    .then(async (app) => {
      await app.listen({ port: config.port, host: config.host });
      startHeartbeat(25000);
      setInterval(() => runMaintenanceCleanup(getDb()).catch(() => {}), 60 * 60 * 1000);
      setInterval(() => checkNightly0400Schedule(getDb()), 15 * 60 * 1000);
    })
    .catch((err) => {
      console.error(err);
      process.exit(1);
    });
}

module.exports = { buildServer };
