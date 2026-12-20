import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'secure_store.dart';
import 'updater.dart';

class SalyaApiException implements Exception {
  final int statusCode;
  final String message;
  final Map<String, dynamic>? body;

  SalyaApiException(this.statusCode, this.message, [this.body]);

  @override
  String toString() => message;
}

class SalyaApiClient {
  static const _kBaseUrlKey = 'salya_api_base_url';
  static const _kAccessTokenKey = 'salya_access_token';
  static const _kRefreshTokenKey = 'salya_refresh_token';
  static const _kThemeModeKey = 'salya_theme_mode';
  static const _kUserJsonKey = 'salya_user_json';

  /// Kalıcı 0 TL Oracle Cloud + DuckDNS HTTPS Sunucu Adresi
  static const permanentDefaultUrl = 'https://kyktagram.duckdns.org';

  /// İleride adres değişirse otomatik keşif için GitHub raw server.json
  static const discoveryUrl = 'https://raw.githubusercontent.com/m4nyax/kyktagram/main/server.json';

  String baseUrl;
  String? accessToken;
  String? refreshToken;
  Map<String, dynamic>? currentUser;
  Future<bool>? _refreshInFlight;

  SalyaApiClient({this.baseUrl = permanentDefaultUrl});

  static bool _isInvalidLegacyUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains('api.trycloudflare.com') || lower.contains('.trycloudflare.com');
  }

  static bool _isTrustedDiscoveredUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return false;
    final host = uri.host.toLowerCase();
    if (host == 'api.trycloudflare.com') return false;
    return host == 'kyktagram.duckdns.org' || host.endsWith('.trycloudflare.com');
  }

  bool get isAuthenticated => accessToken != null && accessToken!.isNotEmpty;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_kBaseUrlKey);
    if (saved == null || saved.trim().isEmpty || _isInvalidLegacyUrl(saved) || !saved.startsWith('https://')) {
      baseUrl = permanentDefaultUrl;
      await prefs.setString(_kBaseUrlKey, permanentDefaultUrl);
    } else {
      baseUrl = saved;
    }
    accessToken = await SalyaSecureStore.read(_kAccessTokenKey, legacyPrefsKey: _kAccessTokenKey);
    refreshToken = await SalyaSecureStore.read(_kRefreshTokenKey, legacyPrefsKey: _kRefreshTokenKey);
    final rawUser = prefs.getString(_kUserJsonKey);
    if (rawUser != null && rawUser.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawUser);
        if (decoded is Map<String, dynamic>) {
          currentUser = decoded;
        }
      } catch (_) {
        await prefs.remove(_kUserJsonKey);
      }
    }
    await discoverServerUrl(apply: true);
  }

  Future<String?> discoverServerUrl({bool apply = true}) async {
    try {
      final res = await http
          .get(Uri.parse('$discoveryUrl?t=${DateTime.now().millisecondsSinceEpoch}'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
        final raw = (data['api_base_url'] as String?) ?? (data['apiBaseUrl'] as String?);
        final found = raw?.trim().replaceAll(RegExp(r'/$'), '');
        if (found != null && _isTrustedDiscoveredUrl(found)) {
          if (apply) {
            await setBaseUrl(found);
          }
          return found;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> setBaseUrl(String url) async {
    baseUrl = url.trim().replaceAll(RegExp(r'/$'), '');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kBaseUrlKey, baseUrl);
  }

  Future<void> saveSession(
    String token,
    Map<String, dynamic> user, {
    String? refreshToken,
  }) async {
    accessToken = token;
    currentUser = user;
    final prefs = await SharedPreferences.getInstance();
    await SalyaSecureStore.write(_kAccessTokenKey, token);
    await prefs.remove(_kAccessTokenKey);
    await prefs.setString(_kUserJsonKey, jsonEncode(user));
    if (refreshToken != null && refreshToken.isNotEmpty) {
      this.refreshToken = refreshToken;
      await SalyaSecureStore.write(_kRefreshTokenKey, refreshToken);
      await prefs.remove(_kRefreshTokenKey);
    }
  }

  Future<void> updateCachedUser(Map<String, dynamic> patch) async {
    currentUser = {...(currentUser ?? {}), ...patch};
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUserJsonKey, jsonEncode(currentUser));
  }

  Future<void> clearSession() async {
    accessToken = null;
    refreshToken = null;
    currentUser = null;
    final prefs = await SharedPreferences.getInstance();
    await SalyaSecureStore.delete(_kAccessTokenKey, legacyPrefsKey: _kAccessTokenKey);
    await SalyaSecureStore.delete(_kRefreshTokenKey, legacyPrefsKey: _kRefreshTokenKey);
    await prefs.remove(_kUserJsonKey);
  }

  Future<String> loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kThemeModeKey) ?? 'dark';
  }

  Future<void> saveThemeMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kThemeModeKey, mode);
  }

  String resolveMediaUrl(String? path) {
    if (path == null || path.isEmpty) return '';
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    return '$baseUrl$path';
  }

  String resolveWsBareUrl(String path) {
    final wsBase = baseUrl.startsWith('https://')
        ? baseUrl.replaceFirst('https://', 'wss://')
        : baseUrl.replaceFirst('http://', 'ws://');
    return '$wsBase$path';
  }

  String resolveWsTicketUrl(String path, String ticket) {
    final bare = resolveWsBareUrl(path);
    final sep = path.contains('?') ? '&' : '?';
    return '$bare${sep}ticket=${Uri.encodeQueryComponent(ticket)}';
  }

  Future<String?> fetchWsTicket() async {
    if (accessToken == null || accessToken!.isEmpty) return null;
    try {
      final res = await post('/api/v1/ws/ticket', {});
      final t = (res['ticket'] as String?)?.trim();
      return (t != null && t.isNotEmpty) ? t : null;
    } catch (_) {
      return null;
    }
  }

  String resolveWsUrl(String path) {
    final bare = resolveWsBareUrl(path);
    final sep = path.contains('?') ? '&' : '?';
    return '$bare${sep}token=${Uri.encodeQueryComponent(accessToken ?? '')}';
  }

  Map<String, String> _headers({bool json = true}) {
    final h = <String, String>{};
    if (json) h['Content-Type'] = 'application/json';
    if (accessToken != null && accessToken!.isNotEmpty) {
      h['Authorization'] = 'Bearer $accessToken';
    }
    return h;
  }

  Uri _buildUri(String path, [Map<String, String>? query]) {
    final parsed = Uri.parse('$baseUrl$path');
    if (query == null || query.isEmpty) return parsed;
    final merged = <String, String>{...parsed.queryParameters, ...query};
    return parsed.replace(queryParameters: merged);
  }

  Future<bool> _tryRefreshAccessToken() async {
    final rt = refreshToken;
    if (rt == null || rt.isEmpty) return false;
    if (_refreshInFlight != null) return _refreshInFlight!;
    final future = () async {
      try {
        final uri = Uri.parse('$baseUrl/api/v1/auth/refresh');
        final res = await http
            .post(
              uri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({'refreshToken': rt}),
            )
            .timeout(const Duration(seconds: 15));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final data = jsonDecode(utf8.decode(res.bodyBytes));
          if (data is Map<String, dynamic>) {
            final newAccess = (data['accessToken'] as String?)?.trim();
            final newRefresh = (data['refreshToken'] as String?)?.trim();
            if (newAccess != null && newAccess.isNotEmpty) {
              accessToken = newAccess;
              await SalyaSecureStore.write(_kAccessTokenKey, newAccess);
              if (newRefresh != null && newRefresh.isNotEmpty) {
                refreshToken = newRefresh;
                await SalyaSecureStore.write(_kRefreshTokenKey, newRefresh);
              }
              return true;
            }
          }
        }
      } catch (_) {}
      return false;
    }();
    _refreshInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_refreshInFlight, future)) _refreshInFlight = null;
    }
  }

  Future<Map<String, dynamic>> _withAutoRefresh(
    String path,
    Future<http.Response> Function() send,
  ) async {
    var res = await send();
    if (res.statusCode == 401 &&
        !path.contains('/auth/login') &&
        !path.contains('/auth/refresh') &&
        !path.contains('/auth/register')) {
      final refreshed = await _tryRefreshAccessToken();
      if (refreshed) {
        res = await send();
      }
    }
    return _handle(res);
  }

  Future<Map<String, dynamic>> _handle(http.Response res) async {
    Map<String, dynamic> data = {};
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) data = decoded;
    } catch (_) {}

    if (res.statusCode >= 200 && res.statusCode < 300) {
      return data;
    }
    if (res.statusCode == 530 || res.statusCode == 405 || res.statusCode == 502) {
      // Sunucu adresi değişmişse arka planda sessizce güncelle
      discoverServerUrl(apply: true);
    }
    throw SalyaApiException(
      res.statusCode,
      (data['error'] as String?) ?? 'Sunucu hatası (${res.statusCode})',
      data,
    );
  }

  Future<Map<String, dynamic>> get(String path, [Map<String, String>? query]) async {
    final uri = _buildUri(path, query);
    return _withAutoRefresh(
      path,
      () => http.get(uri, headers: _headers(json: false)).timeout(const Duration(seconds: 20)),
    );
  }

  /// Disk önbelleğini ağ beklemeden 0ms içinde okur (Offline-First başlangıç için)
  Future<Map<String, dynamic>?> readLocalCache(String path, [Map<String, String>? query]) async {
    final qKey = query == null || query.isEmpty
        ? ''
        : '?${query.entries.map((e) => '${e.key}=${e.value}').join('&')}';
    final cacheKey = 'salya_cache:$path$qKey';
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cacheKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return {...decoded, '_fromCache': true};
        }
      }
    } catch (_) {}
    return null;
  }

  /// Çevrimdışı önbellekli GET: canlı veriyi alır ve SharedPreferences'a kaydeder;
  /// internet yoksa son önbelleği '_fromCache: true' etiketiyle döner.
  Future<Map<String, dynamic>> getCached(String path, [Map<String, String>? query]) async {
    final qKey = query == null || query.isEmpty
        ? ''
        : '?${query.entries.map((e) => '${e.key}=${e.value}').join('&')}';
    final cacheKey = 'salya_cache:$path$qKey';
    try {
      final fresh = await get(path, query);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(cacheKey, jsonEncode(fresh));
      } catch (_) {}
      return fresh;
    } catch (e) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(cacheKey);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            return {...decoded, '_fromCache': true};
          }
        }
      } catch (_) {}
      rethrow;
    }
  }

  /// Sessiz istemci hata telemetrisi (0 TL sunucu logu)
  Future<void> reportClientError({
    required String appName,
    required String errorMessage,
    String? screen,
    String? stackTrace,
    String? appVersion,
  }) async {
    try {
      await post('/api/v1/client-errors', {
        'appName': appName,
        'appVersion': appVersion ?? kSalyaAppVersion,
        'platform': Platform.operatingSystem,
        'screen': screen ?? '',
        'errorMessage': errorMessage,
        'stackTrace': stackTrace ?? '',
      });
    } catch (_) {}
  }

  Future<Map<String, dynamic>> post(String path, [Map<String, dynamic>? body]) async {
    final uri = Uri.parse('$baseUrl$path');
    return _withAutoRefresh(
      path,
      () => http
          .post(uri, headers: _headers(json: true), body: jsonEncode(body ?? {}))
          .timeout(const Duration(seconds: 20)),
    );
  }

  Future<Map<String, dynamic>> put(String path, [Map<String, dynamic>? body]) async {
    final uri = Uri.parse('$baseUrl$path');
    return _withAutoRefresh(
      path,
      () => http
          .put(uri, headers: _headers(json: true), body: jsonEncode(body ?? {}))
          .timeout(const Duration(seconds: 20)),
    );
  }

  Future<Map<String, dynamic>> patch(String path, [Map<String, dynamic>? body]) async {
    final uri = Uri.parse('$baseUrl$path');
    return _withAutoRefresh(
      path,
      () => http
          .patch(uri, headers: _headers(json: true), body: jsonEncode(body ?? {}))
          .timeout(const Duration(seconds: 20)),
    );
  }

  Future<Map<String, dynamic>> delete(String path, [Map<String, dynamic>? body]) async {
    final uri = Uri.parse('$baseUrl$path');
    return _withAutoRefresh(
      path,
      () => http
          .delete(
            uri,
            headers: _headers(json: body != null),
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 20)),
    );
  }

  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required Map<String, String> fields,
    required List<File> imageFiles,
    String fileField = 'photos',
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    Future<http.Response> sendOnce() async {
      final req = http.MultipartRequest('POST', uri);
      if (accessToken != null && accessToken!.isNotEmpty) {
        req.headers['Authorization'] = 'Bearer $accessToken';
      }
      req.fields.addAll(fields);
      for (final f in imageFiles) {
        req.files.add(await http.MultipartFile.fromPath(fileField, f.path));
      }
      final streamed = await req.send().timeout(const Duration(seconds: 45));
      return http.Response.fromStream(streamed);
    }

    return _withAutoRefresh(path, sendOnce);
  }

  String mediaUrl(String path) {
    final p = path.trim();
    if (p.isEmpty) return '';
    if (p.startsWith('http://') || p.startsWith('https://')) return p;
    final cleanBase = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    return p.startsWith('/') ? '$cleanBase$p' : '$cleanBase/$p';
  }
}
