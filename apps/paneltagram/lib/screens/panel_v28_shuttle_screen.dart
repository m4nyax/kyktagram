import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

/// v2.8.0: Çamaşırhane Standardında Ayrıntılı Otobüs Saatleri Yönetimi
class PanelShuttleMgmtScreen extends StatefulWidget {
  final SalyaApiClient api;

  const PanelShuttleMgmtScreen({super.key, required this.api});

  @override
  State<PanelShuttleMgmtScreen> createState() => _PanelShuttleMgmtScreenState();
}

class _PanelShuttleMgmtScreenState extends State<PanelShuttleMgmtScreen> {
  bool _loading = true;
  bool _saving = false;
  List<Map<String, dynamic>> _routes = [];
  int _selectedIdx = 0;
  String _dayType = 'WEEKDAY';

  static const _dayLabels = <String, String>{
    'WEEKDAY': 'Hafta İçi',
    'SATURDAY': 'Cumartesi',
    'SUNDAY': 'Pazar',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/shuttle/schedules');
      final raw = (res['items'] as List?) ?? [];
      if (mounted) {
        setState(() {
          _routes = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          if (_selectedIdx >= _routes.length) _selectedIdx = 0;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  List<Map<String, dynamic>> _currentTrips() {
    if (_routes.isEmpty) return [];
    final r = _routes[_selectedIdx];
    final sched = r['schedule'];
    if (sched is Map && sched[_dayType] is List) {
      return (sched[_dayType] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return [];
  }

  Future<void> _saveTrips(List<Map<String, dynamic>> updated) async {
    if (_routes.isEmpty) return;
    final id = _routes[_selectedIdx]['id'];
    setState(() => _saving = true);
    try {
      await widget.api.patch('/api/v1/admin/shuttle/schedules/$id/schedule', {
        'dayType': _dayType,
        'trips': updated,
      });
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Otobüs saatleri güncellendi ve öğrencilere anlık yayınlandı.')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _createOrEditRouteDialog({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(text: '${existing?['routeName'] ?? ''}');
    final dirCtrl = TextEditingController(text: '${existing?['direction'] ?? ''}');
    final noteCtrl = TextEditingController(text: '${existing?['note'] ?? ''}');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Yeni Otobüs Hattı' : 'Hattı Düzenle'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Hat Adı (ör: Yurt → Kampüs)')),
              const SizedBox(height: 8),
              TextField(controller: dirCtrl, decoration: const InputDecoration(labelText: 'Güzergâh / Yön')),
              const SizedBox(height: 8),
              TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Hat Notu (opsiyonel)')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          SalyaButton(label: 'Kaydet', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true) return;
    final name = nameCtrl.text.trim();
    if (name.length < 2) return;
    try {
      await widget.api.post('/api/v1/admin/shuttle/schedules', {
        if (existing != null) 'id': existing['id'],
        'routeName': name,
        'direction': dirCtrl.text.trim(),
        'note': noteCtrl.text.trim(),
        'times': existing != null
            ? (existing['times'] ?? [])
            : ['07:30', '08:00', '08:30', '09:00'],
      });
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _deleteRoute(Map<String, dynamic> route) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hattı Sil'),
        content: Text('"${route['routeName']}" hattını kalıcı olarak silmek istiyor musun?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          SalyaButton(label: 'Sil', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.delete('/api/v1/admin/shuttle/schedules/${route['id']}');
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _addSingleTripDialog() async {
    final timeCtrl = TextEditingController(text: '08:00');
    final noteCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Sefer Ekle (${_dayLabels[_dayType]})'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: timeCtrl, decoration: const InputDecoration(labelText: 'Kalkış Saati (SS:DD)')),
            const SizedBox(height: 8),
            TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Not (ör: Ekspres, Son sefer)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          SalyaButton(label: 'Ekle', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true) return;
    final t = timeCtrl.text.trim();
    if (!RegExp(r'^\d{2}:\d{2}$').hasMatch(t)) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saat SS:DD biçiminde olmalıdır (ör: 08:15).')));
      return;
    }
    final list = _currentTrips();
    list.add({'time': t, 'active': true, 'note': noteCtrl.text.trim()});
    await _saveTrips(list);
  }

  Future<void> _bulkGenerateDialog() async {
    if (_routes.isEmpty) return;
    final startCtrl = TextEditingController(text: '07:30');
    final endCtrl = TextEditingController(text: '23:00');
    final intervalCtrl = TextEditingController(text: '30');
    final noteCtrl = TextEditingController();
    bool replace = true;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text('Toplu Periyot Oluştur (${_dayLabels[_dayType]})'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: startCtrl, decoration: const InputDecoration(labelText: 'Başlangıç Saati (ör: 07:30)')),
                const SizedBox(height: 8),
                TextField(controller: endCtrl, decoration: const InputDecoration(labelText: 'Bitiş Saati (ör: 23:00)')),
                const SizedBox(height: 8),
                TextField(controller: intervalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Periyot (Dakika, ör: 30)')),
                const SizedBox(height: 8),
                TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Ortak Not (opsiyonel)')),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mevcut saatlerin üzerine yaz', style: TextStyle(fontSize: 13)),
                  value: replace,
                  onChanged: (v) => setSt(() => replace = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
            SalyaButton(label: 'Oluştur', onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() => _saving = true);
    try {
      final id = _routes[_selectedIdx]['id'];
      await widget.api.post('/api/v1/admin/shuttle/schedules/$id/generate', {
        'dayType': _dayType,
        'startTime': startCtrl.text.trim(),
        'endTime': endCtrl.text.trim(),
        'intervalMinutes': int.tryParse(intervalCtrl.text.trim()) ?? 30,
        'note': noteCtrl.text.trim(),
        'replace': replace,
      });
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Toplu sefer saatleri oluşturuldu ve anlık yayınlandı!')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final route = _routes.isNotEmpty ? _routes[_selectedIdx] : null;
    final trips = _currentTrips();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Otobüs Saatleri Yönetimi'),
        actions: [
          IconButton(
            tooltip: 'Yeni Hat Ekle',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => _createOrEditRouteDialog(),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                if (_routes.isEmpty)
                  SalyaEmptyState(
                    icon: Icons.directions_bus_outlined,
                    title: 'Henüz hat yok',
                    subtitle: 'Sağ üstteki + butonundan ilk otobüs hattını ekleyebilirsin.',
                  )
                else ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: List.generate(_routes.length, (i) {
                        final r = _routes[i];
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text('${r['routeName'] ?? 'Hat'}'),
                            selected: i == _selectedIdx,
                            onSelected: (_) => setState(() => _selectedIdx = i),
                          ),
                        );
                      }),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${route!['routeName']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                  if ('${route['direction'] ?? ''}'.isNotEmpty)
                                    Text('${route['direction']}', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.7))),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Hattı Düzenle',
                              icon: const Icon(Icons.edit_outlined, size: 20),
                              onPressed: () => _createOrEditRouteDialog(existing: route),
                            ),
                            IconButton(
                              tooltip: 'Hattı Sil',
                              icon: const Icon(Icons.delete_outline, size: 20),
                              onPressed: () => _deleteRoute(route),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SegmentedButton<String>(
                          segments: _dayLabels.entries
                              .map((e) => ButtonSegment<String>(value: e.key, label: Text(e.value)))
                              .toList(),
                          selected: {_dayType},
                          onSelectionChanged: (s) => setState(() => _dayType = s.first),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            SalyaButton(
                              label: 'Sefer Ekle',
                              icon: Icons.add,
                              outlined: true,
                              loading: _saving,
                              onPressed: _addSingleTripDialog,
                            ),
                            SalyaButton(
                              label: 'Toplu Periyot Oluştur',
                              icon: Icons.auto_awesome_motion_outlined,
                              loading: _saving,
                              onPressed: _bulkGenerateDialog,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '${_dayLabels[_dayType]} Seferleri (${trips.length})',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  if (trips.isEmpty)
                    const SalyaCard(child: Text('Bu gün tipi için sefer yok. Yukarıdan tek tek veya toplu periyot ekleyebilirsin.'))
                  else
                    ...List.generate(trips.length, (idx) {
                      final tr = trips[idx];
                      final active = tr['active'] != false;
                      final note = '${tr['note'] ?? ''}'.trim();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: SalyaCard(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: Row(
                            children: [
                              Text(
                                '${tr['time']}',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  decoration: active ? null : TextDecoration.lineThrough,
                                  color: active ? cs.onSurface : cs.onSurface.withValues(alpha: 0.4),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  note.isNotEmpty ? note : (active ? 'Aktif sefer' : 'Pasif / İptal'),
                                  style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65)),
                                ),
                              ),
                              Switch(
                                value: active,
                                onChanged: _saving
                                    ? null
                                    : (v) {
                                        final updated = List<Map<String, dynamic>>.from(trips);
                                        updated[idx] = {...tr, 'active': v};
                                        _saveTrips(updated);
                                      },
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 20),
                                onPressed: _saving
                                    ? null
                                    : () {
                                        final updated = List<Map<String, dynamic>>.from(trips)..removeAt(idx);
                                        _saveTrips(updated);
                                      },
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                ],
              ],
            ),
    );
  }
}
