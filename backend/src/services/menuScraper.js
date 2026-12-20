const { generateId } = require('../utils/crypto');
const { nowIso, getTurkeyDateKey } = require('../utils/time');
const { emitToAll } = require('./realtime');
const { notifyAdmins } = require('./fcm');

const USER_AGENT = 'Mozilla/5.0 (compatible; Google-Agent; +https://developers.google.com/crawling/docs/crawlers-fetchers/google-agent)';

function decodeHtml(str) {
  return String(str || '')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&nbsp;/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function extractCard(html, cardId) {
  const startRegex = new RegExp(`<article[^>]*id="${cardId}"[^>]*>`, 'i');
  const m = startRegex.exec(html);
  if (!m) return { items: [], kcal: '' };
  const after = html.slice(m.index);
  const endIdx = after.indexOf('</article>');
  const block = endIdx !== -1 ? after.slice(0, endIdx) : after.slice(0, 6000);

  const items = [];
  const itemRe = /<span[^>]*class="[^"]*menu-item-name[^"]*"[^>]*>([\s\S]*?)<\/span>/gi;
  let im;
  while ((im = itemRe.exec(block)) !== null) {
    const clean = decodeHtml(im[1].replace(/<[^>]+>/g, ''));
    if (clean) items.push(clean);
  }

  const kcalMatch = block.match(/(\d{3,4}\s*[-–]\s*\d{3,4}\s*kcal|\d{3,4}\s*kcal)/i);
  const kcal = kcalMatch ? decodeHtml(kcalMatch[1]) : '';

  return { items, kcal };
}

async function fetchCanakkaleMenuForDate(dateKey, citySlug = 'canakkale') {
  const url = `https://yurtmenu.net/${encodeURIComponent(citySlug)}?date=${encodeURIComponent(dateKey)}`;
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 12000);
  try {
    const res = await fetch(url, {
      headers: {
        'User-Agent': USER_AGENT,
        Accept: 'text/html,application/xhtml+xml',
        'Accept-Language': 'tr-TR,tr;q=0.9',
      },
      signal: controller.signal,
    });
    if (!res.ok) {
      throw new Error(`HTTP ${res.status}`);
    }
    const html = await res.text();
    const breakfast = extractCard(html, 'breakfast-card');
    const dinner = extractCard(html, 'dinner-card');
    return {
      dateKey,
      breakfast: breakfast.items,
      dinner: dinner.items,
      breakfastKcal: breakfast.kcal || '650-850 kcal',
      dinnerKcal: dinner.kcal || '1100-1500 kcal',
      hasData: breakfast.items.length > 0 || dinner.items.length > 0,
    };
  } finally {
    clearTimeout(timeout);
  }
}

function getDateKeyOffset(daysOffset = 0) {
  return getTurkeyDateKey(new Date(Date.now() + daysOffset * 86400 * 1000));
}

async function syncCanakkaleMenus(db, { days = 2, force = false, notifyOnFail = false } = {}) {
  const cityRow = db.prepare("SELECT value FROM server_settings WHERE key = 'menu_source_city'").get();
  const citySlug = (cityRow && cityRow.value) || 'canakkale';
  const now = nowIso();
  const synced = [];
  const skipped = [];
  const errors = [];

  const count = Math.max(1, Math.min(7, Number(days) || 2));
  for (let i = 0; i < count; i++) {
    const dateKey = getDateKeyOffset(i);
    const existing = db.prepare('SELECT id, admin_locked FROM daily_menus WHERE menu_date = ?').get(dateKey);
    if (existing && existing.admin_locked === 1 && !force) {
      skipped.push({ dateKey, reason: 'ADMIN_LOCKED' });
      continue;
    }
    try {
      const data = await fetchCanakkaleMenuForDate(dateKey, citySlug);
      if (!data.hasData) {
        skipped.push({ dateKey, reason: 'NO_DATA_ON_SOURCE' });
        continue;
      }
      const note = 'yurtmenu.net (Çanakkale KYK) üzerinden otomatik güncellendi.';
      if (existing) {
        db.prepare(`
          UPDATE daily_menus
          SET id = COALESCE(id, ?), breakfast_json = ?, dinner_json = ?, breakfast_kcal = ?, dinner_kcal = ?,
              note = ?, source = 'AUTO_YURTMENU', admin_locked = 0, updated_at = ?
          WHERE menu_date = ?
        `).run(
          generateId('mnu'),
          JSON.stringify(data.breakfast),
          JSON.stringify(data.dinner),
          data.breakfastKcal,
          data.dinnerKcal,
          note,
          now,
          dateKey
        );
      } else {
        db.prepare(`
          INSERT INTO daily_menus (
            id, menu_date, breakfast_json, dinner_json, breakfast_kcal, dinner_kcal,
            note, source, admin_locked, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, 'AUTO_YURTMENU', 0, ?)
        `).run(
          generateId('mnu'),
          dateKey,
          JSON.stringify(data.breakfast),
          JSON.stringify(data.dinner),
          data.breakfastKcal,
          data.dinnerKcal,
          note,
          now
        );
      }
      synced.push({
        dateKey,
        breakfastCount: data.breakfast.length,
        dinnerCount: data.dinner.length,
      });
    } catch (err) {
      errors.push({ dateKey, error: err.message || String(err) });
    }
  }

  const statusText = errors.length && !synced.length
    ? `HATA: ${errors[0].error}`
    : `OK (${synced.length} gün güncellendi, ${skipped.length} atlandı)`;

  db.prepare('INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)')
    .run('last_menu_sync_at', now, now);
  db.prepare('INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)')
    .run('last_menu_sync_status', statusText, now);

  if (synced.length > 0) {
    emitToAll({ type: 'MENU_UPDATED', dates: synced.map((s) => s.dateKey) });
  } else if (errors.length > 0 && notifyOnFail) {
    await notifyAdmins(db, {
      title: 'Otomatik Menü Çekilemedi',
      body: `yurtmenu.net erişim hatası (${errors[0].error}). PanelTagram'dan elle girebilirsin.`,
      entityType: 'MENU',
      entityId: getTurkeyDateKey(),
    }).catch(() => {});
  }

  return { ok: synced.length > 0 || errors.length === 0, synced, skipped, errors, statusText };
}

/**
 * Toplu aylık menü yapıştırma parser'ı.
 * Desteklenen format (satır başına 1 gün):
 * YYYY-MM-DD | Kahvaltı1, Kahvaltı2 | Akşam1, Akşam2
 */
function parseBulkMenuText(rawText) {
  const lines = String(rawText || '').split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
  const parsed = [];
  for (const line of lines) {
    const parts = line.split('|').map((p) => p.trim());
    if (parts.length < 3) continue;
    const dateKey = parts[0];
    if (!/^\d{4}-\d{2}-\d{2}$/.test(dateKey)) continue;
    const breakfast = parts[1].split(',').map((s) => s.trim()).filter(Boolean);
    const dinner = parts[2].split(',').map((s) => s.trim()).filter(Boolean);
    const note = parts[3] ? parts[3].trim() : 'Toplu aylık menü aktarımı';
    parsed.push({ dateKey, breakfast, dinner, note });
  }
  return parsed;
}

module.exports = {
  fetchCanakkaleMenuForDate,
  syncCanakkaleMenus,
  parseBulkMenuText,
  getDateKeyOffset,
};
