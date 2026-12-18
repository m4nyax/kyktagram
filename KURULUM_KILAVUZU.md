# KYKTagram Ekosistemi v2.0.0 — Kurulum & Güncelleme Kılavuzu
**Salyasümükoğulları Studio** · Ahmet Bican Erkek KYK · **0 TL İşletme Maliyeti**

## 1. GitHub'a Yükle ve APK'ları Otomatik Derle (OTA Dahil)
Bu ZIP paketinin içeriğini `m4nyax/kyktagram` (Public) deponuzun `main` dalına yüklediğinizde GitHub Actions otomatik olarak:
1. `KYKTagram-v2.0.0.apk` ve `PanelTagram-v2.0.0.apk` dosyalarını derler.
2. GitHub Releases altında **`v2.0.0`** sürümünü oluşturup iki APK'yı ekler.
3. Bundan sonraki tüm sürümlerde uygulamalar içindeki **Güncellemeleri Kontrol Et** (OTA) özelliği yeni APK'yı doğrudan indirip kurar.

## 2. Eski Android Telefondaki Sunucuyu v2.0.0'a Güncelleme (Termux)
Eski telefonda Termux'u açıp şu tek satırı çalıştırmanız yeterlidir (mevcut `.env` ve veritabanınız korunur, yeni tablolar otomatik eklenir):
```bash
cd ~/kyktagram && git pull origin main && cd backend && npm install --omit=dev && pm2 restart kyktagram-api
```

## 3. Gece 04:00 Otomatik Yedek & Telegram Yönetici Özeti (V3.8)
`@kyktagram_bot` sohbetine girip sadece şu komutu yazın:
```text
/adminbagla
```
Bot yönetici sohbet kimliğinizi otomatik kaydeder ve her gece 04:00 (TR) yedekleme + RAM/depolama/pil özetini Telegram'dan gönderir.

## 4. Bildirimler (Firebase Olmadan Anlık Çalışır + FCM Hazır)
- **Şu an (0 Yapılandırma):** WebSocket + Android 13+ yerel bildirim kanalları sayesinde uygulama açıkken/arka planda bağlantılıyken tüm DM, şikayet, ilan onayı ve PanelTagram duyuruları anında bildirim olarak düşer.
- **İleride Firebase (Kapalı Uygulama Push) Eklemek İsterseniz:** Firebase Console'dan oluşturacağınız ücretsiz Spark plan hizmet hesabı JSON dosyasını eski telefonda `~/kyktagram/backend/fcm-service-account.json` olarak kaydedip `.env` dosyasına `FCM_SERVICE_ACCOUNT_PATH=./fcm-service-account.json` eklemeniz yeterlidir; backend FCM HTTP v1 motoru otomatik devreye girer.
