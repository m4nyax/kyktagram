import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class PanelLocalNotifService {
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static int _seq = 500;

  static Future<void> init() async {
    if (_initialized) return;
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _plugin.initialize(const InitializationSettings(android: androidInit));
      if (Platform.isAndroid) {
        final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        await androidImpl?.requestNotificationsPermission();
      }
      _initialized = true;
    } catch (_) {}
  }

  static Future<void> show({required String title, required String body}) async {
    try {
      if (!_initialized) await init();
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'kyktagram_default_sound_v2',
          'PanelTagram Yönetici Bildirimleri',
          importance: Importance.high,
          priority: Priority.high,
        ),
      );
      await _plugin.show(_seq++, title, body, details);
    } catch (_) {}
  }
}
