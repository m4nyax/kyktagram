import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Tüm sohbet ekranlarında (KYKTagram DM + PersonelPanel/İdare/PanelTagram Kat Kanalları)
/// ortak kullanılan animasyonlu uzun basma (long-press) aksiyon menüsü.
Future<void> showSalyaMessageActionsSheet({
  required BuildContext context,
  required String messagePreview,
  required String senderName,
  required bool canDelete,
  required VoidCallback onReply,
  VoidCallback? onDelete,
}) async {
  HapticFeedback.mediumImpact();
  final cs = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;

  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Mesaj İşlemleri',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, anim, secAnim) => const SizedBox.shrink(),
    transitionBuilder: (ctx, anim, secAnim, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Material(
                color: isDark ? const Color(0xFF121212) : Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: cs.outline.withValues(alpha: 0.5)),
                ),
                elevation: 16,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            senderName,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: cs.onSurface.withValues(alpha: 0.65),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            messagePreview.isEmpty ? '[Fotoğraf]' : messagePreview,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13.5, color: cs.onSurface),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: cs.outline.withValues(alpha: 0.35)),
                    ListTile(
                      leading: const Icon(Icons.reply_rounded),
                      title: const Text('Yanıtla (Alıntıla)', style: TextStyle(fontWeight: FontWeight.w700)),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        onReply();
                      },
                    ),
                    if (messagePreview.isNotEmpty)
                      ListTile(
                        leading: const Icon(Icons.copy_rounded),
                        title: const Text('Metni Kopyala', style: TextStyle(fontWeight: FontWeight.w600)),
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: messagePreview));
                          Navigator.of(ctx).pop();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Mesaj kopyalandı'), duration: Duration(seconds: 1)),
                            );
                          }
                        },
                      ),
                    if (canDelete && onDelete != null)
                      ListTile(
                        leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                        title: const Text(
                          'Mesajı Sil',
                          style: TextStyle(fontWeight: FontWeight.w800, color: Colors.redAccent),
                        ),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          onDelete();
                        },
                      ),
                    const SizedBox(height: 6),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Giriş kutusunun üstünde gösterilen "Yanıtlanıyor..." alıntı önizleme şeridi.
class SalyaReplyPreviewBar extends StatelessWidget {
  final String senderName;
  final String previewText;
  final VoidCallback onCancel;

  const SalyaReplyPreviewBar({
    super.key,
    required this.senderName,
    required this.previewText,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.75),
              border: Border(left: BorderSide(color: cs.primary, width: 3.5)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Yanıtlanıyor: $senderName',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        previewText.isEmpty ? '[Fotoğraf]' : previewText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: cs.onSurface.withValues(alpha: 0.8)),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: onCancel,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Mesaj baloncuğu içindeki alıntılanmış mesaj bloğu (tıklanınca orijinal mesaja odaklanır).
class SalyaQuotedReplyBox extends StatelessWidget {
  final String senderName;
  final String bodyText;
  final bool isMine;
  final VoidCallback? onTap;

  const SalyaQuotedReplyBox({
    super.key,
    required this.senderName,
    required this.bodyText,
    required this.isMine,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = isMine ? cs.onPrimary : cs.onSurface;
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              color: fg.withValues(alpha: 0.1),
              border: Border(left: BorderSide(color: fg.withValues(alpha: 0.75), width: 3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  senderName,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: fg.withValues(alpha: 0.88),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  bodyText.isEmpty ? '[Fotoğraf]' : bodyText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.76)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
