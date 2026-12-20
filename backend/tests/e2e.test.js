const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');

process.env.NODE_ENV = 'test';
const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'kyktagram-v2-test-'));
process.env.DB_PATH = path.join(tmpDir, 'test.sqlite');
process.env.MEDIA_DIR = path.join(tmpDir, 'media');
process.env.BACKUP_DIR = path.join(tmpDir, 'backups');

const config = require('../src/config');
const { buildServer } = require('../src/server');
const { getDb } = require('../src/db/database');

// Minimal valid 1x1 PNG buffer
const TINY_PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aK1cAAAAASUVORK5CYII=',
  'base64'
);

function buildMultipart(fields = {}, files = []) {
  const boundary = '----KYKTestBoundary7MA4YWxkTrZu0gW';
  const chunks = [];
  for (const [k, v] of Object.entries(fields)) {
    chunks.push(
      Buffer.from(
        `--${boundary}\r\nContent-Disposition: form-data; name="${k}"\r\n\r\n${v}\r\n`
      )
    );
  }
  for (const f of files) {
    chunks.push(
      Buffer.from(
        `--${boundary}\r\nContent-Disposition: form-data; name="${f.field}"; filename="${f.filename}"\r\nContent-Type: ${f.contentType}\r\n\r\n`
      )
    );
    chunks.push(f.buffer);
    chunks.push(Buffer.from('\r\n'));
  }
  chunks.push(Buffer.from(`--${boundary}--\r\n`));
  return {
    payload: Buffer.concat(chunks),
    headers: { 'content-type': `multipart/form-data; boundary=${boundary}` },
  };
}

async function run() {
  const app = await buildServer({ dbPath: process.env.DB_PATH, logger: false });
  const results = [];
  const step = (name) => results.push(`PASS: ${name}`);

  try {
    // 1. Health & OTA Update Config
    const h = await app.inject({ method: 'GET', url: '/health' });
    assert.strictEqual(h.statusCode, 200);
    assert.strictEqual(h.json().version, require('../package.json').version);

    const ota = await app.inject({ method: 'GET', url: '/api/v1/app/update-config' });
    assert.strictEqual(ota.statusCode, 200);
    assert.strictEqual(ota.json().githubRepo, 'm4nyax/kyktagram');
    step('1. Health & GitHub OTA Config');

    // 2. Admin login
    const adminLogin = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: { identifier: 'salyayonetici', password: config.bootstrapAdmin.password },
    });
    assert.strictEqual(adminLogin.statusCode, 200);
    const adminToken = adminLogin.json().accessToken;
    step('2. Admin Login');

    // 3. P0.2: 15-min Gmail OTP + last-2 active code tolerance
    const otp1 = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/otp/email/send',
      payload: { email: 'ali.test@gmail.com' },
    });
    assert.strictEqual(otp1.statusCode, 200);
    assert.strictEqual(otp1.json().expiresInSeconds, 900);
    const firstCode = otp1.json().devPreviewCode;
    assert.ok(firstCode && firstCode.length === 6);

    const otp2 = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/otp/email/send',
      payload: { email: 'ali.test@gmail.com' },
    });
    assert.strictEqual(otp2.statusCode, 200);

    // Register using FIRST code (proves last-2 active code tolerance works!)
    const regAli = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register',
      payload: {
        username: 'ali_kyk',
        displayName: 'Ali Yılmaz',
        email: 'ali.test@gmail.com',
        phoneE164: '+905559998877',
        password: 'Password123!',
        emailOtpCode: firstCode,
        roomCode: 'A-415',
        bedNo: '1',
      },
    });
    assert.strictEqual(regAli.statusCode, 201, `Ali register failed: ${regAli.body}`);
    const aliToken = regAli.json().accessToken;
    const aliId = regAli.json().user.id;

    // Register second student Veli
    const regVeli = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register',
      payload: {
        username: 'veli_kyk',
        displayName: 'Veli Kaya',
        email: 'veli.test@gmail.com',
        phoneE164: '+905554445566',
        password: 'Password123!',
        roomCode: 'B-205',
        bedNo: '2',
      },
    });
    assert.strictEqual(regVeli.statusCode, 201);
    const veliToken = regVeli.json().accessToken;
    const veliId = regVeli.json().user.id;
    step('3. 15-dk Gmail OTP & Son-2 Kod Toleransı + Kayıt');

    // 4. P1.3: Avatar upload + old avatar deletion
    const av1Mp = buildMultipart({}, [{ field: 'avatar', filename: 'a1.png', contentType: 'image/png', buffer: TINY_PNG }]);
    const av1 = await app.inject({
      method: 'POST',
      url: '/api/v1/users/me/avatar',
      headers: { ...av1Mp.headers, authorization: `Bearer ${aliToken}` },
      payload: av1Mp.payload,
    });
    assert.strictEqual(av1.statusCode, 200, `Avatar 1 failed: ${av1.body}`);
    const firstAvatarPath = getDb().prepare('SELECT avatar_path FROM users WHERE id = ?').get(aliId).avatar_path;
    assert.ok(fs.existsSync(firstAvatarPath), 'First avatar file should exist');

    const av2Mp = buildMultipart({}, [{ field: 'avatar', filename: 'a2.png', contentType: 'image/png', buffer: TINY_PNG }]);
    const av2 = await app.inject({
      method: 'POST',
      url: '/api/v1/users/me/avatar',
      headers: { ...av2Mp.headers, authorization: `Bearer ${aliToken}` },
      payload: av2Mp.payload,
    });
    assert.strictEqual(av2.statusCode, 200);
    assert.strictEqual(fs.existsSync(firstAvatarPath), false, 'Old avatar must be automatically deleted');
    step('4. Profil Fotoğrafı Yükleme & Eski Avatar Otomatik Silme');

    // 5. P0.5 + V3.5: Profile lookup by BOTH user_id AND username + Privacy + Trust Badge
    const profById = await app.inject({
      method: 'GET',
      url: `/api/v1/profiles/${aliId}`,
      headers: { authorization: `Bearer ${veliToken}` },
    });
    assert.strictEqual(profById.statusCode, 200);
    assert.strictEqual(profById.json().user.username, 'ali_kyk');
    assert.strictEqual(profById.json().user.phone_e164, undefined, 'Phone must NEVER leak');
    assert.strictEqual(profById.json().user.email, undefined, 'Email must NEVER leak');
    assert.ok(profById.json().user.trustBadge, 'Trust badge must be present');

    const profByUsername = await app.inject({
      method: 'GET',
      url: '/api/v1/profiles/ali_kyk',
      headers: { authorization: `Bearer ${veliToken}` },
    });
    assert.strictEqual(profByUsername.statusCode, 200);
    assert.strictEqual(profByUsername.json().user.id, aliId);
    step('5. Profil İnceleme (user_id + username) & Gizlilik & İtibar Rozeti');

    // 6. P0.1: Post creation + Report -> Enriched Report in PanelTagram + Resolve
    const postMp = buildMultipart(
      { caption: 'Ahmet Bican KYK bahçeden günaydın #kyk' },
      [{ field: 'photo', filename: 'p1.png', contentType: 'image/png', buffer: TINY_PNG }]
    );
    const createPost = await app.inject({
      method: 'POST',
      url: '/api/v1/posts',
      headers: { ...postMp.headers, authorization: `Bearer ${aliToken}` },
      payload: postMp.payload,
    });
    assert.strictEqual(createPost.statusCode, 201);
    const postId = createPost.json().id;

    // Daily 1 post limit check
    const post2 = await app.inject({
      method: 'POST',
      url: '/api/v1/posts',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { caption: 'İkinci post denemesi' },
    });
    assert.strictEqual(post2.statusCode, 429);

    // Veli reports Ali's post
    const rep = await app.inject({
      method: 'POST',
      url: '/api/v1/reports',
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { entityType: 'POST', entityId: postId, reason: 'Test şikayeti' },
    });
    assert.strictEqual(rep.statusCode, 201);
    const reportId = rep.json().id;

    // Admin fetches enriched reports
    const adminReps = await app.inject({
      method: 'GET',
      url: '/api/v1/admin/reports',
      headers: { authorization: `Bearer ${adminToken}` },
    });
    assert.strictEqual(adminReps.statusCode, 200);
    const foundRep = adminReps.json().items.find((r) => r.id === reportId);
    assert.ok(foundRep && foundRep.targetPreview.exists, 'Enriched targetPreview must exist');
    assert.ok(foundRep.targetPreview.text.includes('Ahmet Bican KYK'), 'Post caption must appear in PanelTagram');
    assert.strictEqual(foundRep.targetPreview.mediaUrls.length, 1, 'Post photo preview must appear');
    assert.strictEqual(foundRep.targetPreview.authorUsername, 'ali_kyk');

    // Admin resolves report with DISMISS
    const resRep = await app.inject({
      method: 'POST',
      url: `/api/v1/admin/reports/${reportId}/resolve`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { action: 'DISMISS', note: 'Sorun yok' },
    });
    assert.strictEqual(resRep.statusCode, 200);
    step('6. Post + Günlük Limit + Zenginleştirilmiş Şikayet Önizleme & Çözüm');

    // 7. P0.3: Story upload & listing
    const stMp = buildMultipart({ caption: 'Etüt molası' }, [{ field: 'photo', filename: 's1.png', contentType: 'image/png', buffer: TINY_PNG }]);
    const stRes = await app.inject({
      method: 'POST',
      url: '/api/v1/stories',
      headers: { ...stMp.headers, authorization: `Bearer ${aliToken}` },
      payload: stMp.payload,
    });
    assert.strictEqual(stRes.statusCode, 201);
    const stList = await app.inject({
      method: 'GET',
      url: '/api/v1/stories',
      headers: { authorization: `Bearer ${veliToken}` },
    });
    assert.strictEqual(stList.statusCode, 200);
    assert.strictEqual(stList.json().items.length, 1);
    step('7. Hikaye Yükleme & Listeleme');

    // 8. P0.6 + P1.7: DM start, send, since-sync, profanity block, duplicate anti-spam
    const dmStart = await app.inject({
      method: 'POST',
      url: '/api/v1/dm/start',
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { recipientId: aliId },
    });
    assert.strictEqual(dmStart.statusCode, 200);
    const threadId = dmStart.json().threadId;

    const dm1 = await app.inject({
      method: 'POST',
      url: '/api/v1/dm/send',
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { recipientId: aliId, body: 'Selam kanka etütte misin?' },
    });
    assert.strictEqual(dm1.statusCode, 201);

    // Phone number blocked in DM
    const dmPhone = await app.inject({
      method: 'POST',
      url: '/api/v1/dm/send',
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { recipientId: aliId, body: 'Beni 0532 111 22 33 ara' },
    });
    assert.strictEqual(dmPhone.statusCode, 422);

    // Anti-spam duplicate flood test (3rd identical message blocked!)
    await app.inject({ method: 'POST', url: '/api/v1/dm/send', headers: { authorization: `Bearer ${veliToken}` }, payload: { recipientId: aliId, body: 'Aynı spam metni' } });
    await app.inject({ method: 'POST', url: '/api/v1/dm/send', headers: { authorization: `Bearer ${veliToken}` }, payload: { recipientId: aliId, body: 'Aynı spam metni' } });
    const dmFlood = await app.inject({ method: 'POST', url: '/api/v1/dm/send', headers: { authorization: `Bearer ${veliToken}` }, payload: { recipientId: aliId, body: 'Aynı spam metni' } });
    assert.strictEqual(dmFlood.statusCode, 429, 'Duplicate flood should be blocked with 429');

    const dmMsgs = await app.inject({
      method: 'GET',
      url: `/api/v1/dm/threads/${threadId}/messages`,
      headers: { authorization: `Bearer ${aliToken}` },
    });
    assert.strictEqual(dmMsgs.statusCode, 200);
    assert.ok(dmMsgs.json().items.length >= 2);
    step('8. DM Sohbet Başlatma + Gönderme + Filtre + Anti-Spam Flood Engeli');

    // 9. P0.7 + P1.1 + P1.2: Listings (PRODUCT only per v2.7+; SERVICE must be 400) -> Panel Approval Queue
    const svcBlocked = await app.inject({
      method: 'POST',
      url: '/api/v1/listings',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: {
        listingType: 'SERVICE',
        serviceCategory: 'Yurt Berberi',
        title: 'B Blok Saç Sakal Kesimi',
        priceTry: 150,
        description: 'Profesyonel makine ile temiz kesim yapıyorum.',
      },
    });
    assert.strictEqual(svcBlocked.statusCode, 400, `SERVICE listing should be blocked (400), got ${svcBlocked.statusCode}`);

    const prodMp = buildMultipart(
      {
        listingType: 'PRODUCT',
        category: 'Elektronik',
        condition: 'IYI',
        title: 'İkinci El Masa Lambası',
        priceTry: '250',
        description: 'Temiz, çalışır durumda masa lambası.',
      },
      [{ field: 'photo', filename: 'lamp.png', contentType: 'image/png', buffer: TINY_PNG }]
    );
    const prodRes = await app.inject({
      method: 'POST',
      url: '/api/v1/listings',
      headers: { ...prodMp.headers, authorization: `Bearer ${aliToken}` },
      payload: prodMp.payload,
    });
    assert.strictEqual(prodRes.statusCode, 201, `Product listing failed: ${prodRes.body}`);
    assert.strictEqual(prodRes.json().moderationStatus, 'PENDING_MODERATION');
    const prodId = prodRes.json().id;

    // Must NOT appear in public listings yet
    const pubBefore = await app.inject({ method: 'GET', url: '/api/v1/listings', headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(pubBefore.json().items.length, 0);

    // Must appear in Ali's "İlanlarım"
    const mine = await app.inject({ method: 'GET', url: '/api/v1/listings/mine', headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(mine.json().items.length, 1);
    assert.strictEqual(mine.json().items[0].moderation_status, 'PENDING_MODERATION');

    // Admin sees it in pending queue & approves
    const pendingQ = await app.inject({ method: 'GET', url: '/api/v1/admin/listings/pending', headers: { authorization: `Bearer ${adminToken}` } });
    assert.strictEqual(pendingQ.json().items.length, 1);

    const approveRes = await app.inject({
      method: 'POST',
      url: `/api/v1/admin/listings/${prodId}/review`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { decision: 'APPROVE' },
    });
    assert.strictEqual(approveRes.statusCode, 200);

    // Now visible in PRODUCT filter!
    const pubAfter = await app.inject({
      method: 'GET',
      url: '/api/v1/listings?listingType=PRODUCT',
      headers: { authorization: `Bearer ${veliToken}` },
    });
    assert.strictEqual(pubAfter.json().items.length, 1);
    assert.strictEqual(pubAfter.json().items[0].category, 'Elektronik');
    step('9. Ürün İlanı + SERVICE 400 Politikası + Panel Onay Kuyruğu + Yayınlama');

    // 10. P1.4: Daily Menu 1-5 Star Rating + Comments + Admin Stats
    const menuToday = await app.inject({ method: 'GET', url: '/api/v1/menu/today', headers: { authorization: `Bearer ${aliToken}` } });
    const menuDate = menuToday.json().menuDate;

    const r1 = await app.inject({ method: 'POST', url: `/api/v1/menu/${menuDate}/rate`, headers: { authorization: `Bearer ${aliToken}` }, payload: { rating: 4 } });
    assert.strictEqual(r1.statusCode, 200);
    const r2 = await app.inject({ method: 'POST', url: `/api/v1/menu/${menuDate}/rate`, headers: { authorization: `Bearer ${veliToken}` }, payload: { rating: 5 } });
    assert.strictEqual(r2.json().avgRating, 4.5);
    assert.strictEqual(r2.json().ratingCount, 2);

    const mc = await app.inject({
      method: 'POST',
      url: `/api/v1/menu/${menuDate}/comments`,
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { body: 'Mercimek çorbası bugün çok iyiydi!' },
    });
    assert.strictEqual(mc.statusCode, 201);

    const adminMenuStats = await app.inject({
      method: 'GET',
      url: `/api/v1/admin/menu/${menuDate}/stats`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    assert.strictEqual(adminMenuStats.json().avgRating, 4.5);
    assert.strictEqual(adminMenuStats.json().comments.length, 1);
    step('10. Günlük Menü Puanlama (1-5 Yıldız) + Yorum + Panel İstatistikleri');

    // 11. P0.8 + P1.8: Notification Prefs + Broadcast Telemetry
    await app.inject({
      method: 'PATCH',
      url: '/api/v1/users/me/settings',
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { notifPrefs: { announcements: false } },
    });
    const bcast = await app.inject({
      method: 'POST',
      url: '/api/v1/admin/notifications/broadcast',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { targetType: 'ALL', title: 'Sıcak Su Duyurusu', body: 'Saat 22:00 itibarıyla sıcak su açılmıştır.' },
    });
    assert.strictEqual(bcast.statusCode, 200);
    assert.ok(bcast.json().skippedByPrefs >= 1, 'Veli opted out of announcements, must be skipped');
    step('11. Bildirim Ayarları Filtrelemesi & Panel Broadcast Telemetrisi');

    // 12. ALL V3 FEATURES
    // V3.1 Lost & Found
    const lf = await app.inject({
      method: 'POST',
      url: '/api/v1/v3/lost-found',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { kind: 'FOUND', title: 'Siyah Kulaklık Kutusu', description: 'Etüt masasında bulundu', locationText: '2. Kat Etüt' },
    });
    assert.strictEqual(lf.statusCode, 201);
    const lfList = await app.inject({ method: 'GET', url: '/api/v1/v3/lost-found', headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(lfList.json().items.length, 1);

    // V3.2 Crowd Meter
    await app.inject({
      method: 'POST',
      url: '/api/v1/v3/crowd',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { area: 'CAMASIRHANE', level: 'BOS', note: '3 makine boş' },
    });
    const crowd = await app.inject({ method: 'GET', url: '/api/v1/v3/crowd', headers: { authorization: `Bearer ${veliToken}` } });
    const cam = crowd.json().areas.find((a) => a.area === 'CAMASIRHANE');
    assert.strictEqual(cam.currentLevel, 'BOS');

    // V3.3 Pinned Announcements
    const ann = await app.inject({
      method: 'POST',
      url: '/api/v1/admin/announcements',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { title: 'İnternet Bakımı', body: 'Gece 03:00-03:15 arası kısa kesinti.', priority: 'URGENT', isPinned: true, sendPush: false },
    });
    assert.strictEqual(ann.statusCode, 201);
    const anns = await app.inject({ method: 'GET', url: '/api/v1/v3/announcements', headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(anns.json().items.length, 1);

    // V3.4 Block Channels
    const blkSend = await app.inject({
      method: 'POST',
      url: '/api/v1/v3/channels/a-blok/messages',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { body: 'A Blok 3. katta kettle olan var mı?' },
    });
    assert.strictEqual(blkSend.statusCode, 201);
    const blkMsgs = await app.inject({ method: 'GET', url: '/api/v1/v3/channels/a-blok/messages', headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(blkMsgs.json().items.length, 1);

    // V3.6 Quick Polls
    const poll = await app.inject({
      method: 'POST',
      url: '/api/v1/admin/polls',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { question: 'Cuma akşamı halı saha saati?', options: ['20:00', '21:00', '22:00'] },
    });
    assert.strictEqual(poll.statusCode, 201);
    const pollId = poll.json().id;
    await app.inject({
      method: 'POST',
      url: `/api/v1/v3/polls/${pollId}/vote`,
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { optionIndex: 1 },
    });
    const polls = await app.inject({ method: 'GET', url: '/api/v1/v3/polls', headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(polls.json().items[0].totalVotes, 1);
    assert.strictEqual(polls.json().items[0].options[1].percent, 100);

    // V3.7 Course Notes Exchange
    const note = await app.inject({
      method: 'POST',
      url: '/api/v1/v3/notes',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { kind: 'SHARE', department: 'Bilgisayar Müh.', courseName: 'Veri Yapıları', title: 'Vize Çıkmış Sorular', description: 'A Blok 204 nolu odadan fotokopi alabilirsiniz.' },
    });
    assert.strictEqual(note.statusCode, 201);
    const notes = await app.inject({ method: 'GET', url: '/api/v1/v3/notes', headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(notes.json().items.length, 1);

    // V3.8 Telegram /adminbagla webhook
    const tgBind = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/otp/telegram/webhook',
      payload: { message: { chat: { id: 123456789 }, text: '/adminbagla' } },
    });
    assert.strictEqual(tgBind.statusCode, 200);
    const savedChatId = getDb().prepare("SELECT value FROM server_settings WHERE key = 'admin_telegram_chat_id'").get().value;
    assert.strictEqual(savedChatId, '123456789');
    step('12. V3 Özelliklerinin Tamamı (Kayıp-Buluntu, Yoğunluk, Duyuru, Blok, Anket, Ders Notu, /adminbagla)');


    // 13. V2.1: Otomatik Çanakkale KYK Menü Çekici + Bugün/Yarın + Admin Override Kilidi + Toplu Yapıştır
    const syncRes = await app.inject({
      method: 'POST',
      url: '/api/v1/admin/menu/sync',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { days: 2, force: true },
    });
    assert.strictEqual(syncRes.statusCode, 200);
    // External yurtmenu.net may be unavailable offline; verify endpoint responds cleanly.
    const tomorrowRes = await app.inject({
      method: 'GET',
      url: '/api/v1/menu/today?day=tomorrow',
      headers: { authorization: `Bearer ${aliToken}` },
    });
    assert.strictEqual(tomorrowRes.statusCode, 200);
    assert.ok(Array.isArray(tomorrowRes.json().breakfast));

    // Admin manual override locks the date so next auto-sync does NOT overwrite it
    await app.inject({
      method: 'PUT',
      url: `/api/v1/admin/menu/${menuDate}`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { breakfast: ['Özel Admin Menüsü'], dinner: ['İskender'], note: 'Admin kilitli' },
    });
    const syncAfterLock = await app.inject({
      method: 'POST',
      url: '/api/v1/admin/menu/sync',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { days: 1, force: false },
    });
    assert.ok(syncAfterLock.json().skipped.some((x) => x.reason === 'ADMIN_LOCKED'));

    const bulkRes = await app.inject({
      method: 'POST',
      url: '/api/v1/admin/menu/bulk',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { text: '2026-12-25 | Menemen, Çay | Yayla Çorbası, Tavuk Pilav' },
    });
    assert.strictEqual(bulkRes.statusCode, 200);
    assert.strictEqual(bulkRes.json().importedCount, 1);
    step('13. V2.1 Otomatik Çanakkale Menü Çekici + Yarın Sekmesi + Admin Kilidi + Toplu Menü');

    // 14. V2.1: Gel V2 Slotlu Etkinlik + Yedek Sırası + Ayrılınca Otomatik Terfi
    const gelEv = await app.inject({
      method: 'POST',
      url: '/api/v1/gel',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: {
        category: 'Halı Saha',
        title: '21:00 Halı Saha 1 Kişi Eksik',
        description: 'Kaleci veya defans',
        locationText: 'Biga Halı Saha',
        neededCount: 1,
        eventTime: new Date(Date.now() + 7200 * 1000).toISOString(),
      },
    });
    assert.strictEqual(gelEv.statusCode, 201);
    const gelId = gelEv.json().id;

    // Veli joins -> fills 1/1 -> FULL
    const j1 = await app.inject({ method: 'POST', url: `/api/v1/gel/${gelId}/join`, headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(j1.json().status, 'APPROVED');

    // Admin joins -> FULL -> goes to WAITLIST
    const j2 = await app.inject({ method: 'POST', url: `/api/v1/gel/${gelId}/join`, headers: { authorization: `Bearer ${adminToken}` } });
    assert.strictEqual(j2.json().status, 'WAITLIST');

    // Veli leaves -> Admin is automatically promoted from WAITLIST to APPROVED!
    const lv = await app.inject({ method: 'POST', url: `/api/v1/gel/${gelId}/leave`, headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(lv.statusCode, 200);
    assert.ok(lv.json().promotedUserId, 'Waitlist user should be auto-promoted on leave');
    step('14. V2.1 Gel Slotlu Kadro + Yedek Sırası + Otomatik Terfi');

    // 15. V2.1: Ortak Sipariş + Çamaşırhane Sayacı + Panel Onaylı İtiraf + Ders Eşleşmesi
    const goRes = await app.inject({
      method: 'POST',
      url: '/api/v1/v3/group-orders',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { platform: 'Yemeksepeti', restaurant: 'Biga Döner', blockName: 'A Blok', minNote: '150 TL eksiğim var', durationMin: 20 },
    });
    assert.strictEqual(goRes.statusCode, 201);
    const goJoin = await app.inject({ method: 'POST', url: `/api/v1/v3/group-orders/${goRes.json().id}/join`, headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(goJoin.json().joined, true);

    // Legacy laundry timer endpoint retired in v2.4+ (must return 410 Gone)
    const lStart = await app.inject({ method: 'POST', url: '/api/v1/v3/laundry/wsh_1/start', headers: { authorization: `Bearer ${aliToken}` }, payload: { durationMin: 45 } });
    assert.strictEqual(lStart.statusCode, 410);
    const lList = await app.inject({ method: 'GET', url: '/api/v1/v3/laundry', headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(lList.statusCode, 200);
    assert.ok(Array.isArray(lList.json().items));

    // Confession -> pending in admin with real author -> approved -> anonymous in student feed!
    const cnfCreate = await app.inject({
      method: 'POST',
      url: '/api/v1/v3/confessions',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { category: 'Yemekhane', body: 'Bugünkü baklava efsaneydi ustaların eline sağlık!' },
    });
    assert.strictEqual(cnfCreate.statusCode, 201);
    const cnfId = cnfCreate.json().id;

    const cnfAdmin = await app.inject({ method: 'GET', url: '/api/v1/admin/confessions/pending', headers: { authorization: `Bearer ${adminToken}` } });
    assert.strictEqual(cnfAdmin.json().items.length, 1);
    assert.strictEqual(cnfAdmin.json().items[0].username, 'ali_kyk');

    await app.inject({
      method: 'POST',
      url: `/api/v1/admin/confessions/${cnfId}/review`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { decision: 'APPROVE' },
    });
    const cnfPublic = await app.inject({ method: 'GET', url: '/api/v1/v3/confessions', headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(cnfPublic.json().items.length, 1);
    assert.strictEqual(cnfPublic.json().items[0].username, undefined, 'Public confession must NEVER expose author username');
    assert.strictEqual(cnfPublic.json().items[0].user_id, undefined, 'Public confession must NEVER expose user_id');

    // Study match
    const stdCreate = await app.inject({
      method: 'POST',
      url: '/api/v1/v3/study-matches',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { department: 'Bilgisayar Müh.', courseName: 'Matematik 1', locationText: 'Etüt Salonu', timeWindow: '20:00-23:00', note: 'Vize çalışıyoruz' },
    });
    assert.strictEqual(stdCreate.statusCode, 201);
    await app.inject({ method: 'POST', url: `/api/v1/v3/study-matches/${stdCreate.json().id}/join`, headers: { authorization: `Bearer ${veliToken}` } });
    const stdList = await app.inject({ method: 'GET', url: '/api/v1/v3/study-matches', headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(stdList.json().items.length, 1);
    assert.strictEqual(stdList.json().items[0].joined_by_me, true);
    step('15. V2.1 Ortak Sipariş + Çamaşırhane Sayacı + Panel Onaylı Anonim İtiraf + Ders Eşleşmesi');


    // 16. V2.2: Post Detail + Case-insensitive /profiles/me + Strict Notification Isolation (No Reports in KYKTagram)
    const pdRes = await app.inject({ method: 'GET', url: `/api/v1/posts/${postId}`, headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(pdRes.statusCode, 200);
    assert.strictEqual(pdRes.json().post.id, postId);

    const meProf = await app.inject({ method: 'GET', url: '/api/v1/profiles/me', headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(meProf.statusCode, 200);
    assert.strictEqual(meProf.json().user.username, 'ali_kyk');

    const ciProf = await app.inject({ method: 'GET', url: '/api/v1/profiles/ALI_KYK', headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(ciProf.statusCode, 200);

    // Verify NO report/admin alerts ever leak into KYKTagram GET /api/v1/notifications (even for admin account!)
    const adminNotifs = await app.inject({ method: 'GET', url: '/api/v1/notifications', headers: { authorization: `Bearer ${adminToken}` } });
    assert.strictEqual(adminNotifs.statusCode, 200);
    assert.ok(!adminNotifs.json().items.some((n) => n.type === 'ADMIN_ALERT' || n.entityType === 'REPORT'), 'Report notifications must NEVER appear in KYKTagram');
    step('16. V2.2 Post Detay + /profiles/me + Şikayet Bildirimi İzolasyonu (Sadece PanelTagram)');

    // 17. V2.2: PanelTagram Gel Etkinlikleri & Katılım İstekleri Yönetimi
    const adminGel = await app.inject({ method: 'GET', url: '/api/v1/admin/gel', headers: { authorization: `Bearer ${adminToken}` } });
    assert.strictEqual(adminGel.statusCode, 200);
    assert.ok(adminGel.json().items.length >= 1);
    const adminGelItem = adminGel.json().items.find((x) => x.id === gelId);
    assert.ok(adminGelItem && Array.isArray(adminGelItem.participants));

    const gelAct = await app.inject({
      method: 'POST',
      url: `/api/v1/admin/gel/${gelId}/participants/${veliId}/action`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { action: 'APPROVE' },
    });
    assert.strictEqual(gelAct.statusCode, 200);

    const delGel = await app.inject({ method: 'DELETE', url: `/api/v1/admin/gel/${gelId}`, headers: { authorization: `Bearer ${adminToken}` } });
    assert.strictEqual(delGel.statusCode, 200);
    step('17. V2.2 PanelTagram Gel Etkinlikleri & Katılım İstekleri Müdahale ve Silme');

    // 18. V2.2: PanelTagram Tam Yetkili Süper Yönetici (Kullanıcı 360°, PP/Biyo Sıfırlama, İçerik Silme, Canlı Log)
    const u360 = await app.inject({ method: 'GET', url: `/api/v1/admin/users/${aliId}/full`, headers: { authorization: `Bearer ${adminToken}` } });
    assert.strictEqual(u360.statusCode, 200);
    assert.strictEqual(u360.json().user.username, 'ali_kyk');
    assert.ok(Array.isArray(u360.json().posts) && Array.isArray(u360.json().listings));

    assert.strictEqual((await app.inject({ method: 'DELETE', url: `/api/v1/admin/users/${aliId}/avatar`, headers: { authorization: `Bearer ${adminToken}` } })).statusCode, 200);
    assert.strictEqual((await app.inject({ method: 'DELETE', url: `/api/v1/admin/users/${aliId}/bio`, headers: { authorization: `Bearer ${adminToken}` } })).statusCode, 200);
    assert.strictEqual((await app.inject({ method: 'POST', url: `/api/v1/admin/users/${aliId}/warn`, headers: { authorization: `Bearer ${adminToken}` }, payload: { note: 'Test uyarı' } })).statusCode, 200);
    assert.strictEqual((await app.inject({ method: 'POST', url: `/api/v1/admin/users/${aliId}/restrict`, headers: { authorization: `Bearer ${adminToken}` }, payload: { hours: 12 } })).statusCode, 200);

    assert.strictEqual((await app.inject({ method: 'GET', url: '/api/v1/admin/content/posts', headers: { authorization: `Bearer ${adminToken}` } })).statusCode, 200);
    assert.strictEqual((await app.inject({ method: 'GET', url: '/api/v1/admin/content/comments', headers: { authorization: `Bearer ${adminToken}` } })).statusCode, 200);
    assert.strictEqual((await app.inject({ method: 'GET', url: '/api/v1/admin/content/stories', headers: { authorization: `Bearer ${adminToken}` } })).statusCode, 200);
    assert.strictEqual((await app.inject({ method: 'GET', url: '/api/v1/admin/content/listings', headers: { authorization: `Bearer ${adminToken}` } })).statusCode, 200);

    // Delete post & listing via super-admin with disk cleanup
    assert.strictEqual((await app.inject({ method: 'DELETE', url: `/api/v1/admin/posts/${postId}`, headers: { authorization: `Bearer ${adminToken}` } })).statusCode, 200);
    assert.strictEqual((await app.inject({ method: 'DELETE', url: `/api/v1/admin/listings/${prodId}`, headers: { authorization: `Bearer ${adminToken}` } })).statusCode, 200);

    const logsRes = await app.inject({ method: 'GET', url: '/api/v1/admin/server/logs', headers: { authorization: `Bearer ${adminToken}` } });
    assert.strictEqual(logsRes.statusCode, 200);
    assert.ok(Array.isArray(logsRes.json().items));
    step('18. V2.2 PanelTagram 360° Kullanıcı Kontrolü + Disk Temizlikli İçerik Silme + Canlı Loglar');


    // 19. V2.3: Oda/Blok Rozeti + Gönderi Anketi (Poll) + 7 Günlük Yemek Takvimi + Takas İlanı
    const setBr = await app.inject({
      method: 'PATCH',
      url: '/api/v1/users/me/settings',
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { blockRoom: 'A-304 1' },
    });
    assert.strictEqual(setBr.statusCode, 200);
    const veliProf = await app.inject({ method: 'GET', url: `/api/v1/profiles/${veliId}`, headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(veliProf.statusCode, 200);
    assert.strictEqual(veliProf.json().user.block_room, 'A-304 1');

    // Post Poll by Veli (Ali already posted today, Veli hasn't)
    const pollPost = await app.inject({
      method: 'POST',
      url: '/api/v1/posts',
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { caption: 'Bu akşam kütüphane mi halı saha mı?', pollOptions: ['Kütüphane', 'Halı Saha', 'Çay Ocağı'] },
    });
    assert.strictEqual(pollPost.statusCode, 201);
    const pollPostId = pollPost.json().id;
    const voteRes = await app.inject({
      method: 'POST',
      url: `/api/v1/posts/${pollPostId}/poll/vote`,
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { optionIndex: 1 },
    });
    assert.strictEqual(voteRes.statusCode, 200);
    assert.strictEqual(voteRes.json().poll.totalVotes, 1);
    assert.strictEqual(voteRes.json().poll.myVote, 1);

    // 7-day Menu Calendar
    const weekMenu = await app.inject({ method: 'GET', url: '/api/v1/menu/week', headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(weekMenu.statusCode, 200);
    assert.strictEqual(weekMenu.json().days.length, 7);

    // Takas (Swap) must be blocked (400) per v2.7+ policy; test normal PRODUCT instead
    const swapBlocked = await app.inject({
      method: 'POST',
      url: '/api/v1/listings',
      headers: { authorization: `Bearer ${veliToken}` },
      payload: {
        listingType: 'PRODUCT',
        title: 'Casio Bilimsel Hesap Makinesi',
        category: 'Elektronik',
        priceTry: 0,
        condition: 'IYI',
        description: 'Sadece takaslık, sorunsuz çalışır.',
        isSwap: true,
        swapWanted: 'Masa lambası veya termo bardak',
      },
    });
    assert.strictEqual(swapBlocked.statusCode, 400, `Swap listing should be blocked (400), got ${swapBlocked.statusCode}`);
    const prod2 = await app.inject({
      method: 'POST',
      url: '/api/v1/listings',
      headers: { authorization: `Bearer ${veliToken}` },
      payload: {
        listingType: 'PRODUCT',
        title: 'Casio Bilimsel Hesap Makinesi',
        category: 'Elektronik',
        priceTry: 350,
        condition: 'IYI',
        description: 'Sorunsuz çalışır durumda hesap makinesi.',
      },
    });
    assert.strictEqual(prod2.statusCode, 201);
    const prod2Id = prod2.json().id;
    const qRow = getDb().prepare("SELECT id FROM moderation_queue WHERE entity_id = ? AND status = 'PENDING'").get(prod2Id);
    await app.inject({
      method: 'POST',
      url: `/api/v1/admin/moderation/${qRow.id}/decide`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { action: 'APPROVE' },
    });
    const prod2ListRes = await app.inject({ method: 'GET', url: '/api/v1/listings?listingType=PRODUCT', headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(prod2ListRes.statusCode, 200);
    assert.ok(prod2ListRes.json().items.some((x) => x.id === prod2Id));
    step('19. V2.3 Oda/Blok Rozeti + Gönderi Anketi + 7 Günlük Yemek Takvimi + Takas 400 Politikası');

    // 20. V2.3: Hikaye Yanıtı -> DM Akışı
    const storyId = getDb().prepare("SELECT id FROM stories WHERE user_id = ? LIMIT 1").get(aliId)?.id
      || (() => {
        const sid = 'sty_test_v23';
        getDb().prepare("INSERT INTO stories (id, user_id, caption, file_path, url, size_bytes, moderation_status, expires_at, created_at) VALUES (?, ?, 'Test hikaye', '/tmp/none', '/media/none.webp', 100, 'PUBLISHED', '2099-01-01T00:00:00.000Z', '2026-01-01T00:00:00.000Z')").run(sid, aliId);
        return sid;
      })();
    const stReply = await app.inject({
      method: 'POST',
      url: `/api/v1/stories/${storyId}/reply`,
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { body: 'Çok iyi çıkmış abi!' },
    });
    assert.strictEqual(stReply.statusCode, 201);
    assert.ok(stReply.json().threadId && stReply.json().messageId);
    step('20. V2.3 Hikaye Yanıtı (Story Reply -> DM)');

    // 21. V2.3: Canlı Kelime Kara Listesi + Yeni Üye Onay Modu
    const addBw = await app.inject({
      method: 'POST',
      url: '/api/v1/admin/moderation/banned-words',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { word: 'yasaktestkelime', note: 'Test kara liste' },
    });
    assert.strictEqual(addBw.statusCode, 201);
    const bwId = addBw.json().id;
    const bwList = await app.inject({ method: 'GET', url: '/api/v1/admin/moderation/banned-words', headers: { authorization: `Bearer ${adminToken}` } });
    assert.ok(bwList.json().items.some((w) => w.id === bwId));
    // Comment containing custom banned word should be quarantined
    const badCmt = await app.inject({
      method: 'POST',
      url: `/api/v1/posts/${pollPostId}/comments`,
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { body: 'Bu yorumda yasaktestkelime geçiyor' },
    });
    assert.strictEqual(badCmt.statusCode, 201);
    assert.strictEqual(badCmt.json().quarantined, true);
    assert.strictEqual((await app.inject({ method: 'DELETE', url: `/api/v1/admin/moderation/banned-words/${bwId}`, headers: { authorization: `Bearer ${adminToken}` } })).statusCode, 200);

    // Enable signup admin approval mode
    await app.inject({
      method: 'PATCH',
      url: '/api/v1/admin/server/settings',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { require_admin_approval_for_signup: 'true' },
    });
    const pendReg = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register',
      payload: {
        username: 'onay_bekleyen',
        displayName: 'Onay Bekleyen Öğrenci',
        email: 'onay@biga.edu.tr',
        phoneE164: '+905557776655',
        password: 'Password123!',
        blockRoom: 'B-102 2',
      },
    });
    assert.strictEqual(pendReg.statusCode, 201);
    assert.strictEqual(pendReg.json().pendingApproval, true);
    const pendUid = pendReg.json().user.id;
    // Login should be blocked until approved
    const blockedLogin = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: { identifier: 'onay_bekleyen', password: 'Password123!' },
    });
    assert.strictEqual(blockedLogin.statusCode, 403);
    // PanelTagram lists and approves user
    const pendList = await app.inject({ method: 'GET', url: '/api/v1/admin/users/pending-approval', headers: { authorization: `Bearer ${adminToken}` } });
    assert.ok(pendList.json().items.some((u) => u.id === pendUid));
    const approveSignupRes = await app.inject({
      method: 'POST',
      url: `/api/v1/admin/users/${pendUid}/approve-signup`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { decision: 'APPROVE' },
    });
    assert.strictEqual(approveSignupRes.statusCode, 200);
    // Now login succeeds!
    const okLogin = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: { identifier: 'onay_bekleyen', password: 'Password123!' },
    });
    assert.strictEqual(okLogin.statusCode, 200);
    assert.strictEqual(okLogin.json().user.block_room, 'B-102 2');
    step('21. V2.3 Canlı Kelime Kara Listesi + Yeni Üye Yönetici Onayı Modu');

    // 22. V2.3: PanelTagram İstatistik Grafikleri + Telegram SQLite Yedek Gönderimi
    const analytics = await app.inject({ method: 'GET', url: '/api/v1/admin/analytics', headers: { authorization: `Bearer ${adminToken}` } });
    assert.strictEqual(analytics.statusCode, 200);
    assert.strictEqual(analytics.json().days.length, 7);
    assert.ok(analytics.json().totals.totalUsers >= 3);

    const tgBackup = await app.inject({ method: 'POST', url: '/api/v1/admin/server/backup-telegram', headers: { authorization: `Bearer ${adminToken}` } });
    assert.strictEqual(tgBackup.statusCode, 200);
    assert.ok(tgBackup.json().backupFile.endsWith('.db'));
    step('22. V2.3 PanelTagram 7 Günlük İstatistik Grafikleri + Telegram SQLite Yedek Gönderimi');


    // 23. V2.4: PanelTagram Resmi Kullanıcı Etiketleri & Görevli Rolü (Sadece Yönetici)
    const studentBadgeTry = await app.inject({
      method: 'PATCH',
      url: `/api/v1/admin/users/${veliId}/badge`,
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { customBadge: 'Sahte Yönetici', staffRole: 'DORM_OFFICER' },
    });
    assert.strictEqual(studentBadgeTry.statusCode, 403, 'Students must NEVER assign badges');

    const badgeRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/admin/users/${veliId}/badge`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { customBadge: 'Yurt Memuru', staffRole: 'DORM_OFFICER' },
    });
    assert.strictEqual(badgeRes.statusCode, 200);
    assert.strictEqual(badgeRes.json().customBadge, 'Yurt Memuru');

    const veliBadgeProf = await app.inject({ method: 'GET', url: `/api/v1/profiles/${veliId}`, headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(veliBadgeProf.json().user.custom_badge, 'Yurt Memuru');
    step('23. V2.4 PanelTagram Resmi Kullanıcı Etiketi & Görevli Rolü Atama (Sadece Yönetici)');

    // 24. V2.4: Çamaşırhane Randevu Takvimi + Zincirli Kurutma + Yedek Sırası + Görevli HTML Paneli
    const staffPanelHtml = await app.inject({ method: 'GET', url: '/camasirhane-ekrani' });
    assert.strictEqual(staffPanelHtml.statusCode, 200);
    assert.ok(staffPanelHtml.body.toLocaleLowerCase('tr-TR').includes('çamaşırhane görevli paneli'));

    // Admin creates a new laundry staff account & updates settings
    const createStaff = await app.inject({
      method: 'POST',
      url: '/api/v1/admin/laundry/staff',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { username: 'mehmet_camasir', displayName: 'Mehmet Görevli', password: 'StaffPassword123!' },
    });
    assert.strictEqual(createStaff.statusCode, 201);

    const staffLogin = await app.inject({
      method: 'POST',
      url: '/api/v1/laundry/staff/login',
      payload: { username: 'mehmet_camasir', password: 'StaffPassword123!' },
    });
    assert.strictEqual(staffLogin.statusCode, 200);
    const staffToken = staffLogin.json().token;

    // Staff starts shift -> visible on student schedule
    const shiftRes = await app.inject({
      method: 'POST',
      url: '/api/v1/laundry/staff/shift',
      headers: { authorization: `Bearer ${staffToken}` },
      payload: { onDuty: true },
    });
    assert.strictEqual(shiftRes.statusCode, 200);

    const sched1 = await app.inject({ method: 'GET', url: '/api/v1/laundry/schedule', headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(sched1.statusCode, 200);
    assert.strictEqual(sched1.json().onDutyStaff.displayName, 'Mehmet Görevli');
    assert.ok(sched1.json().slots.length >= 10);

    // Student books Wash + chained Dry
    const bookRes = await app.inject({
      method: 'POST',
      url: '/api/v1/laundry/bookings',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { startTime: '14:00', kind: 'WASH', chainDry: true, roomNo: 'A-204' },
    });
    assert.strictEqual(bookRes.statusCode, 201);
    const bookingId = bookRes.json().id;
    assert.ok(bookRes.json().dryBooking && bookRes.json().dryBooking.startTime === '15:00');

    // Waitlist join
    const wlRes = await app.inject({
      method: 'POST',
      url: '/api/v1/laundry/waitlist',
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { startTime: '14:00', kind: 'WASH' },
    });
    assert.strictEqual(wlRes.statusCode, 201);

    // Staff views calendar, starts wash, finishes wash, nudges student, marks machine fault
    const staffCal = await app.inject({ method: 'GET', url: '/api/v1/laundry/staff/calendar', headers: { authorization: `Bearer ${staffToken}` } });
    assert.strictEqual(staffCal.statusCode, 200);
    assert.ok(staffCal.json().bookings.some((b) => b.id === bookingId));
    const firstMachineId = staffCal.json().machines[0].id;

    assert.strictEqual((await app.inject({
      method: 'POST',
      url: `/api/v1/laundry/staff/bookings/${bookingId}/status`,
      headers: { authorization: `Bearer ${staffToken}` },
      payload: { status: 'WASHING' },
    })).statusCode, 200);
    assert.strictEqual((await app.inject({
      method: 'POST',
      url: `/api/v1/laundry/staff/bookings/${bookingId}/status`,
      headers: { authorization: `Bearer ${staffToken}` },
      payload: { status: 'WASH_DONE' },
    })).statusCode, 200);
    assert.strictEqual((await app.inject({
      method: 'POST',
      url: `/api/v1/laundry/staff/bookings/${bookingId}/nudge`,
      headers: { authorization: `Bearer ${staffToken}` },
      payload: {},
    })).statusCode, 200);
    assert.strictEqual((await app.inject({
      method: 'PATCH',
      url: `/api/v1/laundry/staff/machines/${firstMachineId}/fault`,
      headers: { authorization: `Bearer ${staffToken}` },
      payload: { isOutOfOrder: true },
    })).statusCode, 200);
    step('24. V2.4 Çamaşırhane Takvim Randevu + Zincirli Kurutma + Görevli Vardiyası + HTML Paneli');

    // 25. V2.4: Oda Bazlı Arıza / Teknik Talep Sistemi
    const tktCreate = await app.inject({
      method: 'POST',
      url: '/api/v1/tickets',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { roomNo: 'A-204', category: 'Su / Tesisat', title: 'Lavabo musluğu damlatıyor', description: 'Gece boyunca damlama yapıyor, conta değişimi gerekiyor.' },
    });
    assert.strictEqual(tktCreate.statusCode, 201);
    const ticketId = tktCreate.json().id;

    // Veli (who has staff_role=DORM_OFFICER) can view and update tickets!
    const tktAdminList = await app.inject({ method: 'GET', url: '/api/v1/admin/tickets', headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(tktAdminList.statusCode, 200);
    assert.ok(tktAdminList.json().items.some((t) => t.id === ticketId));

    const tktPatch = await app.inject({
      method: 'PATCH',
      url: `/api/v1/admin/tickets/${ticketId}`,
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { status: 'RESOLVED', adminNote: 'Tesisat ustası contayı yeniledi.' },
    });
    assert.strictEqual(tktPatch.statusCode, 200);

    const myTickets = await app.inject({ method: 'GET', url: '/api/v1/tickets', headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(myTickets.json().items[0].status, 'RESOLVED');
    step('25. V2.4 Oda Bazlı Arıza / Teknik Talep Sistemi + Yurt Memuru Çözüm Akışı');

    // 26. V2.4: Duyuru Okundu Takibi + İdareye Gizli Öneri Kutusu + Yurt İdaresi HTML Paneli
    const mgmtHtml = await app.inject({ method: 'GET', url: '/yurt-yonetimi' });
    assert.strictEqual(mgmtHtml.statusCode, 200);
    assert.ok(mgmtHtml.body.toLocaleLowerCase('tr-TR').includes('yurt idaresi paneli'));

    const annList = await app.inject({ method: 'GET', url: '/api/v1/v3/announcements', headers: { authorization: `Bearer ${aliToken}` } });
    if (annList.json().items.length > 0) {
      const annId = annList.json().items[0].id;
      const readRes = await app.inject({ method: 'POST', url: `/api/v1/v3/announcements/${annId}/read`, headers: { authorization: `Bearer ${aliToken}` } });
      assert.strictEqual(readRes.statusCode, 200);
      assert.ok(readRes.json().readCount >= 1);
    }

    const fbCreate = await app.inject({
      method: 'POST',
      url: '/api/v1/management/feedback',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { category: 'Etüt Salonu', subject: 'Gece çalışma masaları', body: 'Etüt salonundaki priz sayısı artırılabilir mi?' },
    });
    assert.strictEqual(fbCreate.statusCode, 201);
    const fbId = fbCreate.json().id;

    const fbReply = await app.inject({
      method: 'PATCH',
      url: `/api/v1/admin/management/feedback/${fbId}`,
      headers: { authorization: `Bearer ${veliToken}` },
      payload: { status: 'REPLIED', adminReply: 'Talebiniz değerlendirmeye alındı, bu hafta ek priz takılacak.' },
    });
    assert.strictEqual(fbReply.statusCode, 200);

    const ovRes = await app.inject({ method: 'GET', url: '/api/v1/admin/management/overview', headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(ovRes.statusCode, 200);
    assert.ok(ovRes.json().kpis.todayLaundry >= 1);
    step('26. V2.4 Duyuru Okundu Sayacı + İdareye Öneri Kutusu + Yurt Yönetimi HTML Paneli');


    // 27. V2.5: Çamaşır Saatleri & Periyot Yönetimi (CRUD + Çakışma 409 + KYKTagram Anlık Yansıma)
    const perList = await app.inject({
      method: 'GET',
      url: '/api/v1/laundry/staff/periods',
      headers: { authorization: `Bearer ${staffToken}` },
    });
    assert.strictEqual(perList.statusCode, 200);
    assert.ok(perList.json().items.length >= 14, 'Default 08:00-22:00 periods should exist');

    // Add valid late period 22:00 - 23:00
    const perAdd = await app.inject({
      method: 'POST',
      url: '/api/v1/laundry/staff/periods',
      headers: { authorization: `Bearer ${staffToken}` },
      payload: { label: 'Gece Ek Seans', startTime: '22:00', endTime: '23:00', isActive: true },
    });
    assert.strictEqual(perAdd.statusCode, 201);
    const newPerId = perAdd.json().item.id;

    // Overlap check -> 409 Conflict
    const perOverlap = await app.inject({
      method: 'POST',
      url: '/api/v1/laundry/staff/periods',
      headers: { authorization: `Bearer ${staffToken}` },
      payload: { label: 'Çakışan Seans', startTime: '22:30', endTime: '23:30', isActive: true },
    });
    assert.strictEqual(perOverlap.statusCode, 409);

    // Invalid start >= end -> 400
    const perBad = await app.inject({
      method: 'POST',
      url: '/api/v1/laundry/staff/periods',
      headers: { authorization: `Bearer ${staffToken}` },
      payload: { label: 'Hatalı', startTime: '23:00', endTime: '22:00', isActive: true },
    });
    assert.strictEqual(perBad.statusCode, 400);

    // Verify KYKTagram schedule immediately includes the new 22:00 period
    const schedAfterAdd = await app.inject({
      method: 'GET',
      url: '/api/v1/laundry/schedule',
      headers: { authorization: `Bearer ${aliToken}` },
    });
    assert.strictEqual(schedAfterAdd.statusCode, 200);
    assert.ok(schedAfterAdd.json().slots.some((s) => s.startTime === '22:00' && s.label === 'Gece Ek Seans'));

    // Edit label & deactivate, then delete
    const perEdit = await app.inject({
      method: 'PATCH',
      url: `/api/v1/laundry/staff/periods/${newPerId}`,
      headers: { authorization: `Bearer ${staffToken}` },
      payload: { label: 'Gece Seansı Revize', isActive: false },
    });
    assert.strictEqual(perEdit.statusCode, 200);
    assert.strictEqual(perEdit.json().item.is_active, 0);

    const perDel = await app.inject({
      method: 'DELETE',
      url: `/api/v1/laundry/staff/periods/${newPerId}`,
      headers: { authorization: `Bearer ${staffToken}` },
    });
    assert.strictEqual(perDel.statusCode, 200);
    step('27. V2.5 Çamaşır Saatleri & Periyot Yönetimi (CRUD + 409 Çakışma + KYKTagram Anlık Yansıma)');

    // 28. V2.5: Çamaşırhanede Unutulan Eşya Bildirimi (Özel Kullanıcı + Tüm Öğrenciler + Teslim Edildi)
    const lostUserRes = await app.inject({
      method: 'POST',
      url: '/api/v1/laundry/staff/lost-items',
      headers: { authorization: `Bearer ${staffToken}` },
      payload: {
        machineId: 'wsh_1',
        itemType: 'Siyah Kapüşonlu Sweatshirt',
        description: 'Sol kolunda beyaz şerit var',
        targetMode: 'AUTO',
      },
    });
    assert.strictEqual(lostUserRes.statusCode, 201);
    const lostId1 = lostUserRes.json().id;
    assert.ok(lostUserRes.json().notifiedCount >= 1);

    const lostAllRes = await app.inject({
      method: 'POST',
      url: '/api/v1/laundry/staff/lost-items',
      headers: { authorization: `Bearer ${staffToken}` },
      payload: {
        machineLabel: 'Kurutma #2',
        itemType: 'Mavi Havlu',
        description: 'Kurutma sepetinde unutulmuş',
        targetMode: 'ALL',
      },
    });
    assert.strictEqual(lostAllRes.statusCode, 201);
    const lostId2 = lostAllRes.json().id;

    const studentLost = await app.inject({
      method: 'GET',
      url: '/api/v1/laundry/lost-items',
      headers: { authorization: `Bearer ${aliToken}` },
    });
    assert.strictEqual(studentLost.statusCode, 200);
    assert.ok(studentLost.json().items.some((i) => i.id === lostId2));

    // Staff delivers item -> closed & removed from student open list
    const deliverRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/laundry/staff/lost-items/${lostId1}/deliver`,
      headers: { authorization: `Bearer ${staffToken}` },
      payload: {},
    });
    assert.strictEqual(deliverRes.statusCode, 200);
    assert.strictEqual(deliverRes.json().status, 'DELIVERED');
    step('28. V2.5 Çamaşırhanede Unutulan Eşya Bildirimi (Hedefli/Genel + Teslim Edildi)');

    // 29. V2.5: Profil Çözümleme Kök Neden Doğrulaması (@username, ID, Büyük/Küçük Harf, me)
    const profAt = await app.inject({
      method: 'GET',
      url: '/api/v1/profiles/@ali_kyk',
      headers: { authorization: `Bearer ${veliToken}` },
    });
    assert.strictEqual(profAt.statusCode, 200);
    assert.strictEqual(profAt.json().user.username, 'ali_kyk');

    const profByIdV25 = await app.inject({
      method: 'GET',
      url: `/api/v1/profiles/${profAt.json().user.id}`,
      headers: { authorization: `Bearer ${veliToken}` },
    });
    assert.strictEqual(profByIdV25.statusCode, 200);
    assert.strictEqual(profByIdV25.json().user.username, 'ali_kyk');
    step('29. V2.5 Profil Çözümleme (@username, user_id, Büyük/Küçük Harf — Sıfır Profil Bulunamadı)');

    // 30. V2.5: Kullanıcı 6 Tür İçerik Silme + Başkasının İçeriğini Silememe (403 Forbidden)
    getDb().prepare('DELETE FROM spam_strikes').run();
    getDb().prepare('UPDATE users SET restricted_until = NULL').run();
    // Create a fresh post for Ali for Test 30
    const p30Form = buildMultipart({ caption: 'Test 30 silinecek gönderi #kyk' }, [
      { field: 'photos', filename: 'p30.png', contentType: 'image/png', buffer: TINY_PNG },
    ]);
    const p30Res = await app.inject({
      method: 'POST',
      url: '/api/v1/posts',
      headers: { authorization: `Bearer ${aliToken}`, ...p30Form.headers },
      payload: p30Form.payload,
    });
    assert.strictEqual(p30Res.statusCode, 201);
    const postId30 = p30Res.json().id;

    // 30a. Post Comment
    const cmtAdd = await app.inject({
      method: 'POST',
      url: `/api/v1/posts/${postId30}/comments`,
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { body: 'Silinecek deneme yorumum' },
    });
    assert.strictEqual(cmtAdd.statusCode, 201);
    const delCmtId = cmtAdd.json().id;
    const cmtForbid = await app.inject({ method: 'DELETE', url: `/api/v1/comments/${delCmtId}`, headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(cmtForbid.statusCode, 403);
    const cmtOk = await app.inject({ method: 'DELETE', url: `/api/v1/comments/${delCmtId}`, headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(cmtOk.statusCode, 200);

    // 30b. Menu Comment
    const mCmtAdd = await app.inject({
      method: 'POST',
      url: `/api/v1/menu/${menuDate}/comments`,
      headers: { authorization: `Bearer ${aliToken}` },
      payload: { body: 'Çorba çok sıcaktı test yorumu' },
    });
    assert.strictEqual(mCmtAdd.statusCode, 201);
    const delMcId = mCmtAdd.json().id;
    const mcForbid = await app.inject({ method: 'DELETE', url: `/api/v1/menu/comments/${delMcId}`, headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(mcForbid.statusCode, 403);
    const mcOk = await app.inject({ method: 'DELETE', url: `/api/v1/menu/comments/${delMcId}`, headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(mcOk.statusCode, 200);

    // 30c. Gel Event (fresh event for self-delete test)
    const gelCreate30 = await app.inject({
      method: 'POST',
      url: '/api/v1/gel',
      headers: { authorization: `Bearer ${aliToken}` },
      payload: {
        category: 'Sohbet / Çay',
        title: 'Test 30 Bahçede Çay',
        description: 'Silme testi etkinliği',
        locationText: 'Bahçe',
        neededCount: 2,
        eventTime: new Date(Date.now() + 7200 * 1000).toISOString(),
      },
    });
    assert.strictEqual(gelCreate30.statusCode, 201);
    const gelId30 = gelCreate30.json().id;
    const gelForbid = await app.inject({ method: 'DELETE', url: `/api/v1/gel/${gelId30}`, headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(gelForbid.statusCode, 403);
    const gelOk = await app.inject({ method: 'DELETE', url: `/api/v1/gel/${gelId30}`, headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(gelOk.statusCode, 200);

    // 30d. Listing (fresh listing for self-delete test)
    const lstForm30 = buildMultipart({
      listingType: 'PRODUCT',
      title: 'Test 30 Silinecek Masa Lambası',
      category: 'Oda Eşyası',
      priceTry: '200',
      condition: 'IYI',
      description: 'Temiz kullanılmış masa lambası',
    }, [{ field: 'photos', filename: 'l30.png', contentType: 'image/png', buffer: TINY_PNG }]);
    const lstCreate30 = await app.inject({
      method: 'POST',
      url: '/api/v1/listings',
      headers: { authorization: `Bearer ${aliToken}`, ...lstForm30.headers },
      payload: lstForm30.payload,
    });
    assert.strictEqual(lstCreate30.statusCode, 201);
    const listingId30 = lstCreate30.json().id;
    const lstForbid = await app.inject({ method: 'DELETE', url: `/api/v1/listings/${listingId30}`, headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(lstForbid.statusCode, 403);
    const lstOk = await app.inject({ method: 'DELETE', url: `/api/v1/listings/${listingId30}`, headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(lstOk.statusCode, 200);

    // 30e. Story (insert & delete)
    const stForm = buildMultipart({ caption: 'Silinecek hikaye' }, [
      { field: 'photo', filename: 'story.png', contentType: 'image/png', buffer: TINY_PNG },
    ]);
    const stCreate = await app.inject({
      method: 'POST',
      url: '/api/v1/stories',
      headers: { authorization: `Bearer ${aliToken}`, ...stForm.headers },
      payload: stForm.payload,
    });
    assert.strictEqual(stCreate.statusCode, 201);
    const delStId = stCreate.json().id;
    const stForbid = await app.inject({ method: 'DELETE', url: `/api/v1/stories/${delStId}`, headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(stForbid.statusCode, 403);
    const stOk = await app.inject({ method: 'DELETE', url: `/api/v1/stories/${delStId}`, headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(stOk.statusCode, 200);

    // 30f. Post (Veli 403, Ali 200)
    const pstForbid = await app.inject({ method: 'DELETE', url: `/api/v1/posts/${postId30}`, headers: { authorization: `Bearer ${veliToken}` } });
    assert.strictEqual(pstForbid.statusCode, 403);
    const pstOk = await app.inject({ method: 'DELETE', url: `/api/v1/posts/${postId30}`, headers: { authorization: `Bearer ${aliToken}` } });
    assert.strictEqual(pstOk.statusCode, 200);
    step('30. V2.5 6 Tür İçerik Sahiplik Silme (Post/Yorum/Hikaye/İlan/Gel/Menü) + 403 Güvenlik Duvarı');

    // 31. v5.1.1 Regresyon Testleri
    // 31a. Refresh token rotation
    const rtLogin = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: { identifier: 'ali_kyk', password: 'Password123!' },
    });
    assert.strictEqual(rtLogin.statusCode, 200);
    const oldRefresh = rtLogin.json().refreshToken;
    assert.ok(oldRefresh, 'Login should return refreshToken');
    const rtRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/refresh',
      payload: { refreshToken: oldRefresh },
    });
    assert.strictEqual(rtRes.statusCode, 200, `Refresh failed: ${rtRes.body}`);
    assert.ok(rtRes.json().accessToken && rtRes.json().refreshToken);
    assert.notStrictEqual(rtRes.json().refreshToken, oldRefresh, 'Refresh token must rotate');
    const aliRefreshedToken = rtRes.json().accessToken;

    // 31b. KYK AI ask (await fix + FTS5 5-column weights + live tools)
    const aiRes = await app.inject({
      method: 'POST',
      url: '/api/v1/v5/kyk-ai/ask',
      headers: { authorization: `Bearer ${aliRefreshedToken}` },
      payload: { query: 'Servis ve otobüs saatleri nelerdir?' },
    });
    assert.strictEqual(aiRes.statusCode, 200, `KYK AI failed: ${aiRes.body}`);
    assert.ok(typeof aiRes.json().answer === 'string' && aiRes.json().answer.trim().length > 0);

    // 31c. Image-only post (empty caption) must return 201, not 500
    const imgOnlyMp = buildMultipart({}, [{ field: 'photo', filename: 'imgonly.png', contentType: 'image/png', buffer: TINY_PNG }]);
    const imgOnlyPost = await app.inject({
      method: 'POST',
      url: '/api/v1/posts',
      headers: { ...imgOnlyMp.headers, authorization: `Bearer ${aliRefreshedToken}` },
      payload: imgOnlyMp.payload,
    });
    assert.strictEqual(imgOnlyPost.statusCode, 201, `Image-only post failed: ${imgOnlyPost.body}`);

    // 31d. dorm_announcements priority: 'IMPORTANT'
    const annImp = await app.inject({
      method: 'POST',
      url: '/api/v1/idare/announcements',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { title: 'Önemli Test Duyuru', body: 'Su kesintisi bilgisi.', priority: 'IMPORTANT', isPinned: true, sendPush: false },
    });
    assert.strictEqual(annImp.statusCode, 201, `IMPORTANT announcement failed: ${annImp.body}`);

    // 31e. users/me/settings themeMode: 'system'
    const themeRes = await app.inject({
      method: 'PATCH',
      url: '/api/v1/users/me/settings',
      headers: { authorization: `Bearer ${aliRefreshedToken}` },
      payload: { themeMode: 'system' },
    });
    assert.strictEqual(themeRes.statusCode, 200, `themeMode system failed: ${themeRes.body}`);

    // 31f. POST /api/v1/idare/menu + PUT /api/v1/admin/menu/:date
    const testMenuDate = '2026-12-28';
    const idareMenu = await app.inject({
      method: 'POST',
      url: '/api/v1/idare/menu',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { menuDate: testMenuDate, breakfast: ['Çay', 'Peynir'], dinner: ['Mercimek', 'Pilav'] },
    });
    assert.ok(idareMenu.statusCode === 200 || idareMenu.statusCode === 201, `idare/menu POST failed: ${idareMenu.body}`);
    const updMenu = await app.inject({
      method: 'PUT',
      url: `/api/v1/admin/menu/${testMenuDate}`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { breakfast: ['Çay', 'Simit'], dinner: ['Tarhana', 'Köfte'] },
    });
    assert.strictEqual(updMenu.statusCode, 200, `admin/menu PUT failed: ${updMenu.body}`);

    // 31g. Cannot cancel COMPLETED laundry booking (409)
    getDb().prepare("UPDATE laundry_bookings SET status = 'COMPLETED' WHERE id = ?").run(bookingId);
    const cancelCompleted = await app.inject({
      method: 'DELETE',
      url: `/api/v1/laundry/bookings/${bookingId}`,
      headers: { authorization: `Bearer ${aliRefreshedToken}` },
    });
    assert.strictEqual(cancelCompleted.statusCode, 409, `Cancel completed booking should be 409, got ${cancelCompleted.statusCode}`);

    // 31h. MODERATOR blocked from issuing SUPER_ADMIN temp-login-code (403)
    const modReg = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register',
      payload: {
        username: 'mod_test',
        displayName: 'Mod Test',
        email: 'mod.test@biga.edu.tr',
        phoneE164: '+905553332211',
        password: 'Password123!',
        roomCode: 'C-101',
        bedNo: '1',
      },
    });
    assert.strictEqual(modReg.statusCode, 201);
    const modId = modReg.json().user.id;
    getDb().prepare("UPDATE users SET role = 'MODERATOR', approval_status = 'APPROVED' WHERE id = ?").run(modId);
    const modLogin = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: { identifier: 'mod_test', password: 'Password123!' },
    });
    assert.strictEqual(modLogin.statusCode, 200);
    const superAdminId = getDb().prepare("SELECT id FROM users WHERE role = 'SUPER_ADMIN' LIMIT 1").get().id;
    const modEsc = await app.inject({
      method: 'POST',
      url: `/api/v1/admin/users/${superAdminId}/temp-login-code`,
      headers: { authorization: `Bearer ${modLogin.json().accessToken}` },
    });
    assert.strictEqual(modEsc.statusCode, 403, `MODERATOR temp-login-code on SUPER_ADMIN should be 403, got ${modEsc.statusCode}`);

    // 31i. DELETE /api/v1/account/me requires confirm: 'SIL'
    const delNoConfirm = await app.inject({
      method: 'DELETE',
      url: '/api/v1/account/me',
      headers: { authorization: `Bearer ${aliRefreshedToken}` },
    });
    assert.strictEqual(delNoConfirm.statusCode, 400, `account/me DELETE without confirm should be 400, got ${delNoConfirm.statusCode}`);
    step('31. v5.1.1 Regresyon Testleri (Refresh Rotation, KYK AI, Görsel-Only Post, IMPORTANT Duyuru, Tema, Menü, Çamaşır 409, Mod 403, Hesap Sil Onayı)');

    // 32. v5.2.1 Güvenlik Sertleştirme Testleri
    const wsTicketUnauth = await app.inject({ method: 'POST', url: '/api/v1/ws/ticket' });
    assert.strictEqual(wsTicketUnauth.statusCode, 401, 'WS ticket without Bearer must return 401');
    const wsTicketOk = await app.inject({
      method: 'POST',
      url: '/api/v1/ws/ticket',
      headers: { authorization: `Bearer ${aliRefreshedToken}` },
    });
    assert.strictEqual(wsTicketOk.statusCode, 200);
    assert.ok(wsTicketOk.json().ticket && wsTicketOk.json().ticket.length >= 32, 'WS ticket must be strong random token');

    const cspHeader = String(h.headers['content-security-policy'] || '');
    assert.ok(cspHeader.includes("object-src 'none'"), 'Strict CSP must block object-src');
    assert.ok(!cspHeader.includes('unsafe-eval'), 'Strict CSP must not allow unsafe-eval');
    assert.strictEqual(h.headers['cross-origin-opener-policy'], 'same-origin');

    const { encryptBufferAesGcm, decryptBufferAesGcm } = require('../src/utils/crypto');
    const { redactUrl } = require('../src/services/logBuffer');
    const secSample = Buffer.from('SQLite-test-backup-payload');
    const secKey = 'test_backup_key_minimum_32_characters!!';
    assert.deepStrictEqual(decryptBufferAesGcm(encryptBufferAesGcm(secSample, secKey), secKey), secSample);
    assert.strictEqual(redactUrl('/ws/realtime?token=secret_jwt&ok=1'), '/ws/realtime?token=[REDACTED]&ok=1');
    step('32. v5.2.1 Güvenlik Sertleştirme Testleri (WS Bilet, Sıkı CSP, AES-256-GCM Yedek, Log Redaction)');

    console.log(`\n=== KYKTagram v${require('../package.json').version} E2E TEST SONUÇLARI ===`);
    for (const r of results) console.log(r);
    console.log(`TOPLAM: ${results.length}/${results.length} BAŞARILI\n`);
  } finally {
    await app.close();
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

run().catch((err) => {
  console.error('E2E TEST HATA:', err);
  process.exit(1);
});
