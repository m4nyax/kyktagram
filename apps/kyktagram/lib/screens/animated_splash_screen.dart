import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// KYKTagram v5.0.0 — Revize B 60fps Yaratıcı Mimari Açılış Animasyonu (~2.05 sn)
/// 0.00–0.45 sn : Sol mimari kule aşağıdan yukarı inşa olur, 4 kat × 4 bölmeli pencereler ritmikçe açılır.
/// 0.45–0.95 sn : 3D pahlı K kolları Cubic(0.16, 1, 0.3, 1) eğrisiyle açılır, sağ kamera kadraj köşebentleri
///                dışarıdan merkeze kamera otofokusu gibi kilitlenir (HapticFeedback.lightImpact).
/// 0.95–1.45 sn : Logo üzerinden çapraz tek bir parlak ışık süpürmesi (ShaderMask linear gradient sweep) geçer.
/// 1.45–2.05 sn : Logo zarifçe yukarı kayar, altta "KYKTagram" ve "SAYIN STUDIO" belirir.
class AnimatedSplashScreen extends StatefulWidget {
  final Future<void> Function() onInit;
  final VoidCallback onFinished;

  const AnimatedSplashScreen({
    super.key,
    required this.onInit,
    required this.onFinished,
  });

  @override
  State<AnimatedSplashScreen> createState() => _AnimatedSplashScreenState();
}

class _AnimatedSplashScreenState extends State<AnimatedSplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _towerBuild;
  late final Animation<double> _kAndBrackets;
  late final Animation<double> _sheenSweep;
  late final Animation<double> _logoLift;
  late final Animation<double> _brandOpacity;

  bool _initDone = false;
  bool _animDone = false;
  bool _hapticFired = false;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2050),
    );

    // 0.00 -> 0.45 sn (0.000 -> 0.220)
    _towerBuild = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.0, 0.22, curve: Curves.easeOutCubic),
    );

    // 0.45 -> 0.95 sn (0.220 -> 0.463)
    _kAndBrackets = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.22, 0.463, curve: Cubic(0.16, 1.0, 0.3, 1.0)),
    );

    // 0.95 -> 1.45 sn (0.463 -> 0.707)
    _sheenSweep = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.463, 0.707, curve: Curves.easeInOut),
    );

    // 1.45 -> 2.05 sn (0.707 -> 1.000)
    _logoLift = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.707, 0.94, curve: Curves.easeOutCubic),
    );

    _brandOpacity = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.74, 0.98, curve: Curves.easeOut),
    );

    _ctrl.addListener(() {
      if (!_hapticFired && _ctrl.value >= 0.45) {
        _hapticFired = true;
        HapticFeedback.lightImpact();
      }
    });

    _ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _animDone = true;
        _tryFinish();
      }
    });

    // Oturum kontrolünü paralel başlat
    widget.onInit().whenComplete(() {
      _initDone = true;
      _tryFinish();
    });

    _ctrl.forward();
  }

  void _tryFinish() {
    if (_initDone && _animDone && !_navigated && mounted) {
      _navigated = true;
      widget.onFinished();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    final fgColor = isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        child: Center(
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) {
              final liftOffset = -18.0 * _logoLift.value;
              final sweepPos = _sheenSweep.value;
              final showSweep = _ctrl.value >= 0.463 && _ctrl.value <= 0.72;

              Widget emblem = SizedBox(
                width: 196,
                height: 196,
                child: CustomPaint(
                  painter: _RevizeBLogoPainter(
                    fgColor: fgColor,
                    bgColor: bgColor,
                    towerProgress: _towerBuild.value,
                    kProgress: _kAndBrackets.value,
                  ),
                ),
              );

              if (showSweep) {
                final beginX = -1.6 + (sweepPos * 3.2);
                final sweepAccent = isDark ? const Color(0xFFC8FF00) : const Color(0xFF4D7C0F);
                emblem = ShaderMask(
                  blendMode: BlendMode.srcATop,
                  shaderCallback: (bounds) => ui.Gradient.linear(
                    Offset(bounds.width * beginX, 0),
                    Offset(bounds.width * (beginX + 0.55), bounds.height),
                    [
                      sweepAccent.withOpacity(0.0),
                      sweepAccent.withOpacity(isDark ? 0.90 : 0.65),
                      sweepAccent.withOpacity(0.0),
                    ],
                    const [0.0, 0.5, 1.0],
                  ),
                  child: emblem,
                );
              }

              return Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Transform.translate(
                    offset: Offset(0, liftOffset),
                    child: emblem,
                  ),
                  const SizedBox(height: 18),
                  Opacity(
                    opacity: _brandOpacity.value,
                    child: Transform.translate(
                      offset: Offset(0, 10 * (1 - _brandOpacity.value)),
                      child: Column(
                        children: [
                          Text(
                            'KYKTagram',
                            style: TextStyle(
                              color: fgColor,
                              fontSize: 30,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.6,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'SAYIN STUDIO',
                            style: TextStyle(
                              color: isDark ? const Color(0xFFC8FF00) : const Color(0xFF4D7C0F),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 2.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Revize B Resmi Logosu — 4 Kat × 4 Bölmeli Mimari Kule + 3D Pahlı K Kolları + Kamera Kadraj Köşebentleri
class _RevizeBLogoPainter extends CustomPainter {
  final Color fgColor;
  final Color bgColor;
  final double towerProgress;
  final double kProgress;

  _RevizeBLogoPainter({
    required this.fgColor,
    required this.bgColor,
    required this.towerProgress,
    required this.kProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 512.0;
    canvas.save();
    canvas.scale(s, s);

    final fillPaint = Paint()
      ..color = fgColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final bgPaint = Paint()
      ..color = bgColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final strokePaint = Paint()
      ..color = fgColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.0
      ..strokeJoin = StrokeJoin.miter
      ..isAntiAlias = true;

    final innerLinePaint = Paint()
      ..color = bgColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..isAntiAlias = true;

    // 1) SOL MİMARİ KULE (Aşağıdan yukarı yükselir + 4 kat × 4 pencere sırayla açılır)
    if (towerProgress > 0.001) {
      canvas.save();
      const towerBottom = 416.0;
      const towerTop = 94.0;
      final curTop = towerBottom - (towerBottom - towerTop) * towerProgress;
      canvas.clipRect(Rect.fromLTRB(90, curTop, 250, towerBottom + 4));

      // Kule tepesi (3 kademeli mimari çatı)
      canvas.drawRect(const Rect.fromLTWH(142, 98, 60, 14), fillPaint);
      canvas.drawRect(const Rect.fromLTWH(128, 114, 88, 16), fillPaint);
      canvas.drawRect(const Rect.fromLTWH(112, 132, 120, 284), fillPaint);

      // Sol ve sağ dikey mimari oluklar
      canvas.drawLine(const Offset(122, 136), const Offset(122, 414), innerLinePaint);
      canvas.drawLine(const Offset(132, 136), const Offset(132, 414), innerLinePaint);
      canvas.drawLine(const Offset(212, 136), const Offset(212, 414), innerLinePaint);
      canvas.drawLine(const Offset(222, 136), const Offset(222, 414), innerLinePaint);

      // 4 Kat × 4 Bölmeli Pencereler (alttan üste 0 -> 1 -> 2 -> 3 ritmik açılış)
      const floorYs = [334.0, 272.0, 210.0, 148.0];
      for (int f = 0; f < 4; f++) {
        final floorStart = f * 0.18;
        final fp = ((towerProgress - floorStart) / 0.34).clamp(0.0, 1.0);
        if (fp > 0.01) {
          final fy = floorYs[f];
          // Pencere şeridi çerçevesi
          canvas.drawRect(Rect.fromLTWH(141, fy, 62, 34 * fp), bgPaint);
          // 4 bölme sütunu
          for (int p = 0; p < 4; p++) {
            final px = 144.0 + p * 14.5;
            final paneAlpha = ((fp - p * 0.12) / 0.6).clamp(0.0, 1.0);
            if (paneAlpha > 0) {
              canvas.drawRect(
                Rect.fromLTWH(px, fy + 4, 10.5, 25 * paneAlpha),
                Paint()..color = bgColor.withOpacity(paneAlpha),
              );
              // İnce iç dikey çizgi vurgusu
              if (p < 3) {
                canvas.drawRect(Rect.fromLTWH(px + 10.5, fy + 2, 4.0, 30 * fp), fillPaint);
              }
            }
          }
        }
      }
      // Zemin giriş kapısı
      canvas.drawRect(const Rect.fromLTWH(145, 382, 54, 34), fillPaint);
      canvas.drawLine(const Offset(145, 380), const Offset(199, 380), innerLinePaint);

      canvas.restore();
    }

    // 2) 3D PAHLI K KOLLARI (Cubic(0.16, 1, 0.3, 1) ile kuleden açılır)
    if (kProgress > 0.001) {
      final kp = kProgress;

      // Üst K Kolu (ana beyaz yüzey + 3D alt pah yüzeyi)
      final upperTop = Path()
        ..moveTo(234, 254)
        ..lineTo(234 + (302 - 234) * kp, 254 - (254 - 166) * kp)
        ..lineTo(234 + (354 - 234) * kp, 254 - (254 - 166) * kp)
        ..lineTo(234 + (278 - 234) * kp, 254)
        ..close();
      canvas.drawPath(upperTop, fillPaint);

      // Üst K Kolu 3D pah çizgisi
      final upperBevel = Path()
        ..moveTo(234 + (278 - 234) * kp, 254)
        ..lineTo(234 + (354 - 234) * kp, 254 - (254 - 166) * kp)
        ..lineTo(234 + (354 - 234) * kp, 254 - (254 - 186) * kp)
        ..lineTo(234 + (292 - 234) * kp, 254)
        ..close();
      canvas.drawPath(upperBevel, bgPaint);
      canvas.drawPath(upperBevel, strokePaint);

      // Alt K Kolu (ana beyaz yüzey + 3D pah)
      final lowerMain = Path()
        ..moveTo(234, 258)
        ..lineTo(234 + (278 - 234) * kp, 258)
        ..lineTo(234 + (354 - 234) * kp, 258 + (360 - 258) * kp)
        ..lineTo(234 + (302 - 234) * kp, 258 + (360 - 258) * kp)
        ..close();
      canvas.drawPath(lowerMain, fillPaint);

      final lowerBevel = Path()
        ..moveTo(234, 272)
        ..lineTo(234 + (302 - 234) * kp, 258 + (360 - 258) * kp)
        ..lineTo(234 + (354 - 234) * kp, 258 + (360 - 258) * kp)
        ..lineTo(234 + (354 - 234) * kp, 258 + (342 - 258) * kp)
        ..close();
      canvas.drawPath(lowerBevel, strokePaint);

      // 3) SAĞ KAMERA KADRAJ KÖŞEBENTLERİ (Dışarıdan içeri otofokus kilitlenmesi!)
      final offset = 46.0 * (1.0 - kp);
      final bracketAlpha = (kp * 1.4).clamp(0.0, 1.0);
      final bFill = Paint()
        ..color = fgColor.withOpacity(bracketAlpha)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      final bStroke = Paint()
        ..color = bgColor.withOpacity(bracketAlpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..isAntiAlias = true;

      // Üst-Sağ L köşebent
      canvas.save();
      canvas.translate(offset, -offset);
      final trOuter = Path()
        ..moveTo(312, 108)
        ..lineTo(408, 108)
        ..lineTo(408, 204)
        ..lineTo(380, 204)
        ..lineTo(380, 136)
        ..lineTo(312, 136)
        ..close();
      canvas.drawPath(trOuter, bFill);
      // 3D iç pah çizgileri
      canvas.drawLine(const Offset(312, 108), const Offset(324, 122), bStroke);
      canvas.drawLine(const Offset(408, 108), const Offset(394, 122), bStroke);
      canvas.drawLine(const Offset(408, 204), const Offset(394, 190), bStroke);
      canvas.drawLine(const Offset(324, 122), const Offset(394, 122), bStroke);
      canvas.drawLine(const Offset(394, 122), const Offset(394, 190), bStroke);
      canvas.restore();

      // Alt-Sağ L köşebent
      canvas.save();
      canvas.translate(offset, offset);
      final brOuter = Path()
        ..moveTo(312, 412)
        ..lineTo(408, 412)
        ..lineTo(408, 316)
        ..lineTo(380, 316)
        ..lineTo(380, 384)
        ..lineTo(312, 384)
        ..close();
      canvas.drawPath(brOuter, bFill);
      canvas.drawLine(const Offset(312, 412), const Offset(324, 398), bStroke);
      canvas.drawLine(const Offset(408, 412), const Offset(394, 398), bStroke);
      canvas.drawLine(const Offset(408, 316), const Offset(394, 330), bStroke);
      canvas.drawLine(const Offset(324, 398), const Offset(394, 398), bStroke);
      canvas.drawLine(const Offset(394, 398), const Offset(394, 330), bStroke);
      canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RevizeBLogoPainter old) =>
      old.towerProgress != towerProgress ||
      old.kProgress != kProgress ||
      old.fgColor != fgColor ||
      old.bgColor != bgColor;
}
