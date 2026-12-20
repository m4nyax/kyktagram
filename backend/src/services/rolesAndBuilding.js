const { generateId } = require('../utils/crypto');
const { nowIso } = require('../utils/time');

const ALLOWED_STAFF_ROLES = [
  'DORM_OFFICER',
  'DORM_ADMIN',
  'FLOOR_REP',
  'technical_staff',
  'TECH_STAFF',
  'kitchen_staff',
  'LAUNDRY_STAFF',
];

const REJECTED_STAFF_ROLES = [
  'SECURITY',
  'GUARD',
  'DUTY_OFFICER',
  'NOBETCI_MEMUR',
  'BETA_TESTER',
];

const TICKET_STATUS_LABELS = {
  OPEN: 'Yeni',
  NEW: 'Yeni',
  REVIEWING: 'İnceleniyor',
  IN_PROGRESS: 'İşlemde',
  WAITING_PARTS: 'Parça Bekliyor',
  RESOLVED: 'Çözüldü',
  REJECTED: 'Reddedildi',
};

const VALID_TICKET_STATUSES = Object.keys(TICKET_STATUS_LABELS);

function normalizeStaffRole(user) {
  if (!user) return 'STUDENT';
  if (user.role === 'SUPER_ADMIN') return 'SUPER_ADMIN';
  if (user.role === 'MODERATOR') return 'MODERATOR';
  const sr = String(user.staff_role || user.staffRole || '').trim();
  if (!sr) return 'STUDENT';
  if (sr === 'TECH_STAFF' || sr === 'technical_staff') return 'technical_staff';
  if (sr === 'kitchen_staff' || sr === 'KITCHEN_STAFF') return 'kitchen_staff';
  if (sr === 'FLOOR_REP') return 'FLOOR_REP';
  if (sr === 'DORM_OFFICER' || sr === 'DORM_ADMIN') return 'DORM_OFFICER';
  if (sr === 'LAUNDRY_STAFF' || sr === 'LAUNDRY') return 'LAUNDRY_STAFF';
  return 'STUDENT';
}

function isDormManager(user) {
  const r = normalizeStaffRole(user);
  return r === 'SUPER_ADMIN' || r === 'MODERATOR' || r === 'DORM_OFFICER';
}

function isTechStaff(user) {
  return normalizeStaffRole(user) === 'technical_staff';
}

function isFloorRep(user) {
  return normalizeStaffRole(user) === 'FLOOR_REP';
}

function isKitchenStaff(user) {
  return normalizeStaffRole(user) === 'kitchen_staff';
}

function isPersonnelAllowed(user) {
  const r = normalizeStaffRole(user);
  return ['SUPER_ADMIN', 'MODERATOR', 'DORM_OFFICER', 'FLOOR_REP', 'technical_staff', 'kitchen_staff', 'LAUNDRY_STAFF'].includes(r);
}

function parseBlockAndFloor(roomNo = '', explicitBlock = '', explicitFloor = null) {
  let block = String(explicitBlock || '').trim().toUpperCase();
  let floor = explicitFloor !== null && explicitFloor !== undefined && String(explicitFloor).trim() !== ''
    ? Number(explicitFloor)
    : null;
  if (Number.isNaN(floor)) floor = null;

  const cleanRoom = String(roomNo || '').trim().toUpperCase();
  if (!block && cleanRoom) {
    const mBlock = cleanRoom.match(/^([A-ZÇĞİÖŞÜ]{1,3})\s*[-/\s]?/);
    if (mBlock) block = mBlock[1];
  }
  if (floor === null && cleanRoom) {
    // Örn: B-204 -> 2. kat, A-012 -> 0. kat, C-305 -> 3. kat, "Kat 1" -> 1
    const mKat = cleanRoom.match(/KAT\s*(\d+)/);
    if (mKat) {
      floor = Number(mKat[1]);
    } else {
      const mNum = cleanRoom.match(/(\d{3,4})/);
      if (mNum) {
        const digits = mNum[1];
        floor = digits.length === 3 ? Number(digits[0]) : Number(digits.slice(0, 1));
      }
    }
  }
  return { blockCode: block, floorNumber: floor };
}

function safeJsonArray(raw) {
  try {
    const arr = JSON.parse(raw || '[]');
    return Array.isArray(arr) ? arr : [];
  } catch {
    return [];
  }
}

function getBuildingConfig(db) {
  const blocks = db
    .prepare('SELECT id, code, label, sort_order, is_active FROM dorm_blocks WHERE is_active = 1 ORDER BY sort_order ASC, code ASC')
    .all();
  const floors = db
    .prepare('SELECT id, floor_number, label, sort_order, is_active FROM dorm_floors WHERE is_active = 1 ORDER BY sort_order ASC, floor_number ASC')
    .all();
  const rawAssignments = db
    .prepare(`
      SELECT a.id, a.user_id, a.floor_numbers_json, a.block_codes_json, a.label, a.is_active, a.updated_at,
             u.username, u.display_name, u.staff_role, u.status
      FROM floor_rep_assignments a
      JOIN users u ON u.id = a.user_id
      ORDER BY a.created_at ASC
    `)
    .all();

  const assignments = rawAssignments.map((a) => ({
    id: a.id,
    userId: a.user_id,
    username: a.username,
    displayName: a.display_name,
    staffRole: a.staff_role,
    userStatus: a.status,
    floors: safeJsonArray(a.floor_numbers_json).map(Number).filter((n) => !Number.isNaN(n)),
    blocks: safeJsonArray(a.block_codes_json).map((b) => String(b).toUpperCase()),
    label: a.label || '',
    isActive: Boolean(a.is_active),
    updatedAt: a.updated_at,
  }));

  return {
    blocks,
    floors,
    assignments,
    defaultPolicyHint: 'Varsayılan şema: A, B, C, D blokları ve 0-3 katları (kat başına 2 sorumlu: A+B ve C+D). Tüm blok, kat ve atamalar dinamik olarak yönetilebilir.',
  };
}

function getAssignmentsForUser(db, userId) {
  const rows = db
    .prepare('SELECT id, floor_numbers_json, block_codes_json, label, is_active FROM floor_rep_assignments WHERE user_id = ? AND is_active = 1')
    .all(userId);
  return rows.map((r) => ({
    id: r.id,
    floors: safeJsonArray(r.floor_numbers_json).map(Number).filter((n) => !Number.isNaN(n)),
    blocks: safeJsonArray(r.block_codes_json).map((b) => String(b).toUpperCase()),
    label: r.label || '',
  }));
}

function resolveFloorRepsForLocation(db, { blockCode = '', floorNumber = null }) {
  const cleanBlock = String(blockCode || '').trim().toUpperCase();
  const cleanFloor = floorNumber !== null && floorNumber !== undefined && !Number.isNaN(Number(floorNumber))
    ? Number(floorNumber)
    : null;

  const rows = db
    .prepare(`
      SELECT a.user_id, a.floor_numbers_json, a.block_codes_json, u.username, u.display_name
      FROM floor_rep_assignments a
      JOIN users u ON u.id = a.user_id
      WHERE a.is_active = 1 AND u.status = 'ACTIVE'
    `)
    .all();

  const matched = [];
  const seen = new Set();
  for (const r of rows) {
    const floors = safeJsonArray(r.floor_numbers_json).map(Number).filter((n) => !Number.isNaN(n));
    const blocks = safeJsonArray(r.block_codes_json).map((b) => String(b).toUpperCase());

    const floorMatch = cleanFloor === null ? floors.length === 0 : (floors.length === 0 || floors.includes(cleanFloor));
    const blockMatch = !cleanBlock ? blocks.length === 0 : (blocks.length === 0 || blocks.includes(cleanBlock));

    if (floorMatch && blockMatch && !seen.has(r.user_id)) {
      seen.add(r.user_id);
      matched.push({ userId: r.user_id, username: r.username, displayName: r.display_name });
    }
  }
  return matched;
}

function ticketMatchesRepScope(ticket, assignments) {
  if (!assignments || assignments.length === 0) return false;
  const parsed = parseBlockAndFloor(ticket.room_no || '', ticket.block_code || '', ticket.floor_number);
  for (const a of assignments) {
    const floorOk = a.floors.length === 0 || (parsed.floorNumber !== null && a.floors.includes(parsed.floorNumber));
    const blockOk = a.blocks.length === 0 || (parsed.blockCode && a.blocks.includes(parsed.blockCode));
    if (floorOk && blockOk) return true;
  }
  return false;
}

function ensureBuildingDefaults(db) {
  const now = nowIso();
  const blockCount = db.prepare('SELECT COUNT(*) AS c FROM dorm_blocks').get().c;
  if (blockCount === 0) {
    const defaults = [
      ['A', 'A Blok', 0],
      ['B', 'B Blok', 1],
      ['C', 'C Blok', 2],
      ['D', 'D Blok', 3],
    ];
    const stmt = db.prepare('INSERT OR IGNORE INTO dorm_blocks (id, code, label, sort_order, is_active, created_at) VALUES (?, ?, ?, ?, 1, ?)');
    for (const [code, label, order] of defaults) {
      stmt.run(generateId('blk'), code, label, order, now);
    }
  }

  const floorCount = db.prepare('SELECT COUNT(*) AS c FROM dorm_floors').get().c;
  if (floorCount === 0) {
    const defaults = [
      [0, '0. Kat (Zemin)', 0],
      [1, '1. Kat', 1],
      [2, '2. Kat', 2],
      [3, '3. Kat', 3],
    ];
    const stmt = db.prepare('INSERT OR IGNORE INTO dorm_floors (id, floor_number, label, sort_order, is_active, created_at) VALUES (?, ?, ?, ?, 1, ?)');
    for (const [num, label, order] of defaults) {
      stmt.run(generateId('flr'), num, label, order, now);
    }
  }
}

module.exports = {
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
  parseBlockAndFloor,
  getBuildingConfig,
  getAssignmentsForUser,
  resolveFloorRepsForLocation,
  ticketMatchesRepScope,
  ensureBuildingDefaults,
};
