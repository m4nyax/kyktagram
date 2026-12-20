import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LaundryDeviceFp {
  static const _key = 'kyk_laundry_device_fp_v1';
  static Future<String> getOrCreate() async {
    var fp = await SalyaSecureStore.read(_key, legacyPrefsKey: _key);
    if (fp != null && fp.isNotEmpty) return fp;
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    fp = 'dev_${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
    await SalyaSecureStore.write(_key, fp);
    return fp;
  }
}

String _computeLiveQrPayload(String bookingId, String secret) {
  if (secret.trim().isEmpty) return '';
  final slot30s = DateTime.now().millisecondsSinceEpoch ~/ 30000;
  final key = utf8.encode(secret);
  final msg = utf8.encode('$bookingId:$slot30s');
  final digest = Hmac(sha256, key).convert(msg).toString().substring(0, 12).toUpperCase();
  return 'KYK-LND:$bookingId:$slot30s:$digest';
}

int _secondsLeftInTotpWindow() => 30 - ((DateTime.now().millisecondsSinceEpoch ~/ 1000) % 30);

/// V3.2: Öğrenci Aktif Randevu Dinamik 30sn TOTP QR + 6 Haneli Onay Kodu + Yedek Listesi Yarış Kartı + Bodrum Kat Offline Önbellek
class LaundryStudentQrBanner extends StatefulWidget {
  final SalyaApiClient api;
  final VoidCallback onChanged;

  const LaundryStudentQrBanner({
    super.key,
    required this.api,
    required this.onChanged,
  });

  @override
  State<LaundryStudentQrBanner> createState() => _LaundryStudentQrBannerState();
}

class _LaundryStudentQrBannerState extends State<LaundryStudentQrBanner> {
  static const _cacheKey = 'kyk_laundry_qr_cache_v1';

  List<dynamic> _bookings = [];
  List<dynamic> _openOffers = [];
  Map<String, dynamic>? _penalty;
  bool _claiming = false;
  bool _fromCache = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _bookings.isNotEmpty) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await widget.api.get('/api/v1/laundry/my-active');
      final bookings = (res['bookings'] as List?) ?? [];
      final openOffers = (res['openOffers'] as List?) ?? [];
      final penalty = res['penalty'] as Map<String, dynamic>?;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKey, jsonEncode({
          'bookings': bookings,
          'penalty': penalty,
          'savedAt': DateTime.now().toIso8601String(),
        }));
      } catch (_) {}
      if (mounted) {
        setState(() {
          _bookings = bookings;
          _openOffers = openOffers;
          _penalty = penalty;
          _fromCache = false;
        });
      }
    } catch (_) {
      // Bodrum kat / zayıf internet durumunda yerel önbellekten dinamik TOTP QR üret
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_cacheKey);
        if (raw != null && raw.isNotEmpty && mounted) {
          final cached = jsonDecode(raw) as Map<String, dynamic>;
          setState(() {
            _bookings = (cached['bookings'] as List?) ?? [];
            _penalty = cached['penalty'] as Map<String, dynamic>?;
            _fromCache = _bookings.isNotEmpty;
          });
        }
      } catch (_) {}
    }
  }

  Future<void> _claimOffer(String offerId) async {
    setState(() => _claiming = true);
    try {
      final fp = await LaundryDeviceFp.getOrCreate();
      final res = await widget.api.post('/api/v1/laundry/waitlist/offers/$offerId/claim', {
        'deviceFingerprint': fp,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${res['message'] ?? 'Randevu senin oldu!'}')),
        );
      }
      await _load();
      widget.onChanged();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _claiming = false);
    }
  }

  void _openFullQrModal(Map<String, dynamic> b) {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _LiveQrModalSheet(
        bookingId: '${b['id'] ?? ''}',
        secret: '${b['checkinSecret'] ?? b['checkin_secret'] ?? ''}',
        code: '${b['checkinCode'] ?? b['checkin_code'] ?? ''}',
        machineLabel: '${b['machine_label'] ?? 'Makine'}',
        startTime: '${b['start_time'] ?? ''}',
        fromCache: _fromCache,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_bookings.isEmpty && _openOffers.isEmpty && _penalty == null) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Ceza / Yedek Kısıtlama Uyarısı
        if (_penalty != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFE53935).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE53935)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Color(0xFFE53935)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _penalty!['mode'] == 'BLOCKED_WEEK'
                          ? 'Haftalık çamaşırhane hakkınız ceza nedeniyle kapalı: ${_penalty!['reason'] ?? ''}'
                          : '5 dk gelmeme kuralı nedeniyle bu hafta sadece Yedek Listesi\'ne girebilirsiniz.',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),

        // 2. Yedek Listesi "İlk Onaylayan Alır" Canlı Teklif Kartı
        for (final raw in _openOffers)
          Builder(builder: (ctx) {
            final o = raw as Map<String, dynamic>;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cs.primary,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.bolt, color: cs.onPrimary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'BOŞ MAKİNE AÇILDI — İLK ONAYLAYAN ALIR!',
                            style: TextStyle(color: cs.onPrimary, fontSize: 12.5, fontWeight: FontWeight.w900),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${o['machine_label'] ?? 'Makine'} · ${o['booking_date']} ${o['start_time']} (Onaylarsan 5 dk içinde QR okutmalısın)',
                      style: TextStyle(color: cs.onPrimary.withValues(alpha: 0.9), fontSize: 12.5),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: cs.surface, foregroundColor: cs.onSurface),
                        onPressed: _claiming ? null : () => _claimOffer('${o['id']}'),
                        child: Text(_claiming ? 'Onaylanıyor...' : 'Hemen Onayla & Randevuyu Al', style: const TextStyle(fontWeight: FontWeight.w900)),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),

        // 3. Aktif Randevu Dinamik QR + 6 Haneli Onay Kodu Kartı
        for (final raw in _bookings)
          Builder(builder: (ctx) {
            final b = raw as Map<String, dynamic>;
            final st = '${b['status'] ?? 'BOOKED'}';
            final code = '${b['checkinCode'] ?? b['checkin_code'] ?? ''}';
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SalyaCard(
                padding: const EdgeInsets.all(14),
                onTap: st == 'BOOKED' ? () => _openFullQrModal(b) : null,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: cs.primary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        st == 'BOOKED' ? Icons.qr_code_2 : Icons.local_laundry_service,
                        color: cs.onPrimary,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  '${b['machine_label'] ?? 'Makine'} · ${b['start_time'] ?? ''}',
                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                                ),
                              ),
                              if (_fromCache) ...[
                                const SizedBox(width: 6),
                                const SalyaBadge('Çevrimdışı'),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            st == 'BOOKED'
                                ? 'Onay Kodu: $code · QR\'ı açmak için dokun'
                                : (st == 'WASHING'
                                    ? 'Yıkanıyor (10 dk ve 5 dk kala bildirim gelecek)'
                                    : (st == 'DRYING' ? 'Kurutuluyor' : 'Tamamlandı')),
                            style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.72), fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    if (st == 'BOOKED')
                      SalyaButton(
                        label: 'QR Göster',
                        onPressed: () => _openFullQrModal(b),
                      ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }
}

class _LiveQrModalSheet extends StatefulWidget {
  final String bookingId;
  final String secret;
  final String code;
  final String machineLabel;
  final String startTime;
  final bool fromCache;

  const _LiveQrModalSheet({
    required this.bookingId,
    required this.secret,
    required this.code,
    required this.machineLabel,
    required this.startTime,
    required this.fromCache,
  });

  @override
  State<_LiveQrModalSheet> createState() => _LiveQrModalSheetState();
}

class _LiveQrModalSheetState extends State<_LiveQrModalSheet> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final qrData = _computeLiveQrPayload(widget.bookingId, widget.secret);
    final secLeft = _secondsLeftInTotpWindow();
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;

    return SafeArea(
      top: false,
      bottom: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 18, 20, 24 + bottomPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('${widget.machineLabel} · ${widget.startTime}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                if (widget.fromCache) ...[
                  const SizedBox(width: 8),
                  const SalyaBadge('Çevrimdışı'),
                ],
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Görevliye bu dinamik QR kodu okutun veya 6 haneli kodu söyleyin.\n(Başlangıçtan itibaren 5 dk içinde onaylanmalıdır)',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.black12, width: 1.5),
              ),
              child: qrData.isEmpty
                  ? const SizedBox(
                      width: 210,
                      height: 210,
                      child: Center(
                        child: Text(
                          'QR güvenlik anahtarı eksik.\nLütfen sayfayı yenileyin veya 6 haneli kodu kullanın.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.black87, fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    )
                  : QrImageView(
                      data: qrData,
                      version: QrVersions.auto,
                      size: 210,
                      backgroundColor: Colors.white,
                    ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.timer_outlined, size: 15),
                const SizedBox(width: 4),
                Text('Dinamik QR $secLeft sn sonra otomatik yenilenir', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: widget.code));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('6 haneli onay kodu kopyalandı.')));
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('ONAY KODU: ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    Text(widget.code, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 3)),
                    const SizedBox(width: 8),
                    const Icon(Icons.copy, size: 16),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
