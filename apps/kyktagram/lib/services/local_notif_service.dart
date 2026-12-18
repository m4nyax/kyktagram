import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// P0.8: Firebase anahtarı olmadan bile Android 13+ bildirim kanallarıyla anlık çalışan yerel bildirim servisi
class SalyaLocalNotifService {
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static int _seq = 100;

  static Future<void> init() async {
    if (_initialized) return;
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidInit);
      await _plugin.initialize(initSettings);

      if (Platform.isAndroid) {
        final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        await androidImpl?.requestNotificationsPermission();
      }
      _initialized = true;
    } catch (_) {}
  }

  static Future<void> show({
    required String title,
    required String body,
    String channelId = 'kyk_general',
    String channelName = 'KYKTagram Bildirimleri',
  }) async {
    try {
      if (!_initialized) await init();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          importance: Importance.high,
          priority: Priority.high,
        ),
      );
      await _plugin.show(_seq++, title, body, details);
    } catch (_) {}
  }
}
