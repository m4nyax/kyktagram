// Merkezi Gerçek Zamanlı WebSocket Olay Dağıtıcı (DM + Akış + Moderasyon + Bildirimler)
const userSockets = new Map(); // userId -> Set<socket>
const adminSockets = new Set(); // Set<socket>

function registerSocket(user, socket) {
  const uid = user.id;
  if (!userSockets.has(uid)) userSockets.set(uid, new Set());
  userSockets.get(uid).add(socket);
  if (user.role === 'SUPER_ADMIN' || user.role === 'MODERATOR') {
    adminSockets.add(socket);
  }

  socket.isAlive = true;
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
  });
}

function sendSafe(sock, serialized) {
  try {
    if (sock.readyState === 1) {
      sock.send(serialized);
      return true;
    }
  } catch {}
  return false;
}

function emitToUser(userId, type, payload = {}) {
  const set = userSockets.get(userId);
  if (!set || set.size === 0) return 0;
  const serialized = JSON.stringify({ type, ...payload, ts: Date.now() });
  let count = 0;
  for (const sock of set) {
    if (sendSafe(sock, serialized)) count += 1;
  }
  return count;
}

function emitToAdmins(type, payload = {}) {
  if (adminSockets.size === 0) return 0;
  const serialized = JSON.stringify({ type, ...payload, ts: Date.now() });
  let count = 0;
  for (const sock of adminSockets) {
    if (sendSafe(sock, serialized)) count += 1;
  }
  return count;
}

function emitToAll(type, payload = {}) {
  const serialized = JSON.stringify({ type, ...payload, ts: Date.now() });
  let count = 0;
  for (const set of userSockets.values()) {
    for (const sock of set) {
      if (sendSafe(sock, serialized)) count += 1;
    }
  }
  return count;
}

function startHeartbeat() {
  const timer = setInterval(() => {
    for (const set of userSockets.values()) {
      for (const sock of set) {
        if (sock.isAlive === false) {
          try { sock.terminate(); } catch {}
          continue;
        }
        sock.isAlive = false;
        try { sock.ping(); } catch {}
      }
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
  registerSocket,
  emitToUser,
  emitToAdmins,
  emitToAll,
  startHeartbeat,
  getOnlineUserCount,
};
