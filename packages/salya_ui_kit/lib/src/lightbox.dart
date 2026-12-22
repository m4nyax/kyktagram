import 'package:flutter/material.dart';

/// P0.4: Tam ekran fotoğraf görüntüleyici (çift tık / pinch-to-zoom, kaydırma, çoklu galeri, aşağı çekerek kapatma)
class SalyaPhotoLightbox extends StatefulWidget {
  final List<String> imageUrls;
  final int initialIndex;
  final String? caption;
  final String? heroTagPrefix;

  const SalyaPhotoLightbox({
    super.key,
    required this.imageUrls,
    this.initialIndex = 0,
    this.caption,
    this.heroTagPrefix,
  });

  static Future<void> open(
    BuildContext context, {
    required List<String> imageUrls,
    int initialIndex = 0,
    String? caption,
    String? heroTagPrefix,
  }) {
    final valid = imageUrls.where((u) => u.isNotEmpty).toList();
    if (valid.isEmpty) return Future.value();
    return Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black,
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, __, ___) => SalyaPhotoLightbox(
          imageUrls: valid,
          initialIndex: initialIndex.clamp(0, valid.length - 1),
          caption: caption,
          heroTagPrefix: heroTagPrefix,
        ),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  @override
  State<SalyaPhotoLightbox> createState() => _SalyaPhotoLightboxState();
}

class _SalyaPhotoLightboxState extends State<SalyaPhotoLightbox> {
  late PageController _pageCtrl;
  late int _currentIndex;
  final Map<int, TransformationController> _controllers = {};
  double _dragOffsetY = 0;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageCtrl = PageController(initialPage: _currentIndex);
  }

  TransformationController _ctrlFor(int idx) {
    return _controllers.putIfAbsent(idx, () => TransformationController());
  }

  void _toggleDoubleTapZoom(int idx) {
    final ctrl = _ctrlFor(idx);
    final isZoomed = ctrl.value.getMaxScaleOnAxis() > 1.2;
    setState(() {
      ctrl.value = isZoomed ? Matrix4.identity() : Matrix4.diagonal3Values(2.5, 2.5, 1.0);
    });
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final opacity = (1.0 - (_dragOffsetY.abs() / 320)).clamp(0.25, 1.0);
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: opacity),
      body: GestureDetector(
        onVerticalDragUpdate: (d) {
          final zoomed = _ctrlFor(_currentIndex).value.getMaxScaleOnAxis() > 1.1;
          if (!zoomed) {
            setState(() => _dragOffsetY += d.delta.dy);
          }
        },
        onVerticalDragEnd: (d) {
          if (_dragOffsetY.abs() > 110 || (d.primaryVelocity ?? 0).abs() > 700) {
            Navigator.of(context).pop();
          } else {
            setState(() => _dragOffsetY = 0);
          }
        },
        child: Stack(
          children: [
            Transform.translate(
              offset: Offset(0, _dragOffsetY),
              child: PageView.builder(
                controller: _pageCtrl,
                itemCount: widget.imageUrls.length,
                onPageChanged: (i) => setState(() => _currentIndex = i),
                itemBuilder: (ctx, i) {
                  final img = Image.network(
                    widget.imageUrls[i],
                    fit: BoxFit.contain,
                    loadingBuilder: (c, child, prog) => prog == null
                        ? child
                        : const Center(child: CircularProgressIndicator(color: Colors.white)),
                    errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 54),
                  );
                  final display = widget.heroTagPrefix != null
                      ? Hero(tag: '${widget.heroTagPrefix}_$i', child: img)
                      : img;
                  return GestureDetector(
                    onDoubleTap: () => _toggleDoubleTapZoom(i),
                    child: Center(
                      child: InteractiveViewer(
                        transformationController: _ctrlFor(i),
                        minScale: 1.0,
                        maxScale: 4.5,
                        child: display,
                      ),
                    ),
                  );
                },
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const SizedBox.shrink(),
                    IconButton(
                      style: IconButton.styleFrom(backgroundColor: Colors.black87),
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.imageUrls.length > 1)
              Positioned(
                right: 16,
                bottom: 24,
                child: SafeArea(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Text(
                      '${_currentIndex + 1}/${widget.imageUrls.length}',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            if (widget.caption != null && widget.caption!.trim().isNotEmpty)
              Positioned(
                left: 16,
                right: 16,
                bottom: 26,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Text(
                    widget.caption!,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
