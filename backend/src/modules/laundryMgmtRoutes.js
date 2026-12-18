const jwt = require('jsonwebtoken');
const config = require('../config');
const { getDb } = require('../db/database');
const { hashPassword, verifyPassword, generateId } = require('../utils/crypto');
const { nowIso, getTurkeyDateKey, getTurkeyWeekBounds } = require('../utils/time');
const { moderateText } = require('../moderation/engine');
const { processAndSaveImage, safeUnlink } = require('../media/processor');
const { notifyUser, notifyAdmins } = require('../services/fcm');
const { emitToAll, emitToAdmins } = require('../services/realtime');
const { verifyRequestUser, requireAdmin } = require('./authPlugin');

function getSetting(db, key, fallback = '') {
  const row = db.prepare('SELECT value FROM server_settings WHERE key = ?').get(key);
  return row ? row.value : fallback;
}

function getLaundryConfig(db) {
  return {
    openHour: getSetting(db, 'laundry_open_hour', '08:00'),
    closeHour: getSetting(db, 'laundry_close_hour', '22:00'),
    washMin: Math.max(20, Math.min(180, Number(getSetting(db, 'laundry_wash_min', '60')) || 60)),
    dryMin: Math.max(15, Math.min(180, Number(getSetting(db, 'laundry_dry_min', '45')) || 45)),
    weeklyQuota: Math.max(1, Math.min(14, Number(getSetting(db, 'laundry_weekly_quota', '1')) || 1)),
    isClosed: getSetting(db, 'laundry_is_closed', 'false') === 'true',
    closedReason: getSetting(db, 'laundry_closed_reason', ''),
  };
}


function getUserWeeklyLaundryStatus(db, userId, targetDateKey = null) {
  const cfg = getLaundryConfig(db);
  const baseDate = targetDateKey && /^\d{4}-\d{2}-\d{2}$/.test(targetDateKey)
    ? new Date(`${targetDateKey}T12:00:00Z`)
    : new Date();
  const bounds = getTurkeyWeekBounds(baseDate);

  // Bu hafta görevli tarafından hak sıfırlama yapılmış mı?
  const lastReset = db
    .prepare('SELECT id, created_at, reset_by, reason FROM laundry_quota_resets WHERE user_id = ? AND week_key = ? ORDER BY created_at DESC LIMIT 1')
    .get(userId, bounds.weekKey);

  let usedRows;
  if (lastReset) {
    usedRows = db
      .prepare(`
        SELECT b.id, b.booking_date, b.start_time, b.end_time, b.status, m.label AS machine_label
        FROM laundry_bookings b
        LEFT JOIN laundry_machines m ON m.id = b.machine_id
        WHERE b.user_id = ? AND (b.kind = 'WASH' OR (b.kind = 'DRY' AND (b.linked_booking_id IS NULL OR b.linked_booking_id = '')))
          AND b.booking_date >= ? AND b.booking_date <= ?
          AND b.status NOT IN ('CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE')
          AND b.created_at > ?
        ORDER BY b.booking_date ASC, b.start_time ASC
      `)
      .all(userId, bounds.weekStartDate, bounds.weekEndDate, lastReset.created_at);
  } else {
    usedRows = db
      .prepare(`
        SELECT b.id, b.booking_date, b.start_time, b.end_time, b.status, m.label AS machine_label
        FROM laundry_bookings b
        LEFT JOIN laundry_machines m ON m.id = b.machine_id
        WHERE b.user_id = ? AND (b.kind = 'WASH' OR (b.kind = 'DRY' AND (b.linked_booking_id IS NULL OR b.linked_booking_id = '')))
          AND b.booking_date >= ? AND b.booking_date <= ?
          AND b.status NOT IN ('CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE')
        ORDER BY b.booking_date ASC, b.start_time ASC
      `)
      .all(userId, bounds.weekStartDate, bounds.weekEndDate);
  }

  const usedCount = usedRows.length;
  const remaining = Math.max(0, cfg.weeklyQuota - usedCount);
  return {
    weeklyLimit: cfg.weeklyQuota,
    usedCount,
    remaining,
    canBook: remaining > 0,
    weekKey: bounds.weekKey,
    weekStartDate: bounds.weekStartDate,
    weekEndDate: bounds.weekEndDate,
    nextResetDate: bounds.nextResetDate,
    nextResetLabel: bounds.nextResetLabel,
    message: remaining > 0
      ? `Bu hafta ${remaining} / ${cfg.weeklyQuota} randevu hakkınız var.`
      : `Bu haftaki randevu hakkınızı kullandınız. Yeni hak: Pazartesi 00:00 (${bounds.nextResetDate})`,
    activeWeekBooking: usedRows[0] || null,
    resetApplied: Boolean(lastReset),
  };
}

function toMinutes(hhmm) {
  const [h, m] = String(hhmm || '08:00').split(':').map((x) => Number(x) || 0);
  return h * 60 + m;
}

function fromMinutes(totalMin) {
  const h = Math.floor(totalMin / 60) % 24;
  const m = totalMin % 60;
  return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}`;
}

function buildHourlySlots(openHour, closeHour, stepMin = 60) {
  const start = toMinutes(openHour);
  const end = toMinutes(closeHour);
  const slots = [];
  for (let t = start; t + stepMin <= end; t += stepMin) {
    slots.push({ startTime: fromMinutes(t), endTime: fromMinutes(t + stepMin) });
  }
  return slots;
}

function isValidHHMM(v) {
  if (!/^\d{2}:\d{2}$/.test(String(v || ''))) return false;
  const [h, m] = String(v).split(':').map(Number);
  return h >= 0 && h <= 23 && m >= 0 && m <= 59;
}

function getActiveLaundryPeriods(db, cfg) {
  const rows = db
    .prepare('SELECT id, label, start_time, end_time, is_active, sort_order FROM laundry_periods WHERE is_active = 1 ORDER BY sort_order ASC, start_time ASC')
    .all();
  if (rows.length > 0) {
    return rows.map((r) => ({
      periodId: r.id,
      label: r.label,
      startTime: r.start_time,
      endTime: r.end_time,
      sortOrder: r.sort_order,
    }));
  }
  return buildHourlySlots(cfg.openHour, cfg.closeHour, 60).map((s, idx) => ({
    periodId: `auto_${idx}`,
    label: `${s.startTime} - ${s.endTime}`,
    startTime: s.startTime,
    endTime: s.endTime,
    sortOrder: idx + 1,
  }));
}

function findOverlappingPeriod(db, startTime, endTime, excludeId = null) {
  const newStart = toMinutes(startTime);
  const newEnd = toMinutes(endTime);
  const active = db
    .prepare('SELECT id, label, start_time, end_time FROM laundry_periods WHERE is_active = 1')
    .all();
  for (const p of active) {
    if (excludeId && p.id === excludeId) continue;
    const pStart = toMinutes(p.start_time);
    const pEnd = toMinutes(p.end_time);
    if (newStart < pEnd && newEnd > pStart) return p;
  }
  return null;
}

function getOnDutyStaff(db) {
  const staff = db
    .prepare('SELECT id, username, display_name FROM laundry_staff WHERE is_active = 1 AND is_on_duty = 1 ORDER BY created_at ASC LIMIT 1')
    .get();
  return staff || null;
}

async function verifyLaundryStaffOrAdmin(request, reply) {
  const auth = request.headers.authorization || '';
  const token = auth.startsWith('Bearer ') ? auth.slice(7).trim() : '';
  if (!token) return reply.code(401).send({ error: 'Görevli girişi gereklidir.' });

  try {
    const payload = jwt.verify(token, config.jwtAccessSecret);
    const db = getDb();
    if ((payload.typ || payload.type) === 'LAUNDRY_STAFF') {
      const st = db.prepare('SELECT id, username, display_name, is_active, is_on_duty FROM laundry_staff WHERE id = ?').get(payload.sub);
      if (!st || st.is_active !== 1) return reply.code(403).send({ error: 'Görevli hesabı pasif.' });
      request.staff = { ...st, isAdmin: false };
      return;
    }
    const u = db.prepare("SELECT id, username, display_name, role, staff_role, status FROM users WHERE id = ? AND status = 'ACTIVE'").get(payload.sub);
    if (!u || (u.role === 'STUDENT' && u.staff_role !== 'LAUNDRY_STAFF' && u.staff_role !== 'DORM_OFFICER')) {
      return reply.code(403).send({ error: 'Bu panele yalnızca çamaşırhane görevlileri ve yöneticiler erişebilir.' });
    }
    request.staff = { id: u.id, username: u.username, display_name: u.display_name, is_on_duty: 1, isAdmin: true };
  } catch {
    return reply.code(401).send({ error: 'Oturum geçersiz veya süresi doldu.' });
  }
}

async function verifyDormManagement(request, reply) {
  const auth = request.headers.authorization || '';
  const token = auth.startsWith('Bearer ') ? auth.slice(7).trim() : '';
  if (!token) return reply.code(401).send({ error: 'Yönetim girişi gereklidir.' });
  try {
    const payload = jwt.verify(token, config.jwtAccessSecret);
    const db = getDb();
    const u = db.prepare("SELECT id, username, display_name, role, staff_role, status FROM users WHERE id = ? AND status = 'ACTIVE'").get(payload.sub);
    if (!u) return reply.code(401).send({ error: 'Kullanıcı bulunamadı.' });
    const allowed = ['SUPER_ADMIN', 'MODERATOR'].includes(u.role) || ['DORM_OFFICER', 'TECH_STAFF'].includes(u.staff_role || '');
    if (!allowed) return reply.code(403).send({ error: 'Yurt İdaresi yetkiniz yok.' });
    request.user = u;
  } catch {
    return reply.code(401).send({ error: 'Oturum geçersiz.' });
  }
}

async function notifyWaitlistForSlot(db, { bookingDate, startTime, kind }) {
  const waiters = db
    .prepare('SELECT id, user_id FROM laundry_waitlist WHERE booking_date = ? AND start_time = ? AND kind = ? ORDER BY created_at ASC LIMIT 3')
    .all(bookingDate, startTime, kind);
  for (const w of waiters) {
    await notifyUser(db, {
      userId: w.user_id,
      type: 'LAUNDRY_SLOT_OPEN',
      groupKey: `lndopen:${bookingDate}:${startTime}`,
      title: 'Çamaşırhanede Boş Yer Açıldı!',
      body: `${bookingDate} saat ${startTime} (${kind === 'DRY' ? 'Kurutma' : 'Yıkama'}) için bir makine boşaldı. Hemen randevu alabilirsin.`,
      entityType: 'LAUNDRY',
      entityId: w.id,
    }).catch(() => {});
    db.prepare('DELETE FROM laundry_waitlist WHERE id = ?').run(w.id);
  }
}

async function checkLaundryBookingNotifications(db) {
  const trNow = new Date(Date.now() + 3 * 60 * 60 * 1000);
  const todayKey = trNow.toISOString().slice(0, 10);
  const nowMin = trNow.getUTCHours() * 60 + trNow.getUTCMinutes();

  const bookings = db
    .prepare(`
      SELECT b.*, m.label AS machine_label
      FROM laundry_bookings b
      JOIN laundry_machines m ON m.id = b.machine_id
      WHERE b.booking_date = ? AND b.status IN ('BOOKED', 'WASHING', 'DRYING')
    `)
    .all(todayKey);

  for (const b of bookings) {
    const startMin = toMinutes(b.start_time);
    const endMin = toMinutes(b.end_time);
    const diffToStart = startMin - nowMin;

    if (b.status === 'BOOKED' && b.notified_pre === 0 && diffToStart <= 20 && diffToStart > 0) {
      db.prepare('UPDATE laundry_bookings SET notified_pre = 1 WHERE id = ?').run(b.id);
      await notifyUser(db, {
        userId: b.user_id,
        type: 'LAUNDRY_PRE',
        groupKey: `lndpre:${b.id}`,
        title: 'Çamaşır Randevun Yaklaşıyor',
        body: `${b.machine_label} için ${b.start_time} randevuna ${diffToStart} dakika kaldı. Hazırlanabilirsin.`,
        entityType: 'LAUNDRY',
        entityId: b.id,
      }).catch(() => {});
    }

    if (b.status === 'BOOKED' && b.notified_start === 0 && diffToStart <= 0 && diffToStart >= -10) {
      db.prepare('UPDATE laundry_bookings SET notified_start = 1 WHERE id = ?').run(b.id);
      await notifyUser(db, {
        userId: b.user_id,
        type: 'LAUNDRY_TIME',
        groupKey: `lndstart:${b.id}`,
        title: 'Çamaşır Sıran Geldi!',
        body: `${b.machine_label} (${b.start_time}) randevu saatin başladı. Çamaşırhaneye inebilirsin.`,
        entityType: 'LAUNDRY',
        entityId: b.id,
      }).catch(() => {});
    }

    if ((b.status === 'WASHING' || b.status === 'DRYING') && b.notified_done === 0 && nowMin >= endMin) {
      const nextStatus = b.status === 'WASHING' ? 'WASH_DONE' : 'DONE';
      db.prepare('UPDATE laundry_bookings SET status = ?, notified_done = 1, updated_at = ? WHERE id = ?')
        .run(nextStatus, nowIso(), b.id);
      await notifyUser(db, {
        userId: b.user_id,
        type: b.status === 'WASHING' ? 'LAUNDRY_WASH_DONE' : 'LAUNDRY_DRY_DONE',
        groupKey: `lnddone:${b.id}`,
        title: b.status === 'WASHING' ? 'Yıkama Süresi Bitti!' : 'Kurutma Süresi Bitti!',
        body:
          b.status === 'WASHING'
            ? `${b.machine_label} yıkamayı tamamladı. Kurutmaya geçebilir veya çamaşırlarını alabilirsin.`
            : `${b.machine_label} kurutmayı tamamladı. Çamaşırlarını teslim alabilirsin.`,
        entityType: 'LAUNDRY',
        entityId: b.id,
      }).catch(() => {});
      emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    }
  }
}

async function laundryMgmtRoutes(fastify) {
  // === 1. PANELTAGRAM RESMİ KULLANICI ETİKETİ & GÖREVLİ ROLÜ ===
  fastify.patch('/api/v1/admin/users/:userId/badge', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { customBadge = '', staffRole = '' } = request.body || {};
    const allowedRoles = ['', 'LAUNDRY_STAFF', 'DORM_OFFICER', 'TECH_STAFF'];
    const cleanRole = allowedRoles.includes(String(staffRole)) ? String(staffRole) : '';
    const cleanBadge = String(customBadge || '').trim().slice(0, 32);

    const db = getDb();
    const u = db.prepare('SELECT id, username FROM users WHERE id = ?').get(request.params.userId);
    if (!u) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });

    db.prepare('UPDATE users SET custom_badge = ?, staff_role = ?, updated_at = ? WHERE id = ?')
      .run(cleanBadge, cleanRole, nowIso(), u.id);

    emitToAll({ type: 'PROFILE_UPDATED', userId: u.id, customBadge: cleanBadge });
    if (cleanBadge) {
      await notifyUser(db, {
        userId: u.id,
        actorId: request.user.id,
        type: 'BADGE_ASSIGNED',
        groupKey: `bdg:${u.id}`,
        title: 'Resmi Etiket Tanımlandı',
        body: `Profiline yönetici tarafından "${cleanBadge}" etiketi eklendi.`,
      }).catch(() => {});
    }
    return reply.send({ ok: true, customBadge: cleanBadge, staffRole: cleanRole });
  });

  // === 2. ÖĞRENCİ ÇAMAŞIRHANE RANDEVU TAKVİMİ ===
  fastify.get('/api/v1/laundry/schedule', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const dateKey = String(request.query.date || getTurkeyDateKey()).slice(0, 10);
    const cfg = getLaundryConfig(db);
    const onDuty = getOnDutyStaff(db);
    const machines = db.prepare('SELECT id, machine_no, kind, label, is_out_of_order FROM laundry_machines ORDER BY kind DESC, machine_no ASC').all();
    const activeWashers = machines.filter((m) => m.kind === 'WASHER' && !m.is_out_of_order);
    const activeDryers = machines.filter((m) => m.kind === 'DRYER' && !m.is_out_of_order);

    const bookings = db
      .prepare(`
        SELECT id, user_id, machine_id, start_time, end_time, kind, status
        FROM laundry_bookings
        WHERE booking_date = ? AND status NOT IN ('CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE', 'NO_SHOW')
      `)
      .all(dateKey);

    const activePeriods = getActiveLaundryPeriods(db, cfg);
    const slots = activePeriods.map((sl) => {
      const slotWash = bookings.filter((b) => b.kind === 'WASH' && b.start_time === sl.startTime);
      const slotDry = bookings.filter((b) => b.kind === 'DRY' && b.start_time === sl.startTime);
      return {
        periodId: sl.periodId,
        label: sl.label,
        startTime: sl.startTime,
        endTime: sl.endTime,
        freeWashers: Math.max(0, activeWashers.length - slotWash.length),
        totalWashers: activeWashers.length,
        freeDryers: Math.max(0, activeDryers.length - slotDry.length),
        totalDryers: activeDryers.length,
        myBookingId: bookings.find((b) => b.user_id === request.user.id && b.start_time === sl.startTime)?.id || null,
      };
    });

    const lostItems = db
      .prepare(`
        SELECT id, machine_id, machine_label, item_type, description, photo_url, target_mode, target_user_id, reported_by, status, created_at
        FROM laundry_lost_items
        WHERE status = 'OPEN' AND (target_mode = 'ALL' OR target_user_id = ?)
        ORDER BY created_at DESC
        LIMIT 25
      `)
      .all(request.user.id);

    const myBookings = db
      .prepare(`
        SELECT b.*, m.label AS machine_label
        FROM laundry_bookings b
        JOIN laundry_machines m ON m.id = b.machine_id
        WHERE b.user_id = ? AND b.booking_date >= ? AND b.status NOT IN ('CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE')
        ORDER BY b.booking_date ASC, b.start_time ASC
        LIMIT 20
      `)
      .all(request.user.id, getTurkeyDateKey());

    const weeklyQuotaStatus = getUserWeeklyLaundryStatus(db, request.user.id, dateKey);
    return reply.send({
      date: dateKey,
      config: cfg,
      onDutyStaff: onDuty ? { displayName: onDuty.display_name, username: onDuty.username } : null,
      weeklyQuotaStatus,
      slots,
      myBookings,
      lostItems,
    });
  });

  fastify.post('/api/v1/laundry/bookings', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const cfg = getLaundryConfig(db);
    if (cfg.isClosed) {
      return reply.code(400).send({ error: `Çamaşırhane şu an kapalı: ${cfg.closedReason || 'Bakım / Kesinti'}` });
    }

    const { bookingDate = getTurkeyDateKey(), startTime, kind = 'WASH', chainDry = false, roomNo = '' } = request.body || {};
    const cleanDate = String(bookingDate || getTurkeyDateKey()).slice(0, 10);
    if (!startTime || !/^\d{2}:\d{2}$/.test(String(startTime))) {
      return reply.code(400).send({ error: 'Geçerli bir saat dilimi seçin (örn: 14:00).' });
    }
    const cleanKind = String(kind).toUpperCase() === 'DRY' ? 'DRY' : 'WASH';
    const uid = request.user.id;

    // Atomik SQLite transaction (race-condition / çift tıklama korumalı)
    const tx = db.transaction(() => {
      if (cleanKind === 'WASH' || cleanKind === 'DRY') {
        const qStatus = getUserWeeklyLaundryStatus(db, uid, cleanDate);
        if (!qStatus.canBook) {
          return {
            statusCode: 409,
            payload: {
              code: 'WEEKLY_QUOTA_EXCEEDED',
              error: qStatus.message,
              weeklyQuotaStatus: qStatus,
            },
          };
        }
      }

      const dup = db
        .prepare("SELECT id FROM laundry_bookings WHERE user_id = ? AND booking_date = ? AND start_time = ? AND status NOT IN ('CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE', 'NO_SHOW')")
        .get(uid, cleanDate, startTime);
      if (dup) {
        return { statusCode: 409, payload: { code: 'SLOT_DUPLICATE', error: 'Bu saat diliminde zaten randevunuz var.' } };
      }

      const machineKind = cleanKind === 'DRY' ? 'DRYER' : 'WASHER';
      const busyRows = db
        .prepare("SELECT machine_id FROM laundry_bookings WHERE booking_date = ? AND start_time = ? AND kind = ? AND status NOT IN ('CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE', 'NO_SHOW')")
        .all(cleanDate, startTime, cleanKind);
      const busyIds = new Set(busyRows.map((r) => r.machine_id));
      const freeMachine = db
        .prepare('SELECT id, label FROM laundry_machines WHERE kind = ? AND is_out_of_order = 0 ORDER BY machine_no ASC')
        .all(machineKind)
        .find((m) => !busyIds.has(m.id));

      if (!freeMachine) {
        return { statusCode: 409, payload: { code: 'NO_FREE_MACHINE', error: 'Bu saatte boş makine kalmadı. Yedek sırasına katılabilirsiniz.' } };
      }

      const userRow = db.prepare('SELECT block_room FROM users WHERE id = ?').get(uid);
      const finalRoom = String(roomNo || (userRow && userRow.block_room) || '').trim().slice(0, 24);
      const durMin = cleanKind === 'DRY' ? cfg.dryMin : cfg.washMin;
      const endTime = fromMinutes(toMinutes(startTime) + durMin);
      const now = nowIso();
      const id = generateId('lbk');

      db.prepare(`
        INSERT INTO laundry_bookings (id, user_id, machine_id, booking_date, start_time, end_time, kind, status, room_no, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, 'BOOKED', ?, ?, ?)
      `).run(id, uid, freeMachine.id, cleanDate, startTime, endTime, cleanKind, finalRoom, now, now);

      let dryBooking = null;
      if (cleanKind === 'WASH' && chainDry) {
        const nextSlotStart = fromMinutes(toMinutes(startTime) + 60);
        const dryEnd = fromMinutes(toMinutes(nextSlotStart) + cfg.dryMin);
        const busyDry = new Set(
          db
            .prepare("SELECT machine_id FROM laundry_bookings WHERE booking_date = ? AND start_time = ? AND kind = 'DRY' AND status NOT IN ('CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE', 'NO_SHOW')")
            .all(cleanDate, nextSlotStart)
            .map((r) => r.machine_id)
        );
        const freeDryer = db
          .prepare("SELECT id, label FROM laundry_machines WHERE kind = 'DRYER' AND is_out_of_order = 0 ORDER BY machine_no ASC")
          .all()
          .find((m) => !busyDry.has(m.id));

        if (freeDryer) {
          const dryId = generateId('lbk');
          db.prepare(`
            INSERT INTO laundry_bookings (id, user_id, machine_id, booking_date, start_time, end_time, kind, linked_booking_id, status, room_no, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, 'DRY', ?, 'BOOKED', ?, ?, ?)
          `).run(dryId, uid, freeDryer.id, cleanDate, nextSlotStart, dryEnd, id, finalRoom, now, now);
          dryBooking = { id: dryId, machineLabel: freeDryer.label, startTime: nextSlotStart, endTime: dryEnd };
        }
      }

      const updatedQuota = getUserWeeklyLaundryStatus(db, uid, cleanDate);
      return {
        statusCode: 201,
        payload: {
          ok: true,
          id,
          machineLabel: freeMachine.label,
          bookingDate: cleanDate,
          startTime,
          endTime,
          kind: cleanKind,
          dryBooking,
          weeklyQuotaStatus: updatedQuota,
        },
      };
    });

    const result = tx();
    if (result.statusCode === 201) {
      emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    }
    return reply.code(result.statusCode).send(result.payload);
  });

  fastify.delete('/api/v1/laundry/bookings/:bookingId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const b = db.prepare('SELECT * FROM laundry_bookings WHERE id = ?').get(request.params.bookingId);
    if (!b) return reply.code(404).send({ error: 'Randevu bulunamadı.' });
    if (b.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Bu randevuyu iptal etme yetkiniz yok.' });
    }
    // Başlangıca 30 dakikadan az kaldıysa öğrenci son dakika iptalinde hak iade edilmez (NO_SHOW sayılır)
    let cancelStatus = 'CANCELLED';
    let lateCancel = false;
    if (request.user.role === 'STUDENT' && b.booking_date && b.start_time) {
      const slotMs = Date.parse(`${b.booking_date}T${b.start_time}:00+03:00`);
      if (!Number.isNaN(slotMs) && slotMs - Date.now() < 30 * 60 * 1000 && slotMs > Date.now() - 60 * 60 * 1000) {
        cancelStatus = 'NO_SHOW';
        lateCancel = true;
      }
    }
    db.prepare("UPDATE laundry_bookings SET status = ?, updated_at = ? WHERE id = ? OR linked_booking_id = ?")
      .run(cancelStatus, nowIso(), b.id, b.id);
    await notifyWaitlistForSlot(db, { bookingDate: b.booking_date, startTime: b.start_time, kind: b.kind });
    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({
      ok: true,
      lateCancel,
      message: lateCancel
        ? 'Randevuya 30 dakikadan az kaldığı için iptal edildi ancak haftalık hak iade edilmedi (görevli sıfırlayabilir).'
        : 'Randevunuz iptal edildi ve haftalık hakkınız iade edildi.',
    });
  });

  fastify.post('/api/v1/laundry/waitlist', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { bookingDate = getTurkeyDateKey(), startTime, kind = 'WASH' } = request.body || {};
    if (!startTime) return reply.code(400).send({ error: 'Saat dilimi zorunludur.' });
    const db = getDb();
    const cleanKind = String(kind).toUpperCase() === 'DRY' ? 'DRY' : 'WASH';
    db.prepare('INSERT OR IGNORE INTO laundry_waitlist (id, user_id, booking_date, start_time, kind, created_at) VALUES (?, ?, ?, ?, ?, ?)')
      .run(generateId('lwt'), request.user.id, bookingDate, startTime, cleanKind, nowIso());
    return reply.code(201).send({ ok: true, message: 'Yer açıldığında telefonuna bildirim gelecek!' });
  });

  // === 3. ÇAMAŞIRHANE GÖREVLİSİ WEB PANELİ API'LERİ ===
  fastify.post('/api/v1/laundry/staff/login', async (request, reply) => {
    const { username, password } = request.body || {};
    if (!username || !password) return reply.code(400).send({ error: 'Kullanıcı adı ve şifre zorunludur.' });
    const db = getDb();

    const st = db.prepare('SELECT * FROM laundry_staff WHERE LOWER(username) = LOWER(?) AND is_active = 1').get(String(username).trim());
    if (st && verifyPassword(password, st.password_hash)) {
      const token = jwt.sign({ sub: st.id, typ: 'LAUNDRY_STAFF', type: 'LAUNDRY_STAFF', username: st.username }, config.jwtAccessSecret, { expiresIn: '7d' });
      return reply.send({
        token,
        staff: { id: st.id, username: st.username, displayName: st.display_name, isOnDuty: st.is_on_duty === 1 },
      });
    }

    const u = db.prepare("SELECT * FROM users WHERE LOWER(username) = LOWER(?) AND status = 'ACTIVE'").get(String(username).trim());
    if (u && (u.role !== 'STUDENT' || u.staff_role === 'LAUNDRY_STAFF' || u.staff_role === 'DORM_OFFICER') && verifyPassword(password, u.password_hash)) {
      const token = jwt.sign({ sub: u.id, role: u.role, username: u.username }, config.jwtAccessSecret, { expiresIn: '7d' });
      return reply.send({
        token,
        staff: { id: u.id, username: u.username, displayName: u.display_name, isOnDuty: true, isAdmin: true },
      });
    }

    return reply.code(401).send({ error: 'Görevli kullanıcı adı veya şifre hatalı.' });
  });

  fastify.post('/api/v1/laundry/staff/shift', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const { onDuty = true } = request.body || {};
    const db = getDb();
    if (!request.staff.isAdmin) {
      if (onDuty) {
        db.prepare('UPDATE laundry_staff SET is_on_duty = 0').run();
        db.prepare('UPDATE laundry_staff SET is_on_duty = 1 WHERE id = ?').run(request.staff.id);
      } else {
        db.prepare('UPDATE laundry_staff SET is_on_duty = 0 WHERE id = ?').run(request.staff.id);
      }
    }
    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true, onDuty: Boolean(onDuty), staffName: request.staff.display_name });
  });

  fastify.get('/api/v1/laundry/staff/calendar', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const dateKey = String(request.query.date || getTurkeyDateKey()).slice(0, 10);
    const cfg = getLaundryConfig(db);
    const machines = db.prepare('SELECT id, machine_no, kind, label, is_out_of_order FROM laundry_machines ORDER BY kind DESC, machine_no ASC').all();
    const bookings = db
      .prepare(`
        SELECT b.*, u.username, u.display_name, u.block_room, m.label AS machine_label, m.kind AS machine_kind
        FROM laundry_bookings b
        JOIN users u ON u.id = b.user_id
        JOIN laundry_machines m ON m.id = b.machine_id
        WHERE b.booking_date = ? AND b.status != 'CANCELLED'
        ORDER BY b.start_time ASC, m.machine_no ASC
      `)
      .all(dateKey);
    const slots = getActiveLaundryPeriods(db, cfg);
    const onDuty = getOnDutyStaff(db);
    return reply.send({
      date: dateKey,
      config: cfg,
      staff: request.staff,
      onDutyStaff: onDuty ? { displayName: onDuty.display_name, username: onDuty.username } : null,
      machines,
      slots,
      bookings,
    });
  });

  fastify.post('/api/v1/laundry/staff/bookings/:bookingId/status', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const { status } = request.body || {};
    const valid = ['WASHING', 'WASH_DONE', 'DRYING', 'DONE', 'COMPLETED', 'NO_SHOW', 'CANCELLED'];
    if (!valid.includes(status)) return reply.code(400).send({ error: 'Geçersiz randevu durumu.' });

    const db = getDb();
    const b = db
      .prepare('SELECT b.*, m.label AS machine_label FROM laundry_bookings b JOIN laundry_machines m ON m.id = b.machine_id WHERE b.id = ?')
      .get(request.params.bookingId);
    if (!b) return reply.code(404).send({ error: 'Randevu bulunamadı.' });

    db.prepare('UPDATE laundry_bookings SET status = ?, handled_by_staff = ?, updated_at = ? WHERE id = ?')
      .run(status, request.staff.display_name, nowIso(), b.id);

    const notifMap = {
      WASHING: ['Yıkama Başladı!', `${b.machine_label} çalıştırıldı (${b.start_time} - ${b.end_time}). Bittiğinde bildirim alacaksın.`],
      WASH_DONE: ['Yıkama Bitti!', `${b.machine_label} yıkamayı tamamladı. Kurutmaya alabilir veya teslim alabilirsin.`],
      DRYING: ['Kurutma Başladı!', `${b.machine_label} kurutmaya başladı. Bittiğinde bildirim gelecek.`],
      DONE: ['Kurutma Bitti!', `${b.machine_label} kurutmayı tamamladı. Çamaşırlarını teslim alabilirsin.`],
      NO_SHOW: ['Randevu İptal (Gelmedi)', `${b.booking_date} ${b.start_time} randevusuna gelmediğin için slot boşa çıkarıldı.`],
    };
    if (notifMap[status]) {
      await notifyUser(db, {
        userId: b.user_id,
        type: `LAUNDRY_${status}`,
        groupKey: `lndst:${b.id}:${status}`,
        title: notifMap[status][0],
        body: notifMap[status][1],
        entityType: 'LAUNDRY',
        entityId: b.id,
      }).catch(() => {});
    }

    if (status === 'NO_SHOW' || status === 'CANCELLED') {
      await notifyWaitlistForSlot(db, { bookingDate: b.booking_date, startTime: b.start_time, kind: b.kind });
    }
    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true, status });
  });

  fastify.post('/api/v1/laundry/staff/bookings/:bookingId/nudge', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const b = db
      .prepare('SELECT b.*, m.label AS machine_label FROM laundry_bookings b JOIN laundry_machines m ON m.id = b.machine_id WHERE b.id = ?')
      .get(request.params.bookingId);
    if (!b) return reply.code(404).send({ error: 'Randevu bulunamadı.' });

    await notifyUser(db, {
      userId: b.user_id,
      type: 'LAUNDRY_NUDGE',
      groupKey: `lndnudge:${b.id}:${Date.now()}`,
      title: 'Çamaşırın Seni Bekliyor!',
      body: `${b.machine_label} bitti. Görevli (${request.staff.display_name}) çamaşırını teslim almanı bekliyor.`,
      entityType: 'LAUNDRY',
      entityId: b.id,
    }).catch(() => {});
    return reply.send({ ok: true });
  });

  fastify.post('/api/v1/laundry/staff/quota-reset', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const { userId, username, reason = 'Görevli istisna hak yenilemesi' } = request.body || {};
    let target = null;
    if (userId) {
      target = db.prepare('SELECT id, username, display_name FROM users WHERE id = ?').get(String(userId).trim());
    } else if (username) {
      const cleanU = String(username).trim().replace(/^@/, '');
      target = db.prepare('SELECT id, username, display_name FROM users WHERE LOWER(username) = LOWER(?)').get(cleanU);
    }
    if (!target) {
      return reply.code(404).send({ error: 'Öğrenci bulunamadı. Kullanıcı adı veya ID kontrol edin.' });
    }
    const bounds = getTurkeyWeekBounds(new Date());
    const now = nowIso();
    const resetId = generateId('lqr');
    const actor = request.laundryStaff ? request.laundryStaff.username : (request.user ? request.user.username : 'staff');
    db.prepare(`
      INSERT INTO laundry_quota_resets (id, user_id, week_key, reset_by, reason, created_at)
      VALUES (?, ?, ?, ?, ?, ?)
    `).run(resetId, target.id, bounds.weekKey, actor, String(reason || '').trim().slice(0, 200), now);

    await notifyUser(db, {
      userId: target.id,
      type: 'LAUNDRY_QUOTA_RESET',
      groupKey: `laundry_reset:${resetId}`,
      title: 'Çamaşırhane Hakkın Yenilendi',
      body: 'Çamaşırhane görevlisi bu haftaki randevu hakkını sıfırladı. Yeni randevu alabilirsin.',
      entityType: 'LAUNDRY',
      entityId: resetId,
    });
    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({
      ok: true,
      resetId,
      userId: target.id,
      username: target.username,
      weekKey: bounds.weekKey,
      weeklyQuotaStatus: getUserWeeklyLaundryStatus(db, target.id),
    });
  });

  fastify.patch('/api/v1/laundry/staff/machines/:machineId/fault', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const { isOutOfOrder = true } = request.body || {};
    const db = getDb();
    const m = db.prepare('SELECT id, label FROM laundry_machines WHERE id = ?').get(request.params.machineId);
    if (!m) return reply.code(404).send({ error: 'Makine bulunamadı.' });
    db.prepare('UPDATE laundry_machines SET is_out_of_order = ?, updated_at = ? WHERE id = ?')
      .run(isOutOfOrder ? 1 : 0, nowIso(), m.id);

    if (isOutOfOrder) {
      const affected = db
        .prepare("SELECT id, user_id, booking_date, start_time FROM laundry_bookings WHERE machine_id = ? AND booking_date >= ? AND status = 'BOOKED'")
        .all(m.id, getTurkeyDateKey());
      for (const a of affected) {
        await notifyUser(db, {
          userId: a.user_id,
          type: 'LAUNDRY_FAULT',
          groupKey: `lndflt:${a.id}`,
          title: 'Makine Arızası Bildirimi',
          body: `${a.booking_date} ${a.start_time} için atanan ${m.label} arızaya alındı. Görevliyle iletişime geç veya yeni saat seç.`,
          entityType: 'LAUNDRY',
          entityId: a.id,
        }).catch(() => {});
      }
    }
    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true, isOutOfOrder: Boolean(isOutOfOrder) });
  });


  // === 3B. V2.5 ÇAMAŞIR SAATLERİ & PERİYOT YÖNETİMİ ===
  fastify.get('/api/v1/laundry/periods', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    let dow = -1;
    if (request.query && request.query.dayOfWeek !== undefined && request.query.dayOfWeek !== '') {
      const parsed = Number(request.query.dayOfWeek);
      if (Number.isInteger(parsed) && parsed >= 0 && parsed <= 6) dow = parsed;
    } else if (request.query && request.query.date) {
      const d = new Date(`${request.query.date}T12:00:00Z`);
      if (!Number.isNaN(d.getTime())) dow = d.getUTCDay();
    }
    let items = [];
    if (dow >= 0) {
      items = db
        .prepare('SELECT id, label, start_time, end_time, day_of_week, is_active, sort_order, updated_at FROM laundry_periods WHERE is_active = 1 AND day_of_week = ? ORDER BY sort_order ASC, start_time ASC')
        .all(dow);
    }
    if (!items.length) {
      items = db
        .prepare('SELECT id, label, start_time, end_time, day_of_week, is_active, sort_order, updated_at FROM laundry_periods WHERE is_active = 1 AND day_of_week = -1 ORDER BY sort_order ASC, start_time ASC')
        .all();
    }
    return reply.send({ items, dayOfWeek: dow });
  });

  fastify.get('/api/v1/laundry/staff/periods', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const qDow = request.query && request.query.dayOfWeek;
    let items;
    if (qDow !== undefined && qDow !== '' && qDow !== 'all') {
      const dow = Number(qDow);
      items = db
        .prepare('SELECT id, label, start_time, end_time, day_of_week, is_active, sort_order, created_at, updated_at FROM laundry_periods WHERE day_of_week = ? ORDER BY sort_order ASC, start_time ASC')
        .all(Number.isInteger(dow) ? dow : -1);
    } else {
      items = db
        .prepare('SELECT id, label, start_time, end_time, day_of_week, is_active, sort_order, created_at, updated_at FROM laundry_periods ORDER BY day_of_week ASC, sort_order ASC, start_time ASC')
        .all();
    }
    return reply.send({ items });
  });

  fastify.post('/api/v1/laundry/staff/periods/copy-day', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const { fromDayOfWeek = -1, toDayOfWeeks = [] } = request.body || {};
    const srcDow = Number.isInteger(Number(fromDayOfWeek)) ? Number(fromDayOfWeek) : -1;
    const targets = (Array.isArray(toDayOfWeeks) ? toDayOfWeeks : [])
      .map((x) => Number(x))
      .filter((x) => Number.isInteger(x) && x >= 0 && x <= 6 && x !== srcDow);
    if (!targets.length) return reply.code(400).send({ error: 'En az bir hedef gün seçin.' });
    const srcRows = db.prepare('SELECT label, start_time, end_time, is_active, sort_order FROM laundry_periods WHERE day_of_week = ? ORDER BY sort_order ASC, start_time ASC').all(srcDow);
    if (!srcRows.length) return reply.code(400).send({ error: 'Kaynak günde kopyalanacak periyot bulunamadı.' });
    const now = nowIso();
    const del = db.prepare('DELETE FROM laundry_periods WHERE day_of_week = ?');
    const ins = db.prepare('INSERT INTO laundry_periods (id, label, start_time, end_time, day_of_week, is_active, sort_order, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)');
    for (const target of targets) {
      del.run(target);
      for (const r of srcRows) {
        ins.run(generateId('lpr'), r.label, r.start_time, r.end_time, target, r.is_active, r.sort_order, now, now);
      }
    }
    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true, copiedDays: targets.length, copiedCount: srcRows.length });
  });

  fastify.post('/api/v1/laundry/staff/periods', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const { label = '', startTime, endTime, isActive = true, sortOrder, dayOfWeek = -1 } = request.body || {};
    const dow = Number.isInteger(Number(dayOfWeek)) && Number(dayOfWeek) >= 0 && Number(dayOfWeek) <= 6 ? Number(dayOfWeek) : -1;
    const st = String(startTime || '').trim();
    const et = String(endTime || '').trim();
    if (!isValidHHMM(st) || !isValidHHMM(et)) {
      return reply.code(400).send({ error: 'Başlangıç ve bitiş saati HH:MM formatında olmalıdır (örn: 09:00).' });
    }
    if (toMinutes(st) >= toMinutes(et)) {
      return reply.code(400).send({ error: 'Başlangıç saati bitiş saatinden küçük olmalıdır.' });
    }
    const db = getDb();
    const activeInt = isActive ? 1 : 0;
    if (activeInt === 1) {
      const conflict = findOverlappingPeriod(db, st, et, null, dow);
      if (conflict) {
        return reply.code(409).send({
          error: `Saat çakışması: "${conflict.label}" (${conflict.start_time} - ${conflict.end_time}) periyodu ile örtüşüyor.`,
        });
      }
    }
    const maxSort = db.prepare('SELECT COALESCE(MAX(sort_order), 0) AS m FROM laundry_periods').get().m;
    const finalSort = Number.isFinite(Number(sortOrder)) ? Number(sortOrder) : maxSort + 1;
    const cleanLabel = String(label || '').trim().slice(0, 60) || `${st} - ${et} Seansı`;
    const id = generateId('lpr');
    const now = nowIso();
    db.prepare(`
      INSERT INTO laundry_periods (id, label, start_time, end_time, day_of_week, is_active, sort_order, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(id, cleanLabel, st, et, dow, activeInt, finalSort, now, now);

    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.code(201).send({
      ok: true,
      item: { id, label: cleanLabel, start_time: st, end_time: et, day_of_week: dow, is_active: activeInt, sort_order: finalSort },
    });
  });

  fastify.patch('/api/v1/laundry/staff/periods/:periodId', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const existing = db.prepare('SELECT * FROM laundry_periods WHERE id = ?').get(request.params.periodId);
    if (!existing) return reply.code(404).send({ error: 'Periyot bulunamadı.' });

    const body = request.body || {};
    const st = body.startTime !== undefined ? String(body.startTime).trim() : existing.start_time;
    const et = body.endTime !== undefined ? String(body.endTime).trim() : existing.end_time;
    if (!isValidHHMM(st) || !isValidHHMM(et)) {
      return reply.code(400).send({ error: 'Başlangıç ve bitiş saati HH:MM formatında olmalıdır.' });
    }
    if (toMinutes(st) >= toMinutes(et)) {
      return reply.code(400).send({ error: 'Başlangıç saati bitiş saatinden küçük olmalıdır.' });
    }
    const activeInt = body.isActive !== undefined ? (body.isActive ? 1 : 0) : existing.is_active;
    if (activeInt === 1) {
      const dow = body.dayOfWeek !== undefined ? (Number.isInteger(Number(body.dayOfWeek)) && Number(body.dayOfWeek) >= 0 && Number(body.dayOfWeek) <= 6 ? Number(body.dayOfWeek) : -1) : (existing.day_of_week ?? -1);
      const conflict = findOverlappingPeriod(db, st, et, existing.id, dow);
      if (conflict) {
        return reply.code(409).send({
          error: `Saat çakışması: "${conflict.label}" (${conflict.start_time} - ${conflict.end_time}) periyodu ile örtüşüyor.`,
        });
      }
    }
    const cleanLabel =
      body.label !== undefined ? String(body.label).trim().slice(0, 60) || `${st} - ${et} Seansı` : existing.label;
    const finalSort =
      body.sortOrder !== undefined && Number.isFinite(Number(body.sortOrder))
        ? Number(body.sortOrder)
        : existing.sort_order;
    const now = nowIso();
    db.prepare(`
      UPDATE laundry_periods
      SET label = ?, start_time = ?, end_time = ?, is_active = ?, sort_order = ?, updated_at = ?
      WHERE id = ?
    `).run(cleanLabel, st, et, activeInt, finalSort, now, existing.id);

    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({
      ok: true,
      item: { id: existing.id, label: cleanLabel, start_time: st, end_time: et, is_active: activeInt, sort_order: finalSort },
    });
  });

  fastify.delete('/api/v1/laundry/staff/periods/:periodId', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const existing = db.prepare('SELECT id FROM laundry_periods WHERE id = ?').get(request.params.periodId);
    if (!existing) return reply.code(404).send({ error: 'Periyot bulunamadı.' });
    db.prepare('DELETE FROM laundry_periods WHERE id = ?').run(existing.id);
    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true });
  });

  // === 3C. V2.5 ÇAMAŞIRHANEDE UNUTULAN EŞYA / KIYAFET BİLDİRİMİ ===
  fastify.get('/api/v1/laundry/lost-items', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const items = db
      .prepare(`
        SELECT id, machine_id, machine_label, item_type, description, photo_url, target_mode, target_user_id, reported_by, status, created_at
        FROM laundry_lost_items
        WHERE status = 'OPEN' AND (target_mode = 'ALL' OR target_user_id = ?)
        ORDER BY created_at DESC
        LIMIT 40
      `)
      .all(request.user.id);
    return reply.send({ items });
  });

  fastify.get('/api/v1/laundry/staff/lost-items', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const items = db
      .prepare(`
        SELECT li.*, u.username AS target_username, u.display_name AS target_display_name, u.block_room AS target_room
        FROM laundry_lost_items li
        LEFT JOIN users u ON u.id = li.target_user_id
        ORDER BY CASE WHEN li.status = 'OPEN' THEN 0 ELSE 1 END, li.created_at DESC
        LIMIT 60
      `)
      .all();
    const machines = db
      .prepare('SELECT id, machine_no, kind, label, user_id FROM laundry_machines ORDER BY kind DESC, machine_no ASC')
      .all();
    const lastUsersByMachine = {};
    for (const m of machines) {
      const lastBooking = db
        .prepare(`
          SELECT b.user_id, u.username, u.display_name, u.block_room
          FROM laundry_bookings b
          JOIN users u ON u.id = b.user_id
          WHERE b.machine_id = ? AND b.status NOT IN ('CANCELLED', 'NO_SHOW')
          ORDER BY b.booking_date DESC, b.start_time DESC, b.updated_at DESC
          LIMIT 1
        `)
        .get(m.id);
      if (lastBooking) {
        lastUsersByMachine[m.id] = lastBooking;
      } else if (m.user_id) {
        const u = db.prepare('SELECT id AS user_id, username, display_name, block_room FROM users WHERE id = ?').get(m.user_id);
        if (u) lastUsersByMachine[m.id] = u;
      }
    }
    return reply.send({ items, machines, lastUsersByMachine });
  });

  fastify.post('/api/v1/laundry/staff/lost-items', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    let fields = {};
    let photoBuf = null;
    if (request.isMultipart()) {
      for await (const part of request.parts()) {
        if (part.type === 'file' && !photoBuf) photoBuf = await part.toBuffer();
        else fields[part.fieldname] = part.value;
      }
    } else {
      fields = request.body || {};
    }

    const machineId = String(fields.machineId || '').trim() || null;
    let machineLabel = String(fields.machineLabel || '').trim().slice(0, 60);
    if (machineId && !machineLabel) {
      const m = db.prepare('SELECT label FROM laundry_machines WHERE id = ?').get(machineId);
      if (m) machineLabel = m.label;
    }
    if (!machineLabel) return reply.code(400).send({ error: 'Makine adı veya numarası zorunludur.' });

    const itemType = String(fields.itemType || '').trim().slice(0, 80);
    const description = String(fields.description || '').trim().slice(0, 300);
    if (!itemType) return reply.code(400).send({ error: 'Unutulan eşya / kıyafet türü zorunludur.' });

    let targetMode = String(fields.targetMode || 'AUTO').toUpperCase();
    let targetUserId = String(fields.targetUserId || '').trim() || null;

    if (!targetUserId && machineId && (targetMode === 'USER' || targetMode === 'AUTO')) {
      const lastBooking = db
        .prepare(`
          SELECT user_id FROM laundry_bookings
          WHERE machine_id = ? AND status NOT IN ('CANCELLED', 'NO_SHOW')
          ORDER BY booking_date DESC, start_time DESC, updated_at DESC
          LIMIT 1
        `)
        .get(machineId);
      if (lastBooking) {
        targetUserId = lastBooking.user_id;
      } else {
        const mRow = db.prepare('SELECT user_id FROM laundry_machines WHERE id = ?').get(machineId);
        if (mRow && mRow.user_id) targetUserId = mRow.user_id;
      }
    }

    if (targetMode === 'USER' && !targetUserId) {
      return reply.code(400).send({ error: 'Bu makinede son işlem yapan öğrenci bulunamadı; tüm öğrencilere duyuru olarak gönderebilirsiniz.' });
    }
    if (targetMode === 'AUTO') {
      targetMode = targetUserId ? 'USER' : 'ALL';
    }
    if (targetMode !== 'USER') {
      targetMode = 'ALL';
      targetUserId = null;
    }

    let photoUrl = null;
    let photoPath = null;
    if (photoBuf && photoBuf.length > 0) {
      const saved = await processAndSaveImage({ buffer: photoBuf, subdir: 'laundry_lost', maxWidth: 900, quality: 72 });
      photoUrl = saved.url;
      photoPath = saved.filePath;
    }

    const id = generateId('llst');
    const now = nowIso();
    db.prepare(`
      INSERT INTO laundry_lost_items
        (id, machine_id, machine_label, item_type, description, photo_url, photo_path, target_mode, target_user_id, reported_by, status, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'OPEN', ?, ?)
    `).run(id, machineId, machineLabel, itemType, description, photoUrl, photoPath, targetMode, targetUserId, request.staff.display_name, now, now);

    const notifTitle = 'Çamaşırhanede Unutulan Eşya!';
    const notifBody = `${machineLabel} makinesinde ${itemType}${description ? ` (${description})` : ''} unutulmuş. Çamaşırhane görevlisinden teslim alabilirsin.`;

    let notifiedCount = 0;
    if (targetMode === 'USER' && targetUserId) {
      await notifyUser(db, {
        userId: targetUserId,
        type: 'LAUNDRY_LOST_ITEM',
        groupKey: `lndlost:${id}`,
        title: notifTitle,
        body: notifBody,
        entityType: 'LAUNDRY_LOST',
        entityId: id,
      }).catch(() => {});
      notifiedCount = 1;
    } else {
      const students = db.prepare("SELECT id FROM users WHERE status = 'ACTIVE'").all();
      for (const s of students) {
        await notifyUser(db, {
          userId: s.id,
          type: 'LAUNDRY_LOST_ITEM_ALL',
          groupKey: `lndlost:${id}`,
          title: notifTitle,
          body: notifBody,
          entityType: 'LAUNDRY_LOST',
          entityId: id,
        }).catch(() => {});
        notifiedCount++;
      }
    }

    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.code(201).send({
      ok: true,
      id,
      machineLabel,
      itemType,
      description,
      photoUrl,
      targetMode,
      targetUserId,
      notifiedCount,
    });
  });

  fastify.patch('/api/v1/laundry/staff/lost-items/:itemId/deliver', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const item = db.prepare('SELECT * FROM laundry_lost_items WHERE id = ?').get(request.params.itemId);
    if (!item) return reply.code(404).send({ error: 'Unutulan eşya kaydı bulunamadı.' });
    if (item.photo_path) {
      safeUnlink(item.photo_path);
    }
    const now = nowIso();
    db.prepare(`
      UPDATE laundry_lost_items
      SET status = 'DELIVERED', photo_url = NULL, photo_path = NULL, delivered_by = ?, delivered_at = ?, updated_at = ?
      WHERE id = ?
    `).run(request.staff.display_name, now, now, item.id);
    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true, id: item.id, status: 'DELIVERED' });
  });

  // === 4. ADMIN ÇAMAŞIRHANE GÖREVLİ & AYAR YÖNETİMİ ===
  fastify.get('/api/v1/admin/laundry/staff', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const items = db.prepare('SELECT id, username, display_name, is_active, is_on_duty, created_at FROM laundry_staff ORDER BY created_at DESC').all();
    return reply.send({ items, config: getLaundryConfig(db) });
  });

  fastify.post('/api/v1/admin/laundry/staff', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { username, displayName, password } = request.body || {};
    if (!username || !displayName || !password || String(password).length < 6) {
      return reply.code(400).send({ error: 'Kullanıcı adı, ad soyad ve en az 6 karakterli şifre zorunludur.' });
    }
    const db = getDb();
    const cleanUser = String(username).trim().toLowerCase();
    const exists = db.prepare('SELECT id FROM laundry_staff WHERE LOWER(username) = LOWER(?)').get(cleanUser);
    if (exists) return reply.code(409).send({ error: 'Bu görevli kullanıcı adı zaten mevcut.' });
    const id = generateId('lstf');
    db.prepare('INSERT INTO laundry_staff (id, username, display_name, password_hash, is_active, is_on_duty, created_at) VALUES (?, ?, ?, ?, 1, 0, ?)')
      .run(id, cleanUser, String(displayName).trim().slice(0, 60), hashPassword(String(password)), nowIso());
    return reply.code(201).send({ ok: true, id, username: cleanUser, displayName: String(displayName).trim() });
  });

  fastify.delete('/api/v1/admin/laundry/staff/:staffId', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    db.prepare('DELETE FROM laundry_staff WHERE id = ?').run(request.params.staffId);
    return reply.send({ ok: true });
  });

  fastify.patch('/api/v1/admin/laundry/settings', { preHandler: [requireAdmin] }, async (request, reply) => {
    const allowed = [
      'laundry_open_hour',
      'laundry_close_hour',
      'laundry_wash_min',
      'laundry_dry_min',
      'laundry_weekly_quota',
      'laundry_is_closed',
      'laundry_closed_reason',
    ];
    const db = getDb();
    const now = nowIso();
    for (const [k, v] of Object.entries(request.body || {})) {
      if (allowed.includes(k)) {
        db.prepare('INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)').run(k, String(v), now);
      }
    }
    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true, config: getLaundryConfig(db) });
  });

  fastify.get('/api/v1/admin/laundry/report', { preHandler: [verifyDormManagement] }, async (request, reply) => {
    const db = getDb();
    const today = getTurkeyDateKey();
    const todayTotal = db.prepare('SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ?').get(today).c;
    const todayCompleted = db.prepare("SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ? AND status IN ('DONE','COMPLETED')").get(today).c;
    const todayNoShow = db.prepare("SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ? AND status = 'NO_SHOW'").get(today).c;
    const brokenMachines = db.prepare('SELECT id, label, kind FROM laundry_machines WHERE is_out_of_order = 1').all();
    const onDuty = getOnDutyStaff(db);
    return reply.send({ date: today, todayTotal, todayCompleted, todayNoShow, brokenMachines, onDutyStaff: onDuty });
  });

  // === 5. ODA BAZLI ARIZA & TEKNİK TALEP SİSTEMİ ===
  fastify.get('/api/v1/tickets', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const items = db
      .prepare('SELECT * FROM maintenance_tickets WHERE user_id = ? ORDER BY created_at DESC LIMIT 40')
      .all(request.user.id);
    return reply.send({ items });
  });

  fastify.post('/api/v1/tickets', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    let fields = {};
    let photoBuf = null;
    if (request.isMultipart()) {
      for await (const part of request.parts()) {
        if (part.type === 'file' && !photoBuf) photoBuf = await part.toBuffer();
        else fields[part.fieldname] = part.value;
      }
    } else {
      fields = request.body || {};
    }

    const roomNo = String(fields.roomNo || '').trim().slice(0, 24);
    const category = String(fields.category || 'Diğer').trim().slice(0, 40);
    const title = String(fields.title || '').trim().slice(0, 100);
    const description = String(fields.description || '').trim().slice(0, 600);
    if (!roomNo || !title || !description) {
      return reply.code(400).send({ error: 'Oda numarası, arıza başlığı ve açıklama zorunludur.' });
    }

    const mod = moderateText({ text: `${title} ${description}`, userId: request.user.id, allowHashtags: false });
    if (mod.action === 'QUARANTINE') {
      return reply.code(422).send({ error: 'Arıza açıklamanız kurallara aykırı ifade içeriyor.' });
    }

    let photoUrl = null;
    let photoPath = null;
    if (photoBuf) {
      try {
        const saved = await processAndSaveImage({ buffer: photoBuf, category: 'posts', db });
        photoUrl = saved.url;
        photoPath = saved.filePath;
      } catch (err) {
        return reply.code(err.statusCode || 400).send({ error: err.message });
      }
    }

    const id = generateId('tkt');
    const now = nowIso();
    db.prepare(`
      INSERT INTO maintenance_tickets (id, user_id, room_no, category, title, description, photo_url, photo_path, status, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'OPEN', ?, ?)
    `).run(id, request.user.id, roomNo, category, title, description, photoUrl, photoPath, now, now);

    emitToAdmins({ type: 'ADMIN_QUEUE_UPDATED', entityType: 'TICKET', entityId: id });
    await notifyAdmins(db, {
      title: `Yeni Arıza Bildirimi (Oda ${roomNo})`,
      body: `${category}: ${title}`,
      entityType: 'TICKET',
      entityId: id,
    }).catch(() => {});

    return reply.code(201).send({ ok: true, id, photoUrl });
  });

  fastify.get('/api/v1/admin/tickets', { preHandler: [verifyDormManagement] }, async (request, reply) => {
    const db = getDb();
    const status = request.query.status || '';
    const where = status ? 'WHERE t.status = ?' : '';
    const items = db
      .prepare(`
        SELECT t.*, u.username, u.display_name, u.block_room
        FROM maintenance_tickets t
        JOIN users u ON u.id = t.user_id
        ${where}
        ORDER BY CASE t.status WHEN 'OPEN' THEN 0 WHEN 'IN_PROGRESS' THEN 1 ELSE 2 END, t.created_at DESC
        LIMIT 100
      `)
      .all(...(status ? [status] : []));
    return reply.send({ items });
  });

  fastify.patch('/api/v1/admin/tickets/:ticketId', { preHandler: [verifyDormManagement] }, async (request, reply) => {
    const { status, adminNote = '' } = request.body || {};
    if (!['OPEN', 'IN_PROGRESS', 'RESOLVED', 'REJECTED'].includes(status)) {
      return reply.code(400).send({ error: 'Geçersiz arıza durumu.' });
    }
    const db = getDb();
    const t = db.prepare('SELECT * FROM maintenance_tickets WHERE id = ?').get(request.params.ticketId);
    if (!t) return reply.code(404).send({ error: 'Arıza kaydı bulunamadı.' });

    db.prepare('UPDATE maintenance_tickets SET status = ?, admin_note = ?, handled_by = ?, updated_at = ? WHERE id = ?')
      .run(status, String(adminNote).slice(0, 300), request.user.display_name || request.user.username, nowIso(), t.id);

    const statusTr = { OPEN: 'Açık', IN_PROGRESS: 'İncelemede', RESOLVED: 'Çözüldü', REJECTED: 'Reddedildi' }[status];
    await notifyUser(db, {
      userId: t.user_id,
      type: 'TICKET_UPDATED',
      groupKey: `tkt:${t.id}`,
      title: `Arıza Talebin Güncellendi: ${statusTr}`,
      body: `"${t.title}"${adminNote ? ` — Not: ${adminNote}` : ''}`,
      entityType: 'TICKET',
      entityId: t.id,
    }).catch(() => {});

    return reply.send({ ok: true, status });
  });

  // === 6. DUYURU OKUNDU TAKİBİ ===
  fastify.post('/api/v1/v3/announcements/:annId/read', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    db.prepare('INSERT OR IGNORE INTO announcement_reads (announcement_id, user_id, read_at) VALUES (?, ?, ?)')
      .run(request.params.annId, request.user.id, nowIso());
    const cnt = db.prepare('SELECT COUNT(*) AS c FROM announcement_reads WHERE announcement_id = ?').get(request.params.annId).c;
    return reply.send({ ok: true, readCount: cnt });
  });

  // === 7. DOĞRUDAN İDAREYE GİZLİ TALEP / ÖNERİ KUTUSU ===
  fastify.get('/api/v1/management/feedback', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const items = db
      .prepare('SELECT * FROM management_feedback WHERE user_id = ? ORDER BY created_at DESC LIMIT 30')
      .all(request.user.id);
    return reply.send({ items });
  });

  fastify.post('/api/v1/management/feedback', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const { category = 'Genel', subject, body } = request.body || {};
    if (!subject || !body) return reply.code(400).send({ error: 'Konu ve mesaj zorunludur.' });
    const db = getDb();
    const mod = moderateText({ text: `${subject} ${body}`, userId: request.user.id, allowHashtags: false });
    if (mod.action === 'QUARANTINE') {
      return reply.code(422).send({ error: 'Mesajınız topluluk kurallarına aykırı ifade içeriyor.' });
    }
    const id = generateId('mfb');
    const now = nowIso();
    db.prepare(`
      INSERT INTO management_feedback (id, user_id, category, subject, body, status, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, 'NEW', ?, ?)
    `).run(id, request.user.id, String(category).slice(0, 40), String(subject).trim().slice(0, 100), String(body).trim().slice(0, 1000), now, now);
    return reply.code(201).send({ ok: true, id });
  });

  fastify.get('/api/v1/admin/management/feedback', { preHandler: [verifyDormManagement] }, async (request, reply) => {
    const db = getDb();
    const items = db
      .prepare(`
        SELECT f.*, u.username, u.display_name, u.block_room
        FROM management_feedback f
        JOIN users u ON u.id = f.user_id
        ORDER BY f.created_at DESC LIMIT 80
      `)
      .all();
    return reply.send({ items });
  });

  fastify.patch('/api/v1/admin/management/feedback/:fbId', { preHandler: [verifyDormManagement] }, async (request, reply) => {
    const { status = 'REPLIED', adminReply = '' } = request.body || {};
    const db = getDb();
    const fb = db.prepare('SELECT * FROM management_feedback WHERE id = ?').get(request.params.fbId);
    if (!fb) return reply.code(404).send({ error: 'Kayıt bulunamadı.' });
    db.prepare('UPDATE management_feedback SET status = ?, admin_reply = ?, updated_at = ? WHERE id = ?')
      .run(status, String(adminReply).slice(0, 500), nowIso(), fb.id);
    if (adminReply) {
      await notifyUser(db, {
        userId: fb.user_id,
        type: 'MANAGEMENT_REPLY',
        groupKey: `mfb:${fb.id}`,
        title: 'Yurt İdaresinden Yanıt Var',
        body: `"${fb.subject}" talebine yanıt: ${String(adminReply).slice(0, 100)}`,
      }).catch(() => {});
    }
    return reply.send({ ok: true });
  });

  // === 8. YURT YÖNETİMİ WEB PANELİ ÖZET API'Sİ (DM/TEL GİZLİ!) ===
  fastify.get('/api/v1/admin/management/overview', { preHandler: [verifyDormManagement] }, async (request, reply) => {
    const db = getDb();
    const today = getTurkeyDateKey();
    const openTickets = db.prepare("SELECT COUNT(*) AS c FROM maintenance_tickets WHERE status IN ('OPEN','IN_PROGRESS')").get().c;
    const newFeedback = db.prepare("SELECT COUNT(*) AS c FROM management_feedback WHERE status = 'NEW'").get().c;
    const todayLaundry = db.prepare("SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ? AND status != 'CANCELLED'").get(today).c;
    const announcements = db
      .prepare(`
        SELECT a.id, a.title, a.body, a.priority, a.created_at,
          (SELECT COUNT(*) FROM announcement_reads r WHERE r.announcement_id = a.id) AS read_count
        FROM dorm_announcements a
        WHERE a.is_active = 1
        ORDER BY a.created_at DESC LIMIT 15
      `)
      .all();
    const menuSummary = db
      .prepare(`
        SELECT menu_date, ROUND(AVG(rating), 2) AS avg_rating, COUNT(*) AS votes
        FROM menu_ratings
        GROUP BY menu_date
        ORDER BY menu_date DESC LIMIT 7
      `)
      .all();

    return reply.send({
      dormName: config.defaultDorm,
      officer: { username: request.user.username, displayName: request.user.display_name, role: request.user.role },
      kpis: { openTickets, newFeedback, todayLaundry },
      announcements,
      menuSummary,
    });
  });
}

module.exports = {
  laundryMgmtRoutes,
  checkLaundryBookingNotifications,
};
