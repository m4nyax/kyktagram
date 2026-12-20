const crypto = require('crypto');

const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
function generateCheckinCode() {
  const bytes = crypto.randomBytes(6);
  let out = '';
  for (let i = 0; i < 6; i++) out += CODE_ALPHABET[bytes[i] % CODE_ALPHABET.length];
  return out;
}

function generateCheckinSecret() {
  return crypto.randomBytes(16).toString('hex');
}

const configRef = require('../config');
function computeTotpQrPayload(bookingId, secret, windowOffset = 0) {
  const slot30s = Math.floor(Date.now() / 30000) + windowOffset;
  const sig = crypto
    .createHmac('sha256', String(secret || configRef.qrHmacSecret))
    .update(`${bookingId}:${slot30s}`)
    .digest('hex')
    .slice(0, 12)
    .toUpperCase();
  return `KYK-LND:${bookingId}:${slot30s}:${sig}`;
}

function verifyTotpQrPayload(qrPayload, bookingId, secret) {
  const clean = String(qrPayload || '').trim();
  for (const offset of [-1, 0, 1]) {
    if (clean === computeTotpQrPayload(bookingId, secret, offset)) return true;
  }
  return false;
}


function getAllowedLaundryDates() {
  const trNow = new Date(Date.now() + 3 * 60 * 60 * 1000);
  const out = [];
  for (let i = 0; i <= 2; i++) {
    const d = new Date(trNow.getTime() + i * 24 * 60 * 60 * 1000);
    out.push(d.toISOString().slice(0, 10));
  }
  return out;
}

function getIsoWeekKey(dateStr) {
  const d = dateStr ? new Date(`${String(dateStr).slice(0, 10)}T12:00:00Z`) : new Date();
  return getTurkeyWeekBounds(d).weekKey;
}

function getWeeklyPenalty(db, userId, dateStr) {
  const wk = getIsoWeekKey(dateStr);
  return db.prepare('SELECT * FROM laundry_weekly_penalties WHERE week_key = ? AND user_id = ?').get(wk, userId) || null;
}

function setWeeklyPenalty(db, userId, dateStr, mode, reason) {
  const wk = getIsoWeekKey(dateStr);
  const now = nowIso();
  db.prepare(`
    INSERT INTO laundry_weekly_penalties (week_key, user_id, mode, reason, created_at, updated_at)
    VALUES (?, ?, ?, ?, ?, ?)
    ON CONFLICT(week_key, user_id) DO UPDATE SET mode = excluded.mode, reason = excluded.reason, updated_at = excluded.updated_at
  `).run(wk, userId, mode, String(reason || '').slice(0, 200), now, now);
}

const jwt = require('jsonwebtoken');
const config = require('../config');
const { getDb } = require('../db/database');
const { hashPassword, verifyPassword, generateId } = require('../utils/crypto');
const { nowIso, getTurkeyDateKey, getTurkeyWeekBounds } = require('../utils/time');
const { moderateText } = require('../moderation/engine');
const { processAndSaveImage, safeUnlink } = require('../media/processor');
const { notifyUser, notifyAdmins } = require('../services/fcm');
const { emitToAll, emitToAdmins, emitToRoles } = require('../services/realtime');
const { verifyRequestUser, requireAdmin } = require('./authPlugin');
const { ALLOWED_STAFF_ROLES, normalizeStaffRole, isDormManager } = require('../services/rolesAndBuilding');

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

function getActiveLaundryPeriods(db, cfg, dayOfWeek = null) {
  let rows = [];
  if (dayOfWeek !== null && dayOfWeek !== undefined) {
    rows = db
      .prepare('SELECT id, label, start_time, end_time, is_active, sort_order FROM laundry_periods WHERE is_active = 1 AND day_of_week = ? ORDER BY sort_order ASC, start_time ASC')
      .all(Number(dayOfWeek));
  }
  if (!rows.length) {
    rows = db
      .prepare('SELECT id, label, start_time, end_time, is_active, sort_order FROM laundry_periods WHERE is_active = 1 AND day_of_week = -1 ORDER BY sort_order ASC, start_time ASC')
      .all();
  }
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

function findOverlappingPeriod(db, startTime, endTime, excludeId = null, dayOfWeek = null) {
  const newStart = toMinutes(startTime);
  const newEnd = toMinutes(endTime);
  const active = (dayOfWeek !== null && dayOfWeek !== undefined)
    ? db.prepare('SELECT id, label, start_time, end_time FROM laundry_periods WHERE is_active = 1 AND day_of_week = ?').all(Number(dayOfWeek))
    : db.prepare('SELECT id, label, start_time, end_time FROM laundry_periods WHERE is_active = 1').all();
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
      let st = db.prepare('SELECT id, username, display_name, is_active, is_on_duty FROM laundry_staff WHERE id = ?').get(payload.sub);
      if (!st && payload.username) {
        st = db.prepare('SELECT id, username, display_name, is_active, is_on_duty FROM laundry_staff WHERE LOWER(username) = LOWER(?)').get(String(payload.username));
      }
      if (st) {
        if (Number(st.is_active) !== 1) {
          return reply.code(403).send({ error: 'Görevli hesabı yönetici tarafından pasife alınmış.' });
        }
        request.staff = { ...st, isAdmin: false };
        return;
      }
      // Eski/yenilenmiş görevli oturumu ise 401 dönerek yeniden girişe yönlendir
      return reply.code(401).send({ error: 'Görevli oturumu güncellenmiş. Lütfen Çıkış Yap deyip tekrar giriş yapın.' });
    }
    const u = db.prepare("SELECT id, username, display_name, role, staff_role, status FROM users WHERE id = ? AND status = 'ACTIVE'").get(payload.sub);
    if (!u || (u.role === 'STUDENT' && u.staff_role !== 'LAUNDRY_STAFF' && u.staff_role !== 'DORM_OFFICER')) {
      return reply.code(403).send({ error: 'Bu panele yalnızca çamaşırhane görevlileri ve yöneticiler erişebilir.' });
    }
    const isSuperOrMod = ['SUPER_ADMIN', 'MODERATOR'].includes(u.role);
    const isLaundryRole = u.staff_role === 'LAUNDRY_STAFF';
    const isDormOfficerReadOnly = !isSuperOrMod && !isLaundryRole && u.staff_role === 'DORM_OFFICER';
    request.staff = {
      id: u.id,
      username: u.username,
      display_name: u.display_name,
      is_on_duty: 1,
      isAdmin: isSuperOrMod,
      isReadOnly: isDormOfficerReadOnly,
      roleCategory: isSuperOrMod ? 'SUPER_ADMIN' : (isLaundryRole ? 'LAUNDRY' : 'DORM_OFFICER'),
    };
  } catch {
    return reply.code(401).send({ error: 'Oturum geçersiz veya süresi doldu.' });
  }
}

async function verifyLaundryStaffMutation(request, reply) {
  await verifyLaundryStaffOrAdmin(request, reply);
  if (reply.sent) return;
  if (request.staff && request.staff.isReadOnly) {
    return reply.code(403).send({
      error: 'Yurt Memuru çamaşırhane verilerini salt-okunur görüntüleyebilir; değişiklik yetkisi Çamaşırhane Görevlisi ve Süper Admin hesabındadır.',
    });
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
    const effRole = normalizeStaffRole(u);
    const allowed = ['SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'technical_staff', 'FLOOR_REP'].includes(effRole);
    if (!allowed) return reply.code(403).send({ error: 'Yurt İdaresi yetkiniz yok.' });
    request.user = { ...u, effectiveRole: effRole };
  } catch {
    return reply.code(401).send({ error: 'Oturum geçersiz.' });
  }
}

async function notifyWaitlistForSlot(db, { machineId = '', machineLabel = '', bookingDate, startTime, endTime = '', kind = 'WASH' }) {
  const now = nowIso();
  const expiresAt = new Date(Date.now() + 15 * 60 * 1000).toISOString();
  let finalMachineId = machineId;
  let finalMachineLabel = machineLabel;
  if (!finalMachineId) {
    const mKind = kind === 'DRY' ? 'DRYER' : 'WASHER';
    const m = db.prepare('SELECT id, label FROM laundry_machines WHERE kind = ? AND is_out_of_order = 0 ORDER BY machine_no ASC LIMIT 1').get(mKind);
    if (m) {
      finalMachineId = m.id;
      finalMachineLabel = m.label;
    }
  }
  const offerId = generateId('lwo');
  if (finalMachineId) {
    db.prepare(`
      INSERT INTO laundry_waitlist_offers (id, machine_id, machine_label, booking_date, start_time, end_time, kind, status, expires_at, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, 'OPEN', ?, ?)
    `).run(offerId, finalMachineId, finalMachineLabel || 'Makine', bookingDate, startTime, endTime || startTime, kind, expiresAt, now);
  }

  const wk = getIsoWeekKey(bookingDate);
  const waiters = db
    .prepare(`
      SELECT DISTINCT w.id, w.user_id
      FROM laundry_waitlist w
      LEFT JOIN laundry_weekly_penalties p ON p.user_id = w.user_id AND p.week_key = ?
      WHERE w.booking_date = ? AND w.kind = ? AND (w.start_time = ? OR w.start_time = 'ANY')
        AND (p.mode IS NULL OR p.mode != 'BLOCKED_WEEK')
      ORDER BY w.created_at ASC
    `)
    .all(wk, bookingDate, kind, startTime);

  for (const w of waiters) {
    await notifyUser(db, {
      userId: w.user_id,
      type: 'LAUNDRY_WAITLIST_OFFER',
      groupKey: `lwo:${offerId}`,
      title: 'Boş Makine Açıldı — İlk Onaylayan Alır!',
      body: `${finalMachineLabel || 'Makine'} (${startTime}) boşa düştü! Uygulamadan ilk onaylayan randevuyu alır (5 dk içinde QR okutulmalı).`,
      entityType: 'LAUNDRY_OFFER',
      entityId: offerId,
    }).catch(() => {});
  }
  emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY', offerId });
  return offerId;
}

async function checkLaundryBookingNotifications(db) {
  const trNow = new Date(Date.now() + 3 * 60 * 60 * 1000);
  const todayKey = trNow.toISOString().slice(0, 10);
  const yesterdayKey = new Date(trNow.getTime() - 24 * 60 * 60 * 1000).toISOString().slice(0, 10);
  const baseNowMin = trNow.getUTCHours() * 60 + trNow.getUTCMinutes();

  const bookings = db
    .prepare(`
      SELECT b.*, m.label AS machine_label
      FROM laundry_bookings b
      JOIN laundry_machines m ON m.id = b.machine_id
      WHERE b.booking_date IN (?, ?) AND b.status IN ('BOOKED', 'WASHING', 'DRYING')
    `)
    .all(todayKey, yesterdayKey);

  for (const b of bookings) {
    const startMin = toMinutes(b.start_time);
    let endMin = toMinutes(b.end_time);
    const crossesMidnight = endMin <= startMin;
    if (crossesMidnight) endMin += 1440;
    // Dünkü kayıt sadece gece yarısını aşan aktif bir seanssa işlenir
    if (b.booking_date === yesterdayKey && !crossesMidnight) continue;
    const nowMin = b.booking_date === yesterdayKey ? baseNowMin + 1440 : baseNowMin;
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

    // 5 DAKİKA GELMEME KURALI (NORMAL RANDEVU -> OTOMATİK İPTAL + SADECE YEDEK + YEDEK TEKLİFİ)
    if (b.status === 'BOOKED' && !b.checked_in_at && Number(b.from_waitlist || 0) === 0 && nowMin >= startMin + 5) {
      db.prepare("UPDATE laundry_bookings SET status = 'NO_SHOW', updated_at = ? WHERE id = ?").run(nowIso(), b.id);
      setWeeklyPenalty(db, b.user_id, b.booking_date, 'WAITLIST_ONLY', 'Randevu başladıktan 5 dk içinde QR/Kod okutulmadı.');
      await notifyUser(db, {
        userId: b.user_id,
        type: 'LAUNDRY_NO_SHOW',
        groupKey: `lndnoshow:${b.id}`,
        title: 'Randevun 5 Dk Kuralıyla İptal Edildi',
        body: `${b.machine_label} (${b.start_time}) için 5 dk içinde onay verilmedi. Bu hafta sadece Yedek Listesi'ne girebilirsin.`,
        entityType: 'LAUNDRY',
        entityId: b.id,
      }).catch(() => {});
      emitToRoles(['SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'LAUNDRY_STAFF', 'LAUNDRY'], {
        type: 'LAUNDRY_STAFF_ALERT',
        title: '5 Dk Gelmeme İptali',
        message: `${b.machine_label} (${b.start_time}) gelmediği için iptal edildi ve yedek listesine açıldı.`,
        bookingId: b.id,
      });
      await notifyWaitlistForSlot(db, {
        machineId: b.machine_id,
        machineLabel: b.machine_label,
        bookingDate: b.booking_date,
        startTime: b.start_time,
        endTime: b.end_time,
        kind: b.kind,
      });
      emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
      continue;
    }

    // 5 DAKİKA GELMEME KURALI (YEDEKTEN ALINAN RANDEVU -> OTOMATİK İPTAL + HAFTALIK HAK CEZA OLARAK SİLİNİR)
    if (b.status === 'BOOKED' && !b.checked_in_at && Number(b.from_waitlist || 0) === 1 && b.claimed_at) {
      const elapsedMs = Date.now() - Date.parse(b.claimed_at);
      if (elapsedMs >= 5 * 60 * 1000) {
        db.prepare("UPDATE laundry_bookings SET status = 'NO_SHOW', updated_at = ? WHERE id = ?").run(nowIso(), b.id);
        setWeeklyPenalty(db, b.user_id, b.booking_date, 'BLOCKED_WEEK', 'Yedek randevuya 5 dk içinde gelmedi; haftalık hak ceza olarak silindi.');
        await notifyUser(db, {
          userId: b.user_id,
          type: 'LAUNDRY_WAITLIST_PENALTY',
          groupKey: `lndwpen:${b.id}`,
          title: 'Yedek Randevu İptal — Haftalık Hak Silindi',
          body: `${b.machine_label} yedek randevusuna 5 dk içinde gelmediğin için iptal edildi ve bu haftaki tek hakkın ceza olarak silindi.`,
          entityType: 'LAUNDRY',
          entityId: b.id,
        }).catch(() => {});
        emitToRoles(['SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'LAUNDRY_STAFF', 'LAUNDRY'], {
          type: 'LAUNDRY_STAFF_ALERT',
          title: 'Yedek Randevu 5 Dk İptali',
          message: `${b.machine_label} yedekten onaylanan kişi 5 dk içinde gelmedi; makine bir sonraki randevuya kadar boşta.`,
          bookingId: b.id,
        });
        emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
        continue;
      }
    }

    // 10 DK VE 5 DK KALA BİTİŞ HATIRLATMALARI (gerçek ends_at varsa onu kullan)
    const remMin = b.ends_at && !Number.isNaN(Date.parse(b.ends_at))
      ? Math.round((Date.parse(b.ends_at) - Date.now()) / 60000)
      : (endMin - nowMin);
    if (b.status === 'WASHING' || b.status === 'DRYING') {
      if (remMin <= 10 && remMin > 5 && Number(b.notified_10m_before || 0) === 0) {
        db.prepare('UPDATE laundry_bookings SET notified_10m_before = 1 WHERE id = ?').run(b.id);
        await notifyUser(db, {
          userId: b.user_id,
          type: 'LAUNDRY_10M_LEFT',
          groupKey: `lnd10m:${b.id}`,
          title: 'Çamaşırına 10 Dakika Kaldı',
          body: `${b.machine_label} programının bitmesine 10 dakika kaldı. Hazırlanabilirsin.`,
          entityType: 'LAUNDRY',
          entityId: b.id,
        }).catch(() => {});
      }
      if (remMin <= 5 && remMin > 0 && Number(b.notified_5m_before || 0) === 0) {
        db.prepare('UPDATE laundry_bookings SET notified_5m_before = 1 WHERE id = ?').run(b.id);
        await notifyUser(db, {
          userId: b.user_id,
          type: 'LAUNDRY_5M_LEFT',
          groupKey: `lnd5m:${b.id}`,
          title: 'Çamaşırına Son 5 Dakika!',
          body: `${b.machine_label} bitmek üzere (5 dk kaldı). Unutulan eşya olmaması için çamaşırhaneye inebilirsin.`,
          entityType: 'LAUNDRY',
          entityId: b.id,
        }).catch(() => {});
      }
    }

    if ((b.status === 'WASHING' || b.status === 'DRYING') && b.notified_done === 0 && remMin <= 0) {
      const nextStatus = b.status === 'WASHING' ? 'WASH_DONE' : 'DONE';
      db.prepare('UPDATE laundry_bookings SET status = ?, notified_done = 1, updated_at = ? WHERE id = ?')
        .run(nextStatus, nowIso(), b.id);
      db.prepare("UPDATE laundry_machines SET status = 'DONE', updated_at = ? WHERE id = ?").run(nowIso(), b.machine_id);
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
      emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    }
  }
}

async function laundryMgmtRoutes(fastify) {
  // === 1. PANELTAGRAM RESMİ KULLANICI ETİKETİ & GÖREVLİ ROLÜ ===
  fastify.patch('/api/v1/admin/users/:userId/badge', { preHandler: [requireAdmin] }, async (request, reply) => {
    const { customBadge = '', staffRole = '' } = request.body || {};
    const allowedRoles = ['', 'LAUNDRY_STAFF', 'DORM_OFFICER', 'TECH_STAFF', ...ALLOWED_STAFF_ROLES];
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

    const schedDow = new Date(`${dateKey}T12:00:00Z`).getUTCDay();
    const activePeriods = getActiveLaundryPeriods(db, cfg, Number.isNaN(schedDow) ? null : schedDow);
    const baseSlots = activePeriods.map((sl) => {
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
    const slots = baseSlots.map((sl, idx) => {
      const nextSl = baseSlots[idx + 1] || null;
      const nextAvailDry = baseSlots.slice(idx + 1).find((x) => x.freeDryers > 0) || null;
      return {
        ...sl,
        nextSlotStartTime: nextSl ? nextSl.startTime : null,
        nextSlotFreeDryers: nextSl ? nextSl.freeDryers : 0,
        nextSlotTotalDryers: nextSl ? nextSl.totalDryers : activeDryers.length,
        nextAvailableDryTime: nextAvailDry ? nextAvailDry.startTime : null,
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
      allowedDates: getAllowedLaundryDates(),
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

    const { bookingDate = getTurkeyDateKey(), startTime, kind = 'WASH', chainDry = false, roomNo = '', deviceFingerprint = '' } = request.body || {};
    const cleanDeviceFp = String(deviceFingerprint || request.headers['x-device-fingerprint'] || '').trim().slice(0, 120);
    const cleanDate = String(bookingDate || getTurkeyDateKey()).slice(0, 10);
    const allowedDates = getAllowedLaundryDates();
    if (!allowedDates.includes(cleanDate)) {
      return reply.code(400).send({ error: 'Sadece bugün ve önünüzdeki 2 gün için çamaşırhane randevusu alabilirsiniz.' });
    }
    if (!startTime || !/^\d{2}:\d{2}$/.test(String(startTime))) {
      return reply.code(400).send({ error: 'Geçerli bir saat dilimi seçin (örn: 14:00).' });
    }
    const cleanKind = String(kind).toUpperCase() === 'DRY' ? 'DRY' : 'WASH';
    const uid = request.user.id;

    // Atomik SQLite transaction (race-condition / çift tıklama korumalı)
    const tx = db.transaction(() => {
      // 1. Haftalık ceza kontrolü (5 dk gelmeme -> WAITLIST_ONLY; yedek no-show/usulsüzlük -> BLOCKED_WEEK)
      const penalty = getWeeklyPenalty(db, uid, cleanDate);
      if (penalty && penalty.mode === 'BLOCKED_WEEK') {
        return {
          statusCode: 409,
          payload: {
            code: 'WEEKLY_PENALTY_BLOCKED',
            error: `Bu hafta çamaşırhane hakkınız ceza nedeniyle kapalı (${penalty.reason || 'Kural ihlali'}). Görevli hak sıfırlayana kadar işlem yapamazsınız.`,
          },
        };
      }
      if (penalty && penalty.mode === 'WAITLIST_ONLY') {
        return {
          statusCode: 409,
          payload: {
            code: 'WAITLIST_ONLY_WEEK',
            error: '5 dakika gelmeme kuralı nedeniyle bu hafta doğrudan randevu alamazsınız; sadece Yedek Listesi\'ne girebilirsiniz.',
          },
        };
      }

      // 2. Aynı cihazdan aynı hafta farklı hesapla randevu engeli (cihaz parmak izi)
      if (cleanDeviceFp) {
        const wkStart = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000).toISOString();
        const otherDevUser = db.prepare(`
          SELECT user_id FROM laundry_bookings
          WHERE device_fingerprint = ? AND user_id != ? AND created_at >= ?
            AND status NOT IN ('CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE')
          LIMIT 1
        `).get(cleanDeviceFp, uid, wkStart);
        if (otherDevUser) {
          db.prepare('INSERT INTO laundry_abuse_logs (id, booking_id, user_id, staff_id, staff_name, reason, device_fingerprint, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)')
            .run(generateId('lab'), '', uid, '', 'SİSTEM', 'Aynı cihazdan farklı öğrenci hesabıyla randevu girişimi', cleanDeviceFp, nowIso());
          return {
            statusCode: 409,
            payload: {
              code: 'DEVICE_QUOTA_USED',
              error: 'Bu cihazdan bu hafta başka bir öğrenci hesabıyla çamaşırhane randevusu alınmış. Çoklu hesap kullanımına izin verilmez.',
            },
          };
        }
      }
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

      const checkinCode = generateCheckinCode();
      const checkinSecret = generateCheckinSecret();
      db.prepare(`
        INSERT INTO laundry_bookings (id, user_id, machine_id, booking_date, start_time, end_time, kind, status, room_no, checkin_code, checkin_secret, device_fingerprint, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, 'BOOKED', ?, ?, ?, ?, ?, ?)
      `).run(id, uid, freeMachine.id, cleanDate, startTime, endTime, cleanKind, finalRoom, checkinCode, checkinSecret, cleanDeviceFp, now, now);

      let dryBooking = null;
      if (cleanKind === 'WASH' && chainDry) {
        const nextTotalMin = toMinutes(startTime) + durMin;
        const dryDate = nextTotalMin >= 1440
          ? new Date(Date.parse(`${cleanDate}T12:00:00Z`) + 86400000).toISOString().slice(0, 10)
          : cleanDate;
        const nextSlotStart = fromMinutes(nextTotalMin);
        const dryEnd = fromMinutes(toMinutes(nextSlotStart) + cfg.dryMin);
        const busyDry = new Set(
          db
            .prepare("SELECT machine_id FROM laundry_bookings WHERE booking_date = ? AND start_time = ? AND kind = 'DRY' AND status NOT IN ('CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE', 'NO_SHOW')")
            .all(dryDate, nextSlotStart)
            .map((r) => r.machine_id)
        );
        const freeDryer = db
          .prepare("SELECT id, label FROM laundry_machines WHERE kind = 'DRYER' AND is_out_of_order = 0 ORDER BY machine_no ASC")
          .all()
          .find((m) => !busyDry.has(m.id));

        if (freeDryer) {
          const dryId = generateId('lbk');
          const dryCode = generateCheckinCode();
          const drySecret = generateCheckinSecret();
          db.prepare(`
            INSERT INTO laundry_bookings (id, user_id, machine_id, booking_date, start_time, end_time, kind, linked_booking_id, status, room_no, checkin_code, checkin_secret, device_fingerprint, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, 'DRY', ?, 'BOOKED', ?, ?, ?, ?, ?, ?)
          `).run(dryId, uid, freeDryer.id, dryDate, nextSlotStart, dryEnd, id, finalRoom, dryCode, drySecret, cleanDeviceFp, now, now);
          dryBooking = { id: dryId, machineLabel: freeDryer.label, bookingDate: dryDate, startTime: nextSlotStart, endTime: dryEnd, checkinCode: dryCode };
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
          checkinCode,
          checkinSecret,
          qrPayload: computeTotpQrPayload(id, checkinSecret, 0),
          dryBooking,
          weeklyQuotaStatus: updatedQuota,
        },
      };
    });

    const result = tx.immediate();
    if (result.statusCode === 201) {
      emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    }
    return reply.code(result.statusCode).send(result.payload);
  });

  fastify.delete('/api/v1/laundry/bookings/:bookingId', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const b = db
      .prepare('SELECT b.*, m.label AS machine_label FROM laundry_bookings b LEFT JOIN laundry_machines m ON m.id = b.machine_id WHERE b.id = ?')
      .get(request.params.bookingId);
    if (!b) return reply.code(404).send({ error: 'Randevu bulunamadı.' });
    if (b.user_id !== request.user.id && request.user.role === 'STUDENT') {
      return reply.code(403).send({ error: 'Bu randevuyu iptal etme yetkiniz yok.' });
    }
    if (b.status !== 'BOOKED' || b.checked_in_at) {
      return reply.code(409).send({ error: 'Yalnızca henüz başlamamış (BOOKED) randevular iptal edilebilir.' });
    }
    // Başlangıca 30 dakikadan az kaldıysa veya slot zamanı geçtiyse hak iade edilmez (NO_SHOW sayılır)
    let cancelStatus = 'CANCELLED';
    let lateCancel = false;
    if (request.user.role === 'STUDENT' && b.booking_date && b.start_time) {
      const slotMs = Date.parse(`${b.booking_date}T${b.start_time}:00+03:00`);
      if (!Number.isNaN(slotMs) && slotMs - Date.now() < 30 * 60 * 1000) {
        cancelStatus = 'NO_SHOW';
        lateCancel = true;
      }
    }
    db.prepare("UPDATE laundry_bookings SET status = ?, updated_at = ? WHERE id = ? OR linked_booking_id = ?")
      .run(cancelStatus, nowIso(), b.id, b.id);
    await notifyWaitlistForSlot(db, {
      machineId: b.machine_id,
      machineLabel: b.machine_label || '',
      bookingDate: b.booking_date,
      startTime: b.start_time,
      endTime: b.end_time,
      kind: b.kind,
    });
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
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

  // === 2B. ÖĞRENCİ AKTİF RANDEVU (DİNAMİK QR + 6 HANELİ KOD) & YEDEK LİSTESİ TEKLİF YARIŞI ===
  fastify.get('/api/v1/laundry/my-active', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const today = getTurkeyDateKey();
    const now = nowIso();
    const rows = db.prepare(`
      SELECT b.*, m.label AS machine_label, m.kind AS machine_kind
      FROM laundry_bookings b
      JOIN laundry_machines m ON m.id = b.machine_id
      WHERE b.user_id = ? AND b.booking_date >= ? AND b.status IN ('BOOKED', 'WASHING', 'DRYING', 'WASH_DONE')
      ORDER BY b.booking_date ASC, b.start_time ASC
    `).all(uid, today);

    const bookings = rows.map((r) => {
      let secret = r.checkin_secret;
      let code = r.checkin_code;
      if (!secret || !code) {
        secret = secret || generateCheckinSecret();
        code = code || generateCheckinCode();
        db.prepare('UPDATE laundry_bookings SET checkin_code = ?, checkin_secret = ? WHERE id = ?').run(code, secret, r.id);
      }
      return {
        ...r,
        checkinCode: code,
        checkinSecret: secret,
        qrPayload: computeTotpQrPayload(r.id, secret, 0),
        qrRefreshInSec: 30 - (Math.floor(Date.now() / 1000) % 30),
      };
    });

    const penalty = getWeeklyPenalty(db, uid, today);
    const weeklyQuotaStatus = getUserWeeklyLaundryStatus(db, uid, today);

    // Kullanıcının beklediği açık yedek teklifleri
    const offers = (!penalty || penalty.mode !== 'BLOCKED_WEEK')
      ? db.prepare(`
          SELECT o.*
          FROM laundry_waitlist_offers o
          WHERE o.status = 'OPEN' AND o.expires_at > ?
            AND EXISTS (
              SELECT 1 FROM laundry_waitlist w
              WHERE w.user_id = ? AND w.booking_date = o.booking_date AND w.kind = o.kind
                AND (w.start_time = o.start_time OR w.start_time = 'ANY')
            )
          ORDER BY o.created_at DESC
          LIMIT 5
        `).all(now, uid)
      : [];

    return reply.send({
      serverTimeMs: Date.now(),
      bookings,
      penalty,
      weeklyQuotaStatus,
      openOffers: offers,
    });
  });

  fastify.post('/api/v1/laundry/waitlist/offers/:offerId/claim', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const uid = request.user.id;
    const offerId = request.params.offerId;
    const cleanDeviceFp = String((request.body && request.body.deviceFingerprint) || request.headers['x-device-fingerprint'] || '').trim().slice(0, 120);

    const tx = db.transaction(() => {
      const offer = db.prepare('SELECT * FROM laundry_waitlist_offers WHERE id = ?').get(offerId);
      if (!offer) return { statusCode: 404, payload: { error: 'Yedek teklifi bulunamadı.' } };
      if (offer.status !== 'OPEN') return { statusCode: 409, payload: { code: 'OFFER_TAKEN', error: 'Bu makine az önce başka bir öğrenci tarafından alındı.' } };
      if (offer.expires_at <= nowIso()) {
        db.prepare("UPDATE laundry_waitlist_offers SET status = 'EXPIRED' WHERE id = ?").run(offerId);
        return { statusCode: 409, payload: { code: 'OFFER_EXPIRED', error: 'Bu yedek teklifinin süresi dolmuş.' } };
      }
      const penalty = getWeeklyPenalty(db, uid, offer.booking_date);
      if (penalty && penalty.mode === 'BLOCKED_WEEK') {
        return { statusCode: 409, payload: { code: 'WEEKLY_PENALTY_BLOCKED', error: 'Bu haftaki çamaşırhane hakkınız ceza nedeniyle kapalı.' } };
      }
      const quota = getUserWeeklyLaundryStatus(db, uid, offer.booking_date);
      if (quota && !quota.canBook && (!penalty || penalty.mode !== 'WAITLIST_ONLY')) {
        return { statusCode: 409, payload: { code: 'WEEKLY_QUOTA_EXCEEDED', error: quota.message || 'Haftalık çamaşırhane kotanız dolu.' } };
      }
      const slotTaken = db.prepare(`
        SELECT id FROM laundry_bookings
        WHERE machine_id = ? AND booking_date = ? AND start_time = ?
          AND status IN ('BOOKED', 'WASHING', 'WASH_DONE', 'DRYING')
        LIMIT 1
      `).get(offer.machine_id, offer.booking_date, offer.start_time);
      if (slotTaken) {
        db.prepare("UPDATE laundry_waitlist_offers SET status = 'EXPIRED' WHERE id = ?").run(offerId);
        return { statusCode: 409, payload: { code: 'SLOT_ALREADY_TAKEN', error: 'Bu makine artık dolu.' } };
      }

      const userRow = db.prepare('SELECT block_room FROM users WHERE id = ?').get(uid);
      const finalRoom = String((userRow && userRow.block_room) || '').trim().slice(0, 24);
      const now = nowIso();
      const newBookingId = generateId('lbk');
      const checkinCode = generateCheckinCode();
      const checkinSecret = generateCheckinSecret();

      try {
        db.prepare(`
          INSERT INTO laundry_bookings (id, user_id, machine_id, booking_date, start_time, end_time, kind, status, room_no, checkin_code, checkin_secret, from_waitlist, claimed_at, device_fingerprint, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, 'BOOKED', ?, ?, ?, 1, ?, ?, ?, ?)
        `).run(newBookingId, uid, offer.machine_id, offer.booking_date, offer.start_time, offer.end_time || offer.start_time, offer.kind, finalRoom, checkinCode, checkinSecret, now, cleanDeviceFp, now, now);
      } catch {
        return { statusCode: 409, payload: { code: 'OFFER_TAKEN', error: 'Bu makine az önce başka bir öğrenci tarafından alındı.' } };
      }

      db.prepare("UPDATE laundry_waitlist_offers SET status = 'CLAIMED', claimed_by_user_id = ?, claimed_booking_id = ? WHERE id = ?")
        .run(uid, newBookingId, offerId);
      db.prepare('DELETE FROM laundry_waitlist WHERE user_id = ? AND booking_date = ? AND kind = ?')
        .run(uid, offer.booking_date, offer.kind);

      return {
        statusCode: 201,
        payload: {
          ok: true,
          bookingId: newBookingId,
          machineLabel: offer.machine_label,
          bookingDate: offer.booking_date,
          startTime: offer.start_time,
          checkinCode,
          checkinSecret,
          qrPayload: computeTotpQrPayload(newBookingId, checkinSecret, 0),
          message: 'Randevu senin oldu! 5 dakika içinde çamaşırhaneye inip QR veya onay kodunu görevliye okut.',
        },
      };
    });

    const res = tx.immediate();
    if (res.statusCode === 201) {
      emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    }
    return reply.code(res.statusCode).send(res.payload);
  });

  // === 3A. GÖREVLİ QR / 6 HANELİ KOD DOĞRULAMA, ONAYLAMA VE USULSÜZLÜK REDDİ ===
  fastify.post('/api/v1/laundry/staff/checkin/lookup', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const { qrPayload = '', code = '' } = request.body || {};
    const cleanQr = String(qrPayload || '').trim();
    const cleanCode = String(code || '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '');

    if (!cleanQr && !cleanCode) {
      return reply.code(400).send({ error: 'QR kod okutun veya 6 haneli onay kodunu girin.' });
    }

    let booking = null;
    let method = 'MANUAL_CODE';

    if (cleanQr && cleanQr.startsWith('KYK-LND:')) {
      const parts = cleanQr.split(':');
      const bId = parts[1];
      booking = db.prepare(`
        SELECT b.*, m.label AS machine_label, m.kind AS machine_kind,
               u.username, u.display_name, u.avatar_url, u.block_room, u.dorm_name, u.phone_e164
        FROM laundry_bookings b
        JOIN laundry_machines m ON m.id = b.machine_id
        JOIN users u ON u.id = b.user_id
        WHERE b.id = ?
      `).get(bId);
      if (!booking) return reply.code(404).send({ error: 'Bu QR koda ait randevu bulunamadı.' });
      if (!verifyTotpQrPayload(cleanQr, booking.id, booking.checkin_secret)) {
        return reply.code(401).send({ code: 'QR_EXPIRED', error: 'QR kodun 30 saniyelik geçerlilik süresi dolmuş veya sahte! Öğrencinin telefonundaki güncel QR kodu okutun.' });
      }
      method = 'QR';
    } else {
      const lookupCode = cleanCode || cleanQr.toUpperCase().replace(/[^A-Z0-9]/g, '');
      booking = db.prepare(`
        SELECT b.*, m.label AS machine_label, m.kind AS machine_kind,
               u.username, u.display_name, u.avatar_url, u.block_room, u.dorm_name, u.phone_e164
        FROM laundry_bookings b
        JOIN laundry_machines m ON m.id = b.machine_id
        JOIN users u ON u.id = b.user_id
        WHERE UPPER(b.checkin_code) = ?
        ORDER BY b.created_at DESC
        LIMIT 1
      `).get(lookupCode);
      if (!booking) return reply.code(404).send({ error: 'Onay kodu bulunamadı. Kodu kontrol edip tekrar deneyin.' });
      method = 'MANUAL_CODE';
    }

    if (booking.checked_in_at || ['WASHING', 'DRYING', 'WASH_DONE', 'DONE'].includes(booking.status)) {
      return reply.code(409).send({ code: 'ALREADY_CHECKED_IN', error: 'Bu randevu daha önce onaylanmış/başlatılmış.' });
    }
    if (['CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE', 'NO_SHOW'].includes(booking.status)) {
      return reply.code(409).send({ code: 'BOOKING_CANCELLED', error: `Bu randevu iptal edilmiş (${booking.status}).` });
    }

    const weeklyStatus = getUserWeeklyLaundryStatus(db, booking.user_id, booking.booking_date);
    return reply.send({
      ok: true,
      method,
      booking: {
        id: booking.id,
        bookingDate: booking.booking_date,
        startTime: booking.start_time,
        endTime: booking.end_time,
        kind: booking.kind,
        status: booking.status,
        checkinCode: booking.checkin_code,
        fromWaitlist: Boolean(booking.from_waitlist),
        machineId: booking.machine_id,
        machineLabel: booking.machine_label,
      },
      student: {
        id: booking.user_id,
        username: booking.username,
        displayName: booking.display_name,
        avatarUrl: booking.avatar_url,
        blockRoom: booking.block_room || booking.room_no || '',
        dormName: booking.dorm_name || '',
        phone: booking.phone_e164 || '',
      },
      weeklyStatus,
    });
  });

  fastify.post('/api/v1/laundry/staff/checkin/confirm', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
    const db = getDb();
    const { bookingId, method = 'QR' } = request.body || {};
    if (!bookingId) return reply.code(400).send({ error: 'bookingId zorunludur.' });
    const b = db.prepare(`
      SELECT b.*, m.label AS machine_label
      FROM laundry_bookings b
      JOIN laundry_machines m ON m.id = b.machine_id
      WHERE b.id = ?
    `).get(bookingId);
    if (!b) return reply.code(404).send({ error: 'Randevu bulunamadı.' });
    if (b.checked_in_at) return reply.code(409).send({ error: 'Bu randevu zaten onaylanmış.' });
    if (b.status !== 'BOOKED') return reply.code(409).send({ error: `Bu randevu artık onaylanamaz (durum: ${b.status}).` });

    const now = nowIso();
    const cfg = getLaundryConfig(db);
    const durMin = b.kind === 'DRY' ? cfg.dryMin : cfg.washMin;
    const endsAt = new Date(Date.now() + durMin * 60 * 1000).toISOString();
    const nextStatus = b.kind === 'DRY' ? 'DRYING' : 'WASHING';
    const staffId = (request.staff && request.staff.id) || (request.user && request.user.id) || 'staff';
    db.prepare(`
      UPDATE laundry_bookings
      SET status = ?, checked_in_at = ?, checked_in_by = ?, checkin_method = ?, started_at = ?, ends_at = ?, updated_at = ?
      WHERE id = ?
    `).run(nextStatus, now, staffId, String(method).toUpperCase(), now, endsAt, now, b.id);
    db.prepare("UPDATE laundry_machines SET status = 'RUNNING', user_id = ?, duration_min = ?, started_at = ?, ends_at = ?, notified_done = 0, updated_at = ? WHERE id = ?")
      .run(b.user_id, durMin, now, endsAt, now, b.machine_id);

    await notifyUser(db, {
      userId: b.user_id,
      type: 'LAUNDRY_STARTED',
      groupKey: `lndstartok:${b.id}`,
      title: 'Çamaşır Randevun Onaylandı!',
      body: `${b.machine_label} teslim alındı ve başlatıldı. Bitime 10 dk ve 5 dk kala bildirim alacaksın.`,
      entityType: 'LAUNDRY',
      entityId: b.id,
    }).catch(() => {});

    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true, status: nextStatus, bookingId: b.id });
  });

  fastify.post('/api/v1/laundry/staff/checkin/reject', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
    const db = getDb();
    const { bookingId, reason = 'Başkası adına işlem / kimlik uyuşmazlığı', isProxyFraud = true } = request.body || {};
    if (!bookingId) return reply.code(400).send({ error: 'bookingId zorunludur.' });
    const b = db.prepare(`
      SELECT b.*, m.label AS machine_label, u.username, u.display_name
      FROM laundry_bookings b
      JOIN laundry_machines m ON m.id = b.machine_id
      JOIN users u ON u.id = b.user_id
      WHERE b.id = ?
    `).get(bookingId);
    if (!b) return reply.code(404).send({ error: 'Randevu bulunamadı.' });

    const now = nowIso();
    const staffId = (request.staff && request.staff.id) || (request.user && request.user.id) || 'staff';
    const staffName = (request.staff && request.staff.display_name) || (request.user && request.user.display_name) || 'Görevli';

    db.prepare("UPDATE laundry_bookings SET status = 'CANCELLED_BY_STAFF', rejection_reason = ?, updated_at = ? WHERE id = ?")
      .run(String(reason).slice(0, 200), now, b.id);

    if (isProxyFraud) {
      setWeeklyPenalty(db, b.user_id, b.booking_date, 'BLOCKED_WEEK', reason);
      db.prepare('INSERT INTO laundry_abuse_logs (id, booking_id, user_id, staff_id, staff_name, reason, device_fingerprint, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)')
        .run(generateId('lab'), b.id, b.user_id, staffId, staffName, String(reason).slice(0, 200), b.device_fingerprint || '', now);

      await notifyUser(db, {
        userId: b.user_id,
        type: 'LAUNDRY_PROXY_REJECTED',
        groupKey: `lndfraud:${b.id}`,
        title: 'Çamaşır Randevun Usulsüzlük Nedeniyle Reddedildi',
        body: `Görevli kimlik doğrulaması başarısız oldu (${reason}). Haftalık hakkın kapatıldı ve İdare'ye bildirildi.`,
        entityType: 'LAUNDRY',
        entityId: b.id,
      }).catch(() => {});

      emitToAdmins({
        type: 'LAUNDRY_ABUSE_ALERT',
        bookingId: b.id,
        username: b.username,
        reason,
      });
    }

    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true, rejected: true, isProxyFraud: Boolean(isProxyFraud) });
  });

  fastify.get('/api/v1/laundry/staff/abuse-logs', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const rows = db.prepare(`
      SELECT l.*, u.username, u.display_name, u.block_room
      FROM laundry_abuse_logs l
      LEFT JOIN users u ON u.id = l.user_id
      ORDER BY l.created_at DESC
      LIMIT 50
    `).all();
    return reply.send({ items: rows });
  });

  // === 3. ÇAMAŞIRHANE GÖREVLİSİ WEB PANELİ API'LERİ ===
  fastify.post('/api/v1/laundry/staff/login', { config: { rateLimit: { max: config.nodeEnv === 'test' ? 1000 : 15, timeWindow: '5 minutes' } } }, async (request, reply) => {
    const { username, password } = request.body || {};
    if (!username || !password) return reply.code(400).send({ error: 'Kullanıcı adı ve şifre zorunludur.' });
    const db = getDb();

    const st = db.prepare('SELECT * FROM laundry_staff WHERE LOWER(username) = LOWER(?) AND is_active = 1').get(String(username).trim());
    if (st && verifyPassword(password, st.password_hash)) {
      const token = jwt.sign({ sub: st.id, typ: 'LAUNDRY_STAFF', type: 'LAUNDRY_STAFF', username: st.username }, config.jwtAccessSecret, { expiresIn: '7d' });
      return reply.send({
        token,
        accessToken: token,
        staff: { id: st.id, username: st.username, displayName: st.display_name, isOnDuty: st.is_on_duty === 1 },
      });
    }

    const u = db.prepare("SELECT id, username, display_name, password_hash, role, staff_role, status FROM users WHERE LOWER(username) = LOWER(?) AND status = 'ACTIVE'").get(String(username).trim());
    if (u && (u.role !== 'STUDENT' || u.staff_role === 'LAUNDRY_STAFF' || u.staff_role === 'DORM_OFFICER') && verifyPassword(password, u.password_hash)) {
      const token = jwt.sign({ sub: u.id, role: u.role, username: u.username }, config.jwtAccessSecret, { expiresIn: '7d' });
      const isRealAdmin = ['SUPER_ADMIN', 'MODERATOR'].includes(u.role);
      return reply.send({
        token,
        accessToken: token,
        staff: { id: u.id, username: u.username, displayName: u.display_name, isOnDuty: true, isAdmin: isRealAdmin, isReadOnly: !isRealAdmin && u.staff_role === 'DORM_OFFICER' },
      });
    }

    return reply.code(401).send({ error: 'Görevli kullanıcı adı veya şifre hatalı.' });
  });

  fastify.post('/api/v1/laundry/staff/shift', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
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
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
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
        WHERE b.booking_date = ? AND b.status NOT IN ('CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE')
        ORDER BY b.start_time ASC, m.machine_no ASC
      `)
      .all(dateKey);
    const calDow = new Date(`${dateKey}T12:00:00Z`).getUTCDay();
    const slots = getActiveLaundryPeriods(db, cfg, Number.isNaN(calDow) ? null : calDow);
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

  fastify.post('/api/v1/laundry/staff/bookings/:bookingId/status', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
    const { status } = request.body || {};
    const valid = ['WASHING', 'WASH_DONE', 'DRYING', 'DONE', 'COMPLETED', 'NO_SHOW', 'CANCELLED'];
    if (!valid.includes(status)) return reply.code(400).send({ error: 'Geçersiz randevu durumu.' });

    const db = getDb();
    const b = db
      .prepare('SELECT b.*, m.label AS machine_label FROM laundry_bookings b JOIN laundry_machines m ON m.id = b.machine_id WHERE b.id = ?')
      .get(request.params.bookingId);
    if (!b) return reply.code(404).send({ error: 'Randevu bulunamadı.' });
    const terminalCancelled = ['CANCELLED', 'CANCELLED_BY_STAFF', 'CANCELLED_MAINTENANCE', 'NO_SHOW'];
    if (terminalCancelled.includes(b.status) && ['WASHING', 'DRYING', 'WASH_DONE', 'DONE'].includes(status)) {
      return reply.code(409).send({ error: 'İptal edilmiş veya gelinmemiş randevu yeniden aktif edilemez.' });
    }

    const now = nowIso();
    try {
      db.prepare('UPDATE laundry_bookings SET status = ?, handled_by_staff = ?, updated_at = ? WHERE id = ?')
        .run(status, request.staff.display_name, now, b.id);
    } catch {
      return reply.code(409).send({ error: 'Bu makine ve saat diliminde başka bir aktif randevu bulunuyor.' });
    }
    if (status === 'WASHING' || status === 'DRYING') {
      const cfg = getLaundryConfig(db);
      const durMin = status === 'DRYING' ? cfg.dryMin : cfg.washMin;
      const endsAt = b.ends_at || new Date(Date.now() + durMin * 60 * 1000).toISOString();
      db.prepare("UPDATE laundry_machines SET status = 'RUNNING', user_id = ?, duration_min = ?, started_at = COALESCE(started_at, ?), ends_at = ?, notified_done = 0, updated_at = ? WHERE id = ?")
        .run(b.user_id, durMin, now, endsAt, now, b.machine_id);
    } else if (status === 'WASH_DONE' || status === 'DONE') {
      db.prepare("UPDATE laundry_machines SET status = 'DONE', updated_at = ? WHERE id = ?").run(now, b.machine_id);
    } else if (['COMPLETED', 'NO_SHOW', 'CANCELLED'].includes(status)) {
      db.prepare("UPDATE laundry_machines SET status = 'FREE', user_id = NULL, duration_min = 0, started_at = NULL, ends_at = NULL, notified_done = 0, updated_at = ? WHERE id = ?").run(now, b.machine_id);
    }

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
      await notifyWaitlistForSlot(db, {
        machineId: b.machine_id,
        machineLabel: b.machine_label || '',
        bookingDate: b.booking_date,
        startTime: b.start_time,
        endTime: b.end_time,
        kind: b.kind,
      });
    }
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true, status });
  });

  fastify.post('/api/v1/laundry/staff/bookings/:bookingId/nudge', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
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

  fastify.post('/api/v1/laundry/staff/quota-reset', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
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
    const actor = (request.staff && request.staff.username) || (request.user && request.user.username) || 'staff';
    db.prepare(`
      INSERT INTO laundry_quota_resets (id, user_id, week_key, reset_by, reason, created_at)
      VALUES (?, ?, ?, ?, ?, ?)
    `).run(resetId, target.id, bounds.weekKey, actor, String(reason || '').trim().slice(0, 200), now);
    db.prepare('DELETE FROM laundry_weekly_penalties WHERE user_id = ? AND week_key = ?').run(target.id, bounds.weekKey);

    await notifyUser(db, {
      userId: target.id,
      type: 'LAUNDRY_QUOTA_RESET',
      groupKey: `laundry_reset:${resetId}`,
      title: 'Çamaşırhane Hakkın Yenilendi',
      body: 'Çamaşırhane görevlisi bu haftaki randevu hakkını sıfırladı. Yeni randevu alabilirsin.',
      entityType: 'LAUNDRY',
      entityId: resetId,
    });
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({
      ok: true,
      resetId,
      userId: target.id,
      username: target.username,
      weekKey: bounds.weekKey,
      weeklyQuotaStatus: getUserWeeklyLaundryStatus(db, target.id),
    });
  });

  // === 3A. ÇAMAŞIR & KURUTMA MAKİNESİ YÖNETİMİ (EKLEME / DÜZENLEME / GÜVENLİ SİLME) ===
  fastify.get('/api/v1/laundry/staff/machines', { preHandler: [verifyLaundryStaffOrAdmin] }, async (request, reply) => {
    const db = getDb();
    const today = getTurkeyDateKey();
    const machines = db
      .prepare('SELECT id, machine_no, kind, label, status, is_out_of_order, updated_at FROM laundry_machines ORDER BY kind DESC, machine_no ASC')
      .all();
    const countStmt = db.prepare(
      "SELECT COUNT(*) AS c FROM laundry_bookings WHERE machine_id = ? AND booking_date >= ? AND status IN ('BOOKED','WASHING','DRYING')"
    );
    return reply.send({
      items: machines.map((m) => ({
        ...m,
        isOutOfOrder: Boolean(m.is_out_of_order),
        activeBookingsCount: countStmt.get(m.id, today)?.c || 0,
      })),
    });
  });

  fastify.post('/api/v1/laundry/staff/machines', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
    const db = getDb();
    const { kind = 'WASHER', label = '', machineNo, isOutOfOrder = false } = request.body || {};
    const cleanKind = String(kind).toUpperCase() === 'DRYER' ? 'DRYER' : 'WASHER';
    const existingRows = db.prepare('SELECT machine_no, label FROM laundry_machines WHERE kind = ?').all(cleanKind);
    let maxNo = 0;
    for (const r of existingRows) {
      if (Number(r.machine_no) > maxNo) maxNo = Number(r.machine_no);
      const m = String(r.label || '').match(/(\d+)\s*$/);
      if (m && Number(m[1]) > maxNo) maxNo = Number(m[1]);
    }
    const finalNo = Number.isInteger(Number(machineNo)) && Number(machineNo) > 0 ? Number(machineNo) : maxNo + 1;
    const defaultLabel = cleanKind === 'DRYER' ? `Kurutma Makinesi ${finalNo}` : `Çamaşır Makinesi ${finalNo}`;
    const cleanLabel = String(label || '').trim().slice(0, 60) || defaultLabel;
    const id = generateId(cleanKind === 'DRYER' ? 'dry' : 'wsh');
    const now = nowIso();
    db.prepare(`
      INSERT INTO laundry_machines (id, machine_no, kind, label, status, is_out_of_order, updated_at)
      VALUES (?, ?, ?, ?, 'FREE', ?, ?)
    `).run(id, finalNo, cleanKind, cleanLabel, isOutOfOrder ? 1 : 0, now);

    emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY', machineId: id });
    emitToAll({ type: 'LAUNDRY_MACHINES_UPDATED', machineId: id });
    return reply.code(201).send({
      ok: true,
      item: { id, machine_no: finalNo, kind: cleanKind, label: cleanLabel, status: 'FREE', is_out_of_order: isOutOfOrder ? 1 : 0, isOutOfOrder: Boolean(isOutOfOrder), activeBookingsCount: 0 },
    });
  });

  fastify.patch('/api/v1/laundry/staff/machines/:machineId', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
    const db = getDb();
    const m = db.prepare('SELECT * FROM laundry_machines WHERE id = ?').get(request.params.machineId);
    if (!m) return reply.code(404).send({ error: 'Makine bulunamadı.' });
    const b = request.body || {};
    const cleanKind = b.kind !== undefined ? (String(b.kind).toUpperCase() === 'DRYER' ? 'DRYER' : 'WASHER') : m.kind;
    const cleanLabel = b.label !== undefined ? (String(b.label).trim().slice(0, 60) || m.label) : m.label;
    const nextOut = b.isOutOfOrder !== undefined ? (b.isOutOfOrder ? 1 : 0) : m.is_out_of_order;
    const force = Boolean(b.force) || request.query?.force === 'true';

    let refundedCount = 0;
    if (nextOut === 1 && m.is_out_of_order === 0) {
      const affected = db
        .prepare("SELECT id, user_id, booking_date, start_time FROM laundry_bookings WHERE machine_id = ? AND booking_date >= ? AND status IN ('BOOKED','WASHING','DRYING')")
        .all(m.id, getTurkeyDateKey());
      if (affected.length > 0 && !force) {
        return reply.code(409).send({
          code: 'HAS_ACTIVE_BOOKINGS',
          activeCount: affected.length,
          bookings: affected,
          error: `${m.label} makinesinde ${affected.length} aktif öğrenci randevusu var. Bakıma alırsanız randevular iptal edilip öğrencilerin haftalık hakkı otomatik iade edilecektir.`,
        });
      }
      const now = nowIso();
      for (const a of affected) {
        db.prepare("UPDATE laundry_bookings SET status = 'CANCELLED_MAINTENANCE', updated_at = ? WHERE id = ?").run(now, a.id);
        db.prepare("UPDATE laundry_bookings SET status = 'CANCELLED_MAINTENANCE', updated_at = ? WHERE linked_booking_id = ? AND status = 'BOOKED'").run(now, a.id);
        refundedCount += 1;
        await notifyUser(db, {
          userId: a.user_id,
          type: 'LAUNDRY_FAULT',
          groupKey: `lndflt:${a.id}`,
          title: 'Makine Bakıma Alındı — Hakkın İade Edildi',
          body: `${a.booking_date} ${a.start_time} randevunuzdaki ${cleanLabel} bakıma alındı. Haftalık randevu hakkınız otomatik iade edildi, yeni saat seçebilirsiniz.`,
          entityType: 'LAUNDRY',
          entityId: a.id,
        }).catch(() => {});
      }
    }

    db.prepare('UPDATE laundry_machines SET kind = ?, label = ?, is_out_of_order = ?, updated_at = ? WHERE id = ?')
      .run(cleanKind, cleanLabel, nextOut, nowIso(), m.id);
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', machineId: m.id, ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY', machineId: m.id });
    emitToAll({ type: 'LAUNDRY_MACHINES_UPDATED', machineId: m.id });
    return reply.send({ ok: true, id: m.id, kind: cleanKind, label: cleanLabel, isOutOfOrder: Boolean(nextOut), refundedCount });
  });

  fastify.delete('/api/v1/laundry/staff/machines/:machineId', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
    const db = getDb();
    const m = db.prepare('SELECT * FROM laundry_machines WHERE id = ?').get(request.params.machineId);
    if (!m) return reply.code(404).send({ error: 'Makine bulunamadı.' });
    const force = request.query?.force === 'true' || Boolean(request.body && request.body.force);
    const affected = db
      .prepare("SELECT id, user_id, booking_date, start_time FROM laundry_bookings WHERE machine_id = ? AND booking_date >= ? AND status IN ('BOOKED','WASHING','DRYING')")
      .all(m.id, getTurkeyDateKey());

    if (affected.length > 0 && !force) {
      return reply.code(409).send({
        code: 'HAS_ACTIVE_BOOKINGS',
        activeCount: affected.length,
        bookings: affected,
        error: `${m.label} makinesinde ${affected.length} aktif öğrenci randevusu bulunuyor. Silmeyi onaylarsanız randevular iptal edilip haftalık hakları otomatik iade edilecektir.`,
      });
    }

    const now = nowIso();
    for (const a of affected) {
      db.prepare("UPDATE laundry_bookings SET status = 'CANCELLED', updated_at = ? WHERE id = ?").run(now, a.id);
      await notifyUser(db, {
        userId: a.user_id,
        type: 'LAUNDRY_MACHINE_REMOVED',
        groupKey: `lndrm:${a.id}`,
        title: 'Çamaşır Randevusu İptal — Hakkın İade Edildi',
        body: `${a.booking_date} ${a.start_time} için atanan ${m.label} sistemden çıkarıldı. Haftalık 1 randevu hakkınız otomatik iade edildi, yeni randevu alabilirsiniz.`,
        entityType: 'LAUNDRY',
        entityId: a.id,
      }).catch(() => {});
    }

    db.prepare('DELETE FROM laundry_machines WHERE id = ?').run(m.id);
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', machineId: m.id, ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY', machineId: m.id });
    emitToAll({ type: 'LAUNDRY_MACHINES_UPDATED', machineId: m.id });
    return reply.send({ ok: true, id: m.id, cancelledBookings: affected.length, refundedCount: affected.length });
  });

  fastify.patch('/api/v1/laundry/staff/machines/:machineId/fault', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
    const { isOutOfOrder = true, force = true } = request.body || {};
    const db = getDb();
    const m = db.prepare('SELECT id, label FROM laundry_machines WHERE id = ?').get(request.params.machineId);
    if (!m) return reply.code(404).send({ error: 'Makine bulunamadı.' });
    const now = nowIso();
    let refundedCount = 0;

    if (isOutOfOrder) {
      const affected = db
        .prepare("SELECT id, user_id, booking_date, start_time FROM laundry_bookings WHERE machine_id = ? AND booking_date >= ? AND status IN ('BOOKED','WASHING','DRYING')")
        .all(m.id, getTurkeyDateKey());
      if (affected.length > 0 && !force) {
        return reply.code(409).send({
          code: 'HAS_ACTIVE_BOOKINGS',
          activeCount: affected.length,
          error: `${m.label} makinesinde ${affected.length} aktif randevu var.`,
        });
      }
      for (const a of affected) {
        db.prepare("UPDATE laundry_bookings SET status = 'CANCELLED', updated_at = ? WHERE id = ?").run(now, a.id);
        refundedCount += 1;
        await notifyUser(db, {
          userId: a.user_id,
          type: 'LAUNDRY_FAULT',
          groupKey: `lndflt:${a.id}`,
          title: 'Makine Arızası — Hakkın İade Edildi',
          body: `${a.booking_date} ${a.start_time} için atanan ${m.label} bakıma alındı. Haftalık randevu hakkınız otomatik iade edildi, yeni saat seçebilirsiniz.`,
          entityType: 'LAUNDRY',
          entityId: a.id,
        }).catch(() => {});
      }
    }

    db.prepare('UPDATE laundry_machines SET is_out_of_order = ?, updated_at = ? WHERE id = ?')
      .run(isOutOfOrder ? 1 : 0, now, m.id);
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', machineId: m.id, ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY', machineId: m.id });
    emitToAll({ type: 'LAUNDRY_MACHINES_UPDATED', machineId: m.id });
    return reply.send({ ok: true, isOutOfOrder: Boolean(isOutOfOrder), refundedCount });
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

  fastify.post('/api/v1/laundry/staff/periods/copy-day', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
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
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({ ok: true, copiedDays: targets.length, copiedCount: srcRows.length });
  });

  fastify.post('/api/v1/laundry/staff/periods', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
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

    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.code(201).send({
      ok: true,
      item: { id, label: cleanLabel, start_time: st, end_time: et, day_of_week: dow, is_active: activeInt, sort_order: finalSort },
    });
  });

  fastify.patch('/api/v1/laundry/staff/periods/:periodId', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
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
    const dow = body.dayOfWeek !== undefined
      ? (Number.isInteger(Number(body.dayOfWeek)) && Number(body.dayOfWeek) >= 0 && Number(body.dayOfWeek) <= 6 ? Number(body.dayOfWeek) : -1)
      : (existing.day_of_week ?? -1);
    if (activeInt === 1) {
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
      SET label = ?, start_time = ?, end_time = ?, day_of_week = ?, is_active = ?, sort_order = ?, updated_at = ?
      WHERE id = ?
    `).run(cleanLabel, st, et, dow, activeInt, finalSort, now, existing.id);

    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
    return reply.send({
      ok: true,
      item: { id: existing.id, label: cleanLabel, start_time: st, end_time: et, day_of_week: dow, is_active: activeInt, sort_order: finalSort },
    });
  });

  fastify.delete('/api/v1/laundry/staff/periods/:periodId', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
    const db = getDb();
    const existing = db.prepare('SELECT id FROM laundry_periods WHERE id = ?').get(request.params.periodId);
    if (!existing) return reply.code(404).send({ error: 'Periyot bulunamadı.' });
    db.prepare('DELETE FROM laundry_periods WHERE id = ?').run(existing.id);
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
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

  fastify.post('/api/v1/laundry/staff/lost-items', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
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
      const saved = await processAndSaveImage({ buffer: photoBuf, category: 'laundry_lost', db, maxDimOverride: 900, qualityOverride: 72 });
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

    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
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

  fastify.patch('/api/v1/laundry/staff/lost-items/:itemId/deliver', { preHandler: [verifyLaundryStaffMutation] }, async (request, reply) => {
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
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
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

  fastify.patch('/api/v1/admin/laundry/staff/:staffId', { preHandler: [verifyDormManagement] }, async (request, reply) => {
    if (!isDormManager(request.user)) return reply.code(403).send({ error: 'Bu işlem için yönetici yetkisi gerekir.' });
    const db = getDb();
    const existing = db.prepare('SELECT id, username, display_name, is_active, is_on_duty FROM laundry_staff WHERE id = ?').get(request.params.staffId);
    if (!existing) return reply.code(404).send({ error: 'Çamaşırhane görevlisi bulunamadı.' });
    const body = request.body || {};
    const rawActive = body.isActive !== undefined ? body.isActive : (body.is_active !== undefined ? body.is_active : body.active);
    const nextActive = rawActive !== undefined ? (rawActive === true || rawActive === 1 || rawActive === '1' || rawActive === 'true' ? 1 : 0) : existing.is_active;
    const nextDuty = nextActive === 0 ? 0 : existing.is_on_duty;
    const nextName = (body.displayName || body.display_name) ? String(body.displayName || body.display_name).trim().slice(0, 60) : existing.display_name;
    if (body.password !== undefined && String(body.password).trim().length > 0) {
      if (String(body.password).trim().length < 6) {
        return reply.code(400).send({ error: 'Yeni şifre en az 6 karakter olmalıdır.' });
      }
      db.prepare('UPDATE laundry_staff SET display_name = ?, is_active = ?, is_on_duty = ?, password_hash = ? WHERE id = ?')
        .run(nextName, nextActive, nextDuty, hashPassword(String(body.password).trim()), existing.id);
    } else {
      db.prepare('UPDATE laundry_staff SET display_name = ?, is_active = ?, is_on_duty = ? WHERE id = ?')
        .run(nextName, nextActive, nextDuty, existing.id);
    }
    return reply.send({ ok: true, id: existing.id, displayName: nextName, isActive: Boolean(nextActive), is_active: nextActive });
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
    emitToAll({ type: 'laundry:state_changed', section: 'LAUNDRY', ts: nowIso() }); emitToAll({ type: 'V3_UPDATED', section: 'LAUNDRY' });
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

    const { parseBlockAndFloor, resolveFloorRepsForLocation } = require('../services/rolesAndBuilding');
    const loc = parseBlockAndFloor(roomNo, fields.blockCode || fields.block || '', fields.floorNumber ?? fields.floor ?? null);
    const matchedReps = resolveFloorRepsForLocation(db, loc);
    const repIds = matchedReps.map((r) => r.userId);

    const id = generateId('tkt');
    const now = nowIso();
    db.prepare(`
      INSERT INTO maintenance_tickets (
        id, user_id, room_no, block_code, floor_number, assigned_rep_ids_json,
        category, title, description, photo_url, photo_path, status, created_at, updated_at
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'NEW', ?, ?)
    `).run(
      id, request.user.id, roomNo, loc.blockCode || '', loc.floorNumber,
      JSON.stringify(repIds), category, title, description, photoUrl, photoPath, now, now
    );

    const locLabel = [loc.blockCode ? `${loc.blockCode} Blok` : '', loc.floorNumber !== null ? `${loc.floorNumber}. Kat` : '', `Oda ${roomNo}`].filter(Boolean).join(' · ');
    emitToAdmins({ type: 'ADMIN_QUEUE_UPDATED', entityType: 'TICKET', entityId: id });
    await notifyAdmins(db, {
      title: `Yeni Arıza (${locLabel})`,
      body: `${category}: ${title}`,
      entityType: 'TICKET',
      entityId: id,
    }).catch(() => {});

    // 1) İlgili Kat & Blok Sorumlularına otomatik yönlendir
    for (const rep of matchedReps) {
      await notifyUser(db, {
        userId: rep.userId,
        type: 'FLOOR_TICKET_NEW',
        groupKey: `ftkt:${id}`,
        title: `Bölgenizde Yeni Arıza (${locLabel})`,
        body: `${category}: ${title}`,
        entityType: 'TICKET',
        entityId: id,
      }).catch(() => {});
    }

    // 2) Aktif Teknik Bakım Ekibine otomatik yönlendir
    const techUsers = db.prepare("SELECT id FROM users WHERE status = 'ACTIVE' AND staff_role IN ('technical_staff', 'TECH_STAFF')").all();
    for (const tu of techUsers) {
      await notifyUser(db, {
        userId: tu.id,
        type: 'TECH_TICKET_NEW',
        groupKey: `ttkt:${id}`,
        title: `Yeni Teknik Bakım Kaydı (${locLabel})`,
        body: `${category}: ${title}`,
        entityType: 'TICKET',
        entityId: id,
      }).catch(() => {});
    }

    return reply.code(201).send({
      ok: true,
      id,
      photoUrl,
      status: 'NEW',
      blockCode: loc.blockCode,
      floorNumber: loc.floorNumber,
      routedFloorReps: matchedReps,
      routedTechCount: techUsers.length,
    });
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
        ORDER BY CASE t.status WHEN 'NEW' THEN 0 WHEN 'OPEN' THEN 0 WHEN 'REVIEWING' THEN 1 WHEN 'IN_PROGRESS' THEN 2 WHEN 'WAITING_PARTS' THEN 3 ELSE 4 END, t.created_at DESC
        LIMIT 100
      `)
      .all(...(status ? [status] : []));
    return reply.send({ items });
  });

  fastify.patch('/api/v1/admin/tickets/:ticketId', { preHandler: [verifyDormManagement] }, async (request, reply) => {
    const { VALID_TICKET_STATUSES, TICKET_STATUS_LABELS } = require('../services/rolesAndBuilding');
    const { status, adminNote = '' } = request.body || {};
    if (!VALID_TICKET_STATUSES.includes(status)) {
      return reply.code(400).send({ error: 'Geçersiz arıza durumu.' });
    }
    const db = getDb();
    const t = db.prepare('SELECT * FROM maintenance_tickets WHERE id = ?').get(request.params.ticketId);
    if (!t) return reply.code(404).send({ error: 'Arıza kaydı bulunamadı.' });

    db.prepare('UPDATE maintenance_tickets SET status = ?, admin_note = ?, handled_by = ?, updated_at = ? WHERE id = ?')
      .run(status, String(adminNote).slice(0, 300), request.user.display_name || request.user.username, nowIso(), t.id);

    const statusTr = TICKET_STATUS_LABELS[status] || status;
    await notifyAdmins(db, {
      title: `Arıza Güncellendi (${statusTr})`,
      body: `Oda ${t.room_no} — ${t.title}${adminNote ? ` (${adminNote})` : ''}`,
      entityType: 'TICKET',
      entityId: t.id,
    }).catch(() => {});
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
    if (!['NEW', 'READ', 'REPLIED', 'CLOSED'].includes(String(status))) {
      return reply.code(400).send({ error: 'Geçersiz talep durumu.' });
    }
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
    const openTickets = db.prepare("SELECT COUNT(*) AS c FROM maintenance_tickets WHERE status IN ('NEW','OPEN','REVIEWING','IN_PROGRESS','WAITING_PARTS')").get().c;
    const newFeedback = db.prepare("SELECT COUNT(*) AS c FROM management_feedback WHERE status = 'NEW'").get().c;
    const todayLaundry = db.prepare("SELECT COUNT(*) AS c FROM laundry_bookings WHERE booking_date = ? AND status NOT IN ('CANCELLED','CANCELLED_BY_STAFF','CANCELLED_MAINTENANCE')").get(today).c;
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
