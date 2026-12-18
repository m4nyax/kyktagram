import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> showPanelUpdateDialog(
  BuildContext context, {
  required SalyaApiClient api,
  required String currentVersion,
  bool silentIfUpToDate = false,
}) async {
  SalyaUpdateInfo info;
  try {
    info = await SalyaUpdater.checkForUpdate(
      api: api,
      currentVersion: currentVersion,
      appKeyword: 'paneltagram',
    );
  } catch (e) {
    if (!silentIfUpToDate && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Güncelleme kontrol edilemedi: $e')));
    }
    return;
  }
  if (!context.mounted) return;
  if (!info.hasUpdate) {
    if (!silentIfUpToDate) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PanelTagram güncel (v${info.currentVersion}).')));
    }
    return;
  }

  double progress = 0;
  bool downloading = false;
  await showDialog(
    context: context,
    barrierDismissible: !info.isMandatory,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSt) => AlertDialog(
        title: Text('PanelTagram Güncelleme (${info.latestVersion})'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${info.releaseNotes}\n\nNot: Eski test sürümünden v2.4.0 kalıcı imzalı sürüme geçerken Android paket çakışması uyarısı verirse eski PanelTagram\'ı bir kez kaldırıp yeni APK\'yı kurmanız yeterlidir. Sonraki tüm güncellemeler doğrudan üzerine kurulur.', style: const TextStyle(fontSize: 13)),
            if (downloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: progress > 0 ? progress : null),
              const SizedBox(height: 4),
              Text('İndiriliyor... %${(progress * 100).round()}', style: const TextStyle(fontSize: 12)),
            ],
          ],
        ),
        actions: [
          if (!info.isMandatory && !downloading)
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Sonra')),
          if (info.apkDownloadUrl != null)
            SalyaButton(
              label: downloading ? 'İndiriliyor...' : 'İndir ve Kur',
              loading: downloading,
              onPressed: () async {
                setSt(() => downloading = true);
                try {
                  final f = await SalyaUpdater.downloadApk(
                    url: info.apkDownloadUrl!,
                    fileName: 'paneltagram_${info.latestVersion}.apk',
                    onProgress: (p) => setSt(() => progress = p),
                  );
                  final res = await OpenFilex.open(f.path);
                  if (res.type != ResultType.done && info.htmlUrl != null) {
                    await launchUrl(Uri.parse(info.htmlUrl!), mode: LaunchMode.externalApplication);
                  }
                } catch (_) {
                  setSt(() => downloading = false);
                }
              },
            ),
        ],
      ),
    ),
  );
}
