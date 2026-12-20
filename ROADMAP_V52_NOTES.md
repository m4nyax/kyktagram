# KYKTagram Ekosistemi — v5.2+ İyileştirme Notları

`v5.1.1+17` tarama ve GitHub derleme hazırlığı sonrasında ileriye dönük kaydedilen teknik iyileştirme önerileri:

## 1. Ortak Ekranları Tek Pakete Toplamak
Şu an birden fazla uygulamada kopya olarak duran dosyaları ortak bir pakete (`salya_ui_kit` veya yeni `salya_staff_kit`) taşıyarak tek noktadan güncelleme sağlamak:
- `update_dialog.dart` (4 uygulamada kopya)
- `floor_channels_screen.dart` (`paneltagram`, `idare`, `camasirhane` içinde 3 kopya)
- `v5_admin_modules.dart` / `v5_idare_modules.dart` (`paneltagram` ve `idare` içinde 2 kopya)

## 2. Büyük Tek Dosyaları Ekran Bazlı Modüllere Bölmek
Okunabilirliği artırmak, geliştirme/debug sırasında hata riskini ve AI kredi tüketimini düşürmek için 1000+ satırlık dosyaları parçalamak:
- `apps/idare/lib/main.dart`
- `apps/paneltagram/lib/screens/panel_screens.dart`
- `apps/paneltagram/lib/screens/panel_v24_screens.dart`
- `apps/camasirhane/lib/main.dart`

## 3. Otomatik Yedekleme, Termux İzleme & Büyüme Yolu
- Termux tek-cihaz riskini azaltmak için düzenli Telegram SQLite yedeklemesinin ve pil/sıcaklık/sağlık uyarılarının takibini sürdürmek.
- Ekosistemi ileride başka yurtlara veya daha yüksek kullanıcı sayısına taşımak gerektiğinde mevcut Fastify API katmanını koruyarak küçük bir VPS'e (gerekirse SQLite → Postgres geçişiyle) taşımak.
