const fs = require('fs');
const path = require('path');
const { getDb } = require('../db/database');
const { verifyRequestUser, requireAdmin } = require('./authPlugin');
const { generateId } = require('../utils/crypto');
const { getTurkeyDateKey, nowIso } = require('../utils/time');
const { notifyUser } = require('../services/fcm');
const { emitToAll } = require('../services/realtime');
const config = require('../config');

const LEGAL_VERSION = '2026-12-18-v1';

const LEGAL_DOCUMENTS = {
  version: LEGAL_VERSION,
  updatedAt: '2026-12-18',
  developer: 'Salyasümükoğulları Studio (sayinenes66123@gmail.com)',
  dorm: 'Ahmet Bican Erkek KYK (Kalafat Köyü Merkez Mah. No:241 Biga / Çanakkale)',
  disclaimer:
    'KYKTagram bağımsız bir öğrenci topluluk uygulamasıdır; Gençlik ve Spor Bakanlığı (GSB), Kredi ve Yurtlar Kurumu (KYK) veya herhangi bir resmi kurumun uygulaması değildir.',
  documents: [
    {
      id: 'kvkk',
      title: 'KVKK Aydınlatma Metni (6698 sayılı Kanun)',
      body: [
        '1. Veri Sorumlusu ve İletişim',
        'Bu uygulama Salyasümükoğulları Studio tarafından Ahmet Bican Erkek KYK öğrencileri için bağımsız olarak geliştirilmektedir. İletişim: sayinenes66123@gmail.com.',
        '',
        '2. İşlenen Kişisel Veriler',
        'Kayıt ve kullanım sırasında yalnızca kullanıcı adı, görünen ad, e-posta adresi, telefon numarası, oda/blok bilgisi (isteğe bağlı) ve kullanıcının kendi isteğiyle yüklediği fotoğraf/metin içerikleri işlenir.',
        '',
        '3. Gizlilik ve Güvenlik',
        'Öğrencilerin telefon numarası ve e-posta adresi diğer öğrencilere gösterilmez; yalnızca doğrulama, güvenlik ve zorunlu idari iletişim amaçlı saklanır. Parolalar geri döndürülemez biçimde özetlenerek (hash) tutulur.',
        '',
        '4. Hakların ve Hesap Silme',
        '6698 sayılı KVKK’nın 11. maddesi uyarınca verilerine erişme, düzeltme ve silme hakkına sahipsin. Uygulama içindeki "Ayarlar > Hesabımı Kalıcı Sil" seçeneğiyle hesabını ve paylaştığın içerikleri dilediğin an silebilirsin.',
      ].join('\n'),
    },
    {
      id: 'privacy',
      title: 'Gizlilik Politikası ve İzinler',
      body: [
        '1. İstenen İzinler',
        '- Bildirim izni (Android 13+): Çamaşırhane sırası, unutulan eşya, duyuru ve favori yemek uyarılarını iletmek için kullanılır.',
        '- Kamera / Galeri izni: Yalnızca gönderi, ilan, profil fotoğrafı veya kayıp-buluntu fotoğrafı seçtiğinde kullanılır; arka planda erişim yapılmaz.',
        '',
        '2. Üçüncü Taraf Paylaşımı',
        'Kişisel veriler reklam veya pazarlama amacıyla üçüncü taraflara satılmaz ve paylaşılmaz.',
        '',
        '3. Saklama ve Silme',
        'Sildiğin gönderiler, yorumlar, ilanlar, hikayeler ve fotoğraflar sunucu diskinden de temizlenir.',
      ].join('\n'),
    },
    {
      id: 'terms',
      title: 'Kullanım Koşulları ve Topluluk Kuralları',
      body: [
        '1. Bağımsız Uygulama Beyanı',
        'KYKTagram resmi GSB/KYK uygulaması değildir. Yemek menüsü, dolmuş/ring saatleri ve çamaşırhane bilgileri bilgilendirme amaçlıdır.',
        '',
        '2. Kullanıcı Sorumluluğu (5651 sayılı Kanun)',
        'Uygulamaya yüklenen her türlü metin, yorum, ilan ve fotoğraftan içeriği paylaşan kullanıcı sorumludur. Hakaret, küfür, +18/müstehcen içerik, yasa dışı ürün/hizmet, reklam, spam ve başkasına ait kişisel verilerin (telefon, adres, izinsiz fotoğraf) paylaşılması yasaktır.',
        '',
        '3. Denetim ve Yaptırım',
        'Kurallara aykırı içerikler moderasyon ekibi tarafından yayından kaldırılabilir ve ilgili hesap uyarılabilir, kısıtlanabilir veya kapatılabilir. Şikayetler uygulama içindeki "Şikayet Et" butonuyla veya sayinenes66123@gmail.com adresine iletilebilir.',
      ].join('\n'),
    },
  ],
};

function safeDeleteUpload(relPath) {
  if (!relPath || typeof relPath !== 'string') return;
  try {
    const clean = relPath.replace(/^\/media\//, '').replace(/^\/+/, '');
    const full = path.resolve(config.paths.mediaDir, clean);
    if (full.startsWith(path.resolve(config.paths.mediaDir)) && fs.existsSync(full)) {
      fs.unlinkSync(full);
    }
  } catch {}
}

function deleteRowsIfTableExists(db, sql, params) {
  try {
    db.prepare(sql).run(...params);
  } catch {}
}

function selectRowsIfTableExists(db, sql, params) {
  try {
    return db.prepare(sql).all(...params);
  } catch {
    return [];
  }
}

async function v26Routes(fastify) {
  // === 1. HUKUKİ METİNLER (KVKK / GİZLİLİK / KULLANIM KOŞULLARI) ===
  fastify.get('/api/v1/legal/documents', async () => LEGAL_DOCUMENTS);

  // === 2. KULLANICININ KENDİ HESABINI VE VERİLERİNİ KALICI SİLMESİ (KVKK / PLAY STORE) ===
  fastify.delete('/api/v1/account/me', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const userId = request.user.id;
    const confirmText = String((request.body && request.body.confirm) || '').trim().toUpperCase();
    if (confirmText && confirmText !== 'SIL' && confirmText !== 'SİL' && confirmText !== 'DELETE') {
      return reply.code(400).send({ error: 'Hesabı silmek için onay metni olarak SIL gönderilmelidir.' });
    }

    const user = db.prepare('SELECT id, role, avatar_path FROM users WHERE id = ?').get(userId);
    if (!user) return reply.code(404).send({ error: 'Kullanıcı bulunamadı.' });
    if (user.role === 'SUPER_ADMIN') {
      return reply.code(403).send({ error: 'Ana yönetici hesabı uygulama içinden silinemez.' });
    }

    // Medya dosyalarını diskten temizle
    if (user.avatar_path) safeDeleteUpload(user.avatar_path);
    const posts = selectRowsIfTableExists(db, 'SELECT id, image_path FROM posts WHERE user_id = ?', [userId]);
    for (const p of posts) safeDeleteUpload(p.image_path);
    const stories = selectRowsIfTableExists(db, 'SELECT id, image_path FROM stories WHERE user_id = ?', [userId]);
    for (const s of stories) safeDeleteUpload(s.image_path);
    const listings = selectRowsIfTableExists(db, 'SELECT id, images_json FROM listings WHERE user_id = ?', [userId]);
    for (const l of listings) {
      try {
        const arr = JSON.parse(l.images_json || '[]');
        if (Array.isArray(arr)) arr.forEach(safeDeleteUpload);
      } catch {}
    }

    // Kullanıcıya ait kayıtları temizle
    deleteRowsIfTableExists(db, 'DELETE FROM user_favorite_meals WHERE user_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM post_comments WHERE user_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM post_likes WHERE user_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM posts WHERE user_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM stories WHERE user_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM listings WHERE user_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM gel_events WHERE creator_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM menu_comments WHERE user_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM notifications WHERE user_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM fcm_tokens WHERE user_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM laundry_bookings WHERE user_id = ?', [userId]);
    deleteRowsIfTableExists(db, 'DELETE FROM users WHERE id = ?', [userId]);

    return reply.send({ ok: true, message: 'Hesabın ve paylaşımların kalıcı olarak silindi.' });
  });

  // === 3. BİGA DOLMUŞ / KAMPÜS RİNG SAATLERİ (#3) ===
  fastify.get('/api/v1/shuttle/schedules', async () => {
    const db = getDb();
    const rows = db
      .prepare('SELECT id, route_name, direction, departure_times_json, note, is_active, sort_order, updated_at FROM shuttle_routes WHERE is_active = 1 ORDER BY sort_order ASC, route_name ASC')
      .all();
    const items = rows.map((r) => {
      let times = [];
      try { times = JSON.parse(r.departure_times_json || '[]'); } catch {}
      return {
        id: r.id,
        routeName: r.route_name,
        direction: r.direction,
        times: Array.isArray(times) ? times : [],
        note: r.note || '',
        updatedAt: r.updated_at,
      };
    });
    return { items };
  });

  fastify.post('/api/v1/admin/shuttle/schedules', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const { routeName, direction = '', times = [], note = '', sortOrder = 10, isActive = true } = request.body || {};
    const name = String(routeName || '').trim().slice(0, 80);
    if (!name) return reply.code(400).send({ error: 'Hat adı zorunludur.' });
    const cleanTimes = (Array.isArray(times) ? times : String(times).split(','))
      .map((t) => String(t).trim())
      .filter((t) => /^\d{2}:\d{2}$/.test(t))
      .sort();
    if (!cleanTimes.length) return reply.code(400).send({ error: 'En az bir geçerli HH:MM saati girin.' });
    const id = generateId('sht');
    const now = nowIso();
    db.prepare(`
      INSERT INTO shuttle_routes (id, route_name, direction, departure_times_json, note, is_active, sort_order, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    `).run(id, name, String(direction || '').trim().slice(0, 120), JSON.stringify(cleanTimes), String(note || '').trim().slice(0, 200), isActive ? 1 : 0, Number(sortOrder) || 10, now);
    emitToAll({ type: 'V3_UPDATED', section: 'SHUTTLE' });
    return reply.code(201).send({ ok: true, id, times: cleanTimes });
  });

  fastify.patch('/api/v1/admin/shuttle/schedules/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const existing = db.prepare('SELECT * FROM shuttle_routes WHERE id = ?').get(request.params.id);
    if (!existing) return reply.code(404).send({ error: 'Hat bulunamadı.' });
    const body = request.body || {};
    const name = body.routeName !== undefined ? String(body.routeName).trim().slice(0, 80) : existing.route_name;
    const direction = body.direction !== undefined ? String(body.direction).trim().slice(0, 120) : existing.direction;
    const note = body.note !== undefined ? String(body.note).trim().slice(0, 200) : existing.note;
    const isActive = body.isActive !== undefined ? (body.isActive ? 1 : 0) : existing.is_active;
    let timesJson = existing.departure_times_json;
    if (body.times !== undefined) {
      const cleanTimes = (Array.isArray(body.times) ? body.times : String(body.times).split(','))
        .map((t) => String(t).trim())
        .filter((t) => /^\d{2}:\d{2}$/.test(t))
        .sort();
      if (!cleanTimes.length) return reply.code(400).send({ error: 'En az bir geçerli HH:MM saati girin.' });
      timesJson = JSON.stringify(cleanTimes);
    }
    db.prepare(`
      UPDATE shuttle_routes
      SET route_name = ?, direction = ?, departure_times_json = ?, note = ?, is_active = ?, updated_at = ?
      WHERE id = ?
    `).run(name, direction, timesJson, note, isActive, nowIso(), existing.id);
    emitToAll({ type: 'V3_UPDATED', section: 'SHUTTLE' });
    return reply.send({ ok: true });
  });

  fastify.delete('/api/v1/admin/shuttle/schedules/:id', { preHandler: [requireAdmin] }, async (request, reply) => {
    const db = getDb();
    const existing = db.prepare('SELECT id FROM shuttle_routes WHERE id = ?').get(request.params.id);
    if (!existing) return reply.code(404).send({ error: 'Hat bulunamadı.' });
    db.prepare('DELETE FROM shuttle_routes WHERE id = ?').run(existing.id);
    emitToAll({ type: 'V3_UPDATED', section: 'SHUTTLE' });
    return reply.send({ ok: true });
  });

  // === 4. YEMEKHANE FAVORİ YEMEK UYARISI (#5) ===
  fastify.get('/api/v1/menu/favorites', { preHandler: [verifyRequestUser] }, async (request) => {
    const db = getDb();
    const items = db
      .prepare('SELECT id, keyword, created_at FROM user_favorite_meals WHERE user_id = ? ORDER BY created_at DESC')
      .all(request.user.id);
    return { items };
  });

  fastify.post('/api/v1/menu/favorites', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const raw = String((request.body && request.body.keyword) || '').trim().toLocaleLowerCase('tr-TR');
    if (raw.length < 2 || raw.length > 40) {
      return reply.code(400).send({ error: 'Yemek adı en az 2, en fazla 40 karakter olmalıdır.' });
    }
    const existingCount = db
      .prepare('SELECT COUNT(*) AS c FROM user_favorite_meals WHERE user_id = ?')
      .get(request.user.id).c;
    if (existingCount >= 20) {
      return reply.code(400).send({ error: 'En fazla 20 favori yemek ekleyebilirsin.' });
    }
    const dup = db
      .prepare('SELECT id FROM user_favorite_meals WHERE user_id = ? AND keyword = ?')
      .get(request.user.id, raw);
    if (dup) return reply.send({ ok: true, item: { id: dup.id, keyword: raw } });
    const id = generateId('fav');
    const now = nowIso();
    db.prepare('INSERT INTO user_favorite_meals (id, user_id, keyword, created_at) VALUES (?, ?, ?, ?)')
      .run(id, request.user.id, raw, now);
    return reply.code(201).send({ ok: true, item: { id, keyword: raw, created_at: now } });
  });

  fastify.delete('/api/v1/menu/favorites/:id', { preHandler: [verifyRequestUser] }, async (request, reply) => {
    const db = getDb();
    const row = db
      .prepare('SELECT id, user_id FROM user_favorite_meals WHERE id = ?')
      .get(request.params.id);
    if (!row) return reply.code(404).send({ error: 'Favori yemek bulunamadı.' });
    if (row.user_id !== request.user.id) return reply.code(403).send({ error: 'Yetkisiz işlem.' });
    db.prepare('DELETE FROM user_favorite_meals WHERE id = ?').run(row.id);
    return reply.send({ ok: true });
  });
}

async function checkFavoriteMealNotifications(db) {
  const trNow = new Date(Date.now() + 3 * 60 * 60 * 1000);
  if (trNow.getUTCHours() < 8) return;
  const todayKey = getTurkeyDateKey();
  const last = db.prepare("SELECT value FROM server_settings WHERE key = 'last_favorite_meal_date'").get();
  if (last && last.value === todayKey) return;

  const menu = db.prepare('SELECT breakfast_json, dinner_json FROM daily_menus WHERE menu_date = ?').get(todayKey);
  if (!menu) return;

  let allItems = [];
  try { allItems = allItems.concat(JSON.parse(menu.breakfast_json || '[]')); } catch {}
  try { allItems = allItems.concat(JSON.parse(menu.dinner_json || '[]')); } catch {}
  const menuText = allItems.join(' • ').toLocaleLowerCase('tr-TR');
  if (!menuText) return;

  const favs = db.prepare('SELECT user_id, keyword FROM user_favorite_meals').all();
  const matchesByUser = new Map();
  for (const f of favs) {
    const kw = String(f.keyword || '').toLocaleLowerCase('tr-TR').trim();
    if (!kw || !menuText.includes(kw)) continue;
    if (!matchesByUser.has(f.user_id)) matchesByUser.set(f.user_id, []);
    matchesByUser.get(f.user_id).push(f.keyword);
  }

  for (const [userId, keywords] of matchesByUser.entries()) {
    const unique = [...new Set(keywords)].slice(0, 4);
    await notifyUser(db, {
      userId,
      type: 'FAVORITE_MEAL',
      groupKey: `fav:${todayKey}`,
      title: 'Bugün Favori Yemeğin Var!',
      body: `Menüde eşleşenler: ${unique.join(', ')}. Afiyet olsun!`,
      entityType: 'MENU',
      entityId: todayKey,
    }).catch(() => {});
  }

  db.prepare('INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)')
    .run('last_favorite_meal_date', todayKey, nowIso());
}

module.exports = {
  v26Routes,
  checkFavoriteMealNotifications,
  LEGAL_VERSION,
};
