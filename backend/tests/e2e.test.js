const assert = require('assert');
const fs = require('fs');
const path = require('path');
const os = require('os');
const sharp = require('sharp');
const { buildServer } = require('../src/server');
const config = require('../src/config');

async function runTests() {
  const tmpDb = path.join(os.tmpdir(), `kyktagram-test-${Date.now()}.db`);
  const app = await buildServer({ dbPath: tmpDb, logger: false });

  try {
    let passed = 0;
    const step = (name) => {
      passed += 1;
      console.log(`  [OK #${passed}] ${name}`);
    };

    // 1. Sağlık ve yerel durum sayfası
    const healthRes = await app.inject({ method: 'GET', url: '/health' });
    assert.strictEqual(healthRes.statusCode, 200);
    assert.strictEqual(healthRes.json().dorm, 'Ahmet Bican Erkek KYK');
    step('Sunucu sağlığı ve Ahmet Bican Erkek KYK varsayılanı');

    // 2. Studio dinamik vitrin (5 ürün + marka logosu)
    const studioRes = await app.inject({ method: 'GET', url: '/api/v1/studio/products' });
    assert.strictEqual(studioRes.statusCode, 200);
    const studioData = studioRes.json();
    assert.strictEqual(studioData.products.length, 5);
    assert.strictEqual(studioData.studio.contactEmail, 'sayinenes66123@gmail.com');
    step('Salyasümükoğulları Studio 5 ürün vitrini (Vara, SalyaSpotLog, SalyaKasa, SalyaDpi, SalyaBelge)');

    // 3. Süper Admin girişi
    const adminLogin = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: {
        identifier: config.bootstrapAdmin.username,
        password: config.bootstrapAdmin.password,
        deviceId: 'admin-dev-1',
      },
    });
    assert.strictEqual(adminLogin.statusCode, 200);
    const adminToken = adminLogin.json().accessToken;
    step('PanelTagram Süper Yönetici girişi');

    // 4. Seçenek B: 0 TL Telegram request_contact + Gmail SMTP E-posta OTP ile öğrenci kaydı
    const tgStart = await app.inject({ method: 'POST', url: '/api/v1/auth/otp/telegram/start' });
    assert.strictEqual(tgStart.statusCode, 200);
    const { sessionToken } = tgStart.json();

    // Telegram webhook simülasyonu (/start + contact)
    await app.inject({
      method: 'POST',
      url: '/api/v1/auth/otp/telegram/webhook',
      payload: { message: { chat: { id: 987654 }, text: `/start verify_${sessionToken}` } },
    });
    await app.inject({
      method: 'POST',
      url: '/api/v1/auth/otp/telegram/webhook',
      payload: {
        message: {
          chat: { id: 987654 },
          from: { id: 987654 },
          contact: { user_id: 987654, phone_number: '+905321112233' },
        },
      },
    });
    const tgStatus = await app.inject({ method: 'GET', url: `/api/v1/auth/otp/telegram/status/${sessionToken}` });
    assert.strictEqual(tgStatus.json().verified, true);

    const emailOtpRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/otp/email/send',
      payload: { email: 'ogrenci1@ogr.edu.tr' },
    });
    const otpCode = emailOtpRes.json().devPreviewCode;
    assert.ok(otpCode && otpCode.length === 6);

    const reg1 = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register',
      payload: {
        username: 'mehmet_kyk',
        displayName: 'Mehmet Yılmaz',
        email: 'ogrenci1@ogr.edu.tr',
        phoneE164: '+905321112233',
        password: 'GucluSifre123!',
        emailOtpCode: otpCode,
        telegramSessionToken: sessionToken,
        deviceId: 'student-dev-1',
      },
    });
    assert.strictEqual(reg1.statusCode, 201);
    const student1Token = reg1.json().accessToken;
    const student1Id = reg1.json().user.id;
    step('Seçenek B (Telegram request_contact + Gmail SMTP OTP) öğrenci kaydı');

    // İkinci öğrenci
    const reg2 = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register',
      payload: {
        username: 'ali_kyk',
        displayName: 'Ali Kaya',
        email: 'ogrenci2@ogr.edu.tr',
        phoneE164: '+905334445566',
        password: 'GucluSifre456!',
        deviceId: 'student-dev-2',
      },
    });
    assert.strictEqual(reg2.statusCode, 201);
    const student2Token = reg2.json().accessToken;
    const student2Id = reg2.json().user.id;

    // 5. Gizlilik kontrolü: Profil uç noktası tel & e-posta DÖNMEMELİ
    const profRes = await app.inject({
      method: 'GET',
      url: '/api/v1/profiles/mehmet_kyk',
      headers: { authorization: `Bearer ${student2Token}` },
    });
    assert.strictEqual(profRes.statusCode, 200);
    assert.strictEqual(profRes.json().user.email, undefined);
    assert.strictEqual(profRes.json().user.phone_e164, undefined);
    step('Gizlilik: Diğer öğrencilere telefon ve e-posta kesinlikle gizli');

    // 6. Günlük 1 Post Sınırı (UTC+3)
    const p1 = await app.inject({
      method: 'POST',
      url: '/api/v1/posts',
      headers: { authorization: `Bearer ${student1Token}` },
      payload: { caption: 'Ahmet Bican KYK bahçesinde akşam çayı #kyk #cay' },
    });
    assert.strictEqual(p1.statusCode, 201);
    assert.strictEqual(p1.json().moderationStatus, 'PUBLISHED');
    const post1Id = p1.json().id;

    const p1Second = await app.inject({
      method: 'POST',
      url: '/api/v1/posts',
      headers: { authorization: `Bearer ${student1Token}` },
      payload: { caption: 'Aynı gün ikinci post denemesi' },
    });
    assert.strictEqual(p1Second.statusCode, 429);
    assert.strictEqual(p1Second.json().code, 'DAILY_POST_LIMIT_REACHED');
    step('Günlük 1 post limiti sunucu tarafında kesin zorlandı');

    // 7. Filtreleme & Karantina (küfür + gizli telefon + link + reklam) -> PanelTagram Onay/Red
    const badComment = await app.inject({
      method: 'POST',
      url: `/api/v1/posts/${post1Id}/comments`,
      headers: { authorization: `Bearer ${student2Token}` },
      payload: { body: 'Bana sıfır beş yüz otuz iki yüz on bir ulaş insta: test_hesap https://reklam.com' },
    });
    assert.strictEqual(badComment.statusCode, 201);
    assert.strictEqual(badComment.json().quarantined, true);

    const modQueue = await app.inject({
      method: 'GET',
      url: '/api/v1/admin/moderation?status=PENDING',
      headers: { authorization: `Bearer ${adminToken}` },
    });
    assert.ok(modQueue.json().items.length >= 1);
    const qItem = modQueue.json().items[0];
    const modDecide = await app.inject({
      method: 'POST',
      url: `/api/v1/admin/moderation/${qItem.id}/decide`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { action: 'REJECT_AND_WARN', note: 'Telefon numarası ve link paylaşımı yasaktır.' },
    });
    assert.strictEqual(modDecide.statusCode, 200);
    step('Otomatik filtre -> Karantina -> PanelTagram Reddet+Uyar akışı');

    // 8. Çift tık beğeni, kaydetme, arama ve şikayet
    const likeRes = await app.inject({
      method: 'POST',
      url: `/api/v1/posts/${post1Id}/like`,
      headers: { authorization: `Bearer ${student2Token}` },
    });
    assert.strictEqual(likeRes.json().likesCount, 1);

    await app.inject({
      method: 'POST',
      url: `/api/v1/posts/${post1Id}/save`,
      headers: { authorization: `Bearer ${student2Token}` },
    });
    const savedRes = await app.inject({
      method: 'GET',
      url: '/api/v1/users/me/saved',
      headers: { authorization: `Bearer ${student2Token}` },
    });
    assert.strictEqual(savedRes.json().posts.length, 1);

    const searchRes = await app.inject({
      method: 'GET',
      url: '/api/v1/search?q=%23kyk',
      headers: { authorization: `Bearer ${student2Token}` },
    });
    assert.ok(searchRes.json().posts.length >= 1);
    step('Beğeni, kaydetme ve #etiket arama');

    // 9. İlan + Gelişmiş Filtre + Gel Etkinlik + DM Filtresi
    const listCreate = await app.inject({
      method: 'POST',
      url: '/api/v1/listings',
      headers: { authorization: `Bearer ${student1Token}` },
      payload: {
        title: 'Casio Bilimsel Hesap Makinesi',
        category: 'Elektronik',
        priceTry: 350,
        condition: 'AZ_KULLANILMIS',
        description: 'Mühendislik sınavları için tertemiz, kutulu.',
      },
    });
    assert.strictEqual(listCreate.statusCode, 201);

    const listFilter = await app.inject({
      method: 'GET',
      url: '/api/v1/listings?category=Elektronik&maxPrice=400',
      headers: { authorization: `Bearer ${student2Token}` },
    });
    assert.strictEqual(listFilter.json().items.length, 1);

    const gelCreate = await app.inject({
      method: 'POST',
      url: '/api/v1/gel',
      headers: { authorization: `Bearer ${student1Token}` },
      payload: {
        category: 'Halı Saha',
        title: 'Akşam 21:00 Halı Saha 2 Kişi Lazım',
        description: 'Yurt yanı saha, kaleci ve defans aranıyor.',
        eventTime: new Date(Date.now() + 86400000).toISOString(),
        locationText: 'Ahmet Bican KYK Yanı Halı Saha',
        neededCount: 2,
      },
    });
    assert.strictEqual(gelCreate.statusCode, 201);

    const dmBad = await app.inject({
      method: 'POST',
      url: '/api/v1/dm/send',
      headers: { authorization: `Bearer ${student2Token}` },
      payload: { recipientId: student1Id, body: 'Numaram 0532 111 22 33 wpden yaz' },
    });
    assert.strictEqual(dmBad.statusCode, 422);

    const dmOk = await app.inject({
      method: 'POST',
      url: '/api/v1/dm/send',
      headers: { authorization: `Bearer ${student2Token}` },
      payload: { recipientId: student1Id, body: 'Merhaba hesap makinesi hala duruyor mu?' },
    });
    assert.strictEqual(dmOk.statusCode, 201);
    step('İlan filtreleme, Gel etkinlik ve DM telefon/link filtresi');

    // 10. Engelleme & Susturma
    await app.inject({
      method: 'POST',
      url: `/api/v1/users/${student1Id}/block`,
      headers: { authorization: `Bearer ${student2Token}` },
    });
    const dmBlocked = await app.inject({
      method: 'POST',
      url: '/api/v1/dm/send',
      headers: { authorization: `Bearer ${student2Token}` },
      payload: { recipientId: student1Id, body: 'Engelli deneme' },
    });
    assert.strictEqual(dmBlocked.statusCode, 403);
    step('Kullanıcı engelleme ve DM engeli');

    // 11. PanelTagram Geçici Giriş Kodu + Banlama (anında oturum düşürme + yeniden kayıt engeli)
    const tempCodeRes = await app.inject({
      method: 'POST',
      url: `/api/v1/admin/users/${student1Id}/temp-login-code`,
      headers: { authorization: `Bearer ${adminToken}` },
    });
    assert.strictEqual(tempCodeRes.statusCode, 200);
    const { tempLoginCode } = tempCodeRes.json();

    const tempLogin = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: { identifier: 'mehmet_kyk', tempCode: tempLoginCode, deviceId: 'student-dev-1' },
    });
    assert.strictEqual(tempLogin.statusCode, 200);

    const banRes = await app.inject({
      method: 'POST',
      url: `/api/v1/admin/users/${student2Id}/ban`,
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { reason: 'Spam ve reklam ihlali', blockReRegister: true },
    });
    assert.strictEqual(banRes.statusCode, 200);

    // Banlanan kullanıcının aktif token'ı anında düşmeli
    const bannedReq = await app.inject({
      method: 'GET',
      url: '/api/v1/posts',
      headers: { authorization: `Bearer ${student2Token}` },
    });
    assert.strictEqual(bannedReq.statusCode, 401);

    // Aynı telefonla yeniden kayıt engellenmeli
    const reReg = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register',
      payload: {
        username: 'yeni_troll',
        displayName: 'Yeni Hesap',
        email: 'baska@ogr.edu.tr',
        phoneE164: '+905334445566',
        password: 'GucluSifre789!',
        deviceId: 'student-dev-99',
      },
    });
    assert.strictEqual(reReg.statusCode, 403);
    step('PanelTagram geçici giriş kodu, anında ban düşürme ve yeniden kayıt engeli');

    // 12. Menü güncelleme, sunucu sağlığı ve yedekleme
    const menuUpd = await app.inject({
      method: 'PUT',
      url: '/api/v1/admin/menu/2026-12-18',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: {
        breakfast: ['Menemen', 'Kaşar Peyniri', 'Zeytin', 'Çay'],
        dinner: ['Ezogelin Çorbası', 'İzmir Köfte', 'Makarna', 'Ayran'],
        note: 'Afiyet olsun!',
      },
    });
    assert.strictEqual(menuUpd.statusCode, 200);

    const adminHealth = await app.inject({
      method: 'GET',
      url: '/api/v1/admin/server/health',
      headers: { authorization: `Bearer ${adminToken}` },
    });
    assert.strictEqual(adminHealth.statusCode, 200);
    assert.ok(adminHealth.json().storage.quotaGb === 45);

    const backupRes = await app.inject({
      method: 'POST',
      url: '/api/v1/admin/server/backup',
      headers: { authorization: `Bearer ${adminToken}` },
    });
    assert.strictEqual(backupRes.statusCode, 200);
    step('KYK menü güncelleme, canlı sunucu sağlığı ve SQLite yedekleme');

    // 13. Video yükleme kesin engeli (sahte MP4 magic bytes)
    const { isSupportedImageMagic } = require('../src/media/processor');
    assert.strictEqual(isSupportedImageMagic(Buffer.from([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6d, 0x70, 0x34, 0x32])), false);
    const pngBuf = await sharp({ create: { width: 120, height: 120, channels: 3, background: { r: 20, g: 20, b: 20 } } }).png().toBuffer();
    assert.strictEqual(isSupportedImageMagic(pngBuf), true);
    step('Video magic-byte kesin engeli ve WebP görsel doğrulama');

    console.log(`\nTÜM TESTLER BAŞARILI: ${passed}/${passed}`);
  } finally {
    await app.close();
    try { fs.unlinkSync(tmpDb); } catch {}
    try { fs.unlinkSync(`${tmpDb}-wal`); } catch {}
    try { fs.unlinkSync(`${tmpDb}-shm`); } catch {}
  }
}

runTests().catch((err) => {
  console.error('TEST HATASI:', err);
  process.exit(1);
});
