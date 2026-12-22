import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'haptics.dart';
import 'theme.dart';

/// Modern ipeksi sayfa geçişi (Fade + hafif kayma + mikro ölçek)
class SalyaPageTransitionsBuilder extends PageTransitionsBuilder {
  const SalyaPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: Tween<double>(begin: 0.0, end: 1.0).animate(curved),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.0, 0.035),
          end: Offset.zero,
        ).animate(curved),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.985, end: 1.0).animate(curved),
          child: child,
        ),
      ),
    );
  }
}

/// Dokununca hafifçe içeri basılan, bırakınca yaylanan tactile sarmalayıcı
class SalyaBouncyTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;
  final bool enableHaptic;

  const SalyaBouncyTap({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.97,
    this.enableHaptic = false,
  });

  @override
  State<SalyaBouncyTap> createState() => _SalyaBouncyTapState();
}

class _SalyaBouncyTapState extends State<SalyaBouncyTap> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed == v || !mounted) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null) return widget.child;
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: Duration(milliseconds: _pressed ? 90 : 180),
        curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
        child: widget.enableHaptic
            ? GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  SalyaHaptics.select();
                  widget.onTap?.call();
                },
                child: widget.child,
              )
            : widget.child,
      ),
    );
  }
}

/// Liste ve grid öğeleri için kademeli giriş animasyonu (Staggered Fade + Slide)
class SalyaStaggeredItem extends StatefulWidget {
  final int index;
  final Widget child;
  final Duration baseDelay;
  final Duration duration;

  const SalyaStaggeredItem({
    super.key,
    required this.index,
    required this.child,
    this.baseDelay = const Duration(milliseconds: 35),
    this.duration = const Duration(milliseconds: 360),
  });

  @override
  State<SalyaStaggeredItem> createState() => _SalyaStaggeredItemState();
}

class _SalyaStaggeredItemState extends State<SalyaStaggeredItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    final curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _opacity = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.06),
      end: Offset.zero,
    ).animate(curved);

    final clamped = widget.index.clamp(0, 7);
    final delay = widget.baseDelay * clamped;
    if (delay == Duration.zero) {
      _ctrl.forward();
    } else {
      Future.delayed(delay, () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}

/// Parlayarak akan Shimmer iskelet efekti
class SalyaShimmer extends StatefulWidget {
  final Widget child;
  const SalyaShimmer({super.key, required this.child});

  @override
  State<SalyaShimmer> createState() => _SalyaShimmerState();
}

class _SalyaShimmerState extends State<SalyaShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = isDark ? const Color(0xFF151519) : const Color(0xFFE7E9EE);
    final highlight = isDark ? const Color(0xFF282830) : const Color(0xFFF6F7FA);

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        final slide = _ctrl.value * 2.4 - 0.7;
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment(-1.0 + slide, -0.2),
            end: Alignment(0.2 + slide, 0.2),
            colors: [base, highlight, base],
            stops: const [0.0, 0.5, 1.0],
          ).createShader(bounds),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

class SalyaSkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;

  const SalyaSkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 10,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF19191F) : const Color(0xFFE5E7EC),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// Akış (Post) ekranı için Shimmer iskelet yükleyici
class SalyaFeedSkeleton extends StatelessWidget {
  const SalyaFeedSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SalyaShimmer(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 100),
        itemCount: 3,
        itemBuilder: (_, i) => Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cs.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const SalyaSkeletonBox(width: 40, height: 40, radius: 20),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      SalyaSkeletonBox(width: 120, height: 12, radius: 6),
                      SizedBox(height: 6),
                      SalyaSkeletonBox(width: 75, height: 10, radius: 5),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const SalyaSkeletonBox(width: double.infinity, height: 13, radius: 6),
              const SizedBox(height: 6),
              const SalyaSkeletonBox(width: 210, height: 13, radius: 6),
              const SizedBox(height: 12),
              if (i != 1) const SalyaSkeletonBox(width: double.infinity, height: 190, radius: 12),
              const SizedBox(height: 12),
              Row(
                children: const [
                  SalyaSkeletonBox(width: 58, height: 24, radius: 12),
                  SizedBox(width: 12),
                  SalyaSkeletonBox(width: 58, height: 24, radius: 12),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Kart listesi ekranları için Shimmer iskelet yükleyici (İlanlar, Menü, vb.)
class SalyaListSkeleton extends StatelessWidget {
  final int itemCount;
  const SalyaListSkeleton({super.key, this.itemCount = 5});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SalyaShimmer(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 100),
        itemCount: itemCount,
        itemBuilder: (_, __) => Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.outline),
          ),
          child: Row(
            children: [
              const SalyaSkeletonBox(width: 56, height: 56, radius: 12),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    SalyaSkeletonBox(width: 160, height: 13, radius: 6),
                    SizedBox(height: 8),
                    SalyaSkeletonBox(width: double.infinity, height: 11, radius: 5),
                    SizedBox(height: 6),
                    SalyaSkeletonBox(width: 90, height: 11, radius: 5),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Kayan sayı sayacı (beğeni / yorum değişimlerinde yukarı-aşağı kayar)
class SalyaAnimatedCounter extends StatelessWidget {
  final int count;
  final TextStyle? style;

  const SalyaAnimatedCounter({
    super.key,
    required this.count,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) {
        final offset = Tween<Offset>(
          begin: const Offset(0, 0.35),
          end: Offset.zero,
        ).animate(anim);
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(position: offset, child: child),
        );
      },
      child: Text(
        '$count',
        key: ValueKey<int>(count),
        style: style,
      ),
    );
  }
}

/// Yaylanan beğeni butonu + kayan sayaç
class SalyaLikeButton extends StatefulWidget {
  final bool liked;
  final int count;
  final VoidCallback onTap;

  const SalyaLikeButton({
    super.key,
    required this.liked,
    required this.count,
    required this.onTap,
  });

  @override
  State<SalyaLikeButton> createState() => _SalyaLikeButtonState();
}

class _SalyaLikeButtonState extends State<SalyaLikeButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _scale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.32), weight: 45),
      TweenSequenceItem(tween: Tween(begin: 1.32, end: 0.92), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 0.92, end: 1.0), weight: 25),
    ]).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOut));
  }

  @override
  void didUpdateWidget(covariant SalyaLikeButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.liked != oldWidget.liked && widget.liked) {
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final activeColor = const Color(0xFFFF3B5C);
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () {
        SalyaHaptics.select();
        _ctrl.forward(from: 0);
        widget.onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ScaleTransition(
              scale: _scale,
              child: Icon(
                widget.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: 21,
                color: widget.liked ? activeColor : cs.onSurface,
              ),
            ),
            const SizedBox(width: 5),
            SalyaAnimatedCounter(
              count: widget.count,
              style: TextStyle(
                fontSize: 13,
                fontWeight: widget.liked ? FontWeight.w800 : FontWeight.w600,
                color: widget.liked ? activeColor : cs.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Çift tıklayınca ortada büyüyüp parçacık saçan kalp efekti
class SalyaDoubleTapHeart extends StatefulWidget {
  final Widget child;
  final VoidCallback onDoubleTapLike;
  final VoidCallback? onTap;

  const SalyaDoubleTapHeart({
    super.key,
    required this.child,
    required this.onDoubleTapLike,
    this.onTap,
  });

  @override
  State<SalyaDoubleTapHeart> createState() => _SalyaDoubleTapHeartState();
}

class _SalyaDoubleTapHeartState extends State<SalyaDoubleTapHeart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 680),
    )..addStatusListener((s) {
        if (s == AnimationStatus.completed && mounted) {
          setState(() => _show = false);
        }
      });
  }

  void _trigger() {
    SalyaHaptics.confirm();
    widget.onDoubleTapLike();
    setState(() => _show = true);
    _ctrl.forward(from: 0);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onDoubleTap: _trigger,
      child: Stack(
        alignment: Alignment.center,
        children: [
          widget.child,
          if (_show)
            IgnorePointer(
              child: AnimatedBuilder(
                animation: _ctrl,
                builder: (context, _) {
                  final t = _ctrl.value;
                  final heartScale = t < 0.35
                      ? Curves.elasticOut.transform((t / 0.35).clamp(0.0, 1.0)) * 1.15
                      : (1.15 - ((t - 0.35) / 0.65) * 0.25);
                  final heartOpacity = t < 0.65
                      ? 1.0
                      : (1.0 - (t - 0.65) / 0.35).clamp(0.0, 1.0);
                  final ringProgress = Curves.easeOutCubic.transform(t);
                  return SizedBox(
                    width: 140,
                    height: 140,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // 8 parçacık (Volt Limon + Mercan Kırmızısı)
                        ...List.generate(8, (i) {
                          final angle = (i * math.pi / 4);
                          final dist = 24 + ringProgress * 44;
                          final pOpacity = (1.0 - t).clamp(0.0, 1.0);
                          final dotSize = (1.0 - t * 0.6) * 7.5;
                          return Transform.translate(
                            offset: Offset(math.cos(angle) * dist, math.sin(angle) * dist),
                            child: Opacity(
                              opacity: pOpacity,
                              child: Container(
                                width: dotSize,
                                height: dotSize,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: i.isEven ? SalyaTheme.voltLime : const Color(0xFFFF3B5C),
                                ),
                              ),
                            ),
                          );
                        }),
                        Opacity(
                          opacity: heartOpacity,
                          child: Transform.scale(
                            scale: heartScale,
                            child: const Icon(
                              Icons.favorite_rounded,
                              size: 84,
                              color: Color(0xFFFF3B5C),
                              shadows: [
                                Shadow(color: Colors.black54, blurRadius: 18),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Canlı özet ve acil göstergeler için nefes alan (pulsing) nokta
class SalyaPulsingDot extends StatefulWidget {
  final Color color;
  final double size;

  const SalyaPulsingDot({
    super.key,
    required this.color,
    this.size = 7,
  });

  @override
  State<SalyaPulsingDot> createState() => _SalyaPulsingDotState();
}

class _SalyaPulsingDotState extends State<SalyaPulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size * 2.2,
      height: widget.size * 2.2,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _ctrl,
            builder: (_, __) {
              final scale = 0.9 + _ctrl.value * 1.25;
              final opacity = (1.0 - _ctrl.value).clamp(0.0, 1.0) * 0.55;
              return Transform.scale(
                scale: scale,
                child: Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: opacity),
                  ),
                ),
              );
            },
          ),
          Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Yüzen Cam (Floating Glass) Alt Navigasyon Barı öğesi
class SalyaNavItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final String? tooltip;

  const SalyaNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.tooltip,
  });
}

/// Gerçek buzlu cam (Liquid Glass) efektli, Volt Limon kayan göstergeli ve zıplayan ikonlu yüzen alt bar
class SalyaFloatingNavBar extends StatelessWidget {
  final int selectedIndex;
  final List<SalyaNavItem> items;
  final ValueChanged<int> onSelected;

  const SalyaFloatingNavBar({
    super.key,
    required this.selectedIndex,
    required this.items,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final accent = SalyaTheme.accentText(context);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.22)
        : Colors.black.withValues(alpha: 0.12);
    final pillColor = isDark
        ? SalyaTheme.voltLime.withValues(alpha: 0.20)
        : SalyaTheme.lightLimeSoft.withValues(alpha: 0.72);

    return SafeArea(
      top: false,
      bottom: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.12),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: Container(
                height: 64,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(26),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isDark
                        ? [
                            Colors.white.withValues(alpha: 0.13),
                            const Color(0xFF101014).withValues(alpha: 0.42),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.72),
                            Colors.white.withValues(alpha: 0.50),
                          ],
                  ),
                  border: Border.all(color: borderColor, width: 1.15),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final itemW = constraints.maxWidth / items.length;
                    return Stack(
                      children: [
                        // Kayan Volt Limon cam kapsül göstergesi
                        AnimatedPositioned(
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                          left: selectedIndex * itemW + 2,
                          top: 0,
                          bottom: 0,
                          width: itemW - 4,
                          child: Container(
                            decoration: BoxDecoration(
                              color: pillColor,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: accent.withValues(alpha: isDark ? 0.48 : 0.30),
                                width: 1,
                              ),
                            ),
                          ),
                        ),
                        Row(
                          children: List.generate(items.length, (i) {
                            final item = items[i];
                            final active = i == selectedIndex;
                            final color = active
                                ? accent
                                : cs.onSurface.withValues(alpha: 0.72);
                            return Expanded(
                              child: Tooltip(
                                message: item.tooltip ?? item.label,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    if (!active) {
                                      SalyaHaptics.select();
                                      onSelected(i);
                                    }
                                  },
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      AnimatedScale(
                                        scale: active ? 1.12 : 1.0,
                                        duration: const Duration(milliseconds: 220),
                                        curve: Curves.easeOutBack,
                                        child: Icon(
                                          active ? item.selectedIcon : item.icon,
                                          size: 22,
                                          color: color,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      AnimatedDefaultTextStyle(
                                        duration: const Duration(milliseconds: 200),
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                                          color: color,
                                          letterSpacing: active ? 0.1 : 0,
                                        ),
                                        child: Text(
                                          item.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Şeffaf buzlu cam üst bar (Glass AppBar) — aşağı kaydırılan içerik arkasından görünür
class SalyaGlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget? title;
  final Widget? leading;
  final List<Widget>? actions;
  final bool centerTitle;

  const SalyaGlassAppBar({
    super.key,
    this.title,
    this.leading,
    this.actions,
    this.centerTitle = false,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xFF0A0A0D).withValues(alpha: 0.56)
                : Colors.white.withValues(alpha: 0.68),
            border: Border(
              bottom: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.black.withValues(alpha: 0.08),
                width: 0.8,
              ),
            ),
          ),
          child: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            leading: leading,
            title: title,
            actions: actions,
            centerTitle: centerTitle,
          ),
        ),
      ),
    );
  }
}

/// İzlenmemiş hikayeler için yavaşça dönen Volt Limon + Altın gradient halka
class SalyaAnimatedStoryRing extends StatefulWidget {
  final Widget child;
  final bool viewed;
  final double padding;

  const SalyaAnimatedStoryRing({
    super.key,
    required this.child,
    required this.viewed,
    this.padding = 2.6,
  });

  @override
  State<SalyaAnimatedStoryRing> createState() => _SalyaAnimatedStoryRingState();
}

class _SalyaAnimatedStoryRingState extends State<SalyaAnimatedStoryRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 7),
    );
    if (!widget.viewed) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant SalyaAnimatedStoryRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.viewed && _ctrl.isAnimating) {
      _ctrl.stop();
    } else if (!widget.viewed && !_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (widget.viewed) {
      return Container(
        padding: EdgeInsets.all(widget.padding),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: cs.onSurface.withValues(alpha: 0.25), width: 1.5),
        ),
        child: widget.child,
      );
    }
    return Stack(
      alignment: Alignment.center,
      children: [
        RotationTransition(
          turns: _ctrl,
          child: Container(
            padding: EdgeInsets.all(widget.padding),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: SweepGradient(
                colors: [
                  SalyaTheme.voltLime,
                  Color(0xFF00E5FF),
                  Color(0xFFFEDA75),
                  SalyaTheme.voltLime,
                ],
              ),
            ),
            child: Opacity(opacity: 0, child: widget.child),
          ),
        ),
        Padding(
          padding: EdgeInsets.all(widget.padding),
          child: widget.child,
        ),
      ],
    );
  }
}

/// Boş durum ikonları için hafif yukarı-aşağı süzülen animasyon
class SalyaFloatingIcon extends StatefulWidget {
  final IconData icon;
  final double size;
  final Color? color;

  const SalyaFloatingIcon({
    super.key,
    required this.icon,
    this.size = 44,
    this.color,
  });

  @override
  State<SalyaFloatingIcon> createState() => _SalyaFloatingIconState();
}

class _SalyaFloatingIconState extends State<SalyaFloatingIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = SalyaTheme.accentText(context);
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) {
        final dy = math.sin(_ctrl.value * math.pi) * -6.0;
        return Transform.translate(offset: Offset(0, dy), child: child);
      },
      child: Container(
        width: widget.size + 28,
        height: widget.size + 28,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: SalyaTheme.accentSoft(context),
          border: Border.all(color: accent.withValues(alpha: 0.25)),
        ),
        child: Icon(
          widget.icon,
          size: widget.size * 0.82,
          color: widget.color ?? cs.onSurface.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}
