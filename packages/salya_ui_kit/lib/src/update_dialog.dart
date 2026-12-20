import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:salya_core/salya_core.dart';
import 'widgets.dart';
import 'package:url_launcher/url_launcher.dart';

/// v5.1.1: GitHub Releases üzerinden gerçek kurulu sürüm (package_info_plus) ile
/// SemVer+buildNumber karşılaştırmalı, FileProvider uyumlu güvenli OTA APK indirici.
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
      builder: (ctx, setSt) {
        void safeSet(VoidCallback fn) {
          if (ctx.mounted) setSt(fn);
        }

        return PopScope(
          canPop: !info.isMandatory && !downloading,
          child: AlertDialog(
            title: Text(info.isMandatory
                ? 'Zorunlu Güncelleme (v${info.latestVersion})'
                : 'Yeni Sürüm Mevcut (v${info.latestVersion})'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Kurulu sürüm: v${info.currentVersion} → Yeni sürüm: v${info.latestVersion}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 170),
                  child: SingleChildScrollView(
                    child: Text(info.releaseNotes, style: const TextStyle(fontSize: 13)),
                  ),
                ),
                if (downloading || statusText != null) ...[
                  const SizedBox(height: 14),
                  if (downloading) LinearProgressIndicator(value: progress > 0 ? progress : null),
                  const SizedBox(height: 6),
                  Text(
                    statusText ?? 'İndiriliyor... %${(progress * 100).round()}',
                    style: const TextStyle(fontSize: 12),
                  ),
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
                    safeSet(() {
                      downloading = true;
                      progress = 0;
                      statusText = 'GitHub Releases üzerinden indiriliyor...';
                    });
                    try {
                      final file = await SalyaUpdater.downloadApk(
                        url: info.apkDownloadUrl!,
                        fileName: '${appKeyword}_v${info.latestVersion}.apk',
                        expectedSha256: info.expectedSha256,
                        onProgress: (p) => safeSet(() {
                          progress = p;
                          statusText = 'İndiriliyor... %${(p * 100).round()}';
                        }),
                      );
                      safeSet(() => statusText = info.expectedSha256 != null
                          ? 'SHA-256 doğrulandı · Kurulum paketi açılıyor...'
                          : 'Kurulum paketi açılıyor...');
                      final res = await OpenFilex.open(
                        file.path,
                        type: 'application/vnd.android.package-archive',
                      );
                      if (res.type != ResultType.done) {
                        safeSet(() {
                          downloading = false;
                          statusText = 'Kurulum başlatılamadı (${res.message}). Tarayıcıdan indiriliyor...';
                        });
                        await launchUrl(
                          Uri.parse(info.apkDownloadUrl!),
                          mode: LaunchMode.externalApplication,
                        );
                      } else {
                        safeSet(() => downloading = false);
                      }
                    } catch (e) {
                      safeSet(() {
                        downloading = false;
                        statusText = 'İndirme hatası: $e';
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
        );
      },
    ),
  );
}
