import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';

/// Yeni Özellik #3: Biga Dolmuş / Kampüs Ring Saatleri (Canlı Geri Sayımlı)
class ShuttleScheduleScreen extends StatefulWidget {
  final SalyaApiClient api;

  const ShuttleScheduleScreen({super.key, required this.api});

  @override
  State<ShuttleScheduleScreen> createState() => _ShuttleScheduleScreenState();
}

class _ShuttleScheduleScreenState extends State<ShuttleScheduleScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _routes = [];
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _load();
    _ticker = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.get('/api/v1/shuttle/schedules');
      final raw = res['items'];
      if (mounted) {
        setState(() {
          _routes = (raw is List)
              ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
              : [];
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  String _nextDepartureLabel(List<String> times) {
    if (times.isEmpty) return 'Saat bilgisi yok';
    final now = DateTime.now();
    final nowMin = now.hour * 60 + now.minute;
    for (final t in times) {
      final parts = t.split(':');
      if (parts.length != 2) continue;
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final targetMin = h * 60 + m;
      if (targetMin >= nowMin) {
        final diff = targetMin - nowMin;
        if (diff == 0) return '$t (Şimdi kalkıyor)';
        if (diff < 60) return '$t ($diff dk sonra)';
        return '$t (${diff ~/ 60} sa ${diff % 60} dk sonra)';
      }
    }
    return 'Bugünkü seferler bitti • İlk sefer ${times.first}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dolmuş / Kampüs Ring'),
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
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final r in _routes) _buildRouteCard(r, cs),
                    if (_routes.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('Henüz tanımlı sefer saati bulunmuyor.')),
                      ),
                  ],
                ),
    );
  }

  Widget _buildRouteCard(Map<String, dynamic> r, ColorScheme cs) {
    final times = (r['times'] is List)
        ? (r['times'] as List).map((e) => '$e').toList()
        : <String>[];
    final nextText = _nextDepartureLabel(times);
    final note = '${r['note'] ?? ''}'.trim();
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: cs.onSurface.withOpacity(0.2)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.directions_bus_outlined, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${r['routeName'] ?? 'Hat'}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          if ('${r['direction'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '${r['direction']}',
              style: TextStyle(fontSize: 12, color: cs.onSurface.withOpacity(0.65)),
            ),
          ],
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: cs.onSurface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              'Sıradaki: $nextText',
              style: TextStyle(
                color: cs.surface,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in times)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    border: Border.all(color: cs.onSurface.withOpacity(0.25)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
          if (note.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              note,
              style: TextStyle(fontSize: 11, color: cs.onSurface.withOpacity(0.55)),
            ),
          ],
        ],
      ),
    );
  }
}

/// Yeni Özellik #5: Yemekhane Favori Yemek Uyarısı (08:00 Otomatik Bildirim)
Future<void> showFavoriteMealsSheet(BuildContext context, SalyaApiClient api) async {
  await showModalBottomSheet(
    context: context,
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
              style: TextStyle(fontSize: 12, color: cs.onSurface.withOpacity(0.65)),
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
                  style: TextStyle(color: cs.onSurface.withOpacity(0.6)),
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
