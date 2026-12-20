import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

/// v5.2.0 — Öğrenci Kargo & Danışma Bildirimleri Ekranı
class StudentCargoScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const StudentCargoScreen({super.key, required this.api, this.realtime});

  @override
  State<StudentCargoScreen> createState() => _StudentCargoScreenState();
}

class _StudentCargoScreenState extends State<StudentCargoScreen> {
  List<dynamic> _items = [];
  bool _loading = true;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'CARGO_UPDATED' || ev['type'] == 'NOTIFICATION_NEW') {
        _load(silent: true);
      }
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/cargo/my');
      if (mounted) setState(() => _items = (res['items'] as List?) ?? []);
    } catch (_) {} finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kargo & Danışma'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: () { SalyaHaptics.tap(); _load(); }),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          SalyaHaptics.tap();
          await _load();
        },
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _items.isEmpty
                ? ListView(
                    children: const [
                      SizedBox(height: 80),
                      SalyaEmptyState(
                        icon: Icons.inventory_2_outlined,
                        title: 'Bekleyen kargon yok',
                        subtitle: 'Danışmaya kargon ulaştığında görevli tek tıkla sana anlık bildirim gönderir.',
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: _items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final it = _items[i] as Map<String, dynamic>;
                      final waiting = it['status'] == 'WAITING';
                      final carrier = (it['carrier'] as String?)?.isNotEmpty == true ? it['carrier'] as String : 'Kargo';
                      final note = (it['note'] as String?) ?? '';
                      final room = (it['room_no'] as String?) ?? '';
                      final created = ((it['created_at'] as String?) ?? '').replaceFirst('T', ' ').split('.').first;
                      return SalyaCard(
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: waiting ? cs.primary : cs.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                waiting ? Icons.inventory_2 : Icons.check_circle_outline,
                                color: waiting ? cs.onPrimary : cs.onSurface,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          carrier,
                                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                                        ),
                                      ),
                                      SalyaBadge(waiting ? 'DANIŞMADA' : 'TESLİM EDİLDİ', inverted: waiting),
                                    ],
                                  ),
                                  if (note.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(note, style: const TextStyle(fontSize: 13)),
                                  ],
                                  const SizedBox(height: 4),
                                  Text(
                                    'Oda $room · $created',
                                    style: TextStyle(fontSize: 11.5, color: cs.onSurface.withValues(alpha: 0.6)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}
