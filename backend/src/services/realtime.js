// Merkezi Gerçek Zamanlı WebSocket Olay Dağıtıcı (DM + Akış + Moderasyon + Bildirimler + Paneller)
const userSockets = new Map(); // userId -> Set<socket>
const adminSockets = new Set(); // Set<socket>
const allSockets = new Set(); // Tüm bağlı soketler (öğrenci, admin, idare, çamaşır görevlisi)

function registerSocket(userOrOpts, maybeSocket) {
  let uid;
  let role;
  let socket;

  if (maybeSocket) {
    uid = userOrOpts?.id || userOrOpts?.userId;
    role = userOrOpts?.role || 'STUDENT';
    socket = maybeSocket;
  } else {
    uid = userOrOpts?.userId || userOrOpts?.id;
    role = userOrOpts?.role || 'STUDENT';
    socket = userOrOpts?.socket;
  }

  if (!uid || !socket) return false;

  if (!userSockets.has(uid)) userSockets.set(uid, new Set());
  userSockets.get(uid).add(socket);
  allSockets.add(socket);

  if (role === 'SUPER_ADMIN' || role === 'MODERATOR' || role === 'DORM_ADMIN') {
    adminSockets.add(socket);
  }

  socket.isAlive = true;
  if (typeof socket.on === 'function') {
    socket.on('pong', () => {
      socket.isAlive = true;
    });
    socket.on('message', (raw) => {
      try {
        const msg = JSON.parse(String(raw));
        if (msg && msg.type === 'PING') {
          if (socket.readyState === 1) socket.send(JSON.stringify({ type: 'PONG', ts: Date.now() }));
        }
      } catch {}
    });
    socket.on('close', () => {
      const s = userSockets.get(uid);
      if (s) {
        s.delete(socket);
        if (s.size === 0) userSockets.delete(uid);
      }
      adminSockets.delete(socket);
      allSockets.delete(socket);
    });
  }
  return true;
}

function sendSafe(sock, serialized) {
  try {
    if (sock && sock.readyState === 1) {
      sock.send(serialized);
      return true;
    }
  } catch {}
  return false;
}

function normalizeEvent(typeOrObj, payload = {}) {
  if (typeOrObj && typeof typeOrObj === 'object') {
    return JSON.stringify({ ...typeOrObj, ts: Date.now() });
  }
  return JSON.stringify({ type: typeOrObj, ...payload, ts: Date.now() });
}

function emitToUser(userId, typeOrObj, payload = {}) {
  const set = userSockets.get(userId);
  if (!set || set.size === 0) return 0;
  const serialized = normalizeEvent(typeOrObj, payload);
  let count = 0;
  for (const sock of set) {
    if (sendSafe(sock, serialized)) count += 1;
  }
  return count;
}

function emitToAdmins(typeOrObj, payload = {}) {
  if (adminSockets.size === 0) return 0;
  const serialized = normalizeEvent(typeOrObj, payload);
  let count = 0;
  for (const sock of adminSockets) {
    if (sendSafe(sock, serialized)) count += 1;
  }
  return count;
}

function emitToAll(typeOrObj, payload = {}) {
  if (allSockets.size === 0) return 0;
  const serialized = normalizeEvent(typeOrObj, payload);
  let count = 0;
  for (const sock of allSockets) {
    if (sendSafe(sock, serialized)) count += 1;
  }
  return count;
}

function startHeartbeat() {
  const timer = setInterval(() => {
    for (const sock of allSockets) {
      if (sock.isAlive === false) {
        try { sock.terminate(); } catch {}
        continue;
      }
      sock.isAlive = false;
      try { sock.ping(); } catch {}
    }
  }, 25000);
  if (timer.unref) timer.unref();
  return timer;
}

function getOnlineUserCount() {
  return userSockets.size;
}

module.exports = {
  userSockets,
  adminSockets,
  allSockets,
  registerSocket,
  emitToUser,
  emitToAdmins,
  emitToAll,
  startHeartbeat,
  getOnlineUserCount,
};
