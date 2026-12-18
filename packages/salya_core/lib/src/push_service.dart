import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'api_client.dart';

const String kSalyaNotifChannelId = 'kyktagram_default_sound_v3';
const String kSalyaNotifChannelName = 'KYKTagram Bildirimleri';
const String kSalyaNotifSoundName = 'kyktagram_notify';

/// Arka plan ve tamamen kapalı (terminated) uygulama durumu için top-level FCM handler.
@pragma('vm:entry-point')
Future<void> salyaFirebaseBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (e) {
    debugPrint('[SalyaPush][BG] Firebase init uyarısı: $e');
  }
  debugPrint('[SalyaPush][BG] Mesaj alındı: ${message.messageId} data=${message.data}');
}

/// Tüm 4 uygulama (KYKTagram, PanelTagram, Çamaşırhane, İdare) için ortak bildirim yöneticisi.
/// - Android 13+ POST_NOTIFICATIONS izni + kyktagram_default_sound_v2 kanalı + özel ses
/// - Foreground FCM -> flutter_local_notifications sesli bildirim
/// - WebSocket + FCM çift bildirimini önleyen notification_id tekilleştirme (deduplication)
/// - Giriş / açılış / onTokenRefresh token yaşam döngüsü
class SalyaPushService {
  static final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();
  static bool _localReady = false;
  static bool _fcmReady = false;
  static int _seq = 1000;
  static String? lastToken;
  static String? lastError;
  static SalyaApiClient? _boundApi;

  static final LinkedHashSet<String> _seenIds = LinkedHashSet<String>();
  static StreamSubscription<String>? _refreshSub;
  static StreamSubscription<RemoteMessage>? _fgSub;

  static Future<void> init({required String appName, SalyaApiClient? api}) async {
    if (api != null) _boundApi = api;
    await _initLocalNotifications();
    await _initFirebase(appName: appName, api: api);
  }

  static Future<void> _initLocalNotifications() async {
    if (_localReady) return;
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _local.initialize(const InitializationSettings(android: androidInit));
      if (Platform.isAndroid) {
        final androidImpl = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        await androidImpl?.requestNotificationsPermission();
        const channel = AndroidNotificationChannel(
          kSalyaNotifChannelId,
          kSalyaNotifChannelName,
          description: 'KYKTagram anlık bildirimleri, çamaşırhane uyarıları ve resmi duyurular',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          sound: RawResourceAndroidNotificationSound(kSalyaNotifSoundName),
        );
        await androidImpl?.createNotificationChannel(channel);
      }
      _localReady = true;
    } catch (e) {
      lastError = 'LocalNotif init hatası: $e';
      debugPrint('[SalyaPush] $lastError');
    }
  }

  static Future<void> _initFirebase({required String appName, SalyaApiClient? api}) async {
    if (_fcmReady) return;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      FirebaseMessaging.onBackgroundMessage(salyaFirebaseBackgroundHandler);

      final fm = FirebaseMessaging.instance;
      await fm.requestPermission(alert: true, badge: true, sound: true);
      await fm.setForegroundNotificationPresentationOptions(alert: true, badge: true, sound: true);

      _fgSub?.cancel();
      _fgSub = FirebaseMessaging.onMessage.listen((RemoteMessage msg) {
        final title = msg.notification?.title ?? msg.data['title']?.toString() ?? 'KYKTagram';
        final body = msg.notification?.body ?? msg.data['body']?.toString() ?? '';
        final nid = msg.data['notification_id']?.toString() ?? msg.data['id']?.toString() ?? msg.messageId;
        if (title.isNotEmpty || body.isNotEmpty) {
          showLocal(title: title, body: body, notificationId: nid);
        }
      });

      _refreshSub?.cancel();
      _refreshSub = fm.onTokenRefresh.listen((newToken) {
        lastToken = newToken;
        final activeApi = api ?? _boundApi;
        if (activeApi != null && activeApi.isAuthenticated) {
          registerTokenWithServer(api: activeApi, token: newToken, appName: appName);
        }
      });

      _fcmReady = true;
      lastError = null;
      final token = await fm.getToken();
      if (token != null && token.isNotEmpty) {
        lastToken = token;
        if (api != null && api.isAuthenticated) {
          await registerTokenWithServer(api: api, token: token, appName: appName);
        }
      }
    } catch (e) {
      lastError = 'Firebase/FCM henüz yapılandırılmadı (google-services.json eksik olabilir): $e';
      debugPrint('[SalyaPush] $lastError');
    }
  }

  /// Kullanıcı giriş yaptıktan hemen sonra çağrılır.
  static Future<void> syncToken({required SalyaApiClient api, required String appName}) async {
    _boundApi = api;
    if (!api.isAuthenticated) return;
    try {
      if (!_fcmReady) {
        await _initFirebase(appName: appName, api: api);
      }
      if (_fcmReady) {
        final token = await FirebaseMessaging.instance.getToken();
        if (token != null && token.isNotEmpty) {
          lastToken = token;
          await registerTokenWithServer(api: api, token: token, appName: appName);
        }
      }
    } catch (e) {
      lastError = 'Token senkronizasyon hatası: $e';
      debugPrint('[SalyaPush] $lastError');
    }
  }

  static Future<void> registerTokenWithServer({
    required SalyaApiClient api,
    required String token,
    required String appName,
  }) async {
    try {
      await api.post('/api/v1/notifications/register-token', {
        'token': token,
        'appName': appName,
        'platform': Platform.isAndroid ? 'android' : 'other',
      });
    } catch (e) {
      lastError = 'Sunucuya token kayıt hatası: $e';
      debugPrint('[SalyaPush] $lastError');
    }
  }

  static bool _markSeen(String? notificationId) {
    if (notificationId == null || notificationId.isEmpty) return true;
    if (_seenIds.contains(notificationId)) return false;
    _seenIds.add(notificationId);
    while (_seenIds.length > 200) {
      _seenIds.remove(_seenIds.first);
    }
    return true;
  }

  /// Hem Foreground FCM hem de WebSocket için tekilleştirilmiş sesli bildirim.
  static Future<void> showLocal({
    required String title,
    required String body,
    String? notificationId,
  }) async {
    if (!_markSeen(notificationId)) return;
    try {
      if (!_localReady) await _initLocalNotifications();
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          kSalyaNotifChannelId,
          kSalyaNotifChannelName,
          importance: Importance.max,
          priority: Priority.high,
          playSound: true,
          enableVibration: true,
          sound: RawResourceAndroidNotificationSound(kSalyaNotifSoundName),
        ),
      );
      await _local.show(_seq++, title, body, details);
    } catch (e) {
      lastError = 'Yerel bildirim gösterim hatası: $e';
      debugPrint('[SalyaPush] $lastError');
    }
  }
}
