import 'package:flutter/material.dart';
import 'animations.dart';
import 'haptics.dart';
import 'theme.dart';

class SalyaCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  const SalyaCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final card = Material(
      color: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cs.outline, width: 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap == null
            ? null
            : () {
                SalyaHaptics.select();
                onTap!();
              },
        child: Padding(padding: padding, child: child),
      ),
    );
    if (onTap == null) return card;
    return SalyaBouncyTap(onTap: onTap, pressedScale: 0.975, child: card);
  }
}

class SalyaButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool outlined;
  final IconData? icon;
  final bool loading;

  const SalyaButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.outlined = false,
    this.icon,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final content = loading
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: outlined ? cs.onSurface : cs.onPrimary,
            ),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[Icon(icon, size: 18), const SizedBox(width: 8)],
              Flexible(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
            ],
          );

    final activeTap = (loading || onPressed == null) ? null : onPressed;

    final btn = outlined
        ? OutlinedButton(
            onPressed: activeTap == null
                ? null
                : () {
                    SalyaHaptics.tap();
                    activeTap();
                  },
            style: OutlinedButton.styleFrom(
              foregroundColor: cs.onSurface,
              side: BorderSide(color: cs.outline, width: 1.2),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: content,
          )
        : ElevatedButton(
            onPressed: activeTap == null
                ? null
                : () {
                    SalyaHaptics.tap();
                    activeTap();
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: cs.primary,
              foregroundColor: cs.onPrimary,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: content,
          );

    if (activeTap == null) return btn;
    return SalyaBouncyTap(onTap: activeTap, pressedScale: 0.965, child: btn);
  }
}

class SalyaBadge extends StatelessWidget {
  final String text;
  final bool inverted;
  const SalyaBadge(this.text, {super.key, this.inverted = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: inverted ? cs.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: inverted ? cs.primary : cs.outline),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: inverted ? cs.onPrimary : cs.onSurface,
        ),
      ),
    );
  }
}

class SalyaAvatar extends StatelessWidget {
  final String? imageUrl;
  final String fallbackText;
  final double radius;
  final VoidCallback? onTap;

  const SalyaAvatar({
    super.key,
    this.imageUrl,
    required this.fallbackText,
    this.radius = 20,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final initial = fallbackText.trim().isNotEmpty ? fallbackText.trim()[0].toUpperCase() : '?';
    final hasImg = imageUrl != null && imageUrl!.isNotEmpty;
    final av = Container(
      width: radius * 2,
      height: radius * 2,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: cs.surface,
        border: Border.all(color: cs.outline, width: 1.2),
      ),
      child: ClipOval(
        child: hasImg
            ? Image.network(
                imageUrl!,
                fit: BoxFit.cover,
                cacheWidth: (radius * 4).round(),
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => Center(
                  child: Text(initial, style: TextStyle(fontWeight: FontWeight.w800, fontSize: radius * 0.8)),
                ),
              )
            : Center(
                child: Text(initial, style: TextStyle(fontWeight: FontWeight.w800, fontSize: radius * 0.8)),
              ),
      ),
    );
    if (onTap == null) return av;
    return GestureDetector(onTap: onTap, child: av);
  }
}

class SalyaStarBar extends StatelessWidget {
  final int rating;
  final ValueChanged<int>? onSelect;
  final double size;

  const SalyaStarBar({super.key, required this.rating, this.onSelect, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (i) {
        final starNum = i + 1;
        final filled = starNum <= rating;
        return GestureDetector(
          onTap: onSelect == null
              ? null
              : () {
                  SalyaHaptics.select();
                  onSelect!(starNum);
                },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2.5),
            child: AnimatedScale(
              scale: filled ? 1.14 : 0.94,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              child: Icon(
                filled ? Icons.star_rounded : Icons.star_border_rounded,
                size: size,
                color: filled ? SalyaTheme.accentText(context) : cs.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class SalyaEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  const SalyaEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SalyaFloatingIcon(icon: icon, size: 42),
            const SizedBox(height: 14),
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: cs.onSurface.withValues(alpha: 0.65)),
            ),
            if (action != null) ...[
              const SizedBox(height: 16),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}


class SalyaMiniBarChart extends StatelessWidget {
  final String title;
  final List<String> labels;
  final List<int> values;

  const SalyaMiniBarChart({
    super.key,
    required this.title,
    required this.labels,
    required this.values,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final maxVal = values.fold<int>(1, (a, b) => b > a ? b : a);
    return SalyaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
          const SizedBox(height: 12),
          SizedBox(
            height: 110,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(values.length, (i) {
                final v = values[i];
                final frac = (v / maxVal).clamp(0.06, 1.0);
                final lbl = i < labels.length ? labels[i] : '';
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text('$v', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: cs.onSurface.withValues(alpha: 0.75))),
                        const SizedBox(height: 4),
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: FractionallySizedBox(
                              heightFactor: frac,
                              child: Container(
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  color: SalyaTheme.accentText(context),
                                  borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(lbl, style: TextStyle(fontSize: 10, color: cs.onSurface.withValues(alpha: 0.6)), overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

/// Çoklu fotoğraflarda sağ alt köşede anlık güncellenen monokrom sayaç rozeti (ör. 1/3)
class SalyaPhotoCarousel extends StatefulWidget {
  final List<String> imageUrls;
  final double height;
  final double borderRadius;
  final void Function(int index)? onTapImage;

  const SalyaPhotoCarousel({
    super.key,
    required this.imageUrls,
    this.height = 250,
    this.borderRadius = 12,
    this.onTapImage,
  });

  @override
  State<SalyaPhotoCarousel> createState() => _SalyaPhotoCarouselState();
}

class _SalyaPhotoCarouselState extends State<SalyaPhotoCarousel> {
  int _current = 0;

  @override
  Widget build(BuildContext context) {
    final total = widget.imageUrls.length;
    if (total == 0) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: widget.height,
      child: Stack(
        children: [
          PageView.builder(
            itemCount: total,
            onPageChanged: (i) => setState(() => _current = i),
            itemBuilder: (_, idx) => GestureDetector(
              onTap: widget.onTapImage != null ? () => widget.onTapImage!(idx) : null,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(widget.borderRadius),
                child: Image.network(
                  widget.imageUrls[idx],
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined, size: 36)),
                ),
              ),
            ),
          ),
          if (total > 1)
            Positioned(
              right: 10,
              bottom: 10,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: cs.onSurface.withValues(alpha: 0.86),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: cs.surface.withValues(alpha: 0.35)),
                  ),
                  child: Text(
                    '${_current + 1}/$total',
                    style: TextStyle(
                      color: cs.surface,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}


/// Standart monokrom hata bannerı ve tekrar dene bileşeni
class SalyaErrorBanner extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const SalyaErrorBanner({
    super.key,
    required this.message,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outline, width: 1.2),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 20, color: cs.onSurface),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.onSurface),
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: onRetry,
              child: const Text('Tekrar Dene', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ],
      ),
    );
  }
}

/// Düşük RAM bellek optimizasyonlu ağ görseli (cacheWidth + gaplessPlayback)
class SalyaNetworkImage extends StatelessWidget {
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final int cacheWidth;
  final BorderRadius? borderRadius;

  const SalyaNetworkImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.cacheWidth = 720,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final img = Image.network(
      url,
      width: width,
      height: height,
      fit: fit,
      cacheWidth: cacheWidth,
      gaplessPlayback: true,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return Container(
          width: width,
          height: height,
          color: cs.surface,
          alignment: Alignment.center,
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: cs.onSurface.withValues(alpha: 0.4)),
          ),
        );
      },
      errorBuilder: (_, __, ___) => Container(
        width: width,
        height: height,
        color: cs.surface,
        alignment: Alignment.center,
        child: Icon(Icons.broken_image_outlined, color: cs.onSurface.withValues(alpha: 0.45)),
      ),
    );
    if (borderRadius != null) {
      return ClipRRect(borderRadius: borderRadius!, child: img);
    }
    return img;
  }
}
