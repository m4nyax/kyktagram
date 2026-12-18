import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// P0.8 + V2.5: Versiyonlu Android 8+ kanalı ve özel KYKTagram bildirim sesi (res/raw/kyktagram_notify.wav)
class SalyaLocalNotifService {
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static int _seq = 100;

  static const String defaultChannelId = 'kyktagram_default_sound_v2';
  static const String defaultChannelName = 'KYKTagram Bildirimleri';
  static const String customSoundName = 'kyktagram_notify';

  static Future<void> init() async {
    if (_initialized) return;
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidInit);
      await _plugin.initialize(initSettings);

      if (Platform.isAndroid) {
        final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        await androidImpl?.requestNotificationsPermission();

        // Android 8+ için versiyonlu özel ses kanalı kaydı (uygulama kapalıyken gelen FCM için de zorunlu)
        const channel = AndroidNotificationChannel(
          defaultChannelId,
          defaultChannelName,
          description: 'KYKTagram anlık bildirimleri, çamaşırhane uyarıları ve duyurular',
          importance: Importance.high,
          playSound: true,
          sound: RawResourceAndroidNotificationSound(customSoundName),
        );
        await androidImpl?.createNotificationChannel(channel);
      }
      _initialized = true;
    } catch (_) {}
  }

  static Future<void> show({
    required String title,
    required String body,
    String channelId = defaultChannelId,
    String channelName = defaultChannelName,
  }) async {
    try {
      if (!_initialized) await init();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          sound: const RawResourceAndroidNotificationSound(customSoundName),
        ),
      );
      await _plugin.show(_seq++, title, body, details);
    } catch (_) {}
  }
}
