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


function getTurkeyWeekBounds(inputDate = new Date()) {
  // Türkiye saati UTC+3 takvim haftası: Pazartesi 00:00 -> Pazar 23:59
  const trMs = inputDate.getTime() + 3 * 3600 * 1000;
  const tr = new Date(trMs);
  const dow = tr.getUTCDay(); // 0=Pazar, 1=Pazartesi, ..., 6=Cumartesi
  const diffToMon = dow === 0 ? -6 : 1 - dow;
  const mon = new Date(Date.UTC(tr.getUTCFullYear(), tr.getUTCMonth(), tr.getUTCDate() + diffToMon));
  const sun = new Date(Date.UTC(mon.getUTCFullYear(), mon.getUTCMonth(), mon.getUTCDate() + 6));
  const nextMon = new Date(Date.UTC(mon.getUTCFullYear(), mon.getUTCMonth(), mon.getUTCDate() + 7));
  const fmt = (d) => d.toISOString().slice(0, 10);
  const weekStartDate = fmt(mon);
  const weekEndDate = fmt(sun);
  const nextResetDate = fmt(nextMon);
  return {
    weekKey: `${weekStartDate}_${weekEndDate}`,
    weekStartDate,
    weekEndDate,
    nextResetDate,
    nextResetLabel: `Pazartesi 00:00 (${nextResetDate})`,
  };
}

module.exports = {
  getTurkeyWeekBounds,
  nowIso,
  getTurkeyDateKey,
  addHoursIso,
  addMinutesIso,
  addDaysIso,
};
