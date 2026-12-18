const jwt = require('jsonwebtoken');
const config = require('../config');
const { getDb } = require('../db/database');
const { verifyPassword, generateId } = require('../utils/crypto');
const { getTurkeyDateKey, nowIso } = require('../utils/time');
const { notifyUser } = require('../services/fcm');
const { emitToAll } = require('../services/realtime');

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
    const allowed =
      ['SUPER_ADMIN', 'MODERATOR'].includes(u.role) ||
      ['DORM_OFFICER', 'TECH_STAFF', 'DORM_ADMIN'].includes(u.staff_role || '');
    if (!allowed) {
      return reply.code(403).send({ error: 'Bu işlem için Yurt İdaresi yetkisi gerekir.' });
    }
    request.user = u;
  } catch {
    return reply.code(401).send({ error: 'Oturum geçersiz veya süresi dolmuş.' });
  }
}

async function dormAdminRoutes(fastify) {
  // İdare / Yetkili Girişi (yalnızca dorm_admin/DORM_OFFICER/TECH_STAFF/MODERATOR/SUPER_ADMIN)
  fastify.post('/api/v1/idare/auth/login', async (request, reply) => {
    const { identifier, password } = request.body || {};
    if (!identifier || !password) {
      return reply.code(400).send({ error: 'Kullanıcı adı ve şifre gereklidir.' });
    }
    const db = getDb();
    const clean = String(identifier).trim();
    const u = db
      .prepare('SELECT * FROM users WHERE (LOWER(username) = LOWER(?) OR LOWER(email) = LOWER(?)) AND status = ?')
      .get(clean, clean, 'ACTIVE');
    if (!u || !verifyPassword(password, u.password_hash)) {
      return reply.code(401).send({ error: 'Kullanıcı adı veya şifre hatalı.' });
    }
    const allowed =
      ['SUPER_ADMIN', 'MODERATOR'].includes(u.role) ||
      ['DORM_OFFICER', 'TECH_STAFF', 'DORM_ADMIN'].includes(u.staff_role || '');
    if (!allowed) {
      return reply.code(403).send({ error: 'Bu hesabın Yurt İdaresi erişim yetkisi yoktur.' });
    }
    const token = jwt.sign(
      { sub: u.id, role: u.role, staffRole: u.staff_role || 'DORM_ADMIN', typ: 'DORM_ADMIN' },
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
        staffRole: u.staff_role || 'DORM_ADMIN',
      },
    });
  });

  fastify.get('/api/v1/idare/me', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    return reply.send({ user: request.user });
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

  fastify.post('/api/v1/idare/menu', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const { menuDate, breakfast, dinner, breakfastKcal = '', dinnerKcal = '' } = request.body || {};
    const date = String(menuDate || getTurkeyDateKey()).trim();
    const bf = Array.isArray(breakfast) ? breakfast : String(breakfast || '').split('\n').map((s) => s.trim()).filter(Boolean);
    const dn = Array.isArray(dinner) ? dinner : String(dinner || '').split('\n').map((s) => s.trim()).filter(Boolean);
    const now = nowIso();
    db.prepare(`
      INSERT INTO daily_menus (menu_date, breakfast_json, dinner_json, breakfast_kcal, dinner_kcal, source, updated_by, updated_at)
      VALUES (?, ?, ?, ?, ?, 'IDARE', ?, ?)
      ON CONFLICT(menu_date) DO UPDATE SET
        breakfast_json = excluded.breakfast_json,
        dinner_json = excluded.dinner_json,
        breakfast_kcal = excluded.breakfast_kcal,
        dinner_kcal = excluded.dinner_kcal,
        source = 'IDARE',
        updated_by = excluded.updated_by,
        updated_at = excluded.updated_at
    `).run(date, JSON.stringify(bf), JSON.stringify(dn), String(breakfastKcal), String(dinnerKcal), request.user.id, now);
    emitToAll('MENU_UPDATED', { menuDate: date });
    return reply.send({ ok: true, menuDate: date, breakfast: bf, dinner: dn });
  });

  // 2. Yemekhane Memnuniyet & Puan Raporu (anonim özet)
  fastify.get('/api/v1/idare/menu/ratings', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT menu_date, COUNT(*) AS vote_count, ROUND(AVG(rating), 2) AS avg_rating
      FROM menu_ratings
      GROUP BY menu_date
      ORDER BY menu_date DESC
      LIMIT 14
    `).all();
    return reply.send({ items: rows });
  });

  // 3. Resmi Yurt Duyuruları
  fastify.get('/api/v1/idare/announcements', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT a.*, (SELECT COUNT(*) FROM announcement_reads r WHERE r.announcement_id = a.id) AS read_count
      FROM dorm_announcements a
      ORDER BY a.is_pinned DESC, a.created_at DESC
      LIMIT 50
    `).all();
    return reply.send({ items: rows });
  });

  fastify.post('/api/v1/idare/announcements', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const { title, body, isPinned = true, priority = 'NORMAL' } = request.body || {};
    if (!title || !body) return reply.code(400).send({ error: 'Başlık ve içerik zorunludur.' });
    const cleanPriority = String(priority || 'NORMAL').toUpperCase() === 'URGENT' ? 'URGENT' : 'NORMAL';
    const id = generateId('ann');
    const now = nowIso();
    db.prepare(`
      INSERT INTO dorm_announcements (id, title, body, priority, is_pinned, is_active, created_by, created_at)
      VALUES (?, ?, ?, ?, ?, 1, ?, ?)
    `).run(id, String(title).trim(), String(body).trim(), cleanPriority, isPinned ? 1 : 0, request.user.id, now);
    emitToAll('ANNOUNCEMENT_UPDATED', { id });
    return reply.code(201).send({ ok: true, id });
  });

  fastify.delete('/api/v1/idare/announcements/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    db.prepare('DELETE FROM dorm_announcements WHERE id = ?').run(request.params.id);
    emitToAll('ANNOUNCEMENT_UPDATED', { id: request.params.id });
    return reply.send({ ok: true });
  });

  // 4. Öğrenci Arıza Bildirimleri
  fastify.get('/api/v1/idare/tickets', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT id, room_no, category, title, description, photo_url, status, admin_note, created_at, updated_at
      FROM maintenance_tickets
      ORDER BY created_at DESC
      LIMIT 100
    `).all();
    return reply.send({ items: rows });
  });

  fastify.patch('/api/v1/idare/tickets/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const { status, adminNote = '' } = request.body || {};
    const valid = ['OPEN', 'IN_PROGRESS', 'RESOLVED', 'REJECTED'];
    if (!valid.includes(String(status))) return reply.code(400).send({ error: 'Geçersiz arıza durumu.' });
    const ticket = db.prepare('SELECT id, user_id, title FROM maintenance_tickets WHERE id = ?').get(request.params.id);
    if (!ticket) return reply.code(404).send({ error: 'Arıza kaydı bulunamadı.' });
    db.prepare('UPDATE maintenance_tickets SET status = ?, admin_note = ?, updated_at = ? WHERE id = ?')
      .run(status, String(adminNote).trim(), nowIso(), ticket.id);
    try {
      await notifyUser(db, {
        userId: ticket.user_id,
        type: 'TICKET_UPDATE',
        title: `Arıza Durumu Güncellendi: ${status}`,
        body: adminNote ? `${ticket.title} — ${adminNote}` : ticket.title,
        entityType: 'TICKET',
        entityId: ticket.id,
      });
    } catch (_) {}
    return reply.send({ ok: true });
  });

  // 5. Öğrenci Talep / Öneri Kutusu (telefon/e-posta gizli)
  fastify.get('/api/v1/idare/feedback', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT id, category, subject, body, status, admin_reply, created_at
      FROM management_feedback
      ORDER BY created_at DESC
      LIMIT 100
    `).all();
    return reply.send({ items: rows });
  });

  fastify.patch('/api/v1/idare/feedback/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const { adminReply = '', status = 'REPLIED' } = request.body || {};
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

  // 6. Çamaşırhane Genel Doluluk & Rapor Görünümü (salt izleme)
  fastify.get('/api/v1/idare/laundry/report', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const today = getTurkeyDateKey();
    const todayTotal = db.prepare('SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ?').get(today)?.c || 0;
    const todayCompleted = db.prepare("SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ? AND status = 'COMPLETED'").get(today)?.c || 0;
    const todayNoShow = db.prepare("SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ? AND status = 'NO_SHOW'").get(today)?.c || 0;
    const machines = db.prepare('SELECT id, label, kind, status FROM laundry_machines ORDER BY kind, label').all();
    return reply.send({ date: today, todayTotal, todayCompleted, todayNoShow, machines });
  });

  // 7. Unutulan Eşya Takibi (salt görüntüleme)
  fastify.get('/api/v1/idare/lost-items', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT id, machine_label, item_type, description, photo_url, status, created_at
      FROM laundry_lost_items
      ORDER BY created_at DESC
      LIMIT 60
    `).all();
    return reply.send({ items: rows });
  });

  // 8. Yurt Anketleri
  fastify.get('/api/v1/idare/polls', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const polls = db.prepare('SELECT * FROM dorm_polls ORDER BY created_at DESC LIMIT 30').all();
    const voteStmt = db.prepare('SELECT option_index, COUNT(*) AS c FROM dorm_poll_votes WHERE poll_id = ? GROUP BY option_index');
    return reply.send({
      items: polls.map((p) => {
        const opts = JSON.parse(p.options_json || '[]');
        const counts = new Map(voteStmt.all(p.id).map((r) => [r.option_index, r.c]));
        const total = [...counts.values()].reduce((a, b) => a + b, 0);
        return {
          id: p.id,
          question: p.question,
          isActive: p.is_active === 1,
          totalVotes: total,
          createdAt: p.created_at,
          options: opts.map((text, idx) => ({
            text,
            votes: counts.get(idx) || 0,
            percent: total > 0 ? Math.round(((counts.get(idx) || 0) * 100) / total) : 0,
          })),
        };
      }),
    });
  });

  fastify.post('/api/v1/idare/polls', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const { question, options } = request.body || {};
    const opts = Array.isArray(options) ? options.map((o) => String(o).trim()).filter(Boolean) : [];
    if (!question || opts.length < 2) {
      return reply.code(400).send({ error: 'Anket sorusu ve en az 2 seçenek gereklidir.' });
    }
    const id = generateId('poll');
    db.prepare(`
      INSERT INTO dorm_polls (id, question, options_json, is_active, created_by, created_at)
      VALUES (?, ?, ?, 1, ?, ?)
    `).run(id, String(question).trim(), JSON.stringify(opts), request.user.id, nowIso());
    emitToAll('V3_UPDATED', { section: 'POLLS' });
    return reply.code(201).send({ ok: true, id });
  });

  fastify.delete('/api/v1/idare/polls/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    db.prepare('DELETE FROM dorm_polls WHERE id = ?').run(request.params.id);
    emitToAll('V3_UPDATED', { section: 'POLLS' });
    return reply.send({ ok: true });
  });

  // 9. Dolmuş / Kampüs Ring Saatleri Yönetimi
  fastify.get('/api/v1/idare/shuttle', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare('SELECT * FROM shuttle_routes ORDER BY sort_order ASC, id ASC').all();
    return reply.send({
      items: rows.map((r) => ({
        id: r.id,
        routeName: r.route_name,
        direction: r.direction,
        times: JSON.parse(r.departure_times_json || '[]'),
        note: r.note || '',
        isActive: r.is_active === 1,
      })),
    });
  });

  fastify.post('/api/v1/idare/shuttle', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const { routeName, direction = '', times = [], note = '' } = request.body || {};
    if (!routeName) return reply.code(400).send({ error: 'Hat adı zorunludur.' });
    const cleanTimes = Array.isArray(times)
      ? times.map((t) => String(t).trim()).filter(Boolean)
      : String(times || '').split(',').map((t) => t.trim()).filter(Boolean);
    const id = generateId('shut');
    db.prepare(`
      INSERT INTO shuttle_routes (id, route_name, direction, departure_times_json, note, is_active, sort_order, updated_at)
      VALUES (?, ?, ?, ?, ?, 1, 10, ?)
    `).run(id, String(routeName).trim(), String(direction).trim(), JSON.stringify(cleanTimes), String(note).trim(), nowIso());
    emitToAll('SHUTTLE_UPDATED', { id });
    return reply.code(201).send({ ok: true, id });
  });

  fastify.delete('/api/v1/idare/shuttle/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    db.prepare('DELETE FROM shuttle_routes WHERE id = ?').run(request.params.id);
    return reply.send({ ok: true });
  });

  // 10. Acil / Toplu Bildirim Gönderme
  fastify.post('/api/v1/idare/notify-all', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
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

  // 11. Anonim Kullanım İstatistikleri (kişisel veri YOK)
  fastify.get('/api/v1/idare/stats', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const today = getTurkeyDateKey();
    return reply.send({
      date: today,
      totalStudents: db.prepare("SELECT COUNT(*) AS c FROM users WHERE role = 'STUDENT' AND status = 'ACTIVE'").get()?.c || 0,
      todayPosts: db.prepare("SELECT COUNT(*) AS c FROM posts WHERE post_date_tr = ?").get(today)?.c || 0,
      openTickets: db.prepare("SELECT COUNT(*) AS c FROM maintenance_tickets WHERE status IN ('OPEN','IN_PROGRESS')").get()?.c || 0,
      pendingFeedback: db.prepare("SELECT COUNT(*) AS c FROM management_feedback WHERE status != 'REPLIED'").get()?.c || 0,
      activeAnnouncements: db.prepare('SELECT COUNT(*) AS c FROM dorm_announcements').get()?.c || 0,
      openLostItems: db.prepare("SELECT COUNT(*) AS c FROM laundry_lost_items WHERE status = 'OPEN'").get()?.c || 0,
      todayLaundryBookings: db.prepare('SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ?').get(today)?.c || 0,
    });
  });

// Toplu Otobüs Sefer Periyodu Güncelleme (Web & İdare APK ortak)
  fastify.post('/api/v1/idare/shuttle/bulk', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    const db = getDb();
    const { routeName = 'KYK → Kampüs (İİBF / Müh.)', direction = 'Ahmet Bican Erkek KYK Kalkış', dayType = 'WEEKDAY', times = [], note = '' } = request.body || {};
    const validTimes = (Array.isArray(times) ? times : [])
      .map((t) => String(t || '').trim())
      .filter((t) => /^\d{2}:\d{2}$/.test(t));
    if (validTimes.length === 0) {
      return reply.code(400).send({ error: 'En az bir geçerli HH:MM sefer saati girin.' });
    }
    const dayKey = { WEEKDAY: 'weekday', SATURDAY: 'saturday', SUNDAY: 'sunday' }[String(dayType).toUpperCase()] || 'weekday';
    const cleanName = String(routeName).trim();
    const existing = db.prepare('SELECT * FROM shuttle_routes WHERE route_name = ? LIMIT 1').get(cleanName);
    const now = nowIso();
    let schedule = { weekday: [], saturday: [], sunday: [] };
    if (existing) {
      try {
        const parsed = JSON.parse(existing.schedule_json || '{}');
        schedule = {
          weekday: Array.isArray(parsed.weekday) ? parsed.weekday : [],
          saturday: Array.isArray(parsed.saturday) ? parsed.saturday : [],
          sunday: Array.isArray(parsed.sunday) ? parsed.sunday : [],
        };
      } catch (err) { console.warn('[IDARE]', err && err.message ? err.message : err); }
      schedule[dayKey] = validTimes;
      db.prepare(`
        UPDATE shuttle_routes
        SET departure_times_json = ?, schedule_json = ?, note = COALESCE(NULLIF(?, ''), note), updated_at = ?
        WHERE id = ?
      `).run(JSON.stringify(schedule.weekday.length ? schedule.weekday : validTimes), JSON.stringify(schedule), String(note || '').trim(), now, existing.id);
    } else {
      schedule[dayKey] = validTimes;
      db.prepare(`
        INSERT INTO shuttle_routes (id, route_name, direction, departure_times_json, schedule_json, note, is_active, sort_order, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, 1, 10, ?)
      `).run(generateId('sht'), cleanName, String(direction).trim(), JSON.stringify(validTimes), JSON.stringify(schedule), String(note || '').trim(), now);
    }
    emitToAll({ type: 'V3_UPDATED', section: 'SHUTTLE' });
    return reply.code(201).send({ ok: true, added: validTimes.length, routeName: cleanName, dayType: dayKey });
  });
}

module.exports = { dormAdminRoutes, verifyDormAdmin};
