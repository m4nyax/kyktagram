import 'package:flutter/material.dart';

/// V2.5: 60fps Monokrom Bina + "K" Birleşimli Animasyonlu Açılış Ekranı (~2.1 sn)
/// Oturum / token başlatması arka planda paralel çalışır; animasyon bitince akıcı geçiş yapar.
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
  late final Animation<double> _uniteAnim;
  late final Animation<double> _logoRevealAnim;
  late final Animation<double> _textRevealAnim;
  late final Animation<double> _pulseAnim;

  bool _initDone = false;
  bool _animDone = false;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2100));

    _uniteAnim = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.0, 0.50, curve: Curves.easeOutCubic),
    );
    _logoRevealAnim = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.46, 0.72, curve: Curves.easeInOut),
    );
    _pulseAnim = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.94, end: 1.04), weight: 50),
      TweenSequenceItem(tween: Tween(begin: 1.04, end: 1.0), weight: 50),
    ]).animate(CurvedAnimation(parent: _ctrl, curve: const Interval(0.50, 0.80, curve: Curves.easeOut)));
    _textRevealAnim = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.64, 0.96, curve: Curves.easeOutCubic),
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
    final bg = isDark ? const Color(0xFF0A0A0A) : const Color(0xFFFFFFFF);
    final fg = isDark ? const Color(0xFFFFFFFF) : const Color(0xFF0A0A0A);
    final muted = isDark ? const Color(0xFF8C8C8C) : const Color(0xFF666666);

    return Scaffold(
      backgroundColor: bg,
      body: Center(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final tUnite = _uniteAnim.value;
            final tLogo = _logoRevealAnim.value;
            final tText = _textRevealAnim.value;
            final scale = _pulseAnim.value;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Transform.scale(
                  scale: scale,
                  child: SizedBox(
                    width: 144,
                    height: 144,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // 1. Aşama: Bina figürü (soldan) ve "K" harfi (sağdan) ayrı girip birleşir
                        Opacity(
                          opacity: (1.0 - tLogo * 0.92).clamp(0.0, 1.0),
                          child: CustomPaint(
                            size: const Size(144, 144),
                            painter: _BuildingKUnitePainter(
                              progress: tUnite,
                              foreground: fg,
                              background: bg,
                            ),
                          ),
                        ),
                        // 2. Aşama: Resmi Bina + K logosunun pürüzsüz netleşerek ortaya çıkışı
                        Opacity(
                          opacity: tLogo,
                          child: Container(
                            width: 118,
                            height: 118,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(28),
                              border: Border.all(
                                color: fg.withValues(alpha: 0.18 + tLogo * 0.25),
                                width: 1.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: fg.withValues(alpha: isDark ? 0.14 * tLogo : 0.08 * tLogo),
                                  blurRadius: 24,
                                  spreadRadius: 1,
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(26),
                              child: Image.asset(
                                'assets/logos/kyktagram_logo.jpg',
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  color: fg,
                                  alignment: Alignment.center,
                                  child: Text(
                                    'K',
                                    style: TextStyle(
                                      color: bg,
                                      fontSize: 54,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Opacity(
                  opacity: tText,
                  child: Transform.translate(
                    offset: Offset(0, 14 * (1 - tText)),
                    child: Column(
                      children: [
                        Text(
                          'KYKTAGRAM',
                          style: TextStyle(
                            color: fg,
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 4.5,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Salyasümükoğulları Studio',
                          style: TextStyle(
                            color: muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.4,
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

class _BuildingKUnitePainter extends CustomPainter {
  final double progress;
  final Color foreground;
  final Color background;

  _BuildingKUnitePainter({
    required this.progress,
    required this.foreground,
    required this.background,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final sep = (1.0 - progress) * 44.0;

    final fillPaint = Paint()
      ..color = foreground
      ..style = PaintingStyle.fill;

    final cutPaint = Paint()
      ..color = background
      ..style = PaintingStyle.fill;

    // SOL PARÇA: Yurt Binası Silüeti (soldan merkeze kayar)
    canvas.save();
    canvas.translate(cx - 26 - sep, cy - 42);
    final bldgRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(0, 0, 32, 84),
      const Radius.circular(5),
    );
    canvas.drawRRect(bldgRect, fillPaint);

    // Bina pencereleri (3x4 monokrom grid)
    for (int row = 0; row < 4; row++) {
      for (int col = 0; col < 2; col++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(6.0 + col * 12.0, 10.0 + row * 16.0, 7.0, 9.0),
            const Radius.circular(1.5),
          ),
          cutPaint,
        );
      }
    }
    // Bina kapısı
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(11, 72, 10, 12), const Radius.circular(2)),
      cutPaint,
    );
    canvas.restore();

    // SAĞ PARÇA: Geometrik "K" Harfi Kolları (sağdan binayla birleşir)
    canvas.save();
    canvas.translate(cx + 2 + sep, cy - 42);
    final kPath = Path()
      ..moveTo(0, 36)
      ..lineTo(30, 0)
      ..lineTo(44, 0)
      ..lineTo(14, 40)
      ..lineTo(46, 84)
      ..lineTo(30, 84)
      ..lineTo(0, 46)
      ..close();
    canvas.drawPath(kPath, fillPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BuildingKUnitePainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.foreground != foreground;
}
