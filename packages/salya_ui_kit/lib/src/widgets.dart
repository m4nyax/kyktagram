import 'package:flutter/material.dart';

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
    return Material(
      color: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cs.outline, width: 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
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
              color: outlined ? cs.primary : cs.onPrimary,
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

    if (outlined) {
      return OutlinedButton(
        onPressed: loading ? null : onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: cs.primary,
          side: BorderSide(color: cs.outline, width: 1.2),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: content,
      );
    }

    return ElevatedButton(
      onPressed: loading ? null : onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: cs.primary,
        foregroundColor: cs.onPrimary,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: content,
    );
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
          onTap: onSelect == null ? null : () => onSelect!(starNum),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Icon(
              filled ? Icons.star : Icons.star_border,
              size: size,
              color: filled ? cs.primary : cs.onSurface.withOpacity(0.45),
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

  const SalyaEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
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
            Icon(icon, size: 44, color: cs.onSurface.withOpacity(0.5)),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: cs.onSurface.withOpacity(0.65)),
            ),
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
                        Text('$v', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: cs.onSurface.withOpacity(0.75))),
                        const SizedBox(height: 4),
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: FractionallySizedBox(
                              heightFactor: frac,
                              child: Container(
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  color: cs.primary,
                                  borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(lbl, style: TextStyle(fontSize: 10, color: cs.onSurface.withOpacity(0.6)), overflow: TextOverflow.ellipsis),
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
