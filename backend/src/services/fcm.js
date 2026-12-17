const fs = require('fs');
const crypto = require('crypto');
const config = require('../config');
const { generateId } = require('../utils/crypto');
const { nowIso } = require('../utils/time');

let cachedSa = null;
let cachedAccessToken = null;
let cachedTokenExpiry = 0;

function loadServiceAccount() {
  if (cachedSa) return cachedSa;
  if (!config.fcm.serviceAccountPath || !fs.existsSync(config.fcm.serviceAccountPath)) {
    return null;
  }
  try {
    cachedSa = JSON.parse(fs.readFileSync(config.fcm.serviceAccountPath, 'utf8'));
    return cachedSa;
  } catch {
    return null;
  }
}

function base64url(input) {
  return Buffer.from(input)
    .toString('base64')
    .replace(/=/g, '')
    .replace(/\+/g, '-')
    .replace(/\//g, '_');
}

async function getGoogleAccessToken(sa) {
  const now = Math.floor(Date.now() / 1000);
  if (cachedAccessToken && now < cachedTokenExpiry - 60) {
    return cachedAccessToken;
  }
  const header = base64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claim = base64url(
    JSON.stringify({
      iss: sa.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat: now,
      exp: now + 3600,
    })
  );
  const signer = crypto.createSign('RSA-SHA256');
  signer.update(`${header}.${claim}`);
  const signature = signer
    .sign(sa.private_key, 'base64')
    .replace(/=/g, '')
    .replace(/\+/g, '-')
    .replace(/\//g, '_');

  const assertion = `${header}.${claim}.${signature}`;
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: `grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer&assertion=${assertion}`,
  });
  if (!res.ok) throw new Error(`FCM OAuth hata: ${res.status}`);
  const data = await res.json();
  cachedAccessToken = data.access_token;
  cachedTokenExpiry = now + (data.expires_in || 3600);
  return cachedAccessToken;
}

async function sendFcmPush({ token, title, body, data = {} }) {
  const sa = loadServiceAccount();
  if (!sa || !token) {
    return { delivered: false, mode: 'local_only' };
  }
  try {
    const accessToken = await getGoogleAccessToken(sa);
    const url = `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`;
    const strData = {};
    for (const [k, v] of Object.entries(data)) strData[k] = String(v ?? '');

    const res = await fetch(url, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${accessToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        message: {
          token,
          notification: { title, body },
          data: strData,
          android: { priority: 'high' },
        },
      }),
    });
    return { delivered: res.ok, status: res.status };
  } catch (err) {
    return { delivered: false, error: err.message };
  }
}

async function notifyUser(db, { userId, actorId = null, type, groupKey, title, body, entityType = null, entityId = null }) {
  const id = generateId('ntf');
  db.prepare(`
    INSERT INTO notifications (id, user_id, actor_id, group_key, type, title, body, entity_type, entity_id, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `).run(id, userId, actorId, groupKey || `${type}:${entityId || id}`, type, title, body, entityType, entityId, nowIso());

  const user = db.prepare('SELECT fcm_token FROM users WHERE id = ?').get(userId);
  if (user && user.fcm_token) {
    await sendFcmPush({
      token: user.fcm_token,
      title,
      body,
      data: { type, entityType: entityType || '', entityId: entityId || '' },
    });
  }
  return id;
}

async function notifyAdmins(db, { title, body, entityType = 'MODERATION', entityId = '' }) {
  const admins = db
    .prepare("SELECT id, fcm_token FROM users WHERE role IN ('MODERATOR', 'SUPER_ADMIN') AND status = 'ACTIVE'")
    .all();

  for (const admin of admins) {
    await notifyUser(db, {
      userId: admin.id,
      type: 'ADMIN_ALERT',
      groupKey: `admin:${entityType}:${entityId}`,
      title,
      body,
      entityType,
      entityId,
    });
  }
}

module.exports = {
  sendFcmPush,
  notifyUser,
  notifyAdmins,
};
