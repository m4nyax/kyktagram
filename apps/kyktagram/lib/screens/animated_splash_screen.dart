import 'dart:math' as math;
import 'package:flutter/material.dart';

/// V3.2.1: Eski birleşme mantığını koruyan, sıfır kaymalı 60fps üst düzey monokrom açılış animasyonu (~2.15 sn)
/// İki simetrik monokrom kanat + karşıt yörünge yayları ekranın iki yanından merkeze doğru ivmelenerek
/// tam merkezde birleşir; birleşme anında monokrom ışık dalgası (shockwave) ve logo parlamasıyla KYKTagram doğar.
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
  late final Animation<double> _converge;
  late final Animation<double> _wingsOpacity;
  late final Animation<double> _impactFlash;
  late final Animation<double> _shockwave;
  late final Animation<double> _logoReveal;
  late final Animation<double> _logoScale;
  late final Animation<double> _sheenSweep;
  late final Animation<double> _titleOpacity;
  late final Animation<double> _titleSlide;
  late final Animation<double> _footerOpacity;

  bool _initDone = false;
  bool _animDone = false;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2150),
    );

    // 0.00 -> 0.44: İki kanat + yörünge yayları dıştan tam merkeze hızlanarak birleşir
    _converge = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.0, 0.44, curve: Curves.easeInOutExpo),
    );
    _wingsOpacity = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0).chain(CurveTween(curve: Curves.easeOut)),
        weight: 18,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(1.0), weight: 24),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.0).chain(CurveTween(curve: Curves.easeIn)),
        weight: 10,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 48),
    ]).animate(_ctrl);

    // 0.40 -> 0.62: Tam birleşme anındaki kısa monokrom enerji parlaması + şok halkası
    _impactFlash = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 38),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0).chain(CurveTween(curve: Curves.easeOut)),
        weight: 8,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.0).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 18,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(0.0), weight: 36),
    ]).animate(_ctrl);

    _shockwave = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.42, 0.80, curve: Curves.easeOutQuart),
    );

    // 0.41 -> 0.66: Birleşme noktasından logonun pürüzsüz doğuşu (zero-shift)
    _logoReveal = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.41, 0.64, curve: Curves.easeOutCubic),
    );
    _logoScale = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween<double>(0.78), weight: 41),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.78, end: 1.04).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 18,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.04, end: 1.0).chain(CurveTween(curve: Curves.easeInOut)),
        weight: 14,
      ),
      TweenSequenceItem(tween: ConstantTween<double>(1.0), weight: 27),
    ]).animate(_ctrl);

    // 0.56 -> 0.86: Logo üzerinde çapraz cam parlama geçişi
    _sheenSweep = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.56, 0.88, curve: Curves.easeInOutCubic),
    );

    // 0.54 -> 0.86: Marka başlığı ve yurt alt başlığı
    _titleOpacity = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.54, 0.84, curve: Curves.easeOut),
    );
    _titleSlide = Tween<double>(begin: 14, end: 0).animate(
      CurvedAnimation(parent: _ctrl, curve: const Interval(0.54, 0.86, curve: Curves.easeOutCubic)),
    );

    // 0.70 -> 1.00: Alt stüdyo imzası
    _footerOpacity = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.70, 1.0, curve: Curves.easeOut),
    );

    _ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _animDone = true;
        _tryFinish();
      }
    });

    _ctrl.forward();
    widget.onInit().whenComplete(() {
      _initDone = true;
      _tryFinish();
    });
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
    final bg = isDark ? const Color(0xFF050505) : const Color(0xFFFFFFFF);
    final fg = isDark ? const Color(0xFFFFFFFF) : const Color(0xFF0A0A0A);
    final muted = isDark ? const Color(0xFF8A8A8A) : const Color(0xFF666666);

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final conv = _converge.value;
            final wingAlpha = _wingsOpacity.value;
            final flash = _impactFlash.value;
            final wave = _shockwave.value;
            final logoOp = _logoReveal.value;
            final sheen = _sheenSweep.value;

            return Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 240,
                        height: 176,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // 1) İki yandan merkeze birleşen kanatlar, yörünge yayları & birleşme şok dalgası
                            CustomPaint(
                              size: const Size(240, 176),
                              painter: _ConvergenceElitePainter(
                                converge: conv,
                                wingOpacity: wingAlpha,
                                impactFlash: flash,
                                shockwave: wave,
                                logoReveal: logoOp,
                                fg: fg,
                                bg: bg,
                                isDark: isDark,
                              ),
                            ),

                            // 2) Birleşme merkezinden doğan KYKTagram logosu + cam parlama şeridi
                            if (logoOp > 0.001)
                              Opacity(
                                opacity: logoOp.clamp(0.0, 1.0),
                                child: Transform.scale(
                                  scale: _logoScale.value,
                                  child: Container(
                                    width: 112,
                                    height: 112,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(28),
                                      border: Border.all(
                                        color: fg.withValues(alpha: isDark ? 0.22 : 0.14),
                                        width: 1.2,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: fg.withValues(
                                            alpha: (isDark ? 0.22 : 0.12) * logoOp + (0.20 * flash),
                                          ),
                                          blurRadius: 28 + (16 * flash),
                                          spreadRadius: 1 + (2 * flash),
                                        ),
                                      ],
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(27),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Image.asset(
                                            'assets/logos/kyktagram_logo.jpg',
                                            fit: BoxFit.cover,
                                          ),
                                          // Çapraz monokrom cam parlaması
                                          if (sheen > 0.0 && sheen < 1.0)
                                            Transform.translate(
                                              offset: Offset((sheen * 2.6 - 1.3) * 112, 0),
                                              child: Transform.rotate(
                                                angle: -0.45,
                                                child: Container(
                                                  width: 34,
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      colors: [
                                                        Colors.white.withValues(alpha: 0.0),
                                                        Colors.white.withValues(alpha: isDark ? 0.34 : 0.45),
                                                        Colors.white.withValues(alpha: 0.0),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Opacity(
                        opacity: _titleOpacity.value,
                        child: Transform.translate(
                          offset: Offset(0, _titleSlide.value),
                          child: Column(
                            children: [
                              Text(
                                'KYKTagram',
                                style: TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w900,
                                  color: fg,
                                  letterSpacing: 3.2 - (2.4 * _titleOpacity.value),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'AHMET BİCAN ERKEK KYK',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: muted,
                                  letterSpacing: 2.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Alt imza
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 24,
                  child: Opacity(
                    opacity: _footerOpacity.value,
                    child: Text(
                      'SALYASÜMÜKOĞULLARI STUDIO',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 2.2,
                        color: muted,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ConvergenceElitePainter extends CustomPainter {
  final double converge;
  final double wingOpacity;
  final double impactFlash;
  final double shockwave;
  final double logoReveal;
  final Color fg;
  final Color bg;
  final bool isDark;

  _ConvergenceElitePainter({
    required this.converge,
    required this.wingOpacity,
    required this.impactFlash,
    required this.shockwave,
    required this.logoReveal,
    required this.fg,
    required this.bg,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    // 1) İki simetrik parçanın dıştan merkeze birleşme fazı
    if (wingOpacity > 0.001) {
      final offsetDist = (1.0 - converge) * 84.0;
      final bladeW = 46.0 + (10.0 * converge);
      final bladeH = 104.0 + (8.0 * converge);

      // Sol ve sağ hareket izi (motion trail çizgileri)
      if (converge > 0.05 && converge < 0.96) {
        final trailAlpha = (wingOpacity * (1.0 - converge) * 0.35).clamp(0.0, 0.4);
        final trailPaint = Paint()
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round
          ..color = fg.withValues(alpha: trailAlpha);
        for (final dy in [-26.0, 0.0, 26.0]) {
          canvas.drawLine(
            Offset(center.dx - offsetDist - bladeW - 22, center.dy + dy),
            Offset(center.dx - offsetDist - bladeW * 0.5, center.dy + dy),
            trailPaint,
          );
          canvas.drawLine(
            Offset(center.dx + offsetDist + bladeW * 0.5, center.dy + dy),
            Offset(center.dx + offsetDist + bladeW + 22, center.dy + dy),
            trailPaint,
          );
        }
      }

      // Sol yarım kenetlenen monokrom blok (yuvarlatılmış sol köşeler)
      final leftRect = RRect.fromRectAndCorners(
        Rect.fromCenter(
          center: Offset(center.dx - offsetDist - (bladeW * 0.5 * (1.0 - converge * 0.35)), center.dy),
          width: bladeW,
          height: bladeH,
        ),
        topLeft: const Radius.circular(26),
        bottomLeft: const Radius.circular(26),
        topRight: Radius.circular(6 + 10 * converge),
        bottomRight: Radius.circular(6 + 10 * converge),
      );
      // Sağ yarım kenetlenen monokrom blok (yuvarlatılmış sağ köşeler)
      final rightRect = RRect.fromRectAndCorners(
        Rect.fromCenter(
          center: Offset(center.dx + offsetDist + (bladeW * 0.5 * (1.0 - converge * 0.35)), center.dy),
          width: bladeW,
          height: bladeH,
        ),
        topRight: const Radius.circular(26),
        bottomRight: const Radius.circular(26),
        topLeft: Radius.circular(6 + 10 * converge),
        bottomLeft: Radius.circular(6 + 10 * converge),
      );

      final fillPaint = Paint()
        ..color = fg.withValues(alpha: (isDark ? 0.14 : 0.09) * wingOpacity)
        ..style = PaintingStyle.fill;
      final strokePaint = Paint()
        ..color = fg.withValues(alpha: 0.85 * wingOpacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;

      canvas.drawRRect(leftRect, fillPaint);
      canvas.drawRRect(leftRect, strokePaint);
      canvas.drawRRect(rightRect, fillPaint);
      canvas.drawRRect(rightRect, strokePaint);

      // Karşıt yönlü iki yörünge yayı birleşirken tam daireye kapanır
      final orbitRadius = 64.0 + (18.0 * (1.0 - converge));
      final orbitPaint = Paint()
        ..color = fg.withValues(alpha: 0.45 * wingOpacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round;
      final sweep = math.pi * (0.45 + 0.55 * converge);
      final rotOffset = (1.0 - converge) * 0.65;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: orbitRadius),
        math.pi - (sweep / 2) - rotOffset,
        sweep,
        false,
        orbitPaint,
      );
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: orbitRadius),
        -(sweep / 2) + rotOffset,
        sweep,
        false,
        orbitPaint,
      );
    }

    // 2) Birleşme anında merkezden yayılan çift monokrom şok halkası
    if (shockwave > 0.001 && shockwave < 1.0) {
      final r1 = 56.0 + (54.0 * shockwave);
      final a1 = ((1.0 - shockwave) * (isDark ? 0.48 : 0.34)).clamp(0.0, 1.0);
      canvas.drawCircle(
        center,
        r1,
        Paint()
          ..color = fg.withValues(alpha: a1)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (2.4 * (1.0 - shockwave)).clamp(0.6, 2.4),
      );

      final r2 = 54.0 + (32.0 * shockwave);
      final a2 = ((1.0 - shockwave) * (isDark ? 0.24 : 0.16)).clamp(0.0, 1.0);
      canvas.drawCircle(
        center,
        r2,
        Paint()
          ..color = fg.withValues(alpha: a2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    // 3) Birleşme dikey ışık dikişi (seam flash)
    if (impactFlash > 0.001) {
      final seamPaint = Paint()
        ..color = fg.withValues(alpha: (0.65 * impactFlash).clamp(0.0, 0.7))
        ..strokeWidth = 2.5 * impactFlash
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      final halfH = 66.0 * (0.6 + 0.4 * impactFlash);
      canvas.drawLine(
        Offset(center.dx, center.dy - halfH),
        Offset(center.dx, center.dy + halfH),
        seamPaint,
      );
    }

    // 4) Logo yerleştikten sonra etrafında çok zarif statik çerçeve halkası
    if (logoReveal > 0.2) {
      final ringAlpha = ((logoReveal - 0.2) / 0.8) * (isDark ? 0.14 : 0.10);
      canvas.drawCircle(
        center,
        74,
        Paint()
          ..color = fg.withValues(alpha: ringAlpha.clamp(0.0, 0.16))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ConvergenceElitePainter old) =>
      old.converge != converge ||
      old.wingOpacity != wingOpacity ||
      old.impactFlash != impactFlash ||
      old.shockwave != shockwave ||
      old.logoReveal != logoReveal ||
      old.fg != fg;
}
