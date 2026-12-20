const jwt = require('jsonwebtoken');
const config = require('../config');
const { getDb } = require('../db/database');
const { verifyPassword, generateId } = require('../utils/crypto');
const { getTurkeyDateKey, nowIso } = require('../utils/time');
const { notifyUser, notifyAdmins } = require('../services/fcm');
const { hashPassword } = require('../utils/crypto');
const {
  ALLOWED_STAFF_ROLES,
  REJECTED_STAFF_ROLES,
  TICKET_STATUS_LABELS,
  VALID_TICKET_STATUSES,
  normalizeStaffRole,
  isDormManager,
  isTechStaff,
  isFloorRep,
  isKitchenStaff,
  isPersonnelAllowed,
  getBuildingConfig,
  getAssignmentsForUser,
  ticketMatchesRepScope,
} = require('../services/rolesAndBuilding');
const { emitToAll } = require('../services/realtime');

function normalizeShuttleSchedule(rawJson, fallbackTimesJson = '[]') {
  let fallbackTimes = [];
  try {
    const parsed = JSON.parse(fallbackTimesJson || '[]');
    if (Array.isArray(parsed)) fallbackTimes = parsed.map((t) => String(t).trim()).filter(Boolean);
  } catch (_) {}

  const makeEntry = (item) => {
    if (typeof item === 'string') return { time: item.trim(), active: true, note: '' };
    if (item && typeof item === 'object' && item.time) {
      return { time: String(item.time).trim(), active: item.active !== false, note: String(item.note || '').trim() };
    }
    return null;
  };

  let parsed = {};
  try {
    parsed = JSON.parse(rawJson || '{}') || {};
  } catch (_) {
    parsed = {};
  }

  const pick = (up, low) => {
    const arr = Array.isArray(parsed[up]) ? parsed[up] : (Array.isArray(parsed[low]) ? parsed[low] : null);
    if (!arr) return null;
    return arr.map(makeEntry).filter((x) => x && /^\d{2}:\d{2}$/.test(x.time)).sort((a, b) => a.time.localeCompare(b.time));
  };

  const weekday = pick('WEEKDAY', 'weekday') || fallbackTimes.map((t) => ({ time: t, active: true, note: '' }));
  const saturday = pick('SATURDAY', 'saturday') || [...weekday];
  const sunday = pick('SUNDAY', 'sunday') || [...weekday];
  return { WEEKDAY: weekday, SATURDAY: saturday, SUNDAY: sunday };
}

function generateIntervalTrips(startTime, endTime, intervalMin, note = '') {
  const [sh, sm] = String(startTime || '07:30').split(':').map(Number);
  const [eh, em] = String(endTime || '23:00').split(':').map(Number);
  const step = Math.max(5, Math.min(240, Number(intervalMin) || 30));
  const start = (Number.isFinite(sh) ? sh : 7) * 60 + (Number.isFinite(sm) ? sm : 30);
  const end = (Number.isFinite(eh) ? eh : 23) * 60 + (Number.isFinite(em) ? em : 0);
  const list = [];
  for (let m = start; m <= end; m += step) {
    const hh = String(Math.floor(m / 60) % 24).padStart(2, '0');
    const mm = String(m % 60).padStart(2, '0');
    list.push({ time: `${hh}:${mm}`, active: true, note: String(note || '').trim() });
  }
  return list;
}

async function verifyDormAdmin(request, reply) {
  const auth = request.headers.authorization || '';
  const token = auth.startsWith('Bearer ') ? auth.slice(7).trim() : '';
  if (!token) return reply.code(401).send({ error: 'Yurt İdaresi girişi gereklidir.' });
  try {
    const payload = jwt.verify(token, config.jwtAccessSecret);
    if ((payload.typ || payload.type) === 'LAUNDRY_STAFF') {
      return reply.code(403).send({ error: 'Çamaşırhane görevlisi hesabı İdare paneline erişemez.' });
    }
    const db = getDb();
    const u = db
      .prepare("SELECT id, username, display_name, role, staff_role, status FROM users WHERE id = ? AND status = 'ACTIVE'")
      .get(payload.sub);
    if (!u) return reply.code(401).send({ error: 'Kullanıcı bulunamadı.' });
    if (!isPersonnelAllowed(u)) {
      return reply.code(403).send({ error: 'Bu işlem için Yurt Personel / İdare yetkisi gerekir.' });
    }
    u.effectiveRole = normalizeStaffRole(u);
    request.user = u;
  } catch {
    return reply.code(401).send({ error: 'Oturum geçersiz veya süresi dolmuş.' });
  }
}

async function requireDormManager(request, reply) {
  await verifyDormAdmin(request, reply);
  if (reply.sent) return;
  if (!isDormManager(request.user)) {
    return reply.code(403).send({ error: 'Bu işlem yalnızca Yurt İdaresi ve Yöneticilere açıktır.' });
  }
}

function requireRoles(...allowedRoles) {
  return async function roleGuard(request, reply) {
    await verifyDormAdmin(request, reply);
    if (reply.sent) return;
    const role = request.user && request.user.effectiveRole;
    if (role === 'SUPER_ADMIN') return;
    if (!allowedRoles.includes(role)) {
      return reply.code(403).send({
        error: 'Bu modüle erişim yetkiniz bulunmamaktadır.',
        requiredRoles: allowedRoles,
        currentRole: role || 'UNKNOWN',
      });
    }
  };
}

async function dormAdminRoutes(fastify) {
  // İdare / Yetkili Girişi (yalnızca dorm_admin/DORM_OFFICER/TECH_STAFF/MODERATOR/SUPER_ADMIN)
  fastify.post('/api/v1/idare/auth/login', { config: { rateLimit: { max: config.nodeEnv === 'test' ? 1000 : 15, timeWindow: '5 minutes' } } }, async (request, reply) => {
    const { identifier, password } = request.body || {};
    if (!identifier || !password) {
      return reply.code(400).send({ error: 'Kullanıcı adı ve şifre gereklidir.' });
    }
    const db = getDb();
    const clean = String(identifier).trim();
    const u = db
      .prepare('SELECT id, username, display_name, email, password_hash, role, staff_role, status, dorm_name FROM users WHERE (LOWER(username) = LOWER(?) OR LOWER(email) = LOWER(?)) AND status = ?')
      .get(clean, clean, 'ACTIVE');
    if (!u || !verifyPassword(password, u.password_hash)) {
      return reply.code(401).send({ error: 'Kullanıcı adı veya şifre hatalı.' });
    }
    if (!isPersonnelAllowed(u)) {
      return reply.code(403).send({ error: 'Bu hesabın KYK Personel & İdare erişim yetkisi yoktur.' });
    }
    const effectiveRole = normalizeStaffRole(u);
    const assignments = effectiveRole === 'FLOOR_REP' ? getAssignmentsForUser(db, u.id) : [];
    const token = jwt.sign(
      { sub: u.id, role: u.role, staffRole: effectiveRole, typ: 'DORM_ADMIN' },
      config.jwtAccessSecret,
      { expiresIn: '24h' }
    );
    return reply.send({
      accessToken: token,
      user: {
        id: u.id,
        username: u.username,
        displayName: u.display_name,
        role: u.role,
        staffRole: effectiveRole,
        assignments,
      },
    });
  });

  fastify.get('/api/v1/idare/me', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const assignments = request.user.effectiveRole === 'FLOOR_REP' ? getAssignmentsForUser(db, request.user.id) : [];
    return reply.send({
      user: {
        ...request.user,
        staffRole: request.user.effectiveRole,
        assignments,
      },
    });
  });

  // 0. Üye Listesi ve Detay Erişimi (PanelTagram ile birebir tam görünüm)
  fastify.get('/api/v1/idare/users', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const q = String(request.query?.q || '').trim().toLowerCase();
    const status = String(request.query?.status || '').trim().toUpperCase();
    const role = String(request.query?.role || '').trim().toUpperCase();
    const limit = Math.min(500, Math.max(10, Number(request.query?.limit) || 200));

    const where = ['1=1'];
    const params = [];
    if (q) {
      where.push("(LOWER(u.username) LIKE ? OR LOWER(u.display_name) LIKE ? OR LOWER(COALESCE(u.email, '')) LIKE ? OR LOWER(COALESCE(u.phone_e164, '')) LIKE ? OR LOWER(COALESCE(u.block_room, '')) LIKE ?)");
      const like = `%${q}%`;
      params.push(like, like, like, like, like);
    }
    if (status === 'PENDING') {
      where.push("u.approval_status = 'PENDING'");
    } else if (status && ['ACTIVE', 'BANNED', 'SUSPENDED'].includes(status)) {
      where.push('u.status = ?');
      params.push(status);
    }
    if (role && ['STUDENT', 'MODERATOR', 'SUPER_ADMIN'].includes(role)) {
      where.push('u.role = ?');
      params.push(role);
    }

    const items = db.prepare(`
      SELECT
        u.id, u.username, u.display_name, u.email, u.phone_e164 AS phone, u.block_room,
        u.dorm_name AS department, u.bio, u.avatar_url, u.role, u.staff_role, u.custom_badge,
        u.status, u.ban_reason, u.warning_count, u.created_at, u.updated_at,
        (SELECT COUNT(*) FROM posts p WHERE p.user_id = u.id) AS post_count,
        (SELECT COUNT(*) FROM maintenance_tickets t WHERE t.user_id = u.id) AS ticket_count,
        (SELECT COUNT(*) FROM laundry_bookings lb WHERE lb.user_id = u.id) AS laundry_count
      FROM users u
      WHERE ${where.join(' AND ')}
      ORDER BY u.created_at DESC
      LIMIT ?
    `).all(...params, limit);

    const total = db.prepare('SELECT COUNT(*) AS c FROM users').get()?.c || 0;
    const activeCount = db.prepare("SELECT COUNT(*) AS c FROM users WHERE status = 'ACTIVE'").get()?.c || 0;
    return reply.send({ items, total, activeCount });
  });

  fastify.get('/api/v1/idare/users/:userId', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const u = db.prepare(`
      SELECT
        u.id, u.username, u.display_name, u.email, u.phone_e164 AS phone, u.block_room,
        u.dorm_name AS department, u.bio, u.avatar_url, u.role, u.staff_role, u.custom_badge,
        u.status, u.ban_reason, u.warning_count, u.created_at, u.updated_at
      FROM users u
      WHERE u.id = ?
    `).get(request.params.userId);
    if (!u) return reply.code(404).send({ error: 'Üye bulunamadı.' });

    const stats = {
      posts: db.prepare('SELECT COUNT(*) AS c FROM posts WHERE user_id = ?').get(u.id)?.c || 0,
      comments: db.prepare('SELECT COUNT(*) AS c FROM post_comments WHERE user_id = ?').get(u.id)?.c || 0,
      tickets: db.prepare('SELECT COUNT(*) AS c FROM maintenance_tickets WHERE user_id = ?').get(u.id)?.c || 0,
      laundryBookings: db.prepare('SELECT COUNT(*) AS c FROM laundry_bookings WHERE user_id = ?').get(u.id)?.c || 0,
      pollVotes: db.prepare('SELECT COUNT(*) AS c FROM dorm_poll_votes WHERE user_id = ?').get(u.id)?.c || 0,
    };
    const recentTickets = db.prepare(`
      SELECT id, room_no, category, title, status, created_at
      FROM maintenance_tickets WHERE user_id = ? ORDER BY created_at DESC LIMIT 5
    `).all(u.id);
    const recentLaundry = db.prepare(`
      SELECT lb.id, lb.booking_date, lb.start_time, lb.kind, lb.status, m.label AS machine_label
      FROM laundry_bookings lb
      LEFT JOIN laundry_machines m ON m.id = lb.machine_id
      WHERE lb.user_id = ? ORDER BY lb.booking_date DESC, lb.start_time DESC LIMIT 5
    `).all(u.id);

    return reply.send({ user: u, stats, recentTickets, recentLaundry });
  });

  // 1. Günlük Yemek Menüsü Yönetimi
  fastify.get('/api/v1/idare/menu', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const date = request.query?.date || getTurkeyDateKey();
    const row = db.prepare('SELECT * FROM daily_menus WHERE menu_date = ?').get(date);
    return reply.send({
      menuDate: date,
      breakfast: row ? JSON.parse(row.breakfast_json || '[]') : [],
      dinner: row ? JSON.parse(row.dinner_json || '[]') : [],
      breakfastKcal: row?.breakfast_kcal || '',
      dinnerKcal: row?.dinner_kcal || '',
      source: row?.source || 'MANUAL',
    });
  });

  fastify.post('/api/v1/idare/menu', { preHandler: [requireRoles('SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'kitchen_staff')] }, async (request, reply) => {
    if (isKitchenStaff(request.user)) {
      return reply.code(403).send({ error: 'Yemekhane / Aşçıbaşı hesabı yalnızca salt-okunur yetkiye sahiptir; menü ekleme, düzenleme veya silme yapılamaz.' });
    }
    if (!isDormManager(request.user)) {
      return reply.code(403).send({ error: 'Menü düzenleme yetkisi yalnızca Yurt İdaresi ve Yöneticilere aittir.' });
    }
    const db = getDb();
    const { menuDate, breakfast, dinner, breakfastKcal = '', dinnerKcal = '' } = request.body || {};
    const date = String(menuDate || getTurkeyDateKey()).trim();
    const bf = Array.isArray(breakfast) ? breakfast : String(breakfast || '').split('\n').map((s) => s.trim()).filter(Boolean);
    const dn = Array.isArray(dinner) ? dinner : String(dinner || '').split('\n').map((s) => s.trim()).filter(Boolean);
    const now = nowIso();
    db.prepare(`
      INSERT INTO daily_menus (id, menu_date, breakfast_json, dinner_json, breakfast_kcal, dinner_kcal, source, updated_by, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, 'IDARE', ?, ?)
      ON CONFLICT(menu_date) DO UPDATE SET
        id = COALESCE(daily_menus.id, excluded.id),
        breakfast_json = excluded.breakfast_json,
        dinner_json = excluded.dinner_json,
        breakfast_kcal = excluded.breakfast_kcal,
        dinner_kcal = excluded.dinner_kcal,
        source = 'IDARE',
        updated_by = excluded.updated_by,
        updated_at = excluded.updated_at
    `).run(generateId('mnu'), date, JSON.stringify(bf), JSON.stringify(dn), String(breakfastKcal), String(dinnerKcal), request.user.id, now);
    emitToAll({ type: 'MENU_UPDATED', menuDate: date });
    return reply.send({ ok: true, menuDate: date, breakfast: bf, dinner: dn });
  });

  // 2. Yemekhane Memnuniyet & Puan Raporu + Son Yorumlar
  fastify.get('/api/v1/idare/menu/ratings', { preHandler: [requireRoles('SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'kitchen_staff')] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT menu_date, COUNT(*) AS vote_count, ROUND(AVG(rating), 2) AS avg_rating
      FROM menu_ratings
      GROUP BY menu_date
      ORDER BY menu_date DESC
      LIMIT 14
    `).all();
    let comments = [];
    try {
      comments = db.prepare(`
        SELECT mc.id, mc.menu_date, mc.body, mc.created_at, u.username, u.display_name
        FROM menu_comments mc
        LEFT JOIN users u ON u.id = mc.user_id
        ORDER BY mc.created_at DESC
        LIMIT 30
      `).all();
    } catch (_) {}
    return reply.send({ items: rows, comments });
  });

  // 3. Resmi Yurt Duyuruları (Sabitleme, Bitiş Tarihi, Anlık Push, Düzenleme, Silme)
  fastify.get('/api/v1/idare/announcements', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const now = nowIso();
    const rows = db.prepare(`
      SELECT a.*, (SELECT COUNT(*) FROM announcement_reads r WHERE r.announcement_id = a.id) AS read_count
      FROM dorm_announcements a
      ORDER BY a.is_pinned DESC, a.created_at DESC
      LIMIT 60
    `).all();
    return reply.send({
      items: rows.map((r) => ({
        ...r,
        isExpired: Boolean(r.expires_at && r.expires_at <= now),
      })),
    });
  });

  fastify.post('/api/v1/idare/announcements', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const { title, body, isPinned = true, priority = 'NORMAL', expiresAt = '', sendPush = false } = request.body || {};
    if (!title || !body) return reply.code(400).send({ error: 'Başlık ve içerik zorunludur.' });
    const rawPri = String(priority || 'NORMAL').toUpperCase();
    const cleanPriority = ['URGENT', 'IMPORTANT', 'NORMAL'].includes(rawPri) ? rawPri : 'NORMAL';
    const cleanExpires = String(expiresAt || '').trim();
    const id = generateId('ann');
    const now = nowIso();
    db.prepare(`
      INSERT INTO dorm_announcements (id, title, body, priority, is_pinned, is_active, expires_at, created_by, created_at)
      VALUES (?, ?, ?, ?, ?, 1, ?, ?, ?)
    `).run(id, String(title).trim(), String(body).trim(), cleanPriority, isPinned ? 1 : 0, cleanExpires, request.user.id, now);

    let pushSent = 0;
    if (sendPush) {
      const students = db.prepare("SELECT id FROM users WHERE role = 'STUDENT' AND status = 'ACTIVE'").all();
      for (const s of students) {
        try {
          await notifyUser(db, {
            userId: s.id,
            type: 'DORM_ANNOUNCEMENT',
            groupKey: `ann:${id}`,
            title: isPinned ? `Sabit Duyuru: ${String(title).trim()}` : String(title).trim(),
            body: String(body).trim().slice(0, 160),
            entityType: 'ANNOUNCEMENT',
            entityId: id,
          });
          pushSent += 1;
        } catch (_) {}
      }
    }

    emitToAll({ type: 'ANNOUNCEMENT_UPDATED', id });
    emitToAll({ type: 'V3_UPDATED', section: 'ANNOUNCEMENTS', id });
    return reply.code(201).send({ ok: true, id, pushSent });
  });

  fastify.patch('/api/v1/idare/announcements/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const existing = db.prepare('SELECT * FROM dorm_announcements WHERE id = ?').get(request.params.id);
    if (!existing) return reply.code(404).send({ error: 'Duyuru bulunamadı.' });
    const b = request.body || {};
    const title = b.title !== undefined ? String(b.title).trim() : existing.title;
    const body = b.body !== undefined ? String(b.body).trim() : existing.body;
    const rawPri = String(b.priority || 'NORMAL').toUpperCase();
    const priority = b.priority !== undefined ? (['URGENT', 'IMPORTANT', 'NORMAL'].includes(rawPri) ? rawPri : 'NORMAL') : existing.priority;
    const isPinned = b.isPinned !== undefined ? (b.isPinned ? 1 : 0) : existing.is_pinned;
    const isActive = b.isActive !== undefined ? (b.isActive ? 1 : 0) : existing.is_active;
    const expiresAt = b.expiresAt !== undefined ? String(b.expiresAt || '').trim() : (existing.expires_at || '');
    if (!title || !body) return reply.code(400).send({ error: 'Başlık ve içerik boş bırakılamaz.' });
    db.prepare(`
      UPDATE dorm_announcements
      SET title = ?, body = ?, priority = ?, is_pinned = ?, is_active = ?, expires_at = ?
      WHERE id = ?
    `).run(title, body, priority, isPinned, isActive, expiresAt, existing.id);
    emitToAll({ type: 'ANNOUNCEMENT_UPDATED', id: existing.id });
    emitToAll({ type: 'V3_UPDATED', section: 'ANNOUNCEMENTS', id: existing.id });
    return reply.send({ ok: true, id: existing.id, isPinned: Boolean(isPinned), isActive: Boolean(isActive) });
  });

  fastify.delete('/api/v1/idare/announcements/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    db.prepare('DELETE FROM dorm_announcements WHERE id = ?').run(request.params.id);
    emitToAll({ type: 'ANNOUNCEMENT_UPDATED', id: request.params.id });
    emitToAll({ type: 'V3_UPDATED', section: 'ANNOUNCEMENTS', id: request.params.id });
    return reply.send({ ok: true });
  });

  // 3B. Haftalık Yurt Özet Raporu & Çamaşırhane Usulsüzlük Kayıtları
  fastify.get('/api/v1/idare/weekly-report', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const sinceIso = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000).toISOString();
    const menuStats = db.prepare(`
      SELECT COUNT(*) AS rating_count, COALESCE(AVG(rating), 0) AS avg_rating
      FROM menu_ratings
      WHERE created_at >= ?
    `).get(sinceIso);
    const menuCommentsCount = db.prepare('SELECT COUNT(*) AS c FROM menu_comments WHERE created_at >= ?').get(sinceIso);
    const ticketRows = db.prepare(`
      SELECT status, COUNT(*) AS c FROM maintenance_tickets WHERE created_at >= ? GROUP BY status
    `).all(sinceIso);
    const tickets = { NEW: 0, OPEN: 0, REVIEWING: 0, IN_PROGRESS: 0, WAITING_PARTS: 0, RESOLVED: 0, REJECTED: 0 };
    for (const r of ticketRows) tickets[r.status] = Number(r.c);
    tickets.OPEN = (tickets.OPEN || 0) + (tickets.NEW || 0) + (tickets.REVIEWING || 0);

    const laundryTotal = db.prepare('SELECT COUNT(*) AS c FROM laundry_bookings WHERE created_at >= ?').get(sinceIso);
    const laundryNoShow = db.prepare("SELECT COUNT(*) AS c FROM laundry_bookings WHERE status = 'NO_SHOW' AND created_at >= ?").get(sinceIso);
    const abuseCount = db.prepare('SELECT COUNT(*) AS c FROM laundry_abuse_logs WHERE created_at >= ?').get(sinceIso);
    const activePolls = db.prepare('SELECT COUNT(*) AS c FROM dorm_polls WHERE is_active = 1').get();
    const totalUsers = db.prepare("SELECT COUNT(*) AS c FROM users WHERE role = 'STUDENT' AND status = 'ACTIVE'").get();

    return reply.send({
      periodDays: 7,
      menu: {
        avgRating: Number((menuStats?.avg_rating || 0).toFixed(2)),
        ratingCount: Number(menuStats?.rating_count || 0),
        commentCount: Number(menuCommentsCount?.c || 0),
      },
      tickets,
      laundry: {
        totalBookings: Number(laundryTotal?.c || 0),
        noShows: Number(laundryNoShow?.c || 0),
        abuseLogs: Number(abuseCount?.c || 0),
      },
      activePolls: Number(activePolls?.c || 0),
      totalStudents: Number(totalUsers?.c || 0),
    });
  });

  fastify.get('/api/v1/idare/laundry/abuse-logs', { preHandler: [requireRoles('SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'LAUNDRY_STAFF')] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT l.*, u.username, u.display_name, u.block_room
      FROM laundry_abuse_logs l
      LEFT JOIN users u ON u.id = l.user_id
      ORDER BY l.created_at DESC
      LIMIT 60
    `).all();
    return reply.send({ items: rows });
  });

  // 4. Öğrenci Arıza Bildirimleri (Rol & Dinamik Kat/Blok Kapsamlı)
  fastify.get('/api/v1/idare/tickets', { preHandler: [requireRoles('SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'technical_staff', 'FLOOR_REP')] }, async (request, reply) => {
    if (isKitchenStaff(request.user)) {
      return reply.code(403).send({ error: 'Yemekhane / Aşçıbaşı hesabı arıza kayıtlarına erişemez.' });
    }
    const db = getDb();
    const statusFilter = String(request.query?.status || '').trim();
    const catFilter = String(request.query?.category || '').trim();
    const blockFilter = String(request.query?.block || '').trim().toUpperCase();
    let rows = db.prepare(`
      SELECT t.id, t.user_id, t.room_no, t.block_code, t.floor_number, t.category, t.title, t.description,
             t.photo_url, t.status, t.admin_note, t.handled_by, t.created_at, t.updated_at,
             u.username, u.display_name
      FROM maintenance_tickets t
      LEFT JOIN users u ON u.id = t.user_id
      ORDER BY CASE t.status WHEN 'NEW' THEN 0 WHEN 'OPEN' THEN 0 WHEN 'REVIEWING' THEN 1 WHEN 'IN_PROGRESS' THEN 2 WHEN 'WAITING_PARTS' THEN 3 ELSE 4 END, t.created_at DESC
      LIMIT 150
    `).all();

    if (isFloorRep(request.user)) {
      const assignments = getAssignmentsForUser(db, request.user.id);
      rows = rows.filter((t) => ticketMatchesRepScope(t, assignments));
    }
    if (statusFilter) rows = rows.filter((t) => t.status === statusFilter);
    if (catFilter) rows = rows.filter((t) => t.category === catFilter);
    if (blockFilter) rows = rows.filter((t) => String(t.block_code || '').toUpperCase() === blockFilter);

    return reply.send({
      items: rows.map((r) => ({ ...r, statusLabel: TICKET_STATUS_LABELS[r.status] || r.status })),
    });
  });

  fastify.patch('/api/v1/idare/tickets/:id', { preHandler: [requireRoles('SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'technical_staff', 'FLOOR_REP')] }, async (request, reply) => {
    if (isKitchenStaff(request.user)) {
      return reply.code(403).send({ error: 'Yemekhane / Aşçıbaşı hesabı arıza kaydı güncelleyemez.' });
    }
    const db = getDb();
    const { status, adminNote = '' } = request.body || {};
    if (!VALID_TICKET_STATUSES.includes(String(status))) {
      return reply.code(400).send({ error: 'Geçersiz arıza durumu. İzinli: NEW, REVIEWING, IN_PROGRESS, WAITING_PARTS, RESOLVED, REJECTED' });
    }
    const ticket = db.prepare('SELECT id, user_id, room_no, block_code, floor_number, title FROM maintenance_tickets WHERE id = ?').get(request.params.id);
    if (!ticket) return reply.code(404).send({ error: 'Arıza kaydı bulunamadı.' });

    if (isFloorRep(request.user)) {
      const assignments = getAssignmentsForUser(db, request.user.id);
      if (!ticketMatchesRepScope(ticket, assignments)) {
        return reply.code(403).send({ error: 'Bu arıza kaydı sizin yetkili olduğunuz kat/blok kapsamı dışında.' });
      }
    }

    const handler = request.user.display_name || request.user.username;
    db.prepare('UPDATE maintenance_tickets SET status = ?, admin_note = ?, handled_by = ?, updated_at = ? WHERE id = ?')
      .run(status, String(adminNote).trim().slice(0, 400), handler, nowIso(), ticket.id);

    const statusLabel = TICKET_STATUS_LABELS[status] || status;
    try {
      await notifyUser(db, {
        userId: ticket.user_id,
        type: 'TICKET_UPDATE',
        groupKey: `tkt:${ticket.id}`,
        title: `Arıza Durumu Güncellendi: ${statusLabel}`,
        body: adminNote ? `${ticket.title} — ${adminNote}` : `${ticket.title} (${handler})`,
        entityType: 'TICKET',
        entityId: ticket.id,
      });
      await notifyAdmins(db, {
        title: `Teknik Güncelleme (${statusLabel})`,
        body: `Oda ${ticket.room_no}: ${ticket.title} — İşlem: ${handler}`,
        entityType: 'TICKET',
        entityId: ticket.id,
      });
    } catch (_) {}
    return reply.send({ ok: true, status, statusLabel });
  });

  // 5. Öğrenci Talep / Öneri Kutusu
  fastify.get('/api/v1/idare/feedback', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT id, category, subject, body, status, admin_reply, created_at
      FROM management_feedback
      ORDER BY created_at DESC
      LIMIT 100
    `).all();
    return reply.send({ items: rows });
  });

  fastify.patch('/api/v1/idare/feedback/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const { adminReply = '', status = 'REPLIED' } = request.body || {};
    const validFeedbackStatuses = ['NEW', 'READ', 'REPLIED', 'CLOSED'];
    if (!validFeedbackStatuses.includes(String(status))) {
      return reply.code(400).send({ error: 'Geçersiz talep durumu. İzinli: NEW, READ, REPLIED, CLOSED.' });
    }
    const fb = db.prepare('SELECT id, user_id, subject FROM management_feedback WHERE id = ?').get(request.params.id);
    if (!fb) return reply.code(404).send({ error: 'Talep bulunamadı.' });
    db.prepare('UPDATE management_feedback SET status = ?, admin_reply = ?, updated_at = ? WHERE id = ?')
      .run(String(status), String(adminReply).trim(), nowIso(), fb.id);
    try {
      await notifyUser(db, {
        userId: fb.user_id,
        type: 'FEEDBACK_REPLY',
        title: 'Yurt İdaresinden Yanıt',
        body: `${fb.subject}: ${adminReply}`.slice(0, 140),
        entityType: 'FEEDBACK',
        entityId: fb.id,
      });
    } catch (_) {}
    return reply.send({ ok: true });
  });

  // 6. Çamaşırhane Genel Doluluk & Rapor Görünümü
  fastify.get('/api/v1/idare/laundry/report', { preHandler: [requireRoles('SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'LAUNDRY_STAFF')] }, async (request, reply) => {
    const db = getDb();
    const today = getTurkeyDateKey();
    const todayTotal = db.prepare('SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ?').get(today)?.c || 0;
    const todayCompleted = db.prepare("SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ? AND status IN ('COMPLETED', 'DONE')").get(today)?.c || 0;
    const todayNoShow = db.prepare("SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ? AND status = 'NO_SHOW'").get(today)?.c || 0;
    const machines = db.prepare('SELECT id, machine_no, label, kind, status, is_out_of_order FROM laundry_machines ORDER BY kind DESC, machine_no ASC').all();
    return reply.send({ date: today, todayTotal, todayCompleted, todayNoShow, machines });
  });

  // 7. Unutulan Eşya Takibi
  fastify.get('/api/v1/idare/lost-items', { preHandler: [requireRoles('SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'LAUNDRY_STAFF')] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT id, machine_label, item_type, description, photo_url, status, created_at
      FROM laundry_lost_items
      ORDER BY created_at DESC
      LIMIT 60
    `).all();
    return reply.send({ items: rows });
  });

  // 8. Yurt Anketleri (Bitiş Süresi, Push, Anlık Oy & Yüzde)
  fastify.get('/api/v1/idare/polls', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const now = nowIso();
    const polls = db.prepare('SELECT * FROM dorm_polls ORDER BY created_at DESC LIMIT 40').all();
    const voteStmt = db.prepare('SELECT option_index, COUNT(*) AS c FROM dorm_poll_votes WHERE poll_id = ? GROUP BY option_index');
    return reply.send({
      items: polls.map((p) => {
        const opts = JSON.parse(p.options_json || '[]');
        const counts = new Map(voteStmt.all(p.id).map((r) => [r.option_index, r.c]));
        const total = [...counts.values()].reduce((a, b) => a + b, 0);
        const isExpired = Boolean(p.expires_at && p.expires_at <= now);
        return {
          id: p.id,
          question: p.question,
          isActive: p.is_active === 1 && !isExpired,
          isExpired,
          expiresAt: p.expires_at || '',
          totalVotes: total,
          createdAt: p.created_at,
          options: opts.map((text, idx) => ({
            index: idx,
            text,
            votes: counts.get(idx) || 0,
            percent: total > 0 ? Math.round(((counts.get(idx) || 0) * 100) / total) : 0,
          })),
        };
      }),
    });
  });

  fastify.post('/api/v1/idare/polls', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const { question, options, expiresAt = '', durationHours, sendPush = false } = request.body || {};
    const opts = Array.isArray(options)
      ? options.map((o) => String(o).trim()).filter(Boolean)
      : String(options || '').split('\n').map((o) => o.trim()).filter(Boolean);
    if (!question || opts.length < 2) {
      return reply.code(400).send({ error: 'Anket sorusu ve en az 2 seçenek gereklidir.' });
    }
    let finalExpires = String(expiresAt || '').trim();
    if (!finalExpires && Number(durationHours) > 0) {
      finalExpires = new Date(Date.now() + Number(durationHours) * 3600 * 1000).toISOString();
    }
    const id = generateId('poll');
    db.prepare(`
      INSERT INTO dorm_polls (id, question, options_json, is_active, expires_at, created_by, created_at)
      VALUES (?, ?, ?, 1, ?, ?, ?)
    `).run(id, String(question).trim(), JSON.stringify(opts), finalExpires, request.user.id, nowIso());

    let pushSent = 0;
    if (sendPush) {
      const students = db.prepare("SELECT id FROM users WHERE role = 'STUDENT' AND status = 'ACTIVE'").all();
      for (const s of students) {
        try {
          await notifyUser(db, {
            userId: s.id,
            type: 'DORM_POLL',
            groupKey: `poll:${id}`,
            title: 'Yeni Yurt Anketi',
            body: String(question).trim().slice(0, 150),
            entityType: 'POLL',
            entityId: id,
          });
          pushSent += 1;
        } catch (_) {}
      }
    }

    emitToAll({ type: 'V3_UPDATED', section: 'POLLS', id });
    return reply.code(201).send({ ok: true, id, expiresAt: finalExpires, pushSent });
  });

  fastify.patch('/api/v1/idare/polls/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const existing = db.prepare('SELECT * FROM dorm_polls WHERE id = ?').get(request.params.id);
    if (!existing) return reply.code(404).send({ error: 'Anket bulunamadı.' });
    const b = request.body || {};
    const isActive = b.isActive !== undefined ? (b.isActive ? 1 : 0) : existing.is_active;
    const expiresAt = b.expiresAt !== undefined ? String(b.expiresAt || '').trim() : (existing.expires_at || '');
    db.prepare('UPDATE dorm_polls SET is_active = ?, expires_at = ? WHERE id = ?').run(isActive, expiresAt, existing.id);
    emitToAll({ type: 'V3_UPDATED', section: 'POLLS', id: existing.id });
    return reply.send({ ok: true, id: existing.id, isActive: Boolean(isActive), expiresAt });
  });

  fastify.delete('/api/v1/idare/polls/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    db.prepare('DELETE FROM dorm_polls WHERE id = ?').run(request.params.id);
    emitToAll({ type: 'V3_UPDATED', section: 'POLLS', id: request.params.id });
    return reply.send({ ok: true });
  });

  // 9. Dolmuş / Kampüs Ring Saatleri Yönetimi (Tam CRUD + Toplu Periyot + Anlık WS)
  fastify.get('/api/v1/idare/shuttle', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare('SELECT * FROM shuttle_routes ORDER BY sort_order ASC, id ASC').all();
    return reply.send({
      items: rows.map((r) => {
        const schedule = normalizeShuttleSchedule(r.schedule_json, r.departure_times_json);
        return {
          id: r.id,
          routeName: r.route_name,
          direction: r.direction,
          times: schedule.WEEKDAY.filter((t) => t.active).map((t) => t.time),
          schedule,
          note: r.note || '',
          isActive: r.is_active === 1,
          updatedAt: r.updated_at,
        };
      }),
    });
  });

  fastify.post('/api/v1/idare/shuttle', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const { id: existingId, routeName, direction = '', times = [], schedule: incomingSchedule, note = '', isActive = true } = request.body || {};
    if (!routeName) return reply.code(400).send({ error: 'Hat adı zorunludur.' });
    const cleanTimes = Array.isArray(times)
      ? times.map((t) => String(t).trim()).filter((t) => /^\d{2}:\d{2}$/.test(t))
      : String(times || '').split(/[\s,;]+/).map((t) => t.trim()).filter((t) => /^\d{2}:\d{2}$/.test(t));

    const schedule = incomingSchedule
      ? normalizeShuttleSchedule(JSON.stringify(incomingSchedule), JSON.stringify(cleanTimes))
      : {
          WEEKDAY: cleanTimes.map((t) => ({ time: t, active: true, note: '' })),
          SATURDAY: cleanTimes.map((t) => ({ time: t, active: true, note: '' })),
          SUNDAY: cleanTimes.map((t) => ({ time: t, active: true, note: '' })),
        };
    const depTimes = schedule.WEEKDAY.filter((t) => t.active).map((t) => t.time);
    const now = nowIso();

    if (existingId) {
      const ex = db.prepare('SELECT id FROM shuttle_routes WHERE id = ?').get(existingId);
      if (ex) {
        db.prepare(`
          UPDATE shuttle_routes
          SET route_name = ?, direction = ?, departure_times_json = ?, schedule_json = ?, note = ?, is_active = ?, updated_at = ?
          WHERE id = ?
        `).run(String(routeName).trim(), String(direction).trim(), JSON.stringify(depTimes), JSON.stringify(schedule), String(note).trim(), isActive ? 1 : 0, now, ex.id);
        emitToAll({ type: 'SHUTTLE_UPDATED', section: 'SHUTTLE', id: ex.id });
        emitToAll({ type: 'V3_UPDATED', section: 'SHUTTLE', id: ex.id });
        return reply.send({ ok: true, id: ex.id, updated: true });
      }
    }

    const id = generateId('shut');
    db.prepare(`
      INSERT INTO shuttle_routes (id, route_name, direction, departure_times_json, schedule_json, note, is_active, sort_order, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, 10, ?)
    `).run(id, String(routeName).trim(), String(direction).trim(), JSON.stringify(depTimes), JSON.stringify(schedule), String(note).trim(), isActive ? 1 : 0, now);
    emitToAll({ type: 'SHUTTLE_UPDATED', section: 'SHUTTLE', id });
    emitToAll({ type: 'V3_UPDATED', section: 'SHUTTLE', id });
    return reply.code(201).send({ ok: true, id });
  });

  fastify.patch('/api/v1/idare/shuttle/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const existing = db.prepare('SELECT * FROM shuttle_routes WHERE id = ?').get(request.params.id);
    if (!existing) return reply.code(404).send({ error: 'Otobüs hattı bulunamadı.' });
    const b = request.body || {};
    const routeName = b.routeName !== undefined ? String(b.routeName).trim() : existing.route_name;
    const direction = b.direction !== undefined ? String(b.direction).trim() : existing.direction;
    const note = b.note !== undefined ? String(b.note).trim() : existing.note;
    const isActive = b.isActive !== undefined ? (b.isActive ? 1 : 0) : existing.is_active;

    let schedule = normalizeShuttleSchedule(existing.schedule_json, existing.departure_times_json);
    if (b.schedule) {
      schedule = normalizeShuttleSchedule(JSON.stringify(b.schedule), existing.departure_times_json);
    } else if (b.dayType && Array.isArray(b.trips)) {
      const dk = ['WEEKDAY', 'SATURDAY', 'SUNDAY'].includes(String(b.dayType).toUpperCase()) ? String(b.dayType).toUpperCase() : 'WEEKDAY';
      schedule[dk] = b.trips
        .map((t) => (typeof t === 'string' ? { time: t.trim(), active: true, note: '' } : { time: String(t.time || '').trim(), active: t.active !== false, note: String(t.note || '').trim() }))
        .filter((t) => /^\d{2}:\d{2}$/.test(t.time))
        .sort((a, c) => a.time.localeCompare(c.time));
    } else if (b.times !== undefined) {
      const cleanTimes = Array.isArray(b.times)
        ? b.times.map((t) => String(t).trim()).filter((t) => /^\d{2}:\d{2}$/.test(t))
        : String(b.times || '').split(/[\s,;]+/).map((t) => t.trim()).filter((t) => /^\d{2}:\d{2}$/.test(t));
      const dk = ['WEEKDAY', 'SATURDAY', 'SUNDAY'].includes(String(b.dayType || '').toUpperCase()) ? String(b.dayType).toUpperCase() : 'WEEKDAY';
      schedule[dk] = cleanTimes.map((t) => ({ time: t, active: true, note: '' }));
    }

    const depTimes = schedule.WEEKDAY.filter((t) => t.active).map((t) => t.time);
    db.prepare(`
      UPDATE shuttle_routes
      SET route_name = ?, direction = ?, departure_times_json = ?, schedule_json = ?, note = ?, is_active = ?, updated_at = ?
      WHERE id = ?
    `).run(routeName, direction, JSON.stringify(depTimes), JSON.stringify(schedule), note, isActive, nowIso(), existing.id);

    emitToAll({ type: 'SHUTTLE_UPDATED', section: 'SHUTTLE', id: existing.id });
    emitToAll({ type: 'V3_UPDATED', section: 'SHUTTLE', id: existing.id });
    return reply.send({ ok: true, id: existing.id, schedule });
  });

  fastify.post('/api/v1/idare/shuttle/:id/generate', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const existing = db.prepare('SELECT * FROM shuttle_routes WHERE id = ?').get(request.params.id);
    if (!existing) return reply.code(404).send({ error: 'Otobüs hattı bulunamadı.' });
    const b = request.body || {};
    const dk = ['WEEKDAY', 'SATURDAY', 'SUNDAY'].includes(String(b.dayType || 'WEEKDAY').toUpperCase())
      ? String(b.dayType || 'WEEKDAY').toUpperCase()
      : 'WEEKDAY';
    const interval = b.intervalMin ?? b.intervalMinutes ?? 30;
    const generated = generateIntervalTrips(b.startTime || '07:30', b.endTime || '23:00', interval, b.note || '');
    const schedule = normalizeShuttleSchedule(existing.schedule_json, existing.departure_times_json);
    schedule[dk] = generated;
    const depTimes = schedule.WEEKDAY.filter((t) => t.active).map((t) => t.time);
    db.prepare('UPDATE shuttle_routes SET departure_times_json = ?, schedule_json = ?, updated_at = ? WHERE id = ?')
      .run(JSON.stringify(depTimes), JSON.stringify(schedule), nowIso(), existing.id);
    emitToAll({ type: 'SHUTTLE_UPDATED', section: 'SHUTTLE', id: existing.id });
    emitToAll({ type: 'V3_UPDATED', section: 'SHUTTLE', id: existing.id });
    return reply.send({ ok: true, generatedCount: generated.length, dayType: dk, schedule });
  });

  fastify.delete('/api/v1/idare/shuttle/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    db.prepare('DELETE FROM shuttle_routes WHERE id = ?').run(request.params.id);
    emitToAll({ type: 'SHUTTLE_UPDATED', section: 'SHUTTLE', id: request.params.id });
    emitToAll({ type: 'V3_UPDATED', section: 'SHUTTLE', id: request.params.id });
    return reply.send({ ok: true });
  });

  // Toplu Otobüs Sefer Periyodu Güncelleme (Web & İdare APK ortak)
  fastify.post('/api/v1/idare/shuttle/bulk', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const { routeName = 'KYK → Kampüs (İİBF / Müh.)', direction = 'Ahmet Bican Erkek KYK Kalkış', dayType = 'WEEKDAY', times = [], note = '' } = request.body || {};
    const rawList = Array.isArray(times) ? times : String(times || '').split(/[\s,;]+/);
    const validTimes = rawList
      .map((t) => String(t || '').trim())
      .filter((t) => /^\d{2}:\d{2}$/.test(t))
      .sort();
    if (validTimes.length === 0) {
      return reply.code(400).send({ error: 'En az bir geçerli HH:MM sefer saati girin.' });
    }
    const dayKey = ['WEEKDAY', 'SATURDAY', 'SUNDAY'].includes(String(dayType).toUpperCase())
      ? String(dayType).toUpperCase()
      : 'WEEKDAY';
    const cleanName = String(routeName).trim();
    const existing = db.prepare('SELECT * FROM shuttle_routes WHERE route_name = ? LIMIT 1').get(cleanName);
    const now = nowIso();
    const entries = validTimes.map((t) => ({ time: t, active: true, note: String(note || '').trim() }));

    if (existing) {
      const schedule = normalizeShuttleSchedule(existing.schedule_json, existing.departure_times_json);
      schedule[dayKey] = entries;
      const depTimes = schedule.WEEKDAY.filter((t) => t.active).map((t) => t.time);
      db.prepare(`
        UPDATE shuttle_routes
        SET direction = COALESCE(NULLIF(?, ''), direction), departure_times_json = ?, schedule_json = ?, note = COALESCE(NULLIF(?, ''), note), updated_at = ?
        WHERE id = ?
      `).run(String(direction || '').trim(), JSON.stringify(depTimes.length ? depTimes : validTimes), JSON.stringify(schedule), String(note || '').trim(), now, existing.id);
    } else {
      const schedule = { WEEKDAY: entries, SATURDAY: entries, SUNDAY: entries };
      db.prepare(`
        INSERT INTO shuttle_routes (id, route_name, direction, departure_times_json, schedule_json, note, is_active, sort_order, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, 1, 10, ?)
      `).run(generateId('sht'), cleanName, String(direction).trim(), JSON.stringify(validTimes), JSON.stringify(schedule), String(note || '').trim(), now);
    }
    emitToAll({ type: 'SHUTTLE_UPDATED', section: 'SHUTTLE', routeName: cleanName });
    emitToAll({ type: 'V3_UPDATED', section: 'SHUTTLE', routeName: cleanName });
    return reply.code(201).send({ ok: true, added: validTimes.length, routeName: cleanName, dayType: dayKey });
  });

  // 10. Acil / Toplu Bildirim Gönderme
  fastify.post('/api/v1/idare/notify-all', { preHandler: [requireDormManager] }, async (request, reply) => {
    const db = getDb();
    const { title, body } = request.body || {};
    if (!title || !body) return reply.code(400).send({ error: 'Başlık ve mesaj zorunludur.' });
    const students = db.prepare("SELECT id FROM users WHERE role = 'STUDENT' AND status = 'ACTIVE'").all();
    let sent = 0;
    for (const s of students) {
      try {
        await notifyUser(db, { userId: s.id, type: 'DORM_ALERT', title: String(title).trim(), body: String(body).trim() });
        sent += 1;
      } catch (_) {}
    }
    return reply.send({ ok: true, sentCount: sent });
  });

  // 10B. Yemekhane / Aşçıbaşı Salt-Okunur Genel Görünüm (Menü + Günlük/Haftalık Yıldız Ortalamaları + Yorumlar)
  fastify.get('/api/v1/idare/kitchen/overview', { preHandler: [requireRoles('SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'kitchen_staff')] }, async (request, reply) => {
    if (!isKitchenStaff(request.user) && !isDormManager(request.user)) {
      return reply.code(403).send({ error: 'Yemekhane verilerine erişim yetkiniz yok.' });
    }
    const db = getDb();
    const today = getTurkeyDateKey();
    const weekRows = db.prepare(`
      SELECT menu_date, breakfast_json, dinner_json, breakfast_kcal, dinner_kcal, source, updated_at
      FROM daily_menus
      WHERE menu_date >= date(?, '-6 days')
      ORDER BY menu_date DESC
      LIMIT 14
    `).all(today);

    const todayRating = db.prepare('SELECT COUNT(*) AS votes, ROUND(AVG(rating), 2) AS avg_stars FROM menu_ratings WHERE menu_date = ?').get(today);
    const weekRating = db.prepare("SELECT COUNT(*) AS votes, ROUND(AVG(rating), 2) AS avg_stars FROM menu_ratings WHERE menu_date >= date(?, '-6 days')").get(today);
    const dailyStats = db.prepare(`
      SELECT menu_date, COUNT(*) AS votes, ROUND(AVG(rating), 2) AS avg_stars
      FROM menu_ratings
      WHERE menu_date >= date(?, '-6 days')
      GROUP BY menu_date
      ORDER BY menu_date DESC
    `).all(today);
    const distribution = db.prepare(`
      SELECT rating AS stars, COUNT(*) AS count
      FROM menu_ratings
      WHERE menu_date >= date(?, '-6 days')
      GROUP BY rating
      ORDER BY rating DESC
    `).all(today);
    const comments = db.prepare(`
      SELECT c.id, c.menu_date, c.body, c.created_at, u.username, u.display_name,
             (SELECT rating FROM menu_ratings r WHERE r.menu_date = c.menu_date AND r.user_id = c.user_id LIMIT 1) AS user_stars
      FROM menu_comments c
      LEFT JOIN users u ON u.id = c.user_id
      WHERE c.moderation_status IN ('PUBLISHED', 'APPROVED')
      ORDER BY c.created_at DESC
      LIMIT 60
    `).all();

    return reply.send({
      readOnly: true,
      today,
      todaySummary: { votes: todayRating?.votes || 0, avgStars: todayRating?.avg_stars || 0 },
      weekSummary: { votes: weekRating?.votes || 0, avgStars: weekRating?.avg_stars || 0 },
      dailyStats,
      distribution,
      menus: weekRows.map((m) => ({
        menuDate: m.menu_date,
        breakfast: JSON.parse(m.breakfast_json || '[]'),
        dinner: JSON.parse(m.dinner_json || '[]'),
        breakfastKcal: m.breakfast_kcal || '',
        dinnerKcal: m.dinner_kcal || '',
        source: m.source || 'MANUAL',
      })),
      comments,
    });
  });

  // 10C. Dinamik Bina / Kat / Blok & Görevli Atama Yönetimi (PanelTagram + İdare Mobil/Web)
  fastify.get('/api/v1/building/public-layout', async (request, reply) => {
    const cfg = getBuildingConfig(getDb());
    return reply.send({ blocks: cfg.blocks, floors: cfg.floors });
  });

  const buildingConfigHandler = async (request, reply) => {
    if (!isDormManager(request.user)) {
      return reply.code(403).send({ error: 'Bina ve görevli ayarları yalnızca Yurt İdaresi ve Yöneticiler tarafından yönetilebilir.' });
    }
    const db = getDb();
    const cfg = getBuildingConfig(db);
    const staff = db.prepare(`
      SELECT id, username, display_name, email, role, staff_role, status, created_at
      FROM users
      WHERE status = 'ACTIVE' AND (staff_role IN ('DORM_OFFICER','DORM_ADMIN','FLOOR_REP','technical_staff','TECH_STAFF','kitchen_staff') OR role IN ('SUPER_ADMIN','MODERATOR'))
      ORDER BY created_at DESC
    `).all();
    return reply.send({
      ...cfg,
      staff: staff.map((s) => ({ ...s, effectiveRole: normalizeStaffRole(s) })),
    });
  };
  fastify.get('/api/v1/idare/building/config', { preHandler: [verifyDormAdmin] }, buildingConfigHandler);
  fastify.get('/api/v1/admin/building/config', { preHandler: [verifyDormAdmin] }, buildingConfigHandler);

  fastify.post('/api/v1/idare/building/blocks', { preHandler: [requireDormManager] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const code = String(request.body?.code || '').trim().toUpperCase().slice(0, 12);
    const label = String(request.body?.label || `${code} Blok`).trim().slice(0, 40);
    if (!code) return reply.code(400).send({ error: 'Blok kodu zorunludur (örn: E).' });
    const db = getDb();
    const exists = db.prepare('SELECT id FROM dorm_blocks WHERE UPPER(code) = UPPER(?)').get(code);
    if (exists) {
      db.prepare('UPDATE dorm_blocks SET is_active = 1, label = ? WHERE id = ?').run(label, exists.id);
      return reply.send({ ok: true, id: exists.id, code, label });
    }
    const maxOrder = db.prepare('SELECT COALESCE(MAX(sort_order), -1) AS m FROM dorm_blocks').get().m;
    const id = generateId('blk');
    db.prepare('INSERT INTO dorm_blocks (id, code, label, sort_order, is_active, created_at) VALUES (?, ?, ?, ?, 1, ?)')
      .run(id, code, label, maxOrder + 1, nowIso());
    return reply.code(201).send({ ok: true, id, code, label });
  });

  fastify.delete('/api/v1/idare/building/blocks/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    getDb().prepare('DELETE FROM dorm_blocks WHERE id = ?').run(request.params.id);
    return reply.send({ ok: true });
  });

  fastify.post('/api/v1/idare/building/floors', { preHandler: [requireDormManager] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const floorNumber = Number(request.body?.floorNumber);
    if (Number.isNaN(floorNumber)) return reply.code(400).send({ error: 'Geçerli bir kat numarası giriniz (örn: 4).' });
    const label = String(request.body?.label || (floorNumber === 0 ? '0. Kat (Zemin)' : `${floorNumber}. Kat`)).trim().slice(0, 40);
    const db = getDb();
    const exists = db.prepare('SELECT id FROM dorm_floors WHERE floor_number = ?').get(floorNumber);
    if (exists) {
      db.prepare('UPDATE dorm_floors SET is_active = 1, label = ? WHERE id = ?').run(label, exists.id);
      return reply.send({ ok: true, id: exists.id, floorNumber, label });
    }
    const id = generateId('flr');
    db.prepare('INSERT INTO dorm_floors (id, floor_number, label, sort_order, is_active, created_at) VALUES (?, ?, ?, ?, 1, ?)')
      .run(id, floorNumber, label, floorNumber, nowIso());
    return reply.code(201).send({ ok: true, id, floorNumber, label });
  });

  fastify.delete('/api/v1/idare/building/floors/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    getDb().prepare('DELETE FROM dorm_floors WHERE id = ?').run(request.params.id);
    return reply.send({ ok: true });
  });

  fastify.post('/api/v1/idare/building/assignments', { preHandler: [requireDormManager] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const db = getDb();
    const { userId, floors = [], blocks = [], label = '' } = request.body || {};
    if (!userId) return reply.code(400).send({ error: 'Görevli hesabı (userId) seçilmelidir.' });
    const u = db.prepare('SELECT id, staff_role FROM users WHERE id = ?').get(userId);
    if (!u) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    const cleanFloors = (Array.isArray(floors) ? floors : []).map(Number).filter((n) => !Number.isNaN(n));
    const cleanBlocks = (Array.isArray(blocks) ? blocks : []).map((b) => String(b).trim().toUpperCase()).filter(Boolean);
    const now = nowIso();
    // Kullanıcıya FLOOR_REP rolü yoksa otomatik ata
    if (!u.staff_role || u.staff_role === '') {
      db.prepare('UPDATE users SET staff_role = ?, updated_at = ? WHERE id = ?').run('FLOOR_REP', now, u.id);
    }
    const id = generateId('fra');
    db.prepare(`
      INSERT INTO floor_rep_assignments (id, user_id, floor_numbers_json, block_codes_json, label, is_active, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, 1, ?, ?)
    `).run(id, u.id, JSON.stringify(cleanFloors), JSON.stringify(cleanBlocks), String(label).slice(0, 60), now, now);
    return reply.code(201).send({ ok: true, id, userId: u.id, floors: cleanFloors, blocks: cleanBlocks });
  });

  fastify.patch('/api/v1/idare/building/assignments/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const db = getDb();
    const cur = db.prepare('SELECT * FROM floor_rep_assignments WHERE id = ?').get(request.params.id);
    if (!cur) return reply.code(404).send({ error: 'Atama kaydı bulunamadı.' });
    const body = request.body || {};
    const nextFloors = Array.isArray(body.floors) ? JSON.stringify(body.floors.map(Number).filter((n) => !Number.isNaN(n))) : cur.floor_numbers_json;
    const nextBlocks = Array.isArray(body.blocks) ? JSON.stringify(body.blocks.map((b) => String(b).trim().toUpperCase()).filter(Boolean)) : cur.block_codes_json;
    const nextLabel = body.label !== undefined ? String(body.label).slice(0, 60) : cur.label;
    const nextActive = body.isActive !== undefined ? (body.isActive ? 1 : 0) : cur.is_active;
    db.prepare('UPDATE floor_rep_assignments SET floor_numbers_json = ?, block_codes_json = ?, label = ?, is_active = ?, updated_at = ? WHERE id = ?')
      .run(nextFloors, nextBlocks, nextLabel, nextActive, nowIso(), cur.id);
    return reply.send({ ok: true, id: cur.id });
  });

  fastify.delete('/api/v1/idare/building/assignments/:id', { preHandler: [requireDormManager] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    getDb().prepare('DELETE FROM floor_rep_assignments WHERE id = ?').run(request.params.id);
    return reply.send({ ok: true });
  });

  // Personel Hesabı Oluşturma & Rol Atama (DORM_OFFICER, FLOOR_REP, technical_staff, kitchen_staff)
  fastify.post('/api/v1/idare/staff-accounts', { preHandler: [requireDormManager] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const { username, displayName, password, staffRole } = request.body || {};
    const cleanUser = String(username || '').trim().toLowerCase();
    const cleanName = String(displayName || '').trim().slice(0, 60);
    const cleanRole = String(staffRole || '').trim();
    if (REJECTED_STAFF_ROLES.includes(cleanRole.toUpperCase())) {
      return reply.code(400).send({ error: 'Bu rol kapsam dışı bırakılmıştır.' });
    }
    if (!ALLOWED_STAFF_ROLES.includes(cleanRole)) {
      return reply.code(400).send({ error: 'Geçerli rol seçiniz: DORM_OFFICER, FLOOR_REP, technical_staff, kitchen_staff.' });
    }
    if (!cleanUser || !cleanName || !password || String(password).length < 6) {
      return reply.code(400).send({ error: 'Kullanıcı adı, ad soyad ve en az 6 karakterli şifre zorunludur.' });
    }
    const db = getDb();
    const exists = db.prepare('SELECT id FROM users WHERE LOWER(username) = LOWER(?)').get(cleanUser);
    if (exists) return reply.code(409).send({ error: 'Bu kullanıcı adı zaten kullanımda.' });
    const id = generateId('stf');
    const now = nowIso();
    const staffPhone = String(request.body?.phone || `+900${Date.now().toString().slice(-9)}${Math.floor(Math.random()*90+10)}`).trim();
    db.prepare(`
      INSERT INTO users (id, username, display_name, email, phone_e164, password_hash, role, staff_role, status, dorm_name, email_verified, phone_verified, approval_status, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, 'STUDENT', ?, 'ACTIVE', ?, 1, 1, 'APPROVED', ?, ?)
    `).run(id, cleanUser, cleanName, `${cleanUser}@personel.kyktagram.local`, staffPhone, hashPassword(String(password)), cleanRole, config.defaultDorm, now, now);
    return reply.code(201).send({ ok: true, id, username: cleanUser, displayName: cleanName, staffRole: cleanRole });
  });

  fastify.patch('/api/v1/idare/staff-accounts/:userId/role', { preHandler: [requireDormManager] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const cleanRole = String(request.body?.staffRole || '').trim();
    if (cleanRole && REJECTED_STAFF_ROLES.includes(cleanRole.toUpperCase())) {
      return reply.code(400).send({ error: 'Bu rol kapsam dışı bırakılmıştır.' });
    }
    if (cleanRole && !ALLOWED_STAFF_ROLES.includes(cleanRole)) {
      return reply.code(400).send({ error: 'Geçersiz personel rolü.' });
    }
    getDb().prepare('UPDATE users SET staff_role = ?, updated_at = ? WHERE id = ?').run(cleanRole || null, nowIso(), request.params.userId);
    return reply.send({ ok: true, userId: request.params.userId, staffRole: cleanRole || null });
  });

  // 11. Yurt İdaresi Canlı İstatistikleri
  fastify.get('/api/v1/idare/stats', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const today = getTurkeyDateKey();
    return reply.send({
      date: today,
      totalStudents: db.prepare("SELECT COUNT(*) AS c FROM users WHERE role = 'STUDENT' AND status = 'ACTIVE'").get()?.c || 0,
      totalUsers: db.prepare('SELECT COUNT(*) AS c FROM users').get()?.c || 0,
      todayPosts: db.prepare('SELECT COUNT(*) AS c FROM posts WHERE post_date_tr = ?').get(today)?.c || 0,
      openTickets: db.prepare("SELECT COUNT(*) AS c FROM maintenance_tickets WHERE status IN ('NEW','OPEN','REVIEWING','IN_PROGRESS','WAITING_PARTS')").get()?.c || 0,
      resolvedTickets: db.prepare("SELECT COUNT(*) AS c FROM maintenance_tickets WHERE status = 'RESOLVED'").get()?.c || 0,
      pendingFeedback: db.prepare("SELECT COUNT(*) AS c FROM management_feedback WHERE status != 'REPLIED'").get()?.c || 0,
      activeAnnouncements: db.prepare('SELECT COUNT(*) AS c FROM dorm_announcements WHERE is_active = 1').get()?.c || 0,
      activePolls: db.prepare('SELECT COUNT(*) AS c FROM dorm_polls WHERE is_active = 1').get()?.c || 0,
      openLostItems: db.prepare("SELECT COUNT(*) AS c FROM laundry_lost_items WHERE status = 'OPEN'").get()?.c || 0,
      todayLaundryBookings: db.prepare('SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ?').get(today)?.c || 0,
      totalMachines: db.prepare('SELECT COUNT(*) AS c FROM laundry_machines').get()?.c || 0,
      brokenMachines: db.prepare('SELECT COUNT(*) AS c FROM laundry_machines WHERE is_out_of_order = 1').get()?.c || 0,
    });
  });
}

module.exports = { dormAdminRoutes, verifyDormAdmin };
