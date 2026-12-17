const path = require('path');
const Fastify = require('fastify');
const cors = require('@fastify/cors');
const multipart = require('@fastify/multipart');
const rateLimit = require('@fastify/rate-limit');
const fastifyStatic = require('@fastify/static');
const websocket = require('@fastify/websocket');
const jwt = require('jsonwebtoken');

const config = require('./config');
const { initDatabase, getDb } = require('./db/database');
const { incrementRequestCounter, getServerHealth, runBackup, runMaintenanceCleanup } = require('./services/health');
const authRoutes = require('./modules/authRoutes');
const { socialRoutes, dmSockets } = require('./modules/socialRoutes');
const campusRoutes = require('./modules/campusRoutes');
const adminRoutes = require('./modules/adminRoutes');

async function buildServer({ dbPath = null, logger = false } = {}) {
  initDatabase(dbPath);

  const fastify = Fastify({
    logger,
    bodyLimit: 10 * 1024 * 1024,
  });

  await fastify.register(cors, { origin: true });
  await fastify.register(rateLimit, {
    max: 180,
    timeWindow: '1 minute',
  });
  await fastify.register(multipart, {
    limits: {
      fileSize: config.storage.maxImageBytes,
      files: 4,
    },
  });
  await fastify.register(websocket);

  // Statik Studio logoları
  await fastify.register(fastifyStatic, {
    root: config.paths.publicStudioDir,
    prefix: '/static/studio/',
    decorateReply: false,
  });

  // Sıkıştırılmış kullanıcı medyaları
  await fastify.register(fastifyStatic, {
    root: config.paths.mediaDir,
    prefix: '/media/',
    decorateReply: false,
  });

  fastify.addHook('onRequest', async () => {
    incrementRequestCounter();
  });

  // Sağlık kontrolü ve eski telefon yerel monokrom durum sayfası (ekstra 3. APK gerekmeden)
  fastify.get('/health', async () => ({ ok: true, service: 'kyktagram-backend', dorm: config.defaultDorm }));

  fastify.get('/local-status', async (request, reply) => {
    const h = getServerHealth(getDb());
    reply.type('text/html; charset=utf-8').send(`<!DOCTYPE html>
<html lang="tr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>KYKTagram Sunucu Durumu</title>
<style>body{background:#000;color:#fff;font-family:monospace;padding:20px;max-width:560px;margin:auto}
.card{border:1px solid #333;padding:14px;margin-bottom:12px;border-radius:8px}h1{font-size:18px;letter-spacing:1px}
.k{color:#999}.v{font-weight:bold}</style></head><body>
<h1>SALYASÜMÜKOĞULLARI STUDIO // SUNUCU</h1>
<div class="card"><div class="k">Yurt:</div><div class="v">${config.defaultDorm}</div>
<div class="k">Uptime:</div><div class="v">${h.uptimeSeconds} sn</div>
<div class="k">RAM (Node RSS):</div><div class="v">${h.memory.processRssMb} MB / Sistem ${h.memory.systemUsedMb}/${h.memory.systemTotalMb} MB</div>
<div class="k">Depolama:</div><div class="v">${h.storage.usedMb} MB / ${h.storage.quotaGb} GB (%${h.storage.usedPercent} - ${h.storage.level})</div>
<div class="k">Pil / Sıcaklık:</div><div class="v">${h.battery.available ? `%${h.battery.percentage} · ${h.battery.temperatureC}°C (${h.battery.status})` : 'Termux dışı host'}</div>
<div class="k">Bekleyen Moderasyon / Şikayet:</div><div class="v">${h.stats.pendingModeration} / ${h.stats.openReports}</div></div>
</body></html>`);
  });

  // WebSocket DM canlı kanalı (/ws/dm?token=...)
  fastify.get('/ws/dm', { websocket: true }, (socket, req) => {
    try {
      const token = (req.query && req.query.token) || '';
      const payload = jwt.verify(token, config.jwtAccessSecret);
      const uid = payload.sub;
      if (!dmSockets.has(uid)) dmSockets.set(uid, new Set());
      dmSockets.get(uid).add(socket);
      socket.on('close', () => {
        const s = dmSockets.get(uid);
        if (s) {
          s.delete(socket);
          if (s.size === 0) dmSockets.delete(uid);
        }
      });
    } catch {
      socket.close(1008, 'Yetkisiz');
    }
  });

  await fastify.register(authRoutes);
  await fastify.register(socialRoutes);
  await fastify.register(campusRoutes);
  await fastify.register(adminRoutes);

  return fastify;
}

if (require.main === module) {
  buildServer({ logger: true })
    .then(async (app) => {
      await app.listen({ port: config.port, host: config.host });
      // Saatlik TTL/temizlik + günlük yedekleme
      setInterval(() => runMaintenanceCleanup(getDb()).catch(() => {}), 60 * 60 * 1000);
      setInterval(() => {
        try {
          runBackup(getDb());
        } catch {}
      }, 24 * 60 * 60 * 1000);
    })
    .catch((err) => {
      console.error(err);
      process.exit(1);
    });
}

module.exports = { buildServer };
