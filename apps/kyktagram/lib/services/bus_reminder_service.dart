import 'dart:convert';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:salya_core/salya_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class BusReminder {
  final String id;
  final String routeName;
  final String time; // HH:mm
  final int minutesBefore;
  final String repeatMode; // ONCE | WEEKDAYS | WEEKLY_CUSTOM
  final List<int> weekdays; // 1=Pzt .. 7=Paz

  const BusReminder({
    required this.id,
    required this.routeName,
    required this.time,
    required this.minutesBefore,
    required this.repeatMode,
    required this.weekdays,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'routeName': routeName,
        'time': time,
        'minutesBefore': minutesBefore,
        'repeatMode': repeatMode,
        'weekdays': weekdays,
      };

  factory BusReminder.fromJson(Map<String, dynamic> m) => BusReminder(
        id: '${m['id'] ?? ''}',
        routeName: '${m['routeName'] ?? ''}',
        time: '${m['time'] ?? ''}',
        minutesBefore: (m['minutesBefore'] as num?)?.toInt() ?? 15,
        repeatMode: '${m['repeatMode'] ?? 'ONCE'}',
        weekdays: ((m['weekdays'] as List?) ?? []).map((e) => (e as num).toInt()).toList(),
      );

  String get summaryLabel {
    final repeatText = switch (repeatMode) {
      'WEEKDAYS' => 'Hafta içi her gün',
      'WEEKLY_CUSTOM' => _formatDays(weekdays),
      _ => 'Tek seferlik',
    };
    return '$minutesBefore dk önce · $repeatText';
  }

  static String _formatDays(List<int> days) {
    const names = {1: 'Pzt', 2: 'Sal', 3: 'Çar', 4: 'Per', 5: 'Cum', 6: 'Cmt', 7: 'Paz'};
    final sorted = [...days]..sort();
    return sorted.map((d) => names[d] ?? '').where((s) => s.isNotEmpty).join(', ');
  }
}

class BusReminderService {
  static const _prefsKey = 'kyk_bus_reminders_v1';
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static bool _tzReady = false;

  static Future<void> _ensureTz() async {
    if (_tzReady) return;
    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Europe/Istanbul'));
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    await _plugin.initialize(const InitializationSettings(android: androidInit));
    try {
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.requestNotificationsPermission();
    } catch (_) {}
    _tzReady = true;
  }

  static Future<void> _scheduleSafe({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduled,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    try {
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        scheduled,
        _details(),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: matchDateTimeComponents,
      );
    } catch (_) {
      // Android 13-15 cihazlarda tam alarm izni yoksa çökmeden inexact moda düş
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        scheduled,
        _details(),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: matchDateTimeComponents,
      );
    }
  }

  static int _notifIdFor(String reminderId, int weekdaySlot) {
    final raw = '$reminderId:$weekdaySlot'.codeUnits.fold<int>(17, (acc, c) => (acc * 31 + c) & 0x3FFFFFFF);
    return 50000 + (raw % 900000);
  }

  static Future<List<BusReminder>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list.whereType<Map>().map((e) => BusReminder.fromJson(Map<String, dynamic>.from(e))).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveAll(List<BusReminder> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  static NotificationDetails _details() {
    return const NotificationDetails(
      android: AndroidNotificationDetails(
        kSalyaNotifChannelId,
        kSalyaNotifChannelName,
        channelDescription: 'KYKTagram Otobüs Saati Hatırlatıcıları',
        importance: Importance.max,
        priority: Priority.high,
        sound: RawResourceAndroidNotificationSound(kSalyaNotifSoundName),
        playSound: true,
      ),
    );
  }

  static Future<void> upsertReminder(BusReminder reminder) async {
    await _ensureTz();
    final all = await loadAll();
    // Eski aynı ID varsa tüm gün slotlarını iptal et
    await _cancelSlots(reminder.id);
    all.removeWhere((r) => r.id == reminder.id);
    all.add(reminder);
    await _saveAll(all);

    final parts = reminder.time.split(':');
    if (parts.length != 2) return;
    final depHour = int.tryParse(parts[0]) ?? 0;
    final depMin = int.tryParse(parts[1]) ?? 0;

    final loc = tz.getLocation('Europe/Istanbul');
    final now = tz.TZDateTime.now(loc);

    int targetTotalMin = depHour * 60 + depMin - reminder.minutesBefore;
    int dayOffset = 0;
    while (targetTotalMin < 0) {
      targetTotalMin += 1440;
      dayOffset -= 1;
    }
    final fireHour = targetTotalMin ~/ 60;
    final fireMin = targetTotalMin % 60;

    final title = 'Otobüs Hatırlatıcı · ${reminder.routeName}';
    final body = '${reminder.time} seferine ${reminder.minutesBefore} dakika kaldı! Hazırlanabilirsin.';

    if (reminder.repeatMode == 'ONCE') {
      var scheduled = tz.TZDateTime(loc, now.year, now.month, now.day + dayOffset, fireHour, fireMin);
      while (!scheduled.isAfter(now)) {
        scheduled = scheduled.add(const Duration(days: 1));
      }
      await _scheduleSafe(
        id: _notifIdFor(reminder.id, 0),
        title: title,
        body: body,
        scheduled: scheduled,
      );
    } else {
      final days = reminder.repeatMode == 'WEEKDAYS'
          ? const [1, 2, 3, 4, 5]
          : (reminder.weekdays.isNotEmpty ? reminder.weekdays : [now.weekday]);
      for (final wd in days) {
        int adjustedWd = wd + dayOffset;
        if (adjustedWd < 1) adjustedWd += 7;
        if (adjustedWd > 7) adjustedWd -= 7;
        var scheduled = tz.TZDateTime(loc, now.year, now.month, now.day, fireHour, fireMin);
        while (scheduled.weekday != adjustedWd || !scheduled.isAfter(now)) {
          scheduled = scheduled.add(const Duration(days: 1));
        }
        await _scheduleSafe(
          id: _notifIdFor(reminder.id, wd),
          title: title,
          body: body,
          scheduled: scheduled,
          matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        );
      }
    }
  }

  static Future<void> removeReminder(String reminderId) async {
    await _ensureTz();
    await _cancelSlots(reminderId);
    final all = await loadAll();
    all.removeWhere((r) => r.id == reminderId);
    await _saveAll(all);
  }

  static Future<void> _cancelSlots(String reminderId) async {
    for (int slot = 0; slot <= 7; slot++) {
      await _plugin.cancel(_notifIdFor(reminderId, slot));
    }
  }
}
