const fs = require('fs');
const crypto = require('crypto');
const config = require('../config');
const { generateId } = require('../utils/crypto');
const { nowIso } = require('../utils/time');
const { emitToUser, emitToAdmins } = require('./realtime');

const DEFAULT_ANDROID_CHANNEL_ID = 'kyktagram_default_sound_v3';
const DEFAULT_ANDROID_SOUND = 'kyktagram_notify';

let cachedSa = null;
let cachedAccessToken = null;
let cachedTokenExpiry = 0;

const TYPE_TO_PREF_KEY = {
  LIKE: 'likes',
  COMMENT: 'comments',
  DM: 'dm',
  LISTING_INQUIRY: 'listings',
  LISTING_APPROVED: 'listings',
  LISTING_REJECTED: 'listings',
  LISTING_DECISION: 'listings',
  GEL_JOIN_REQUEST: 'gel',
  GEL_DECISION: 'gel',
  MENU_UPDATED: 'menu',
  FAVORITE_MEAL: 'menu',
  ADMIN_BROADCAST: 'announcements',
  ANNOUNCEMENT: 'announcements',
  DORM_ANNOUNCEMENT: 'announcements',
  DORM_POLL: 'announcements',
  POLL_NEW: 'announcements',
  LAUNDRY_LOST_ITEM: 'laundry',
  LAUNDRY_LOST_ITEM_ALL: 'laundry',
  LAUNDRY_STARTED: 'laundry',
  LAUNDRY_PRE_REMINDER: 'laundry',
  LAUNDRY_PRE: 'laundry',
  LAUNDRY_TIME: 'laundry',
  LAUNDRY_10M_LEFT: 'laundry',
  LAUNDRY_5M_LEFT: 'laundry',
  LAUNDRY_DONE: 'laundry',
  LAUNDRY_WASH_DONE: 'laundry',
  LAUNDRY_DRY_DONE: 'laundry',
  LAUNDRY_NUDGE: 'laundry',
  LAUNDRY_FAULT: 'laundry',
  LAUNDRY_PROXY_REJECTED: 'laundry',
  LAUNDRY_NO_SHOW: 'laundry',
  LAUNDRY_QUOTA_RESET: 'laundry',
  LAUNDRY_WAITLIST_OFFER: 'laundry',
  LAUNDRY_MAINTENANCE_CANCEL: 'laundry',
};

function loadServiceAccount() {
  if (cachedSa) return cachedSa;
  const p = config.fcm && config.fcm.serviceAccountPath;
  if (!p || !fs.existsSync(p)) {
    return null;
  }
  try {
    const parsed = JSON.parse(fs.readFileSync(p, 'utf8'));
    if (!parsed || !parsed.project_id || !parsed.client_email || !parsed.private_key) {
      console.error('[FCM] Service account JSON eksik alan içeriyor (project_id/client_email/private_key).');
      return null;
    }
    if (String(parsed.private_key).includes('PLACEHOLDER') || String(parsed.project_id).includes('example')) {
      console.error('[FCM] Service account JSON sahte/placeholder değer içeriyor.');
      return null;
    }
    cachedSa = parsed;
    return cachedSa;
  } catch (err) {
    console.error('[FCM] Service account JSON okunamadı:', err.message);
    return null;
  }
}

function isFcmConfigured() {
  return Boolean(loadServiceAccount());
}

function getFcmDiagnostics(db, userId = null) {
  const saPath = (config.fcm && config.fcm.serviceAccountPath) || '';
  const saExists = Boolean(saPath && fs.existsSync(saPath));
  const sa = loadServiceAccount();
  let tokens = [];
  if (db && userId) {
    tokens = db
      .prepare('SELECT id, app_name, role, platform, token, last_error, updated_at FROM device_tokens WHERE user_id = ? ORDER BY updated_at DESC')
      .all(userId);
    if (tokens.length === 0) {
      const legacy = db.prepare('SELECT fcm_token FROM users WHERE id = ?').get(userId);
      if (legacy && legacy.fcm_token) {
        tokens = [{ id: 'legacy', app_name: 'kyktagram', role: 'STUDENT', platform: 'android', token: legacy.fcm_token, last_error: null, updated_at: null }];
      }
    }
  }
  return {
    fcmConfigured: Boolean(sa),
    serviceAccountPath: saPath,
    serviceAccountExists: saExists,
    projectId: sa ? sa.project_id : null,
    channelId: DEFAULT_ANDROID_CHANNEL_ID,
    sound: DEFAULT_ANDROID_SOUND,
    activeTokenCount: tokens.length,
    tokens: tokens.map((t) => ({
      id: t.id,
      appName: t.app_name,
      role: t.role,
      platform: t.platform,
      tokenPreview: t.token ? `${String(t.token).slice(0, 14)}...${String(t.token).slice(-6)}` : '',
      lastError: t.last_error || null,
      updatedAt: t.updated_at || null,
    })),
  };
}

function registerDeviceToken(db, { userId, role = 'STUDENT', appName = 'kyktagram', token, platform = 'android' }) {
  const cleanToken = String(token || '').trim();
  if (!cleanToken || cleanToken.length < 16) {
    throw new Error('Geçersiz veya boş FCM cihaz tokenı.');
  }
  const now = nowIso();
  const existing = db.prepare('SELECT id FROM device_tokens WHERE token = ?').get(cleanToken);
  if (existing) {
    db.prepare('UPDATE device_tokens SET user_id = ?, role = ?, app_name = ?, platform = ?, last_error = NULL, updated_at = ? WHERE id = ?')
      .run(userId, role, appName, platform, now, existing.id);
  } else {
    db.prepare('INSERT INTO device_tokens (id, user_id, role, app_name, token, platform, last_error, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, NULL, ?, ?)')
      .run(generateId('dvk'), userId, role, appName, cleanToken, platform, now, now);
  }
  // Legacy sütunu da güncel tut
  if (role !== 'LAUNDRY_STAFF') {
    try { db.prepare('UPDATE users SET fcm_token = ?, updated_at = ? WHERE id = ?').run(cleanToken, now, userId); } catch (_) {}
  }
  const count = db.prepare('SELECT COUNT(*) AS c FROM device_tokens WHERE user_id = ?').get(userId).c;
  return { ok: true, activeTokenCount: count, fcmConfigured: isFcmConfigured() };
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
  if (!res.ok) {
    const bodyTxt = await res.text();
    throw new Error(`FCM OAuth2 token alınamadı (HTTP ${res.status}): ${bodyTxt.slice(0, 200)}`);
  }
  const data = await res.json();
  cachedAccessToken = data.access_token;
  cachedTokenExpiry = now + (data.expires_in || 3600);
  return cachedAccessToken;
}

async function sendFcmPush({ token, title, body, data = {} }) {
  const sa = loadServiceAccount();
  if (!sa) {
    return {
      delivered: false,
      mode: 'fcm_not_configured',
      messageId: null,
      status: 0,
      error: 'Sunucuda geçerli firebase-service-account.json dosyası yüklü değil.',
    };
  }
  if (!token) {
    return {
      delivered: false,
      mode: 'no_token',
      messageId: null,
      status: 0,
      error: 'Kullanıcının kayıtlı aktif FCM cihaz tokenı yok.',
    };
  }
  try {
    const accessToken = await getGoogleAccessToken(sa);
    const url = `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`;
    const strData = {
      title: String(title || ''),
      body: String(body || ''),
      channel_id: DEFAULT_ANDROID_CHANNEL_ID,
    };
    for (const [k, v] of Object.entries(data)) {
      strData[k] = String(v ?? '');
    }

    const res = await fetch(url, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${accessToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        message: {
          token,
          notification: { title: String(title || ''), body: String(body || '') },
          data: strData,
          android: {
            priority: 'high',
            notification: {
              channel_id: DEFAULT_ANDROID_CHANNEL_ID,
              sound: DEFAULT_ANDROID_SOUND,
              default_vibrate_timings: true,
              notification_priority: 'PRIORITY_HIGH',
            },
          },
        },
      }),
    });

    const rawText = await res.text();
    let parsed = {};
    try {
      parsed = JSON.parse(rawText);
    } catch {
      parsed = { raw: rawText };
    }

    if (!res.ok) {
      const errCode = parsed?.error?.details?.[0]?.errorCode || parsed?.error?.status || `HTTP_${res.status}`;
      const errMsg = parsed?.error?.message || rawText.slice(0, 200) || `HTTP_${res.status}`;
      console.error('[FCM] Gönderim hatası:', res.status, errCode, errMsg);
      return {
        delivered: false,
        mode: 'fcm_error',
        messageId: null,
        status: res.status,
        errorCode: errCode,
        error: `${errCode}: ${errMsg}`,
      };
    }

    return {
      delivered: true,
      mode: 'fcm_v1',
      messageId: parsed.name || 'sent',
      status: res.status,
      error: null,
    };
  } catch (err) {
    console.error('[FCM] İstek istisnası:', err.message);
    return {
      delivered: false,
      mode: 'fcm_exception',
      messageId: null,
      status: 0,
      error: err.message,
    };
  }
}

async function notifyUser(db, { userId, actorId = null, type, groupKey, title, body, entityType = null, entityId = null }) {
  const user = db.prepare('SELECT fcm_token, notif_prefs_json FROM users WHERE id = ?').get(userId);
  let prefs = {};
  try {
    prefs = JSON.parse((user && user.notif_prefs_json) || '{}');
  } catch (err) {
    console.warn('[FCM] notif_prefs_json parse uyarısı:', err.message);
  }

  const prefKey = TYPE_TO_PREF_KEY[type];
  const skippedByPrefs = Boolean(prefKey && prefs[prefKey] === false);

  const id = generateId('ntf');
  const createdAt = nowIso();
  db.prepare(`
    INSERT INTO notifications (id, user_id, actor_id, group_key, type, title, body, entity_type, entity_id, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `).run(id, userId, actorId, groupKey || `${type}:${entityId || id}`, type, title, body, entityType, entityId, createdAt);

  if (skippedByPrefs) {
    return { id, wsDelivered: false, fcmDelivered: false, fcmResults: [], skippedByPrefs: true };
  }

  // 1. Anlık WebSocket teslimi (notification_id ile tekilleştirme destekli)
  const wsCount = emitToUser(userId, 'NOTIFICATION_NEW', {
    notification: { id, notification_id: id, type, title, body, entityType, entityId, createdAt },
  });

  // 2. Tüm aktif cihaz tokenlarına FCM teslimi
  const tokenRows = db.prepare('SELECT id, token FROM device_tokens WHERE user_id = ?').all(userId);
  const tokenList = tokenRows.length > 0
    ? tokenRows
    : (user && user.fcm_token ? [{ id: null, token: user.fcm_token }] : []);

  const fcmResults = [];
  let fcmDelivered = false;
  for (const row of tokenList) {
    const fcmRes = await sendFcmPush({
      token: row.token,
      title,
      body,
      data: { id, notification_id: id, type, entityType: entityType || '', entityId: entityId || '' },
    });
    fcmResults.push({
      tokenPreview: `${String(row.token).slice(0, 12)}...${String(row.token).slice(-6)}`,
      ...fcmRes,
    });
    const isDeadToken = fcmRes.errorCode === 'UNREGISTERED' || fcmRes.errorCode === 'INVALID_ARGUMENT' || fcmRes.status === 404;
    if (fcmRes.delivered) {
      fcmDelivered = true;
      if (row.id) db.prepare('UPDATE device_tokens SET last_error = NULL, updated_at = ? WHERE id = ?').run(nowIso(), row.id);
    } else if (isDeadToken) {
      if (row.id) db.prepare('DELETE FROM device_tokens WHERE id = ?').run(row.id);
      try {
        db.prepare('UPDATE users SET fcm_token = NULL WHERE id = ? AND fcm_token = ?').run(userId, row.token);
      } catch (_) {}
    } else if (row.id) {
      db.prepare('UPDATE device_tokens SET last_error = ?, updated_at = ? WHERE id = ?').run(String(fcmRes.error || 'unknown').slice(0, 240), nowIso(), row.id);
    }
  }

  return {
    id,
    wsDelivered: wsCount > 0,
    fcmDelivered,
    fcmConfigured: isFcmConfigured(),
    activeTokenCount: tokenList.length,
    fcmResults,
    skippedByPrefs: false,
  };
}

async function notifyAdmins(db, { title, body, entityType = 'MODERATION', entityId = '' }) {
  const id = generateId('ntf');
  const createdAt = nowIso();
  emitToAdmins({
    type: 'ADMIN_ALERT_NEW',
    alert: { id, notification_id: id, title, body, entityType, entityId, createdAt },
  });
  // Yönetici cihaz tokenlarına da FCM push gönder (PanelTagram kapalıyken düşmesi için)
  const adminTokens = db.prepare("SELECT id, token FROM device_tokens WHERE role IN ('SUPER_ADMIN', 'MODERATOR', 'ADMIN')").all();
  for (const row of adminTokens) {
    const res = await sendFcmPush({
      token: row.token,
      title,
      body,
      data: { id, notification_id: id, type: 'ADMIN_ALERT_NEW', entityType, entityId },
    });
    if (!res.delivered && (res.errorCode === 'UNREGISTERED' || res.errorCode === 'INVALID_ARGUMENT' || res.status === 404)) {
      db.prepare('DELETE FROM device_tokens WHERE id = ?').run(row.id);
    }
  }
}

module.exports = {
  DEFAULT_ANDROID_CHANNEL_ID,
  DEFAULT_ANDROID_SOUND,
  isFcmConfigured,
  getFcmDiagnostics,
  registerDeviceToken,
  sendFcmPush,
  notifyUser,
  notifyAdmins,
};
