import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:salya_core/salya_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'bus_reminder_service.dart';

/// v5.2.0 — Akıllı Yerel Hatırlatıcılar:
/// 1) 23:00 Son Giriş Hatırlatıcısı (22:15 veya 22:30)
/// 2) Kahvaltı (07:30) & Akşam Yemeği (16:45) Hatırlatıcısı
/// 3) Çamaşır Bitimine 5 dk Kala Geri Sayım Bildirimi
/// 4) KYK AI Tek-Tık Otobüs Alarmı
class SmartRemindersService {
  static const _kCurfewEnabled = 'kyk_rem_curfew_enabled';
  static const _kCurfewMinBefore = 'kyk_rem_curfew_min_before'; // 45 (22:15) | 30 (22:30)
  static const _kBreakfastEnabled = 'kyk_rem_breakfast_enabled';
  static const _kDinnerEnabled = 'kyk_rem_dinner_enabled';

  static const _idCurfew = 71001;
  static const _idBreakfast = 71002;
  static const _idDinner = 71003;
  static const _idLaundryCountdown = 71004;

  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  static Future<void> _ensureReady() async {
    if (_ready) return;
    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Europe/Istanbul'));
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    await _plugin.initialize(const InitializationSettings(android: androidInit));
    try {
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.requestNotificationsPermission();
    } catch (_) {}
    _ready = true;
  }

  static NotificationDetails _details(String desc) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        kSalyaNotifChannelId,
        kSalyaNotifChannelName,
        channelDescription: desc,
        importance: Importance.max,
        priority: Priority.high,
        sound: const RawResourceAndroidNotificationSound(kSalyaNotifSoundName),
        playSound: true,
        enableVibration: true,
      ),
    );
  }

  static Future<void> _scheduleDaily({
    required int id,
    required int hour,
    required int minute,
    required String title,
    required String body,
    required String desc,
  }) async {
    await _ensureReady();
    final loc = tz.getLocation('Europe/Istanbul');
    final now = tz.TZDateTime.now(loc);
    var next = tz.TZDateTime(loc, now.year, now.month, now.day, hour, minute);
    if (!next.isAfter(now)) next = next.add(const Duration(days: 1));
    try {
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        next,
        _details(desc),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    } catch (_) {
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        next,
        _details(desc),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    }
  }

  static Future<Map<String, dynamic>> loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    return {
      'curfewEnabled': p.getBool(_kCurfewEnabled) ?? false,
      'curfewMinBefore': p.getInt(_kCurfewMinBefore) ?? 45,
      'breakfastEnabled': p.getBool(_kBreakfastEnabled) ?? false,
      'dinnerEnabled': p.getBool(_kDinnerEnabled) ?? false,
    };
  }

  static Future<void> setCurfewReminder({required bool enabled, int minBefore = 45}) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kCurfewEnabled, enabled);
    await p.setInt(_kCurfewMinBefore, minBefore);
    await _ensureReady();
    await _plugin.cancel(_idCurfew);
    if (!enabled) return;
    final total = 23 * 60 - minBefore;
    final h = total ~/ 60;
    final m = total % 60;
    await _scheduleDaily(
      id: _idCurfew,
      hour: h,
      minute: m,
      title: 'Yurda Son Giriş Hatırlatıcısı',
      body: '23:00 son giriş saatine $minBefore dk kaldı. Yurda geçebilirsin.',
      desc: 'Ahmet Bican Erkek KYK 23:00 son giriş hatırlatıcısı',
    );
  }

  static Future<void> setMealReminder({required bool isBreakfast, required bool enabled}) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(isBreakfast ? _kBreakfastEnabled : _kDinnerEnabled, enabled);
    await _ensureReady();
    final id = isBreakfast ? _idBreakfast : _idDinner;
    await _plugin.cancel(id);
    if (!enabled) return;
    await _scheduleDaily(
      id: id,
      hour: isBreakfast ? 7 : 16,
      minute: isBreakfast ? 30 : 45,
      title: isBreakfast ? 'Kahvaltı Başladı' : 'Akşam Yemeği Yaklaşıyor',
      body: isBreakfast
          ? 'Yemekhanede kahvaltı servisi açık (06:30–12:00). Günün menüsüne bakabilirsin.'
          : 'Akşam yemeği servisi açılıyor (16:00–22:30). Bugünkü menüyü gör!',
      desc: 'KYKTagram günlük yemekhane saat hatırlatıcısı',
    );
  }

  /// Çamaşır bitimine 5 dakika kala tek seferlik yerel bildirim kurar
  static Future<void> scheduleLaundryCountdown({required int durationMinutes, String machineLabel = 'Makine'}) async {
    await _ensureReady();
    await _plugin.cancel(_idLaundryCountdown);
    final triggerMin = (durationMinutes - 5).clamp(1, 180);
    final loc = tz.getLocation('Europe/Istanbul');
    final scheduled = tz.TZDateTime.now(loc).add(Duration(minutes: triggerMin));
    try {
      await _plugin.zonedSchedule(
        _idLaundryCountdown,
        'Çamaşırına 5 dk Kaldı · $machineLabel',
        'Program bitmek üzere, çamaşırhaneye inebilirsin.',
        scheduled,
        _details('Çamaşırhane bitiş geri sayım hatırlatıcısı'),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      );
    } catch (_) {
      await _plugin.zonedSchedule(
        _idLaundryCountdown,
        'Çamaşırına 5 dk Kaldı · $machineLabel',
        'Program bitmek üzere, çamaşırhaneye inebilirsin.',
        scheduled,
        _details('Çamaşırhane bitiş geri sayım hatırlatıcısı'),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      );
    }
  }

  /// KYK AI'dan tek dokunuşla sıradaki otobüse 10 dk önce alarm kurar
  static Future<void> scheduleQuickBusAlarm(String hhmm, {String routeName = 'Kampüs Otobüsü'}) async {
    await BusReminderService.upsertReminder(
      BusReminder(
        id: 'ai_quick_$hhmm',
        routeName: routeName,
        time: hhmm,
        minutesBefore: 10,
        repeatMode: 'ONCE',
        weekdays: const [],
      ),
    );
  }
}
