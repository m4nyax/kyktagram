import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

/// V3.2: Çamaşırhane Görevlisi — Rahat Kullanımlı Canlı QR Okuyucu + 6 Haneli Onay Kodu + Kimlik Doğrulama Kartı
class QrCheckinTab extends StatefulWidget {
  final SalyaApiClient api;
  final VoidCallback onConfirmed;

  const QrCheckinTab({
    super.key,
    required this.api,
    required this.onConfirmed,
  });

  @override
  State<QrCheckinTab> createState() => _QrCheckinTabState();
}

class _QrCheckinTabState extends State<QrCheckinTab> with WidgetsBindingObserver {
  final _codeCtrl = TextEditingController();
  MobileScannerController? _scannerCtrl;
  bool _cameraActive = false;
  bool _startingCamera = false;
  bool _permPermanentlyDenied = false;
  String? _cameraErr;
  bool _busy = false;
  List<dynamic> _abuseLogs = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadAbuseLogs();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ctrl = _scannerCtrl;
    if (!_cameraActive || ctrl == null) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      ctrl.stop().catchError((_) {});
    } else if (state == AppLifecycleState.resumed) {
      ctrl.start().catchError((_) {});
    }
  }

  Future<void> _openCamera() async {
    if (_startingCamera) return;
    setState(() {
      _startingCamera = true;
      _cameraErr = null;
      _permPermanentlyDenied = false;
    });

    try {
      var status = await Permission.camera.status;
      if (!status.isGranted) {
        status = await Permission.camera.request();
      }
      if (!status.isGranted) {
        if (mounted) {
          setState(() {
            _startingCamera = false;
            _cameraActive = false;
            _permPermanentlyDenied = status.isPermanentlyDenied;
            _cameraErr = status.isPermanentlyDenied
                ? 'Kamera izni kalıcı olarak reddedildi. Uygulama ayarlarından Kamera iznini açın.'
                : 'QR taramak için kamera izni verilmelidir.';
          });
        }
        return;
      }

      final old = _scannerCtrl;
      _scannerCtrl = null;
      if (old != null) {
        try {
          await old.stop();
        } catch (_) {}
        try {
          await old.dispose();
        } catch (_) {}
      }

      final ctrl = MobileScannerController(
        detectionSpeed: DetectionSpeed.normal,
        detectionTimeoutMs: 650,
        facing: CameraFacing.back,
        formats: const [BarcodeFormat.qrCode],
        autoStart: false,
      );
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _scannerCtrl = ctrl;
        _cameraActive = true;
      });

      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!mounted || _scannerCtrl != ctrl) return;
      try {
        await ctrl.start();
      } catch (e) {
        if (_scannerCtrl == ctrl) _scannerCtrl = null;
        try {
          await ctrl.dispose();
        } catch (_) {}
        if (mounted) {
          setState(() {
            _cameraActive = false;
            _cameraErr = 'Kamera başlatılamadı: ${e.toString().replaceFirst("Exception: ", "")}';
          });
        }
      }
    } finally {
      if (mounted) setState(() => _startingCamera = false);
    }
  }

  Future<void> _closeCamera() async {
    final old = _scannerCtrl;
    _scannerCtrl = null;
    if (mounted) {
      setState(() {
        _cameraActive = false;
        _cameraErr = null;
      });
    } else {
      _cameraActive = false;
    }
    if (old != null) {
      try {
        await old.stop();
      } catch (_) {}
      try {
        await old.dispose();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _codeCtrl.dispose();
    final old = _scannerCtrl;
    _scannerCtrl = null;
    old?.stop().catchError((_) {}).whenComplete(() => old.dispose());
    super.dispose();
  }

  Future<void> _loadAbuseLogs() async {
    try {
      final res = await widget.api.get('/api/v1/laundry/staff/abuse-logs');
      if (mounted) setState(() => _abuseLogs = (res['items'] as List?) ?? []);
    } catch (_) {}
  }

  Future<void> _lookup({String? qrPayload, String? manualCode}) async {
    if (_busy) return;
    final cleanQr = (qrPayload ?? '').trim();
    final cleanCode = (manualCode ?? _codeCtrl.text).trim().toUpperCase();
    if (cleanQr.isEmpty && cleanCode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('QR okutun veya 6 haneli onay kodunu girin.')),
      );
      return;
    }

    _closeCamera();
    setState(() {
      _busy = true;
    });

    try {
      final body = cleanQr.startsWith('KYK-LND:')
          ? {'qrPayload': cleanQr}
          : {'code': cleanQr.isNotEmpty ? cleanQr.toUpperCase() : cleanCode};
      final res = await widget.api.post('/api/v1/laundry/staff/checkin/lookup', body);
      if (!mounted) return;
      await _showVerificationModal(res);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showVerificationModal(Map<String, dynamic> data) async {
    final bk = (data['booking'] as Map<String, dynamic>?) ?? {};
    final st = (data['student'] as Map<String, dynamic>?) ?? {};
    final method = '${data['method'] ?? 'QR'}';
    final avUrl = widget.api.resolveMediaUrl(st['avatarUrl'] as String?);
    final bookingId = '${bk['id'] ?? ''}';

    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) {
        bool working = false;
        return StatefulBuilder(
          builder: (ctx, setSt) => SafeArea(
            top: false,
            bottom: true,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                18,
                20,
                MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.viewPaddingOf(ctx).bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.verified_user_outlined, size: 22),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text('Öğrenci Kimlik & Randevu Doğrulama', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                      ),
                      SalyaBadge(method == 'QR' ? 'DİNAMİK QR' : 'MANUEL KOD', inverted: true),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      SalyaAvatar(
                        imageUrl: avUrl,
                        fallbackText: '${st['displayName'] ?? st['username'] ?? '?'}',
                        radius: 38,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${st['displayName'] ?? st['username'] ?? ''}',
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                            ),
                            Text(
                              '@${st['username'] ?? ''} · Oda: ${(st['blockRoom'] as String?)?.isNotEmpty == true ? st['blockRoom'] : 'Girilmemiş'}',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 6),
                            SalyaBadge('${bk['machineLabel'] ?? 'Makine'} · ${bk['startTime'] ?? ''}–${bk['endTime'] ?? ''}'),
                            if (bk['fromWaitlist'] == true)
                              const Padding(
                                padding: EdgeInsets.only(top: 4),
                                child: SalyaBadge('YEDEKTEN ONAYLANDI', inverted: true),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text(
                      'Karşınızdaki öğrencinin yüzünü ve oda bilgisini yukarıdaki kayıtla karşılaştırın. Uyuşmuyorsa veya başkası adına geldiyse "Başkası Geldi" ile reddedin.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SalyaButton(
                    label: 'Teslim Al & Makineyi Başlat (Onayla)',
                    icon: Icons.check_circle_outline,
                    loading: working,
                    onPressed: () async {
                      setSt(() => working = true);
                      try {
                        await widget.api.post('/api/v1/laundry/staff/checkin/confirm', {
                          'bookingId': bookingId,
                          'method': method,
                        });
                        _codeCtrl.clear();
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Randevu onaylandı ve makine başlatıldı!')),
                          );
                        }
                        widget.onConfirmed();
                      } catch (e) {
                        if (ctx.mounted) setSt(() => working = false);
                        if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFE53935),
                      side: const BorderSide(color: Color(0xFFE53935)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(Icons.report_gmailerrorred_outlined),
                    label: const Text('Başkası Geldi / Usulsüzlük (Reddet & Bildir)', style: TextStyle(fontWeight: FontWeight.w800)),
                    onPressed: working
                        ? null
                        : () async {
                            setSt(() => working = true);
                            try {
                              await widget.api.post('/api/v1/laundry/staff/checkin/reject', {
                                'bookingId': bookingId,
                                'reason': 'Başkası adına işlem / kimlik uyuşmazlığı',
                                'isProxyFraud': true,
                              });
                              _codeCtrl.clear();
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Usulsüzlük kaydedildi, haftalık hak kapatıldı ve İdare\'ye bildirildi.')),
                                );
                              }
                              _loadAbuseLogs();
                              widget.onConfirmed();
                            } catch (e) {
                              if (ctx.mounted) setSt(() => working = false);
                              if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                            }
                          },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: EdgeInsets.fromLTRB(14, 14, 14, MediaQuery.viewPaddingOf(context).bottom + 24),
      children: [
        // 1. CANLI QR OKUYUCU KARTI
        SalyaCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.qr_code_scanner, size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('QR Kod ile Hızlı Onay', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                  ),
                  if (_cameraActive && _scannerCtrl != null)
                    ValueListenableBuilder<MobileScannerState>(
                      valueListenable: _scannerCtrl!,
                      builder: (_, state, __) {
                        final isOn = state.torchState == TorchState.on;
                        final unavailable = state.torchState == TorchState.unavailable;
                        final ready = state.isInitialized && state.isRunning && !unavailable;
                        return IconButton.filledTonal(
                          icon: Icon(
                            unavailable
                                ? Icons.no_flash_rounded
                                : (isOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
                          ),
                          tooltip: unavailable
                              ? 'Flaş desteklenmiyor'
                              : (isOn ? 'Flaşı Kapat' : 'Flaşı Aç'),
                          onPressed: !ready
                              ? () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        unavailable
                                            ? 'Bu cihazın arka kamerasında flaş desteklenmiyor.'
                                            : 'Kamera hazır olduğunda flaş aktif olacaktır.',
                                      ),
                                    ),
                                  );
                                }
                              : () async {
                                  try {
                                    await _scannerCtrl?.toggleTorch();
                                  } catch (e) {
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Flaş açılamadı: $e')),
                                      );
                                    }
                                  }
                                },
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Öğrencinin telefonundaki 30 sn dinamik QR kodu okutarak fotoğraf ve oda doğrulaması yapın.',
                style: TextStyle(fontSize: 12.5, color: cs.onSurface.withValues(alpha: 0.72)),
              ),
              const SizedBox(height: 12),
              if (_cameraErr != null && !_cameraActive) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: cs.errorContainer.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(_cameraErr!, style: TextStyle(fontSize: 12.5, color: cs.onSurface)),
                      if (_permPermanentlyDenied) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () => openAppSettings(),
                          icon: const Icon(Icons.settings_outlined, size: 18),
                          label: const Text('Uygulama İzin Ayarlarını Aç'),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (_cameraActive) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    height: 270,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (_scannerCtrl != null)
                          MobileScanner(
                            controller: _scannerCtrl!,
                            errorBuilder: (ctx, error, child) {
                              final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
                              return Container(
                                color: Colors.black,
                                padding: const EdgeInsets.all(16),
                                alignment: Alignment.center,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.videocam_off_outlined, color: Colors.white70, size: 36),
                                    const SizedBox(height: 8),
                                    Text(
                                      denied
                                          ? 'Kamera izni verilmedi.\nAyarlar > Uygulamalar > PersonelPanel > İzinler bölümünden Kamera iznini açın.'
                                          : 'Kamera başlatılamadı (${error.errorCode.name}). Tekrar deneyin veya 6 haneli kod girin.',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                                    ),
                                    const SizedBox(height: 10),
                                    TextButton.icon(
                                      onPressed: _openCamera,
                                      icon: const Icon(Icons.refresh, color: Colors.white),
                                      label: const Text('Kamerayı Tekrar Dene', style: TextStyle(color: Colors.white)),
                                    ),
                                  ],
                                ),
                              );
                            },
                            onDetect: (capture) {
                              final raw = capture.barcodes.isNotEmpty ? capture.barcodes.first.rawValue : null;
                              if (raw != null && raw.isNotEmpty && !_busy) {
                                _lookup(qrPayload: raw);
                              }
                            },
                          ),
                        Center(
                          child: Container(
                            width: 190,
                            height: 190,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: Colors.white, width: 2.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SalyaButton(
                  label: 'Kamerayı Kapat',
                  outlined: true,
                  icon: Icons.close,
                  onPressed: _closeCamera,
                ),
              ] else
                SalyaButton(
                  label: 'QR Okuyucuyu Başlat',
                  icon: Icons.camera_alt_outlined,
                  loading: _busy,
                  onPressed: _openCamera,
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. 6 HANELİ MANUEL ONAY KODU KARTI
        SalyaCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.pin_outlined, size: 22),
                  SizedBox(width: 8),
                  Text('6 Haneli Onay Kodu Girişi', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'QR okutamayan öğrenciler için randevu ekranındaki 6 haneli kodu yazın (QR ile birebir aynı doğrulamayı açar).',
                style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.7)),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _codeCtrl,
                      textCapitalization: TextCapitalization.characters,
                      maxLength: 8,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: 2.5),
                      decoration: const InputDecoration(
                        hintText: 'Örn: K7M492',
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SalyaButton(
                    label: 'Sorgula',
                    loading: _busy,
                    onPressed: () => _lookup(manualCode: _codeCtrl.text),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 3. USULSÜZLÜK KAYITLARI
        Row(
          children: [
            const Text('Usulsüzlük & Uyuşmazlık Kayıtları', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
            const Spacer(),
            IconButton(icon: const Icon(Icons.refresh, size: 19), onPressed: _loadAbuseLogs),
          ],
        ),
        if (_abuseLogs.isEmpty)
          SalyaCard(
            padding: const EdgeInsets.all(14),
            child: Text('Kayıtlı usulsüzlük bulunmuyor.', style: TextStyle(fontSize: 13, color: cs.onSurface.withValues(alpha: 0.65))),
          )
        else
          ..._abuseLogs.take(12).map((raw) {
            final x = raw as Map<String, dynamic>;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SalyaCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${x['display_name'] ?? x['username'] ?? 'Öğrenci'} · Oda ${x['block_room'] ?? '-'}',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                    ),
                    const SizedBox(height: 3),
                    Text('${x['reason'] ?? ''}', style: const TextStyle(fontSize: 12.5)),
                    const SizedBox(height: 2),
                    Text(
                      '${x['staff_name'] ?? 'Sistem'} · ${(x['created_at'] as String? ?? '').replaceFirst('T', ' ').substring(0, ((x['created_at'] as String? ?? '').length >= 16) ? 16 : (x['created_at'] as String? ?? '').length)}',
                      style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.55)),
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
