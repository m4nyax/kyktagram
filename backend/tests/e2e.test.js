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
    assert.strictEqual(h.json().version, '2.0.0');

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
        phoneE164: '+905551112233',
        password: 'Password123!',
        emailOtpCode: firstCode,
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

    // 9. P0.7 + P1.1 + P1.2: Listings (Product + Service) -> Panel Approval Queue
    const svcMp = buildMultipart(
      {
        listingType: 'SERVICE',
        serviceCategory: 'Yurt Berberi',
        title: 'B Blok Saç Sakal Kesimi',
        priceTry: '150',
        pricingNote: 'Saç 100 TL, Saç+Sakal 150 TL',
        availabilityHours: 'Her akşam 19:00-23:00',
        description: 'Profesyonel makine ile temiz kesim yapıyorum.',
      },
      [{ field: 'photo', filename: 'barber.png', contentType: 'image/png', buffer: TINY_PNG }]
    );
    const svcRes = await app.inject({
      method: 'POST',
      url: '/api/v1/listings',
      headers: { ...svcMp.headers, authorization: `Bearer ${aliToken}` },
      payload: svcMp.payload,
    });
    assert.strictEqual(svcRes.statusCode, 201, `Service listing failed: ${svcRes.body}`);
    assert.strictEqual(svcRes.json().moderationStatus, 'PENDING_MODERATION');
    const svcId = svcRes.json().id;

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
      url: `/api/v1/admin/listings/${svcId}/review`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { decision: 'APPROVE' },
    });
    assert.strictEqual(approveRes.statusCode, 200);

    // Now visible in SERVICE filter!
    const pubAfter = await app.inject({
      method: 'GET',
      url: '/api/v1/listings?listingType=SERVICE',
      headers: { authorization: `Bearer ${veliToken}` },
    });
    assert.strictEqual(pubAfter.json().items.length, 1);
    assert.strictEqual(pubAfter.json().items[0].service_category, 'Yurt Berberi');
    step('9. Hizmet İlanı + Panel Onay Kuyruğu + İlanlarım + Yayınlama');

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

    console.log('\n=== KYKTagram v2.0.0 E2E TEST SONUÇLARI ===');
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
