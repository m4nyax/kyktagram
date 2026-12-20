import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android Keystore (EncryptedSharedPreferences) tabanlı güvenli sır deposu.
/// Eski SharedPreferences anahtarlarını kullanıcı oturumunu düşürmeden sessizce taşır ve temizler.
class SalyaSecureStore {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static Future<String?> read(String key, {String? legacyPrefsKey}) async {
    try {
      final val = await _storage.read(key: key);
      if (val != null && val.isNotEmpty) return val;
    } catch (_) {
      // Nadir ROM'larda Keystore bozulursa anahtarı temizle
      try {
        await _storage.delete(key: key);
      } catch (_) {}
    }

    if (legacyPrefsKey != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final legacy = prefs.getString(legacyPrefsKey);
        if (legacy != null && legacy.isNotEmpty) {
          await write(key, legacy);
          await prefs.remove(legacyPrefsKey);
          return legacy;
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {
      // Son çare: uygulama çökmesin
    }
  }

  static Future<void> delete(String key, {String? legacyPrefsKey}) async {
    try {
      await _storage.delete(key: key);
    } catch (_) {}
    if (legacyPrefsKey != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(legacyPrefsKey);
      } catch (_) {}
    }
  }
}
