const crypto = require('crypto');
const jwt = require('jsonwebtoken');
const config = require('../config');
const { getDb } = require('../db/database');
const { generateId, hashPassword, verifyPassword } = require('../utils/crypto');
const { getTurkeyDateKey, nowIso } = require('../utils/time');
const { verifyRequestUser } = require('./authPlugin');
const { verifyDormAdmin } = require('./dormAdminRoutes');
const { isDormManager } = require('../services/rolesAndBuilding');
const { emitToAll } = require('../services/realtime');
const { notifyUser } = require('../services/fcm');
const { moderateText } = require('../moderation/engine');
const { askBicanAi, ensureDefaultBicanFaqs, syncKykAiFts } = require('./bicanAiService');

const COUPON_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
function generateCouponCode6() {
  const bytes = crypto.randomBytes(6);
  let out = '';
  for (let i = 0; i < 6; i++) out += COUPON_ALPHABET[bytes[i] % COUPON_ALPHABET.length];
  return out;
}

function computeMerchantTotpQr(couponId, secret, windowOffset = 0) {
  const slot30s = Math.floor(Date.now() / 30000) + windowOffset;
  const sig = crypto
    .createHmac('sha256', String(secret || config.qrHmacSecret))
    .update(`ESN:${couponId}:${slot30s}`)
    .digest('hex')
    .slice(0, 12)
    .toUpperCase();
  return {
    qrPayload: `KYK-ESN:${couponId}:${slot30s}:${sig}`,
    slot30s,
    remainingSec: 30 - (Math.floor(Date.now() / 1000) % 30),
  };
}

function verifyMerchantTotpQr(qrPayload, couponId, secret) {
  const clean = String(qrPayload || '').trim();
  for (const offset of [-1, 0, 1]) {
    if (clean === computeMerchantTotpQr(couponId, secret, offset).qrPayload) return true;
  }
  return false;
}

async function verifyMerchantSession(request, reply) {
  const auth = request.headers.authorization || '';
  const token = auth.startsWith('Bearer ') ? auth.slice(7).trim() : '';
  if (!token) return reply.code(401).send({ error: 'Esnaf girişi gereklidir.' });
  try {
    const payload = jwt.verify(token, config.jwtAccessSecret);
    const db = getDb();
    if (payload.typ === 'MERCHANT_PARTNER') {
      const m = db.prepare('SELECT id, username, name, category, discount_title, discount_detail, is_active FROM merchant_partners WHERE id = ?').get(payload.sub);
      if (!m || !m.is_active) return reply.code(403).send({ error: 'Esnaf hesabı pasif veya bulunamadı.' });
      request.merchant = m;
      return;
    }
    // Süper Admin & Moderatör evrensel erişimi (403 engeli olmadan!)
    const u = db.prepare("SELECT id, username, display_name, role FROM users WHERE id = ? AND status = 'ACTIVE'").get(payload.sub);
    if (u && ['SUPER_ADMIN', 'MODERATOR'].includes(u.role)) {
      const reqMid = request.query?.merchantId || request.body?.merchantId || null;
      const m = reqMid
        ? db.prepare('SELECT id, username, name, category, discount_title, discount_detail, is_active FROM merchant_partners WHERE id = ?').get(reqMid)
        : db.prepare('SELECT id, username, name, category, discount_title, discount_detail, is_active FROM merchant_partners WHERE is_active = 1 ORDER BY created_at ASC LIMIT 1').get();
      request.merchant = m || {
        id: 'SUPER_ADMIN_GLOBAL',
        username: u.username,
        name: `${u.display_name} (Süper Yönetici)`,
        category: 'Tüm İşletmeler',
        discount_title: 'Evrensel Doğrulama',
        discount_detail: 'Tüm anlaşmalı işletmelerin kuponlarını doğrulayabilir.',
        is_active: 1,
      };
      request.isSuperAdminMerchant = true;
      return;
    }
    return reply.code(403).send({ error: 'Geçersiz esnaf oturumu.' });
  } catch {
    return reply.code(401).send({ error: 'Oturum geçersiz veya süresi dolmuş.' });
  }
}

async function v4FeaturesRoutes(fastify) {
  // =========================================================================
  // MADDE 2: YEMEKHANE "BUGÜN YİYECEĞİM" OYLAMASI (İSRAF ÖNLEME)
  // =========================================================================
  fastify.get('/api/v1/v4/meal-attendance', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const date = String(request.query?.date || getTurkeyDateKey()).trim();
    const rows = db.prepare(`
      SELECT meal_type,
             SUM(CASE WHEN will_eat = 1 THEN 1 ELSE 0 END) AS yes_count,
             SUM(CASE WHEN will_eat = 0 THEN 1 ELSE 0 END) AS no_count
      FROM meal_attendance_votes
      WHERE menu_date = ?
      GROUP BY meal_type
    `).all(date);

    const mine = db.prepare('SELECT meal_type, will_eat FROM meal_attendance_votes WHERE menu_date = ? AND user_id = ?').all(date, request.user.id);
    const myVotes = {};
    for (const r of mine) myVotes[r.meal_type] = Boolean(r.will_eat);

    const stats = { BREAKFAST: { yes: 0, no: 0 }, DINNER: { yes: 0, no: 0 } };
    for (const r of rows) {
      stats[r.meal_type] = { yes: r.yes_count || 0, no: r.no_count || 0 };
    }
    return reply.send({ date, stats, myVotes });
  });

  fastify.post('/api/v1/v4/meal-attendance', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const { menuDate, mealType = 'DINNER', willEat = true } = request.body || {};
    const date = String(menuDate || getTurkeyDateKey()).trim();
    const cleanMeal = ['BREAKFAST', 'DINNER'].includes(String(mealType).toUpperCase()) ? String(mealType).toUpperCase() : 'DINNER';
    const now = nowIso();
    db.prepare(`
      INSERT INTO meal_attendance_votes (id, menu_date, meal_type, user_id, will_eat, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(menu_date, meal_type, user_id) DO UPDATE SET
        will_eat = excluded.will_eat,
        updated_at = excluded.updated_at
    `).run(generateId('mav'), date, cleanMeal, request.user.id, willEat ? 1 : 0, now, now);

    emitToAll({ type: 'MEAL_ATTENDANCE_UPDATED', menuDate: date, mealType: cleanMeal });
    return reply.send({ ok: true, date, mealType: cleanMeal, willEat: Boolean(willEat) });
  });

  // =========================================================================
  // MADDE 3: ACİL DURUM & KESİNTİ TEK TIK YAYIN PANELİ
  // =========================================================================
  fastify.get('/api/v1/v4/emergencies', async (request, reply) => {
    const db = getDb();
    const onlyActive = request.query?.all !== 'true';
    const items = onlyActive
      ? db.prepare('SELECT * FROM emergency_broadcasts WHERE is_active = 1 ORDER BY created_at DESC LIMIT 10').all()
      : db.prepare('SELECT * FROM emergency_broadcasts ORDER BY is_active DESC, created_at DESC LIMIT 30').all();
    return reply.send({ items });
  });

  fastify.post('/api/v1/idare/emergencies', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) {
      return reply.code(403).send({ error: 'Acil durum yayını yalnızca Yurt İdaresi ve Yöneticiler tarafından başlatılabilir.' });
    }
    const { alertType = 'GENERAL', title, body, severity = 'HIGH' } = request.body || {};
    if (!title || !body) return reply.code(400).send({ error: 'Başlık ve açıklama zorunludur.' });
    const cleanType = ['WATER', 'POWER', 'INTERNET', 'HEATING', 'GENERAL'].includes(String(alertType).toUpperCase())
      ? String(alertType).toUpperCase()
      : 'GENERAL';
    const cleanSev = ['HIGH', 'CRITICAL'].includes(String(severity).toUpperCase()) ? String(severity).toUpperCase() : 'HIGH';
    const db = getDb();
    const id = generateId('emg');
    const now = nowIso();
    db.prepare(`
      INSERT INTO emergency_broadcasts (id, alert_type, title, body, severity, is_active, created_by, created_at)
      VALUES (?, ?, ?, ?, ?, 1, ?, ?)
    `).run(id, cleanType, String(title).trim().slice(0, 120), String(body).trim().slice(0, 600), cleanSev, request.user.display_name || request.user.username, now);

    emitToAll({ type: 'EMERGENCY_BROADCAST', id, alertType: cleanType, title, body, severity: cleanSev });

    const students = db.prepare(`
      SELECT u.id FROM users u
      LEFT JOIN home_leave_statuses h ON h.user_id = u.id
      WHERE u.status = 'ACTIVE' AND COALESCE(h.is_on_leave, 0) = 0
    `).all();
    for (const st of students) {
      notifyUser(db, {
        userId: st.id,
        type: 'EMERGENCY_ALERT',
        groupKey: `emg:${id}`,
        title: `ACİL DUYURU: ${String(title).trim().slice(0, 80)}`,
        body: String(body).trim().slice(0, 220),
        entityType: 'EMERGENCY',
        entityId: id,
      }).catch(() => {});
    }

    return reply.code(201).send({ ok: true, id, alertType: cleanType, severity: cleanSev, notifiedCount: students.length });
  });

  fastify.patch('/api/v1/idare/emergencies/:id/resolve', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const db = getDb();
    db.prepare('UPDATE emergency_broadcasts SET is_active = 0, resolved_at = ? WHERE id = ?').run(nowIso(), request.params.id);
    emitToAll({ type: 'EMERGENCY_RESOLVED', id: request.params.id });
    return reply.send({ ok: true });
  });

  // =========================================================================
  // MADDE 4: ÇAMAŞIRHANE AKILLI YOĞUNLUK TAHMİNİ & BİTİŞ ALARMI DESTEĞİ
  // =========================================================================
  fastify.get('/api/v1/v4/laundry/density', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT substr(start_time, 1, 2) AS hour_slot, COUNT(*) AS total
      FROM laundry_bookings
      WHERE status != 'CANCELLED'
      GROUP BY hour_slot
      ORDER BY hour_slot ASC
    `).all();

    const byHour = {};
    for (let h = 8; h <= 22; h++) {
      const k = String(h).padStart(2, '0');
      byHour[k] = 0;
    }
    let maxVal = 1;
    for (const r of rows) {
      if (r.hour_slot && byHour[r.hour_slot] !== undefined) {
        byHour[r.hour_slot] = r.total;
        if (r.total > maxVal) maxVal = r.total;
      }
    }

    const slots = Object.entries(byHour).map(([hour, count]) => {
      const ratio = count / maxVal;
      const level = count === 0 ? 'Sakin' : (ratio < 0.4 ? 'Sakin' : (ratio < 0.75 ? 'Orta' : 'Yoğun'));
      return { hour: `${hour}:00`, count, loadPercent: Math.round(ratio * 100), level };
    });

    const quietHours = [...slots].sort((a, b) => a.count - b.count).slice(0, 3).map((s) => s.hour);
    const machines = db.prepare('SELECT id, label, kind AS machine_type, status, ends_at, user_id, is_out_of_order FROM laundry_machines').all();
    const todayKey = getTurkeyDateKey();
    const activeBookings = db.prepare(`
      SELECT b.id, b.machine_id, b.user_id, b.status, b.ends_at, b.end_time, m.label
      FROM laundry_bookings b
      JOIN laundry_machines m ON m.id = b.machine_id
      WHERE b.booking_date = ? AND b.status IN ('WASHING', 'DRYING')
    `).all(todayKey);
    const busyMachineIds = new Set(activeBookings.map((b) => b.machine_id));
    const myRunning = activeBookings.filter((b) => b.user_id === request.user.id);

    return reply.send({
      slots,
      recommendedQuietHours: quietHours,
      liveFreeWashers: machines.filter((m) => m.machine_type === 'WASHER' && !m.is_out_of_order && m.status !== 'RUNNING' && !busyMachineIds.has(m.id)).length,
      liveFreeDryers: machines.filter((m) => m.machine_type === 'DRYER' && !m.is_out_of_order && m.status !== 'RUNNING' && !busyMachineIds.has(m.id)).length,
      myRunningMachines: myRunning.map((b) => ({ id: b.machine_id, label: b.label, endsAt: b.ends_at || b.end_time })),
    });
  });

  // =========================================================================
  // MADDE 5: BÖLÜM & DERS NOTU / ÇIKMIŞ SORU HAVUZU
  // =========================================================================
  fastify.get('/api/v1/v4/academic-notes', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const q = String(request.query?.q || '').trim().toLowerCase();
    const dept = String(request.query?.department || '').trim();
    const term = String(request.query?.termType || '').trim().toUpperCase();

    let rows = db.prepare(`
      SELECT n.*, u.username, u.display_name,
             EXISTS(SELECT 1 FROM academic_note_votes v WHERE v.note_id = n.id AND v.user_id = ?) AS upvoted_by_me
      FROM academic_notes n
      JOIN users u ON u.id = n.user_id
      WHERE n.moderation_status IN ('PUBLISHED', 'APPROVED')
      ORDER BY n.upvotes_count DESC, n.created_at DESC
      LIMIT 80
    `).all(request.user.id);

    if (dept) rows = rows.filter((r) => r.department.toLowerCase().includes(dept.toLowerCase()));
    if (term) rows = rows.filter((r) => r.term_type === term);
    if (q) {
      rows = rows.filter((r) =>
        `${r.department} ${r.course_name} ${r.title} ${r.description}`.toLowerCase().includes(q)
      );
    }

    return reply.send({
      items: rows.map((r) => ({ ...r, upvoted_by_me: Boolean(r.upvoted_by_me) })),
    });
  });

  fastify.post('/api/v1/v4/academic-notes', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { department, courseName, termType = 'DERS_NOTU', title, description = '', resourceUrl = '' } = request.body || {};
    if (!department || !courseName || !title) {
      return reply.code(400).send({ error: 'Bölüm, ders adı ve başlık zorunludur.' });
    }
    const cleanTerm = ['VIZE', 'FINAL', 'DERS_NOTU', 'OZET'].includes(String(termType).toUpperCase())
      ? String(termType).toUpperCase()
      : 'DERS_NOTU';
    const mod = moderateText({ text: `${title} ${description}`, userId: request.user.id, allowHashtags: false });
    if (mod.action === 'QUARANTINE') {
      return reply.code(422).send({ error: 'Not içeriği topluluk kurallarına aykırı ifade içeriyor.' });
    }
    const db = getDb();
    const id = generateId('anot');
    db.prepare(`
      INSERT INTO academic_notes (id, user_id, department, course_name, term_type, title, description, file_url, moderation_status, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'PUBLISHED', ?)
    `).run(
      id,
      request.user.id,
      String(department).trim().slice(0, 80),
      String(courseName).trim().slice(0, 80),
      cleanTerm,
      String(title).trim().slice(0, 120),
      String(description).trim().slice(0, 1200),
      String(resourceUrl).trim().slice(0, 400),
      nowIso()
    );
    return reply.code(201).send({ ok: true, id });
  });

  fastify.post('/api/v1/v4/academic-notes/:id/upvote', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const noteId = request.params.id;
    const note = db.prepare('SELECT id FROM academic_notes WHERE id = ?').get(noteId);
    if (!note) return reply.code(404).send({ error: 'Ders notu bulunamadı.' });
    const exists = db.prepare('SELECT 1 FROM academic_note_votes WHERE note_id = ? AND user_id = ?').get(noteId, request.user.id);
    if (exists) {
      db.prepare('DELETE FROM academic_note_votes WHERE note_id = ? AND user_id = ?').run(noteId, request.user.id);
      db.prepare('UPDATE academic_notes SET upvotes_count = MAX(0, upvotes_count - 1) WHERE id = ?').run(noteId);
      return reply.send({ ok: true, upvoted: false });
    }
    db.prepare('INSERT INTO academic_note_votes (note_id, user_id) VALUES (?, ?)').run(noteId, request.user.id);
    db.prepare('UPDATE academic_notes SET upvotes_count = upvotes_count + 1 WHERE id = ?').run(noteId);
    return reply.send({ ok: true, upvoted: true });
  });

  fastify.delete('/api/v1/v4/academic-notes/:id', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const row = db.prepare('SELECT id, user_id FROM academic_notes WHERE id = ?').get(request.params.id);
    if (!row) return reply.code(404).send({ error: 'Not bulunamadı.' });
    if (row.user_id !== request.user.id && !['SUPER_ADMIN', 'MODERATOR'].includes(request.user.role)) {
      return reply.code(403).send({ error: 'Yalnızca kendi paylaştığınız notu silebilirsiniz.' });
    }
    db.prepare('DELETE FROM academic_notes WHERE id = ?').run(row.id);
    return reply.send({ ok: true });
  });

  // =========================================================================
  // MADDE 8: YURT TURNUVALARI & ETKİNLİK LİG TABLOSU
  // =========================================================================
  fastify.get('/api/v1/v4/tournaments', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT t.*,
             (SELECT COUNT(*) FROM tournament_participants p WHERE p.tournament_id = t.id) AS participant_count,
             EXISTS(SELECT 1 FROM tournament_participants p WHERE p.tournament_id = t.id AND p.user_id = ?) AS joined_by_me
      FROM dorm_tournaments t
      ORDER BY CASE t.status WHEN 'OPEN' THEN 0 WHEN 'ACTIVE' THEN 1 ELSE 2 END, t.created_at DESC
      LIMIT 40
    `).all(request.user.id);
    return reply.send({ items: rows.map((r) => ({ ...r, joined_by_me: Boolean(r.joined_by_me) })) });
  });

  fastify.post('/api/v1/idare/tournaments', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Turnuva açma yetkisi yalnızca İdare/Yöneticilere aittir.' });
    const {
      title,
      sportType = 'Halı Saha',
      description = '',
      maxParticipants = 16,
      startDate = '',
      registrationEnd = '',
      format = 'KNOCKOUT',
      teamSize = 1,
      rules = '',
      prize = '',
      venue = '',
    } = request.body || {};
    if (!title) return reply.code(400).send({ error: 'Turnuva başlığı zorunludur.' });
    const db = getDb();
    const id = generateId('trn');
    db.prepare(`
      INSERT INTO dorm_tournaments (id, title, sport_type, description, max_participants, start_date, registration_end, format, team_size, rules, prize, venue, status, created_by, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'OPEN', ?, ?)
    `).run(
      id,
      String(title).trim().slice(0, 100),
      String(sportType).trim().slice(0, 40),
      String(description).trim().slice(0, 600),
      Math.min(128, Math.max(2, Number(maxParticipants) || 16)),
      String(startDate || '').slice(0, 30),
      String(registrationEnd || '').slice(0, 30),
      String(format || 'KNOCKOUT').toUpperCase().slice(0, 24),
      Math.min(15, Math.max(1, Number(teamSize) || 1)),
      String(rules || '').trim().slice(0, 800),
      String(prize || '').trim().slice(0, 200),
      String(venue || '').trim().slice(0, 120),
      request.user.id,
      nowIso()
    );
    return reply.code(201).send({ ok: true, id });
  });

  fastify.patch('/api/v1/idare/tournaments/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const db = getDb();
    const t = db.prepare('SELECT * FROM dorm_tournaments WHERE id = ?').get(request.params.id);
    if (!t) return reply.code(404).send({ error: 'Turnuva bulunamadı.' });
    const b = request.body || {};
    db.prepare(`
      UPDATE dorm_tournaments
      SET status = ?, title = ?, sport_type = ?, description = ?, rules = ?, prize = ?, venue = ?
      WHERE id = ?
    `).run(
      b.status ? String(b.status).toUpperCase() : t.status,
      b.title ? String(b.title).trim().slice(0, 100) : t.title,
      b.sportType ? String(b.sportType).trim().slice(0, 40) : t.sport_type,
      b.description !== undefined ? String(b.description).trim().slice(0, 600) : t.description,
      b.rules !== undefined ? String(b.rules).trim().slice(0, 800) : (t.rules || ''),
      b.prize !== undefined ? String(b.prize).trim().slice(0, 200) : (t.prize || ''),
      b.venue !== undefined ? String(b.venue).trim().slice(0, 120) : (t.venue || ''),
      t.id
    );
    return reply.send({ ok: true, id: t.id });
  });

  fastify.delete('/api/v1/idare/tournaments/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const db = getDb();
    db.prepare('DELETE FROM tournament_matches WHERE tournament_id = ?').run(request.params.id);
    db.prepare('DELETE FROM tournament_participants WHERE tournament_id = ?').run(request.params.id);
    db.prepare('DELETE FROM dorm_tournaments WHERE id = ?').run(request.params.id);
    return reply.send({ ok: true });
  });

  fastify.post('/api/v1/v4/tournaments/:id/join', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const t = db.prepare('SELECT * FROM dorm_tournaments WHERE id = ?').get(request.params.id);
    if (!t) return reply.code(404).send({ error: 'Turnuva bulunamadı.' });
    if (t.status !== 'OPEN') return reply.code(400).send({ error: 'Bu turnuva için kayıtlar kapalı.' });
    const cnt = db.prepare('SELECT COUNT(*) AS c FROM tournament_participants WHERE tournament_id = ?').get(t.id).c;
    if (cnt >= t.max_participants) return reply.code(400).send({ error: 'Turnuva kontenjanı doldu.' });
    const teamName = String(request.body?.teamName || request.user.display_name || request.user.username).trim().slice(0, 60);
    db.prepare(`
      INSERT OR IGNORE INTO tournament_participants (id, tournament_id, user_id, team_name, points, played, won, drawn, lost, created_at)
      VALUES (?, ?, ?, ?, 0, 0, 0, 0, 0, ?)
    `).run(generateId('trp'), t.id, request.user.id, teamName, nowIso());
    return reply.send({ ok: true });
  });

  fastify.get('/api/v1/v4/tournaments/:id/standings', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const standings = db.prepare(`
      SELECT p.id, p.user_id, p.team_name, p.points, p.played, p.won, p.drawn, p.lost, u.username
      FROM tournament_participants p
      LEFT JOIN users u ON u.id = p.user_id
      WHERE p.tournament_id = ?
      ORDER BY p.points DESC, p.won DESC, p.created_at ASC
    `).all(request.params.id);
    const matches = db.prepare('SELECT * FROM tournament_matches WHERE tournament_id = ? ORDER BY created_at DESC LIMIT 40').all(request.params.id);
    return reply.send({ standings, matches });
  });

  fastify.post('/api/v1/idare/tournaments/:id/matches', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const { playerAId, playerBId, scoreA = 0, scoreB = 0, roundLabel = '1. Tur' } = request.body || {};
    if (!playerAId || !playerBId) return reply.code(400).send({ error: 'İki katılımcı seçilmelidir.' });
    if (String(playerAId) === String(playerBId)) return reply.code(400).send({ error: 'Aynı katılımcı kendisiyle eşleştirilemez.' });
    const db = getDb();
    const trn = db.prepare('SELECT id FROM dorm_tournaments WHERE id = ?').get(request.params.id);
    if (!trn) return reply.code(404).send({ error: 'Turnuva bulunamadı.' });
    const sA = Number(scoreA) || 0;
    const sB = Number(scoreB) || 0;
    const id = generateId('trm');
    db.prepare(`
      INSERT INTO tournament_matches (id, tournament_id, player_a_id, player_b_id, score_a, score_b, round_label, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    `).run(id, request.params.id, playerAId, playerBId, sA, sB, String(roundLabel).slice(0, 40), nowIso());

    const ptsA = sA > sB ? 3 : (sA === sB ? 1 : 0);
    const ptsB = sB > sA ? 3 : (sA === sB ? 1 : 0);
    db.prepare('UPDATE tournament_participants SET played = played + 1, points = points + ?, won = won + ?, drawn = drawn + ?, lost = lost + ? WHERE id = ?')
      .run(ptsA, sA > sB ? 1 : 0, sA === sB ? 1 : 0, sA < sB ? 1 : 0, playerAId);
    db.prepare('UPDATE tournament_participants SET played = played + 1, points = points + ?, won = won + ?, drawn = drawn + ?, lost = lost + ? WHERE id = ?')
      .run(ptsB, sB > sA ? 1 : 0, sA === sB ? 1 : 0, sB < sA ? 1 : 0, playerBId);

    return reply.code(201).send({ ok: true, id });
  });

  // =========================================================================
  // MADDE 9 (DERİN): BİCAN AI AKILLI YURT ASİSTANI (0 TL)
  // =========================================================================
  fastify.get('/api/v1/v4/bican-ai/suggestions', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    if (!db.prepare('SELECT id FROM bican_ai_faq LIMIT 1').get()) ensureDefaultBicanFaqs(db);
    return reply.send({
      suggestions: [
        'Bugün yemekhanede ne var?',
        'Biga otobüsü kaçta kalkıyor?',
        'Çamaşırhanede boş makine var mı?',
        'Arıza kaydım ne durumda?',
        'Biga esnaf indirimleri neler?',
        'Yurda son giriş saati kaçta?',
      ],
    });
  });

  fastify.post('/api/v1/v4/bican-ai/ask', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const q = String(request.body?.query || '').trim();
    if (!q) return reply.code(400).send({ error: 'Lütfen bir soru yazın.' });
    const res = await askBicanAi(getDb(), { userId: request.user.id, query: q });
    return reply.send(res);
  });

  fastify.post('/api/v1/v4/bican-ai/feedback', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { logId, helpful } = request.body || {};
    if (!logId) return reply.code(400).send({ error: 'logId zorunludur.' });
    getDb().prepare('UPDATE bican_ai_logs SET helpful = ? WHERE id = ? AND user_id = ?')
      .run(helpful ? 1 : 0, logId, request.user.id);
    return reply.send({ ok: true });
  });

  fastify.get('/api/v1/idare/bican-ai/faqs', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const db = getDb();
    ensureDefaultBicanFaqs(db);
    const items = db.prepare('SELECT * FROM bican_ai_faq ORDER BY priority DESC, hit_count DESC').all();
    const unanswered = db.prepare("SELECT id, query_text, created_at FROM bican_ai_logs WHERE intent = 'UNANSWERED' ORDER BY created_at DESC LIMIT 30").all();
    return reply.send({ items, unanswered });
  });

  fastify.post('/api/v1/idare/bican-ai/faqs', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const { category = 'Genel', question, keywords = [], answer, actionRoute = '', actionLabel = '', priority = 8 } = request.body || {};
    if (!question || !answer) return reply.code(400).send({ error: 'Soru ve cevap zorunludur.' });
    const kwArr = Array.isArray(keywords)
      ? keywords
      : String(keywords || '').split(',').map((s) => s.trim()).filter(Boolean);
    const id = generateId('faq');
    const now = nowIso();
    const db = getDb();
    db.prepare(`
      INSERT INTO bican_ai_faq (id, category, question, keywords_json, answer, action_route, action_label, priority, hit_count, is_active, updated_by, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, 1, ?, ?, ?)
    `).run(id, String(category).slice(0, 40), String(question).slice(0, 200), JSON.stringify(kwArr), String(answer).slice(0, 1000), String(actionRoute).slice(0, 40), String(actionLabel).slice(0, 40), Number(priority) || 8, request.user.username, now, now);
    syncKykAiFts(db);
    return reply.code(201).send({ ok: true, id });
  });

  fastify.delete('/api/v1/idare/bican-ai/faqs/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const db = getDb();
    db.prepare('DELETE FROM bican_ai_faq WHERE id = ?').run(request.params.id);
    syncKykAiFts(db);
    return reply.send({ ok: true });
  });

  // =========================================================================
  // MADDE 10: AKILLI BAĞLAM SKORU & YAVAŞ MOD (SLOW MODE)
  // =========================================================================
  fastify.get('/api/v1/v4/slow-mode', async (request, reply) => {
    const db = getDb();
    const enabled = db.prepare("SELECT value FROM server_settings WHERE key = 'slow_mode_enabled'").get()?.value === 'true';
    const cooldownSec = Number(db.prepare("SELECT value FROM server_settings WHERE key = 'slow_mode_cooldown_sec'").get()?.value || 30);
    const targetScope = db.prepare("SELECT value FROM server_settings WHERE key = 'slow_mode_scope'").get()?.value || 'ALL_PUBLIC';
    const reason = db.prepare("SELECT value FROM server_settings WHERE key = 'slow_mode_reason'").get()?.value || '';
    return reply.send({ enabled, cooldownSec, targetScope, reason });
  });

  fastify.patch('/api/v1/idare/slow-mode', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const enabled = Boolean(request.body?.enabled);
    const cooldownSec = Math.min(600, Math.max(5, Number(request.body?.cooldownSec || 30)));
    const targetScope = String(request.body?.targetScope || 'ALL_PUBLIC').toUpperCase().slice(0, 32);
    const reason = String(request.body?.reason || '').trim().slice(0, 160);
    const db = getDb();
    const now = nowIso();
    db.prepare("INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES ('slow_mode_enabled', ?, ?)").run(enabled ? 'true' : 'false', now);
    db.prepare("INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES ('slow_mode_cooldown_sec', ?, ?)").run(String(cooldownSec), now);
    db.prepare("INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES ('slow_mode_scope', ?, ?)").run(targetScope, now);
    db.prepare("INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES ('slow_mode_reason', ?, ?)").run(reason, now);
    emitToAll({ type: 'SLOW_MODE_UPDATED', enabled, cooldownSec, targetScope, reason });
    return reply.send({ ok: true, enabled, cooldownSec, targetScope, reason });
  });

  // =========================================================================
  // MADDE 11: TEK TIK "EV İZNİNDEYİM" MODU
  // =========================================================================
  fastify.get('/api/v1/v4/home-leave', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const row = getDb().prepare('SELECT is_on_leave, return_date, note, updated_at FROM home_leave_statuses WHERE user_id = ?').get(request.user.id);
    return reply.send({
      isOnLeave: Boolean(row && row.is_on_leave),
      returnDate: row?.return_date || '',
      note: row?.note || '',
      updatedAt: row?.updated_at || null,
    });
  });

  fastify.post('/api/v1/v4/home-leave', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { isOnLeave = true, returnDate = '', note = '' } = request.body || {};
    const now = nowIso();
    getDb().prepare(`
      INSERT INTO home_leave_statuses (user_id, is_on_leave, return_date, note, updated_at)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(user_id) DO UPDATE SET
        is_on_leave = excluded.is_on_leave,
        return_date = excluded.return_date,
        note = excluded.note,
        updated_at = excluded.updated_at
    `).run(request.user.id, isOnLeave ? 1 : 0, String(returnDate).slice(0, 20), String(note).slice(0, 120), now);
    return reply.send({ ok: true, isOnLeave: Boolean(isOnLeave), returnDate: String(returnDate).slice(0, 20) });
  });

  // =========================================================================
  // MADDE 14 (ÜST DÜZEY): BİGA ESNAF & ÖĞRENCİ İNDİRİM KUPONLARI (30s TOTP QR + /esnaf-dogrulama)
  // =========================================================================
  fastify.get('/api/v1/v4/merchants', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT id, name, category, address, phone, discount_title, discount_detail, terms, total_redemptions
      FROM merchant_partners
      WHERE is_active = 1
      ORDER BY total_redemptions DESC, created_at DESC
    `).all();
    return reply.send({ items });
  });

  fastify.post('/api/v1/v4/merchants/:merchantId/coupon', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const merchant = db.prepare('SELECT id, name, discount_title, discount_detail, is_active FROM merchant_partners WHERE id = ? AND is_active = 1').get(request.params.merchantId);
    if (!merchant) return reply.code(404).send({ error: 'Anlaşmalı işletme bulunamadı.' });

    const now = nowIso();
    let coupon = db.prepare(`
      SELECT * FROM merchant_coupons
      WHERE merchant_id = ? AND user_id = ? AND status = 'ACTIVE' AND expires_at > ?
      ORDER BY created_at DESC LIMIT 1
    `).get(merchant.id, request.user.id, now);

    if (!coupon) {
      const todayKey = getTurkeyDateKey();
      const trDayStartUtc = new Date(`${todayKey}T00:00:00+03:00`).toISOString();
      const trDayEndUtc = new Date(`${todayKey}T23:59:59.999+03:00`).toISOString();
      const usedToday = db.prepare(`
        SELECT id FROM merchant_coupons
        WHERE merchant_id = ? AND user_id = ? AND status = 'REDEEMED' AND redeemed_at >= ? AND redeemed_at <= ?
      `).get(merchant.id, request.user.id, trDayStartUtc, trDayEndUtc);
      if (usedToday) {
        return reply.code(429).send({ error: 'Bu işletmedeki günlük öğrenci indirim kuponunuzu bugün zaten kullandınız.' });
      }

      const id = generateId('cpn');
      const code6 = generateCouponCode6();
      const secret = crypto.randomBytes(16).toString('hex');
      const expiresAt = new Date(Date.now() + 15 * 60 * 1000).toISOString();
      db.prepare(`
        INSERT INTO merchant_coupons (id, merchant_id, user_id, code_6digit, hmac_secret, status, expires_at, created_at)
        VALUES (?, ?, ?, ?, ?, 'ACTIVE', ?, ?)
      `).run(id, merchant.id, request.user.id, code6, secret, expiresAt, now);
      coupon = db.prepare('SELECT * FROM merchant_coupons WHERE id = ?').get(id);
    }

    const totp = computeMerchantTotpQr(coupon.id, coupon.hmac_secret, 0);
    return reply.code(201).send({
      ok: true,
      couponId: coupon.id,
      merchantName: merchant.name,
      discountTitle: merchant.discount_title,
      discountDetail: merchant.discount_detail,
      code6: coupon.code_6digit,
      qrPayload: totp.qrPayload,
      remainingSec: totp.remainingSec,
      expiresAt: coupon.expires_at,
    });
  });

  fastify.get('/api/v1/v4/merchants/my-coupons', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT c.id, c.code_6digit, c.status, c.expires_at, c.redeemed_at, c.created_at,
             m.name AS merchant_name, m.category, m.discount_title
      FROM merchant_coupons c
      JOIN merchant_partners m ON m.id = c.merchant_id
      WHERE c.user_id = ?
      ORDER BY c.created_at DESC
      LIMIT 30
    `).all(request.user.id);
    return reply.send({ items: rows });
  });

  fastify.post('/api/v1/merchant/auth/login', { config: { rateLimit: { max: config.nodeEnv === 'test' ? 1000 : 15, timeWindow: '5 minutes' } } }, async (request, reply) => {
    const { username, pin, password } = request.body || {};
    const secretVal = pin || password;
    if (!username || !secretVal) return reply.code(400).send({ error: 'İşletme kullanıcı adı ve PIN/şifre zorunludur.' });
    const db = getDb();
    const cleanUser = String(username).trim();
    const m = db.prepare('SELECT * FROM merchant_partners WHERE LOWER(username) = LOWER(?) AND is_active = 1').get(cleanUser);
    if (m && verifyPassword(String(secretVal), m.pin_hash)) {
      const token = jwt.sign({ sub: m.id, username: m.username, typ: 'MERCHANT_PARTNER' }, config.jwtAccessSecret, { expiresIn: '24h' });
      return reply.send({
        accessToken: token,
        merchant: { id: m.id, username: m.username, name: m.name, category: m.category, discountTitle: m.discount_title },
      });
    }
    // Süper Admin & Moderatör evrensel esnaf paneli girişi
    const u = db.prepare("SELECT * FROM users WHERE (LOWER(username) = LOWER(?) OR LOWER(email) = LOWER(?)) AND status = 'ACTIVE'").get(cleanUser, cleanUser);
    if (u && ['SUPER_ADMIN', 'MODERATOR'].includes(u.role) && verifyPassword(String(secretVal), u.password_hash)) {
      const token = jwt.sign({ sub: u.id, username: u.username, role: u.role, typ: 'SUPER_ADMIN_MERCHANT' }, config.jwtAccessSecret, { expiresIn: '24h' });
      return reply.send({
        accessToken: token,
        isSuperAdmin: true,
        merchant: { id: 'SUPER_ADMIN_GLOBAL', username: u.username, name: `${u.display_name} (Süper Yönetici)`, category: 'Tüm İşletmeler', discountTitle: 'Evrensel Esnaf Erişimi' },
      });
    }
    return reply.code(401).send({ error: 'İşletme adı veya PIN/şifre hatalı.' });
  });

  fastify.post('/api/v1/merchant/verify', { preHandler: [verifyMerchantSession] }, async (request, reply) => {
    const { codeOrQr } = request.body || {};
    const raw = String(codeOrQr || '').trim();
    if (!raw) return reply.code(400).send({ error: 'Lütfen 6 haneli kupon kodunu girin veya QR kodu okutun.' });

    const db = getDb();
    let coupon = null;
    if (raw.startsWith('KYK-ESN:')) {
      const parts = raw.split(':');
      const couponId = parts[1];
      coupon = request.isSuperAdminMerchant ? db.prepare('SELECT * FROM merchant_coupons WHERE id = ?').get(couponId) : db.prepare('SELECT * FROM merchant_coupons WHERE id = ? AND merchant_id = ?').get(couponId, request.merchant.id);
      if (!coupon) return reply.code(404).send({ error: 'Bu işletmeye ait geçerli bir kupon bulunamadı.' });
      if (!verifyMerchantTotpQr(raw, coupon.id, coupon.hmac_secret)) {
        return reply.code(400).send({ error: 'Dinamik QR kodunun 30 saniyelik süresi dolmuş veya imza geçersiz. Öğrenciden taze QR isteyin.' });
      }
    } else {
      coupon = db.prepare('SELECT * FROM merchant_coupons WHERE UPPER(code_6digit) = UPPER(?) AND merchant_id = ? ORDER BY created_at DESC LIMIT 1')
        .get(raw, request.isSuperAdminMerchant ? (db.prepare('SELECT merchant_id FROM merchant_coupons WHERE UPPER(code_6digit) = UPPER(?) ORDER BY created_at DESC LIMIT 1').get(raw)?.merchant_id || '') : request.merchant.id);
      if (!coupon) return reply.code(404).send({ error: 'Bu işletmeye ait 6 haneli kupon kodu bulunamadı.' });
    }

    if (coupon.status === 'REDEEMED') {
      return reply.code(409).send({ error: 'Bu indirim kuponu daha önce kullanılmış (tekrar kullanılamaz).' });
    }
    if (coupon.expires_at <= nowIso()) {
      db.prepare("UPDATE merchant_coupons SET status = 'EXPIRED' WHERE id = ?").run(coupon.id);
      return reply.code(410).send({ error: 'Kupon oturum süresi dolmuş. Öğrenci yeni kupon üretebilir.' });
    }

    const now = nowIso();
    const targetMerchantId = coupon.merchant_id;
    const targetMerchant = db.prepare('SELECT id, name, discount_title, discount_detail FROM merchant_partners WHERE id = ?').get(targetMerchantId) || request.merchant;
    db.prepare("UPDATE merchant_coupons SET status = 'REDEEMED', redeemed_at = ?, redeemed_by_merchant_id = ? WHERE id = ?")
      .run(now, targetMerchantId, coupon.id);
    db.prepare('UPDATE merchant_partners SET total_redemptions = total_redemptions + 1, updated_at = ? WHERE id = ?')
      .run(now, targetMerchantId);

    const stu = db.prepare('SELECT username, display_name, dorm_name FROM users WHERE id = ?').get(coupon.user_id);
    return reply.send({
      ok: true,
      verified: true,
      couponId: coupon.id,
      code6: coupon.code_6digit,
      studentName: stu?.display_name || stu?.username || 'KYK Öğrencisi',
      dormName: stu?.dorm_name || config.defaultDorm,
      merchantName: targetMerchant?.name || request.merchant.name,
      discountTitle: targetMerchant?.discount_title || request.merchant.discount_title,
      discountDetail: targetMerchant?.discount_detail || request.merchant.discount_detail,
      redeemedAt: now,
    });
  });

  fastify.get('/api/v1/merchant/history', { preHandler: [verifyMerchantSession] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare(`
      SELECT c.id, c.code_6digit, c.redeemed_at, u.display_name AS student_name
      FROM merchant_coupons c
      LEFT JOIN users u ON u.id = c.user_id
      WHERE (? = 'SUPER_ADMIN_GLOBAL' OR c.merchant_id = ?) AND c.status = 'REDEEMED'
      ORDER BY c.redeemed_at DESC
      LIMIT 40
    `).all(request.merchant.id, request.merchant.id);
    return reply.send({ merchant: request.merchant, items });
  });

  fastify.get('/api/v1/idare/merchants', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const items = getDb().prepare('SELECT id, username, name, category, address, phone, discount_title, discount_detail, terms, is_active, total_redemptions, created_at FROM merchant_partners ORDER BY created_at DESC').all();
    return reply.send({ items });
  });

  fastify.post('/api/v1/idare/merchants', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    const { username, name, category = 'Kafe / Yeme-İçme', address = 'Biga Merkez', phone = '', discountTitle, discountDetail = '', terms = 'KYKTagram öğrenci kuponu ile geçerlidir.', pin } = request.body || {};
    if (!username || !name || !discountTitle || !pin || String(pin).length < 4) {
      return reply.code(400).send({ error: 'İşletme kullanıcı adı, adı, indirim başlığı ve en az 4 haneli PIN/şifre zorunludur.' });
    }
    const db = getDb();
    const cleanUser = String(username).trim().toLowerCase();
    const exists = db.prepare('SELECT id FROM merchant_partners WHERE LOWER(username) = LOWER(?)').get(cleanUser);
    if (exists) return reply.code(409).send({ error: 'Bu işletme kullanıcı adı zaten mevcut.' });
    const id = generateId('mrc');
    const now = nowIso();
    db.prepare(`
      INSERT INTO merchant_partners (id, username, name, category, address, phone, discount_title, discount_detail, terms, pin_hash, is_active, total_redemptions, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, 0, ?, ?)
    `).run(id, cleanUser, String(name).trim().slice(0, 80), String(category).trim().slice(0, 40), String(address).trim().slice(0, 140), String(phone).trim().slice(0, 30), String(discountTitle).trim().slice(0, 80), String(discountDetail).trim().slice(0, 300), String(terms).trim().slice(0, 200), hashPassword(String(pin)), now, now);
    return reply.code(201).send({ ok: true, id, username: cleanUser, name: String(name).trim() });
  });

  fastify.delete('/api/v1/idare/merchants/:id', { preHandler: [verifyDormAdmin] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Yetkiniz yok.' });
    getDb().prepare('DELETE FROM merchant_partners WHERE id = ?').run(request.params.id);
    return reply.send({ ok: true });
  });
}

module.exports = { v4FeaturesRoutes };
