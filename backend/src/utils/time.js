// Türkiye saati (UTC+3) sabit ofset yardımcıları
const TR_OFFSET_MS = 3 * 60 * 60 * 1000;

function nowIso() {
  return new Date().toISOString();
}

function getTurkeyDateKey(date = new Date()) {
  const tr = new Date(date.getTime() + TR_OFFSET_MS);
  const y = tr.getUTCFullYear();
  const m = String(tr.getUTCMonth() + 1).padStart(2, '0');
  const d = String(tr.getUTCDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function addHoursIso(hours, from = new Date()) {
  return new Date(from.getTime() + hours * 3600 * 1000).toISOString();
}

function addMinutesIso(minutes, from = new Date()) {
  return new Date(from.getTime() + minutes * 60 * 1000).toISOString();
}

function addDaysIso(days, from = new Date()) {
  return new Date(from.getTime() + days * 86400 * 1000).toISOString();
}

module.exports = {
  nowIso,
  getTurkeyDateKey,
  addHoursIso,
  addMinutesIso,
  addDaysIso,
};
