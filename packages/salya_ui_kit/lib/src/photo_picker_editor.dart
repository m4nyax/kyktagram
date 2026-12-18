import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

enum SalyaCropMode {
  /// 1:1 dairesel önizlemeli profil fotoğrafı kırpma
  avatar,

  /// Serbest / 1:1 / 4:5 / 16:9 oranlı gönderi, ilan ve hikaye kırpma
  post,
}

/// Tek tip siyah-beyaz "Kamera ile Çek / Galeriden Seç" + Uygulama İçi Kırpma & Döndürme yardımcısı.
class SalyaPhotoPicker {
  static final ImagePicker _picker = ImagePicker();

  /// Kullanıcıya monokrom kaynak seçim penceresi açar, seçilen/çekilen fotoğrafı
  /// düzenleme ekranından geçirip kırpılmış + sıkıştırılmış [File] döndürür.
  static Future<File?> pickAndEdit(
    BuildContext context, {
    SalyaCropMode mode = SalyaCropMode.post,
    String title = 'Fotoğraf Ekle',
  }) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                _SourceTile(
                  icon: Icons.photo_camera_outlined,
                  title: 'Kamera ile Çek',
                  subtitle: 'Anında fotoğraf çek ve düzenle',
                  cs: cs,
                  onTap: () => Navigator.pop(ctx, ImageSource.camera),
                ),
                const SizedBox(height: 8),
                _SourceTile(
                  icon: Icons.photo_library_outlined,
                  title: 'Galeriden Seç',
                  subtitle: 'Cihazındaki fotoğraflardan seç ve kırp',
                  cs: cs,
                  onTap: () => Navigator.pop(ctx, ImageSource.gallery),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (source == null || !context.mounted) return null;

    XFile? picked;
    try {
      picked = await _picker.pickImage(
        source: source,
        maxWidth: mode == SalyaCropMode.avatar ? 1024 : 1600,
        maxHeight: mode == SalyaCropMode.avatar ? 1024 : 1600,
        imageQuality: 85,
      );
    } on PlatformException catch (e) {
      if (context.mounted) {
        final isCamera = source == ImageSource.camera;
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(isCamera ? 'Kamera İzni Gerekli' : 'Galeri Erişimi Gerekli'),
            content: Text(
              isCamera
                  ? 'Kamera ile fotoğraf çekmek için cihaz ayarlarından KYKTagram uygulamasına kamera izni vermelisin.\n(${e.message ?? e.code})'
                  : 'Galeriden fotoğraf seçmek için cihaz ayarlarından depolama/fotoğraf izni vermelisin.\n(${e.message ?? e.code})',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Tamam'),
              ),
            ],
          ),
        );
      }
      return null;
    } catch (_) {
      return null;
    }

    if (picked == null || !context.mounted) return null;

    final edited = await Navigator.of(context).push<File>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => SalyaPhotoEditorScreen(
          sourceFile: File(picked!.path),
          mode: mode,
        ),
      ),
    );
    return edited;
  }
}

class _SourceTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final ColorScheme cs;
  final VoidCallback onTap;

  const _SourceTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.cs,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          border: Border.all(color: cs.onSurface.withValues(alpha: 0.22)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: cs.onSurface,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: cs.surface, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65)),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: cs.onSurface.withValues(alpha: 0.5)),
          ],
        ),
      ),
    );
  }
}

/// Monokrom uygulama içi Fotoğraf Düzenleme (Kırpma / Döndürme / Çevirme) Ekranı.
class SalyaPhotoEditorScreen extends StatefulWidget {
  final File sourceFile;
  final SalyaCropMode mode;

  const SalyaPhotoEditorScreen({
    super.key,
    required this.sourceFile,
    required this.mode,
  });

  @override
  State<SalyaPhotoEditorScreen> createState() => _SalyaPhotoEditorScreenState();
}

class _SalyaPhotoEditorScreenState extends State<SalyaPhotoEditorScreen> {
  final GlobalKey _cropBoundaryKey = GlobalKey();
  final TransformationController _transformCtrl = TransformationController();

  int _quarterTurns = 0;
  bool _flipX = false;
  bool _saving = false;

  // Oran seçenekleri: null => Serbest (4:3 varsayılan çerçeve)
  late String _selectedRatioKey;

  static const Map<String, double> _ratios = {
    '1:1': 1.0,
    '4:5': 4 / 5,
    '16:9': 16 / 9,
    'Serbest': 3 / 4,
  };

  @override
  void initState() {
    super.initState();
    _selectedRatioKey = widget.mode == SalyaCropMode.avatar ? '1:1' : '4:5';
  }

  @override
  void dispose() {
    _transformCtrl.dispose();
    super.dispose();
  }

  double get _aspectRatio => _ratios[_selectedRatioKey] ?? 1.0;

  void _rotateLeft() => setState(() => _quarterTurns = (_quarterTurns - 1) % 4);
  void _rotateRight() => setState(() => _quarterTurns = (_quarterTurns + 1) % 4);
  void _toggleFlip() => setState(() => _flipX = !_flipX);
  void _resetTransform() {
    _transformCtrl.value = Matrix4.identity();
    setState(() {
      _quarterTurns = 0;
      _flipX = false;
    });
  }

  Future<void> _exportCropped() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final boundary = _cropBoundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        if (mounted) Navigator.pop(context, widget.sourceFile);
        return;
      }
      final pixelRatio = widget.mode == SalyaCropMode.avatar ? 1.5 : 1.75;
      final ui.Image image = await boundary.toImage(pixelRatio: pixelRatio);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) {
        if (mounted) Navigator.pop(context, widget.sourceFile);
        return;
      }
      final bytes = byteData.buffer.asUint8List();
      final outPath =
          '${Directory.systemTemp.path}/salya_edit_${DateTime.now().millisecondsSinceEpoch}.png';
      final outFile = File(outPath);
      await outFile.writeAsBytes(bytes, flush: true);
      if (mounted) Navigator.pop(context, outFile);
    } catch (_) {
      if (mounted) Navigator.pop(context, widget.sourceFile);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAvatar = widget.mode == SalyaCropMode.avatar;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          isAvatar ? 'Profil Fotoğrafını Kırp' : 'Fotoğrafı Düzenle',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : _exportCropped,
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Text(
                    'Uygula',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15),
                  ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text(
              'Fotoğrafı iki parmakla yakınlaştırıp çerçeve içine hizalayabilirsin.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: AspectRatio(
                  aspectRatio: _aspectRatio,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRect(
                        child: RepaintBoundary(
                          key: _cropBoundaryKey,
                          child: Container(
                            color: Colors.black,
                            child: InteractiveViewer(
                              transformationController: _transformCtrl,
                              minScale: 0.6,
                              maxScale: 5.0,
                              boundaryMargin: const EdgeInsets.all(140),
                              child: Center(
                                child: Transform(
                                  alignment: Alignment.center,
                                  transform: Matrix4.diagonal3Values(_flipX ? -1.0 : 1.0, 1.0, 1.0),
                                  child: RotatedBox(
                                    quarterTurns: _quarterTurns,
                                    child: Image.file(
                                      widget.sourceFile,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      IgnorePointer(
                        child: CustomPaint(
                          painter: _CropGuidePainter(isCircular: isAvatar),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (!isAvatar)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: _ratios.keys.map((key) {
                  final selected = _selectedRatioKey == key;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(
                        key,
                        style: TextStyle(
                          color: selected ? Colors.black : Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                      selected: selected,
                      selectedColor: Colors.white,
                      backgroundColor: const Color(0xFF1A1A1A),
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.3)),
                      onSelected: (_) {
                        setState(() => _selectedRatioKey = key);
                        _transformCtrl.value = Matrix4.identity();
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.15))),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _ToolBtn(icon: Icons.rotate_left, label: 'Sola', onTap: _rotateLeft),
                  _ToolBtn(icon: Icons.rotate_right, label: 'Sağa', onTap: _rotateRight),
                  _ToolBtn(icon: Icons.flip, label: 'Çevir', onTap: _toggleFlip),
                  _ToolBtn(icon: Icons.refresh, label: 'Sıfırla', onTap: _resetTransform),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ToolBtn({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 22),
            const SizedBox(height: 3),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

class _CropGuidePainter extends CustomPainter {
  final bool isCircular;

  _CropGuidePainter({required this.isCircular});

  @override
  void paint(Canvas canvas, Size size) {
    final borderPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    if (isCircular) {
      final radius = math.min(size.width, size.height) / 2;
      final center = Offset(size.width / 2, size.height / 2);
      final overlay = Path()
        ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
        ..addOval(Rect.fromCircle(center: center, radius: radius))
        ..fillType = PathFillType.evenOdd;
      canvas.drawPath(overlay, Paint()..color = Colors.black.withValues(alpha: 0.55));
      canvas.drawCircle(center, radius, borderPaint);
    } else {
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), borderPaint);
      final gridPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.32)
        ..strokeWidth = 1;
      for (int i = 1; i <= 2; i++) {
        final dx = size.width * i / 3;
        final dy = size.height * i / 3;
        canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), gridPaint);
        canvas.drawLine(Offset(0, dy), Offset(size.width, dy), gridPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CropGuidePainter oldDelegate) => oldDelegate.isCircular != isCircular;
}
