# KYKTagram Ekosistemi — Adım Adım 0 TL Kurulum ve APK Rehberi
**Salyasümükoğulları Studio • Ahmet Bican Erkek KYK**

## 1. Eski Android Telefonda Sunucu Kurulumu (0 TL)
1. Eski Android telefona **F-Droid** üzerinden `Termux`, `Termux:API` ve `Termux:Boot` uygulamalarını kurun (Play Store sürümü eski olduğu için F-Droid kullanın).
2. Bu paketteki `kyktagram-ecosystem` klasörünü telefonun Termux ana dizinine (`~/kyktagram-ecosystem`) aktarın.
3. Termux'u açıp tek komutla kurulumu çalıştırın:
   ```bash
   chmod +x ~/kyktagram-ecosystem/infra/termux/setup-termux.sh
   ~/kyktagram-ecosystem/infra/termux/setup-termux.sh
   ```
4. `~/kyktagram-ecosystem/backend/.env` dosyasını açıp `JWT_ACCESS_SECRET`, `JWT_REFRESH_SECRET` ve `BOOTSTRAP_ADMIN_PASSWORD` alanlarını güçlü değerlerle güncelleyin.
5. **Ücretsiz HTTPS Tüneli (Cloudflare Tunnel):**
   - Hızlı başlangıç (alan adı olmadan 0 TL):
     ```bash
     cloudflared tunnel --url http://127.0.0.1:3000
     ```
     Ekranda çıkan `https://xxxx.trycloudflare.com` adresini **KYKTagram** ve **PanelTagram** giriş ekranındaki "Sunucu Adresi" alanına yapıştırın.
   - Sabit alan adı (GitHub Student Pack ücretsiz domain + Cloudflare Zero Trust): `cloudflared tunnel login` → `cloudflared tunnel create kyktagram` → `infra/cloudflared/config.example.yml` dosyasını `~/.cloudflared/config.yml` olarak düzenleyin.

## 2. 0 TL Kimlik Doğrulama (Seçenek B: Telegram Bot + Gmail SMTP)
1. **Telegram Bot (Ücretsiz Gerçek Telefon Doğrulama):**
   - Telegram'da `@BotFather` ile `/newbot` diyerek botunuzu oluşturun ve aldığınız token'ı `.env` içindeki `TELEGRAM_BOT_TOKEN` ve kullanıcı adını `TELEGRAM_BOT_USERNAME` alanına yazın.
   - Webhook'u aktif edin:
     ```bash
     curl -X POST "https://api.telegram.org/bot<TOKEN>/setWebhook?url=https://<SUNUCU_ADRESINIZ>/api/v1/auth/otp/telegram/webhook"
     ```
2. **Gmail SMTP (Ücretsiz E-posta OTP):**
   - Google Hesabınızda **2 Adımlı Doğrulama** açın → **Uygulama Şifreleri** bölümünden 16 haneli şifre oluşturun.
   - `.env` içinde `GMAIL_SMTP_USER` ve `GMAIL_SMTP_APP_PASSWORD` alanlarına girin.

## 3. 0 TL Anlık Bildirimler (Firebase Cloud Messaging — Spark Plan)
1. [Firebase Console](https://console.firebase.google.com) üzerinde ücretsiz **Spark Plan** proje oluşturun.
2. Proje Ayarları → **Hizmet Hesapları (Service Accounts)** → **Yeni özel anahtar oluştur** diyerek indirdiğiniz JSON dosyasını `backend/firebase-service-account.json` olarak kaydedin.
3. Uygulamaları (Android) Firebase projesine ekleyip `google-services.json` dosyasını `apps/kyktagram/android/app/` ve `apps/paneltagram/android/app/` içine koyabilirsiniz.

## 4. KYKTagram.apk ve PanelTagram.apk Üretimi (Tek Tıkla)
Bu paket `.github/workflows/build-apks.yml` bulut derleme hattını içerir:
1. ZIP'i açıp tüm dosyaları (`.github` klasörü dahil) yeni bir GitHub deposuna yükleyin.
2. GitHub'da **Actions → Build KYKTagram & PanelTagram APKs → Run workflow** butonuna basın.
3. Yaklaşık 4–5 dakika içinde **Artifacts** bölümünde:
   - `KYKTagram-Android-APK` (`app-release.apk`)
   - `PanelTagram-Android-APK` (`app-release.apk`)
   kurulabilir APK dosyaları hazır olacaktır.

## 5. Sunucu Telefonda Hızlı Yerel Kontrol
Ayrı 3. APK gerekmeden, sunucu telefonda tarayıcıyı açıp `http://127.0.0.1:3000/local-status` adresinden anlık RAM, disk, pil/sıcaklık ve moderasyon özetini görebilir; tüm uzaktan yönetim işlemlerini **PanelTagram** üzerinden yapabilirsiniz.
