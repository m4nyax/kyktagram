import 'dart:math' as math;
import 'package:flutter/material.dart';

/// V3.2: Kaymasız, Tek Merkezli 60fps Elit Monokrom Açılış Ekranı (~1.8 sn)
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

class _AnimatedSplashScreenState extends State<AnimatedSplashScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _logoScale;
  late final Animation<double> _ringSweep;
  late final Animation<double> _titleOpacity;
  late final Animation<double> _titleSlide;
  late final Animation<double> _footerOpacity;

  bool _initDone = false;
  bool _animDone = false;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1850));

    _logoOpacity = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.0, 0.42, curve: Curves.easeOut),
    );
    _logoScale = Tween<double>(begin: 0.86, end: 1.0).animate(
      CurvedAnimation(parent: _ctrl, curve: const Interval(0.0, 0.55, curve: Curves.easeOutCubic)),
    );
    _ringSweep = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.12, 0.72, curve: Curves.easeInOutCubic),
    );
    _titleOpacity = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.45, 0.82, curve: Curves.easeOut),
    );
    _titleSlide = Tween<double>(begin: 10, end: 0).animate(
      CurvedAnimation(parent: _ctrl, curve: const Interval(0.45, 0.85, curve: Curves.easeOutCubic)),
    );
    _footerOpacity = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.65, 1.0, curve: Curves.easeOut),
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
    final bg = isDark ? const Color(0xFF060606) : const Color(0xFFFFFFFF);
    final fg = isDark ? const Color(0xFFFFFFFF) : const Color(0xFF0A0A0A);
    final muted = isDark ? const Color(0xFF8C8C8C) : const Color(0xFF6B6B6B);

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            return Stack(
              children: [
                // Merkezde yumuşak monokrom hale + sıfır kaymalı logo + tipografi
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 148,
                        height: 148,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // İnce dairesel çerçeve çizim animasyonu
                            CustomPaint(
                              size: const Size(148, 148),
                              painter: _EliteRingPainter(
                                progress: _ringSweep.value,
                                color: fg,
                                isDark: isDark,
                              ),
                            ),
                            // Tek merkezli pürüzsüz logo açılışı
                            Opacity(
                              opacity: _logoOpacity.value,
                              child: Transform.scale(
                                scale: _logoScale.value,
                                child: Container(
                                  width: 112,
                                  height: 112,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(28),
                                    boxShadow: [
                                      BoxShadow(
                                        color: fg.withValues(alpha: isDark ? 0.16 * _logoOpacity.value : 0.10 * _logoOpacity.value),
                                        blurRadius: 30,
                                        spreadRadius: 1,
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(28),
                                    child: Image.asset(
                                      'assets/logos/kyktagram_logo.jpg',
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                      Opacity(
                        opacity: _titleOpacity.value,
                        child: Transform.translate(
                          offset: Offset(0, _titleSlide.value),
                          child: Column(
                            children: [
                              Text(
                                'KYKTagram',
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w900,
                                  color: fg,
                                  letterSpacing: 1.6 - (0.8 * _titleOpacity.value),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'AHMET BİCAN ERKEK KYK',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: muted,
                                  letterSpacing: 2.2,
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
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'SALYASÜMÜKOĞULLARI STUDIO',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 2.0,
                            color: muted,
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
    );
  }
}

class _EliteRingPainter extends CustomPainter {
  final double progress;
  final Color color;
  final bool isDark;

  _EliteRingPainter({
    required this.progress,
    required this.color,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - 4;

    // İnce arka plan halkası
    final trackPaint = Paint()
      ..color = color.withValues(alpha: isDark ? 0.08 : 0.06)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawCircle(center, radius, trackPaint);

    // İlerleyen parlak monokrom yay
    final arcPaint = Paint()
      ..color = color.withValues(alpha: (0.45 * (1.0 - progress * 0.35)).clamp(0.15, 0.5))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;

    final sweep = math.pi * 2 * progress;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweep,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _EliteRingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
