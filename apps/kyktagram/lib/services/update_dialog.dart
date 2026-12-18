import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'package:url_launcher/url_launcher.dart';

/// P1.6: GitHub Releases üzerinden uygulama içi APK indir & kur diyaloğu
Future<void> showSalyaUpdateDialog(
  BuildContext context, {
  required SalyaApiClient api,
  required String currentVersion,
  required String appKeyword,
  bool silentIfUpToDate = false,
}) async {
  SalyaUpdateInfo info;
  try {
    info = await SalyaUpdater.checkForUpdate(
      api: api,
      currentVersion: currentVersion,
      appKeyword: appKeyword,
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Uygulama güncel (v${info.currentVersion}).')),
      );
    }
    return;
  }

  double progress = 0;
  bool downloading = false;
  String? statusText;

  await showDialog(
    context: context,
    barrierDismissible: !info.isMandatory,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSt) => AlertDialog(
        title: Text(info.isMandatory ? 'Zorunlu Güncelleme (${info.latestVersion})' : 'Yeni Sürüm Mevcut (${info.latestVersion})'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Mevcut sürüm: v${info.currentVersion}', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 6),
            const Text('Not: Eski test sürümünden v2.4.0 kalıcı imzalı sürüme geçerken Android paket çakışması verirse eski sürümü bir kez kaldırıp yeni APK\'yı kurmanız yeterlidir. Sonraki tüm güncellemeler doğrudan üzerine kurulur.', style: TextStyle(fontSize: 11)),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: SingleChildScrollView(
                child: Text(info.releaseNotes, style: const TextStyle(fontSize: 13)),
              ),
            ),
            if (downloading) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(value: progress > 0 ? progress : null),
              const SizedBox(height: 6),
              Text(statusText ?? 'İndiriliyor... %${(progress * 100).round()}', style: const TextStyle(fontSize: 12)),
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
                setSt(() {
                  downloading = true;
                  progress = 0;
                  statusText = 'GitHub Releases üzerinden indiriliyor...';
                });
                try {
                  final file = await SalyaUpdater.downloadApk(
                    url: info.apkDownloadUrl!,
                    fileName: '${appKeyword}_${info.latestVersion}.apk',
                    onProgress: (p) => setSt(() => progress = p),
                  );
                  setSt(() => statusText = 'Kurulum açılıyor...');
                  final res = await OpenFilex.open(file.path);
                  if (res.type != ResultType.done && info.htmlUrl != null) {
                    await launchUrl(Uri.parse(info.htmlUrl!), mode: LaunchMode.externalApplication);
                  }
                } catch (e) {
                  setSt(() {
                    downloading = false;
                    statusText = 'Hata: $e';
                  });
                }
              },
            )
          else if (info.htmlUrl != null)
            SalyaButton(
              label: 'GitHub Sayfasını Aç',
              onPressed: () => launchUrl(Uri.parse(info.htmlUrl!), mode: LaunchMode.externalApplication),
            ),
        ],
      ),
    ),
  );
}
