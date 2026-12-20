import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'api_client.dart';

/// Ekosistem tek sürüm sabiti (4 APK + güncelleyici tam senkron)
const String kSalyaAppVersion = '5.2.1';
const int kSalyaBuildNumber = 20;

class SalyaUpdateInfo {
  final bool hasUpdate;
  final bool isMandatory;
  final String currentVersion;
  final String latestVersion;
  final String releaseNotes;
  final String? apkDownloadUrl;
  final String? htmlUrl;
  final String? expectedSha256;

  const SalyaUpdateInfo({
    required this.hasUpdate,
    required this.isMandatory,
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseNotes,
    this.apkDownloadUrl,
    this.htmlUrl,
    this.expectedSha256,
  });
}

/// GitHub Releases API tabanlı 0 TL Uygulama İçi Canlı Güncelleme (OTA) v5.0.0
/// package_info_plus ile gerçek kurulu sürüm (version + buildNumber) okunur.
class SalyaUpdater {
  static Future<String> getInstalledVersion({String fallback = kSalyaAppVersion}) async {
    try {
      final info = await PackageInfo.fromPlatform();
      final ver = info.version.trim();
      final build = info.buildNumber.trim();
      if (ver.isNotEmpty) {
        return build.isNotEmpty ? '$ver+$build' : ver;
      }
    } catch (_) {}
    return '$fallback+$kSalyaBuildNumber';
  }

  static List<int> _parseVer(String v) {
    final clean = v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
    final parts = clean.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    while (parts.length < 3) {
      parts.add(0);
    }
    return parts.take(3).toList();
  }

  static int? _parseBuild(String v) {
    final idx = v.indexOf('+');
    if (idx == -1) return null;
    return int.tryParse(v.substring(idx + 1).split('-').first.trim());
  }

  static String _stripDisplayVer(String v) {
    return v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
  }

  /// SemVer (major.minor.patch) + opsiyonel buildNumber (+N) karşılaştırması.
  static bool isNewer(String candidate, String current) {
    final a = _parseVer(candidate);
    final b = _parseVer(current);
    for (int i = 0; i < 3; i++) {
      if (a[i] > b[i]) return true;
      if (a[i] < b[i]) return false;
    }
    final buildA = _parseBuild(candidate);
    final buildB = _parseBuild(current);
    if (buildA != null && buildB != null) {
      return buildA > buildB;
    }
    return false;
  }

  static Future<SalyaUpdateInfo> checkForUpdate({
    required SalyaApiClient api,
    String? currentVersion,
    required String appKeyword, // 'kyktagram', 'paneltagram', 'idare', 'personelpanel'
    String fallbackRepo = 'm4nyax/kyktagram',
  }) async {
    final installedFull = await getInstalledVersion(fallback: currentVersion ?? kSalyaAppVersion);
    final displayInstalled = _stripDisplayVer(installedFull);

    String repo = fallbackRepo;
    String minRequired = '1.0.0';
    try {
      final cfg = await api.get('/api/v1/app/update-config');
      final cfgRepo = (cfg['githubRepo'] as String?)?.trim() ?? '';
      if (RegExp(r'^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$').hasMatch(cfgRepo)) {
        repo = cfgRepo;
      }
      minRequired = appKeyword == 'paneltagram'
          ? (cfg['minRequiredVersionPaneltagram'] as String?) ?? '1.0.0'
          : (cfg['minRequiredVersionKyktagram'] as String?) ?? '1.0.0';
    } catch (_) {}

    final uri = Uri.parse('https://api.github.com/repos/$repo/releases/latest');
    http.Response res;
    try {
      res = await http.get(uri, headers: {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'KYKTagram-OTA-Updater/$kSalyaAppVersion',
      }).timeout(const Duration(seconds: 15));
    } catch (_) {
      return SalyaUpdateInfo(
        hasUpdate: false,
        isMandatory: isNewer(minRequired, installedFull),
        currentVersion: displayInstalled,
        latestVersion: displayInstalled,
        releaseNotes: 'Güncelleme sunucusuna şu an ulaşılamadı.',
      );
    }

    if (res.statusCode != 200) {
      return SalyaUpdateInfo(
        hasUpdate: false,
        isMandatory: isNewer(minRequired, installedFull),
        currentVersion: displayInstalled,
        latestVersion: displayInstalled,
        releaseNotes: 'GitHub sürümü henüz yayınlanmadı.',
      );
    }

    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final tag = (data['tag_name'] as String?) ?? displayInstalled;
    final notes = (data['body'] as String?) ?? 'Yeni iyileştirmeler ve hata düzeltmeleri.';
    final htmlUrl = data['html_url'] as String?;
    final assets = (data['assets'] as List?) ?? [];

    final kwLower = appKeyword.toLowerCase();
    String? apkUrl;
    String? apkAssetName;
    String? checksumsUrl;
    for (final a in assets) {
      final rawName = (a['name'] as String?) ?? '';
      final name = rawName.toLowerCase();
      if (name == 'sha256sums.txt') {
        checksumsUrl = a['browser_download_url'] as String?;
      }
      if (apkUrl == null &&
          name.endsWith('.apk') &&
          (name.contains(kwLower) ||
              (kwLower == 'personelpanel' && name.contains('camasirhane')))) {
        apkUrl = a['browser_download_url'] as String?;
        apkAssetName = rawName;
      }
    }

    String? expectedSha256;
    if (checksumsUrl != null && apkAssetName != null && _isTrustedGitHubUrl(checksumsUrl)) {
      try {
        final csRes = await http.get(Uri.parse(checksumsUrl), headers: {
          'User-Agent': 'KYKTagram-OTA-Updater/$kSalyaAppVersion',
        }).timeout(const Duration(seconds: 10));
        if (csRes.statusCode == 200) {
          for (final line in utf8.decode(csRes.bodyBytes).split(RegExp(r'\r?\n'))) {
            final parts = line.trim().split(RegExp(r'\s+'));
            if (parts.length >= 2) {
              final hash = parts[0].toLowerCase();
              final fname = parts[1].replaceFirst(RegExp(r'^\*?(\./)?'), '');
              if (fname.toLowerCase() == apkAssetName.toLowerCase() &&
                  RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
                expectedSha256 = hash;
                break;
              }
            }
          }
        }
      } catch (_) {}
    }

    final hasUpd = isNewer(tag, installedFull) && apkUrl != null;
    final mandatory = isNewer(minRequired, installedFull) && apkUrl != null;

    return SalyaUpdateInfo(
      hasUpdate: hasUpd || mandatory,
      isMandatory: mandatory,
      currentVersion: displayInstalled,
      latestVersion: _stripDisplayVer(tag),
      releaseNotes: notes,
      apkDownloadUrl: apkUrl,
      htmlUrl: htmlUrl,
      expectedSha256: expectedSha256,
    );
  }

  static bool _isTrustedGitHubUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || uri.scheme != 'https') return false;
    final h = uri.host.toLowerCase();
    return h == 'github.com' ||
        h.endsWith('.github.com') ||
        h == 'objects.githubusercontent.com' ||
        h == 'release-assets.githubusercontent.com' ||
        h.endsWith('.githubusercontent.com');
  }

  /// Güvenilir GitHub HTTPS kaynaklı, SHA-256 bütünlük doğrulamalı, FileProvider uyumlu APK indirici.
  static Future<File> downloadApk({
    required String url,
    required String fileName,
    String? expectedSha256,
    void Function(double progress)? onProgress,
  }) async {
    if (!_isTrustedGitHubUrl(url)) {
      throw const HttpException('Güvenilmeyen OTA indirme adresi engellendi.');
    }
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url))
        ..followRedirects = true
        ..maxRedirects = 6
        ..headers['User-Agent'] = 'KYKTagram-OTA-Downloader/$kSalyaAppVersion'
        ..headers['Accept'] = 'application/octet-stream, application/vnd.android.package-archive, */*';

      final streamed = await client.send(req).timeout(const Duration(seconds: 120));
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        throw HttpException('APK indirilemedi (HTTP ${streamed.statusCode}).');
      }

      final total = streamed.contentLength ?? 0;
      Directory? targetDir;
      try {
        final extDirs = await getExternalCacheDirectories();
        if (extDirs != null && extDirs.isNotEmpty) {
          targetDir = extDirs.first;
        }
      } catch (_) {}
      targetDir ??= await getTemporaryDirectory();

      final safeName = fileName.endsWith('.apk') ? fileName : '$fileName.apk';
      final file = File('${targetDir.path}/$safeName');
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }

      final sink = file.openWrite();
      final digestOut = _SingleDigestSink();
      final hashInput = sha256.startChunkedConversion(digestOut);
      int received = 0;

      try {
        await for (final chunk in streamed.stream) {
          sink.add(chunk);
          hashInput.add(chunk);
          received += chunk.length;
          if (total > 0 && onProgress != null) {
            onProgress((received / total).clamp(0.0, 1.0));
          }
        }
        await sink.flush();
        hashInput.close();
      } finally {
        await sink.close();
      }

      final len = await file.length();
      if (len < 100 * 1024) {
        try { await file.delete(); } catch (_) {}
        throw const HttpException('İndirilen APK dosyası bozuk veya eksik görünüyor.');
      }

      if (expectedSha256 != null && expectedSha256.isNotEmpty) {
        final actual = digestOut.value?.toString().toLowerCase() ?? '';
        if (actual != expectedSha256.toLowerCase()) {
          try { await file.delete(); } catch (_) {}
          throw const HttpException('APK SHA-256 bütünlük doğrulaması başarısız oldu! Kurulum güvenlik nedeniyle iptal edildi.');
        }
      }

      if (onProgress != null) onProgress(1.0);
      return file;
    } finally {
      client.close();
    }
  }
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}
