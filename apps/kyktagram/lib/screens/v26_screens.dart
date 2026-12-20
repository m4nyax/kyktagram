import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import '../services/bus_reminder_service.dart';

/// v2.8.0: Ayrıntılı Otobüs / Kampüs Ring Saatleri (Canlı Geri Sayımlı + Anlık Senkronizasyon)
class ShuttleScheduleScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const ShuttleScheduleScreen({super.key, required this.api, this.realtime});

  @override
  State<ShuttleScheduleScreen> createState() => _ShuttleScheduleScreenState();
}

class _ShuttleScheduleScreenState extends State<ShuttleScheduleScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _routes = [];
  List<BusReminder> _reminders = [];
  int _selectedRouteIdx = 0;
  late String _dayType; // WEEKDAY | SATURDAY | SUNDAY
  Timer? _ticker;
  StreamSubscription? _wsSub;

  static const _dayLabels = <String, String>{
    'WEEKDAY': 'Hafta İçi',
    'SATURDAY': 'Cumartesi',
    'SUNDAY': 'Pazar',
  };

  @override
  void initState() {
    super.initState();
    _dayType = _todayDayType();
    _load();
    _loadReminders();
    _ticker = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
    _wsSub = widget.realtime?.events.listen((ev) {
      final t = ev['type'];
      if (t == 'SHUTTLE_UPDATED' || t == 'V3_UPDATED') {
        _load(silent: true);
      }
    });
  }

  Future<void> _loadReminders() async {
    final list = await BusReminderService.loadAll();
    if (mounted) setState(() => _reminders = list);
  }

  BusReminder? _reminderFor(String routeName, String time) {
    final id = '$routeName|$time';
    for (final r in _reminders) {
      if (r.id == id) return r;
    }
    return null;
  }

  Future<void> _openReminderSheet(String routeName, String time) async {
    final existing = _reminderFor(routeName, time);
    int minutesBefore = existing?.minutesBefore ?? 15;
    bool customMode = ![10, 15, 30, 60].contains(minutesBefore);
    final customCtrl = TextEditingController(text: customMode ? '$minutesBefore' : '');
    String repeatMode = existing?.repeatMode ?? 'ONCE';
    final selectedDays = <int>{...(existing?.weekdays ?? [DateTime.now().weekday])};
    const dayNames = {1: 'Pzt', 2: 'Sal', 3: 'Çar', 4: 'Per', 5: 'Cum', 6: 'Cmt', 7: 'Paz'};

    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            16,
            18,
            MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.viewPaddingOf(ctx).bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.notifications_active_outlined, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$routeName · $time Hatırlatıcısı',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                      ),
                    ),
                    if (existing != null)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Color(0xFFE53935)),
                        tooltip: 'Hatırlatıcıyı Sil',
                        onPressed: () async {
                          await BusReminderService.removeReminder(existing.id);
                          await _loadReminders();
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Otobüs hatırlatıcısı kaldırıldı.')),
                            );
                          }
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('Kaç dakika önce bildirim gelsin?', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in [10, 15, 30, 60])
                      ChoiceChip(
                        label: Text('$m dk'),
                        selected: !customMode && minutesBefore == m,
                        onSelected: (_) => setSt(() {
                          customMode = false;
                          minutesBefore = m;
                        }),
                      ),
                    ChoiceChip(
                      label: const Text('Özel'),
                      selected: customMode,
                      onSelected: (_) => setSt(() => customMode = true),
                    ),
                  ],
                ),
                if (customMode) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: customCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Kaç dakika önce? (1–180)',
                      hintText: 'Örn: 20',
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const Text('Tekrarlama Modu', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Tek Seferlik'),
                      selected: repeatMode == 'ONCE',
                      onSelected: (_) => setSt(() => repeatMode = 'ONCE'),
                    ),
                    ChoiceChip(
                      label: const Text('Hafta İçi Her Gün'),
                      selected: repeatMode == 'WEEKDAYS',
                      onSelected: (_) => setSt(() => repeatMode = 'WEEKDAYS'),
                    ),
                    ChoiceChip(
                      label: const Text('Her Hafta Seçili Günler'),
                      selected: repeatMode == 'WEEKLY_CUSTOM',
                      onSelected: (_) => setSt(() => repeatMode = 'WEEKLY_CUSTOM'),
                    ),
                  ],
                ),
                if (repeatMode == 'WEEKLY_CUSTOM') ...[
                  const SizedBox(height: 10),
                  const Text('Ders programına göre bu saat için günleri seç:', style: TextStyle(fontSize: 12)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: dayNames.entries.map((e) {
                      final active = selectedDays.contains(e.key);
                      return FilterChip(
                        label: Text(e.value),
                        selected: active,
                        onSelected: (v) => setSt(() {
                          if (v) {
                            selectedDays.add(e.key);
                          } else if (selectedDays.length > 1) {
                            selectedDays.remove(e.key);
                          }
                        }),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 18),
                FilledButton.icon(
                  icon: const Icon(Icons.alarm_add),
                  label: Text(existing != null ? 'Hatırlatıcıyı Güncelle' : 'Hatırlatıcı Kur'),
                  onPressed: () async {
                    int finalMin = minutesBefore;
                    if (customMode) {
                      final parsed = int.tryParse(customCtrl.text.trim()) ?? 0;
                      if (parsed < 1 || parsed > 180) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('Lütfen 1 ile 180 arasında geçerli bir dakika girin.')),
                        );
                        return;
                      }
                      finalMin = parsed;
                    }
                    final rem = BusReminder(
                      id: '$routeName|$time',
                      routeName: routeName,
                      time: time,
                      minutesBefore: finalMin,
                      repeatMode: repeatMode,
                      weekdays: selectedDays.toList()..sort(),
                    );
                    await BusReminderService.upsertReminder(rem);
                    await _loadReminders();
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('$time seferi için hatırlatıcı kuruldu (${rem.summaryLabel}).')),
                      );
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _todayDayType() {
    final wd = DateTime.now().weekday;
    if (wd == DateTime.saturday) return 'SATURDAY';
    if (wd == DateTime.sunday) return 'SUNDAY';
    return 'WEEKDAY';
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _wsSub?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    // 0ms Offline-First: disk önbelleği varsa anında göster
    if (!silent) {
      final cached = await widget.api.readLocalCache('/api/v1/shuttle/schedules');
      final rawC = cached?['items'];
      if (rawC is List && rawC.isNotEmpty && mounted) {
        final parsed = rawC.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        setState(() {
          _routes = parsed;
          if (_selectedRouteIdx >= _routes.length) _selectedRouteIdx = 0;
          _loading = false;
          _error = null;
        });
      } else if (mounted) {
        setState(() {
          _loading = true;
          _error = null;
        });
      }
    }
    try {
      final res = await widget.api.getCached('/api/v1/shuttle/schedules');
      final raw = res['items'];
      if (mounted) {
        final parsed = (raw is List)
            ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : <Map<String, dynamic>>[];
        setState(() {
          _routes = parsed;
          if (_selectedRouteIdx >= _routes.length) _selectedRouteIdx = 0;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && !silent && _routes.isEmpty) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> _tripsFor(Map<String, dynamic> route, String dayKey) {
    final sched = route['schedule'];
    if (sched is Map && sched[dayKey] is List) {
      final list = (sched[dayKey] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      list.sort((a, b) => '${a['time'] ?? ''}'.compareTo('${b['time'] ?? ''}'));
      return list;
    }
    final fallback = (route['times'] is List) ? (route['times'] as List) : [];
    return fallback
        .map((t) => <String, dynamic>{'time': '$t', 'active': true, 'note': ''})
        .toList();
  }

  int _toMinutes(String hhmm) {
    final parts = hhmm.split(':');
    if (parts.length != 2) return -1;
    final h = int.tryParse(parts[0]) ?? -1;
    final m = int.tryParse(parts[1]) ?? -1;
    if (h < 0 || m < 0) return -1;
    return h * 60 + m;
  }

  Map<String, dynamic>? _findNextTrip(List<Map<String, dynamic>> trips) {
    final now = DateTime.now();
    final nowMin = now.hour * 60 + now.minute;
    final isToday = _dayType == _todayDayType();
    for (final trip in trips) {
      if (trip['active'] == false) continue;
      final tMin = _toMinutes('${trip['time'] ?? ''}');
      if (tMin < 0) continue;
      if (!isToday || tMin >= nowMin) {
        return {
          'time': '${trip['time']}',
          'note': '${trip['note'] ?? ''}'.trim(),
          'diffMin': isToday ? (tMin - nowMin) : -1,
        };
      }
    }
    return null;
  }

  String _formatCountdown(int diffMin) {
    if (diffMin < 0) return 'Seçili gün ilk seferi';
    if (diffMin == 0) return 'Şimdi kalkıyor';
    if (diffMin < 60) return '$diffMin dk sonra';
    final h = diffMin ~/ 60;
    final m = diffMin % 60;
    return m == 0 ? '$h saat sonra' : '$h sa $m dk sonra';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selectedRoute = _routes.isNotEmpty ? _routes[_selectedRouteIdx] : null;
    final trips = selectedRoute != null ? _tripsFor(selectedRoute, _dayType) : <Map<String, dynamic>>[];
    final nextTrip = _findNextTrip(trips);
    final now = DateTime.now();
    final nowMin = now.hour * 60 + now.minute;
    final isToday = _dayType == _todayDayType();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Otobüs Saatleri'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: _load, child: const Text('Tekrar Dene')),
                      ],
                    ),
                  ),
                )
              : _routes.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('Henüz tanımlı otobüs hattı bulunmuyor.'),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                        children: [
                          // Hat Seçici Çipler
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: List.generate(_routes.length, (i) {
                                final r = _routes[i];
                                final selected = i == _selectedRouteIdx;
                                return Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text(
                                      '${r['routeName'] ?? 'Hat'}',
                                      style: TextStyle(
                                        fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                                      ),
                                    ),
                                    selected: selected,
                                    onSelected: (_) => setState(() => _selectedRouteIdx = i),
                                  ),
                                );
                              }),
                            ),
                          ),
                          const SizedBox(height: 10),
                          // Gün Tipi Seçici
                          SegmentedButton<String>(
                            segments: _dayLabels.entries
                                .map((e) => ButtonSegment<String>(value: e.key, label: Text(e.value)))
                                .toList(),
                            selected: {_dayType},
                            onSelectionChanged: (s) => setState(() => _dayType = s.first),
                          ),
                          const SizedBox(height: 14),
                          // Sıradaki Otobüs Hero Kartı
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              color: cs.onSurface,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.directions_bus_filled_outlined, color: cs.surface, size: 20),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'SIRADAKİ OTOBÜS · ${_dayLabels[_dayType]?.toUpperCase() ?? ''}',
                                        style: TextStyle(
                                          color: cs.surface.withValues(alpha: 0.72),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.7,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                if (nextTrip != null) ...[
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.baseline,
                                    textBaseline: TextBaseline.alphabetic,
                                    children: [
                                      Text(
                                        '${nextTrip['time']}',
                                        style: TextStyle(
                                          color: cs.surface,
                                          fontSize: 38,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: -1,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          _formatCountdown(nextTrip['diffMin'] as int),
                                          style: TextStyle(
                                            color: cs.surface,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if ((nextTrip['note'] as String).isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        border: Border.all(color: cs.surface.withValues(alpha: 0.4)),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        nextTrip['note'] as String,
                                        style: TextStyle(
                                          color: cs.surface,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ] else ...[
                                  Text(
                                    trips.isEmpty ? 'Bu gün için tanımlı sefer yok.' : 'Günün son seferi geçti.',
                                    style: TextStyle(
                                      color: cs.surface,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  if (trips.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      'İlk sefer: ${trips.first['time']}',
                                      style: TextStyle(color: cs.surface.withValues(alpha: 0.75), fontSize: 13),
                                    ),
                                  ],
                                ],
                                if ('${selectedRoute?['direction'] ?? ''}'.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    '${selectedRoute!['direction']}',
                                    style: TextStyle(color: cs.surface.withValues(alpha: 0.75), fontSize: 12),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (_reminders.isNotEmpty) ...[
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: cs.outline.withValues(alpha: 0.25)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.notifications_active_outlined, size: 17),
                                      const SizedBox(width: 6),
                                      Text('Aktif Otobüs Hatırlatıcılarım (${_reminders.length})', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ..._reminders.map((r) => Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: InkWell(
                                            onTap: () => _openReminderSheet(r.routeName, r.time),
                                            child: Text(
                                              '${r.time} · ${r.routeName} (${r.summaryLabel})',
                                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.close, size: 17),
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () async {
                                            await BusReminderService.removeReminder(r.id);
                                            _loadReminders();
                                          },
                                        ),
                                      ],
                                    ),
                                  )),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),
                          ],
                          Row(
                            children: [
                              const Text(
                                'Sefer Saatleri',
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                              ),
                              const Spacer(),
                              Text(
                                '${trips.where((t) => t['active'] != false).length} aktif sefer',
                                style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.6)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (trips.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                border: Border.all(color: cs.onSurface.withValues(alpha: 0.18)),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Center(child: Text('Bu gün tipi için sefer tanımlanmamış.')),
                            )
                          else
                            GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: trips.length,
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                                childAspectRatio: 1.75,
                              ),
                              itemBuilder: (_, idx) {
                                final trip = trips[idx];
                                final timeStr = '${trip['time'] ?? ''}';
                                final noteStr = '${trip['note'] ?? ''}'.trim();
                                final active = trip['active'] != false;
                                final tMin = _toMinutes(timeStr);
                                final isPast = isToday && tMin >= 0 && tMin < nowMin;
                                final isNext = nextTrip != null &&
                                    nextTrip['time'] == timeStr &&
                                    active;

                                final bgColor = isNext
                                    ? cs.onSurface
                                    : Colors.transparent;
                                final fgColor = isNext
                                    ? cs.surface
                                    : (!active || isPast)
                                        ? cs.onSurface.withValues(alpha: 0.32)
                                        : cs.onSurface;
                                final borderColor = isNext
                                    ? cs.onSurface
                                    : (!active || isPast)
                                        ? cs.onSurface.withValues(alpha: 0.14)
                                        : cs.onSurface.withValues(alpha: 0.35);

                                final routeName = '${selectedRoute?['routeName'] ?? selectedRoute?['name'] ?? selectedRoute?['route_name'] ?? 'Ring'}';
                                final hasAlarm = _reminderFor(routeName, timeStr) != null;
                                return InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: active ? () => _openReminderSheet(routeName, timeStr) : null,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: bgColor,
                                      border: Border.all(
                                        color: hasAlarm ? cs.onSurface : borderColor,
                                        width: (isNext || hasAlarm) ? 1.8 : 1,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              timeStr,
                                              style: TextStyle(
                                                color: fgColor,
                                                fontSize: 14.5,
                                                fontWeight: isNext ? FontWeight.w900 : FontWeight.w700,
                                                decoration: !active ? TextDecoration.lineThrough : null,
                                              ),
                                            ),
                                            if (active) ...[
                                              const SizedBox(width: 4),
                                              Icon(
                                                hasAlarm ? Icons.notifications_active : Icons.alarm_add_outlined,
                                                size: 14,
                                                color: hasAlarm
                                                    ? fgColor
                                                    : fgColor.withValues(alpha: isNext ? 0.85 : 0.55),
                                              ),
                                            ],
                                          ],
                                        ),
                                        if (noteStr.isNotEmpty || !active)
                                          Text(
                                            !active ? 'İptal' : noteStr,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: fgColor.withValues(alpha: isNext ? 0.85 : 0.75),
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),

                        ],
                      ),
                    ),
    );
  }
}

/// Yeni Özellik #5: Yemekhane Favori Yemek Uyarısı (08:00 Otomatik Bildirim)
Future<void> showFavoriteMealsSheet(BuildContext context, SalyaApiClient api) async {
  await showModalBottomSheet(
    context: context,
      useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: _FavoriteMealsSheetContent(api: api),
    ),
  );
}

class _FavoriteMealsSheetContent extends StatefulWidget {
  final SalyaApiClient api;

  const _FavoriteMealsSheetContent({required this.api});

  @override
  State<_FavoriteMealsSheetContent> createState() => _FavoriteMealsSheetContentState();
}

class _FavoriteMealsSheetContentState extends State<_FavoriteMealsSheetContent> {
  final _ctrl = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await widget.api.get('/api/v1/menu/favorites');
      final raw = res['items'];
      if (mounted) {
        setState(() {
          _items = (raw is List)
              ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
              : [];
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _add() async {
    final kw = _ctrl.text.trim();
    if (kw.length < 2) return;
    setState(() => _busy = true);
    try {
      await widget.api.post('/api/v1/menu/favorites', {'keyword': kw});
      _ctrl.clear();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(String id) async {
    try {
      await widget.api.delete('/api/v1/menu/favorites/$id');
      await _load();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Favori Yemek Uyarısı (08:00)',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              'Sevdiğin yemek adını ekle (ör: mercimek, köfte, börek). Menüde çıktığı gün sabah 08:00’de bildirim alırsın.',
              style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65)),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    decoration: const InputDecoration(
                      hintText: 'Örn: kuru fasulye',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : _add,
                  child: const Text('Ekle'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_loading)
              const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
            else if (_items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Henüz favori yemek eklemedin.',
                  style: TextStyle(color: cs.onSurface.withValues(alpha: 0.6)),
                ),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in _items)
                    Chip(
                      label: Text('${item['keyword']}'),
                      onDeleted: () => _remove('${item['id']}'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
