import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'api_client.dart';

/// Ekosistem tek sürüm sabiti (4 APK + güncelleyici tam senkron)
const String kSalyaAppVersion = '3.0.0';

class SalyaUpdateInfo {
  final bool hasUpdate;
  final bool isMandatory;
  final String currentVersion;
  final String latestVersion;
  final String releaseNotes;
  final String? apkDownloadUrl;
  final String? htmlUrl;

  const SalyaUpdateInfo({
    required this.hasUpdate,
    required this.isMandatory,
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseNotes,
    this.apkDownloadUrl,
    this.htmlUrl,
  });
}

/// GitHub Releases API tabanlı 0 TL Uygulama İçi Canlı Güncelleme (OTA)
class SalyaUpdater {
  static List<int> _parseVer(String v) {
    final clean = v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
    final parts = clean.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    while (parts.length < 3) {
      parts.add(0);
    }
    return parts.take(3).toList();
  }

  static bool isNewer(String candidate, String current) {
    final a = _parseVer(candidate);
    final b = _parseVer(current);
    for (int i = 0; i < 3; i++) {
      if (a[i] > b[i]) return true;
      if (a[i] < b[i]) return false;
    }
    return false;
  }

  static Future<SalyaUpdateInfo> checkForUpdate({
    required SalyaApiClient api,
    required String currentVersion,
    required String appKeyword, // 'kyktagram' veya 'paneltagram'
    String fallbackRepo = 'm4nyax/kyktagram',
  }) async {
    String repo = fallbackRepo;
    String minRequired = '1.0.0';
    try {
      final cfg = await api.get('/api/v1/app/update-config');
      repo = (cfg['githubRepo'] as String?)?.trim().isNotEmpty == true ? cfg['githubRepo'] as String : fallbackRepo;
      minRequired = appKeyword == 'paneltagram'
          ? (cfg['minRequiredVersionPaneltagram'] as String?) ?? '1.0.0'
          : (cfg['minRequiredVersionKyktagram'] as String?) ?? '1.0.0';
    } catch (e) { /* update-config fallback */ }

    final uri = Uri.parse('https://api.github.com/repos/$repo/releases/latest');
    final res = await http.get(uri, headers: {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'KYKTagram-OTA-Updater',
    }).timeout(const Duration(seconds: 15));

    if (res.statusCode != 200) {
      return SalyaUpdateInfo(
        hasUpdate: false,
        isMandatory: isNewer(minRequired, currentVersion),
        currentVersion: currentVersion,
        latestVersion: currentVersion,
        releaseNotes: 'GitHub sürümü henüz yayınlanmadı.',
      );
    }

    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final tag = (data['tag_name'] as String?) ?? currentVersion;
    final notes = (data['body'] as String?) ?? 'Yeni iyileştirmeler ve hata düzeltmeleri.';
    final htmlUrl = data['html_url'] as String?;
    final assets = (data['assets'] as List?) ?? [];

    String? apkUrl;
    for (final a in assets) {
      final name = ((a['name'] as String?) ?? '').toLowerCase();
      if (name.endsWith('.apk') && name.contains(appKeyword.toLowerCase())) {
        apkUrl = a['browser_download_url'] as String?;
        break;
      }
    }

    final hasUpd = isNewer(tag, currentVersion) && apkUrl != null;
    final mandatory = isNewer(minRequired, currentVersion);

    return SalyaUpdateInfo(
      hasUpdate: hasUpd || mandatory,
      isMandatory: mandatory,
      currentVersion: currentVersion,
      latestVersion: tag,
      releaseNotes: notes,
      apkDownloadUrl: apkUrl,
      htmlUrl: htmlUrl,
    );
  }

  static Future<File> downloadApk({
    required String url,
    required String fileName,
    void Function(double progress)? onProgress,
  }) async {
    final req = http.Request('GET', Uri.parse(url));
    final streamed = await http.Client().send(req);
    final total = streamed.contentLength ?? 0;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$fileName');
    final sink = file.openWrite();
    int received = 0;

    await for (final chunk in streamed.stream) {
      sink.add(chunk);
      received += chunk.length;
      if (total > 0 && onProgress != null) {
        onProgress((received / total).clamp(0.0, 1.0));
      }
    }
    await sink.close();
    return file;
  }
}
