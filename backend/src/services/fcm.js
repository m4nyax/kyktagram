const fs = require('fs');
const crypto = require('crypto');
const config = require('../config');
const { generateId } = require('../utils/crypto');
const { nowIso } = require('../utils/time');
const { emitToUser, emitToAdmins } = require('./realtime');

let cachedSa = null;
let cachedAccessToken = null;
let cachedTokenExpiry = 0;

// Bildirim türü -> users.notif_prefs_json anahtarı eşlemesi
const TYPE_TO_PREF_KEY = {
  LIKE: 'likes',
  COMMENT: 'comments',
  DM: 'dm',
  LISTING_INQUIRY: 'listings',
  LISTING_APPROVED: 'listings',
  LISTING_REJECTED: 'listings',
  GEL_JOIN_REQUEST: 'gel',
  GEL_DECISION: 'gel',
  MENU_UPDATED: 'menu',
  ADMIN_BROADCAST: 'announcements',
  POLL_NEW: 'announcements',
  LAUNDRY_LOST_ITEM: 'announcements',
  LAUNDRY_LOST_ITEM_ALL: 'announcements',
};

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

function isFcmConfigured() {
  return Boolean(loadServiceAccount());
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
    return { delivered: false, mode: sa ? 'no_token' : 'fcm_not_configured' };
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
          android: {
            priority: 'high',
            notification: {
              channel_id: 'kyktagram_default_sound_v2',
              sound: 'kyktagram_notify',
            },
          },
        },
      }),
    });
    let errorDetail = null;
    if (!res.ok) {
      try {
        const errJson = await res.json();
        errorDetail = errJson?.error?.message || errJson?.error?.status || `HTTP_${res.status}`;
      } catch {
        errorDetail = `HTTP_${res.status}`;
      }
      console.error('[FCM] Gönderim hatası:', res.status, errorDetail);
    }
    return { delivered: res.ok, status: res.status, error: errorDetail };
  } catch (err) {
    return { delivered: false, error: err.message };
  }
}

async function notifyUser(db, { userId, actorId = null, type, groupKey, title, body, entityType = null, entityId = null }) {
  const user = db.prepare('SELECT fcm_token, notif_prefs_json FROM users WHERE id = ?').get(userId);
  let prefs = {};
  try {
    prefs = JSON.parse((user && user.notif_prefs_json) || '{}');
  } catch {}

  const prefKey = TYPE_TO_PREF_KEY[type];
  const skippedByPrefs = Boolean(prefKey && prefs[prefKey] === false);

  const id = generateId('ntf');
  const createdAt = nowIso();
  db.prepare(`
    INSERT INTO notifications (id, user_id, actor_id, group_key, type, title, body, entity_type, entity_id, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `).run(id, userId, actorId, groupKey || `${type}:${entityId || id}`, type, title, body, entityType, entityId, createdAt);

  if (skippedByPrefs) {
    return { id, wsDelivered: false, fcmDelivered: false, skippedByPrefs: true };
  }

  // 1. Anlık WebSocket teslimi (Firebase olmadan bile anında Android yerel bildirimi tetikler)
  const wsCount = emitToUser(userId, 'NOTIFICATION_NEW', {
    notification: { id, type, title, body, entityType, entityId, createdAt },
  });

  // 2. FCM teslimi (uygulama kapalıyken; service account + token varsa)
  let fcmDelivered = false;
  if (user && user.fcm_token) {
    const fcmRes = await sendFcmPush({
      token: user.fcm_token,
      title,
      body,
      data: { id, type, entityType: entityType || '', entityId: entityId || '' },
    });
    fcmDelivered = Boolean(fcmRes.delivered);
  }

  return { id, wsDelivered: wsCount > 0, fcmDelivered, skippedByPrefs: false };
}

async function notifyAdmins(db, { title, body, entityType = 'MODERATION', entityId = '' }) {
  // P1.2: Şikayet ve moderasyon uyarıları YALNIZCA PanelTagram'a (ADMIN_ALERT_NEW) gider;
  // KYKTagram öğrenci bildirim ekranına veya telefon bildirimine ASLA düşmez.
  const id = generateId('ntf');
  const createdAt = nowIso();
  emitToAdmins({
    type: 'ADMIN_ALERT_NEW',
    alert: { id, title, body, entityType, entityId, createdAt },
  });
}

module.exports = {
  isFcmConfigured,
  sendFcmPush,
  notifyUser,
  notifyAdmins,
};
