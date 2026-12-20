import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'haptics.dart';
import 'widgets.dart';

/// v5.2.0 — Ortak Kargo & Danışma Görevli / İdare Ekranı
/// PersonelPanel ve İdare uygulamalarından oda seçip tek tıkla "Kargonuz danışmada" bildirimi gönderir.
class StaffCargoScreen extends StatefulWidget {
  final SalyaApiClient api;
  final bool embedded;

  const StaffCargoScreen({super.key, required this.api, this.embedded = false});

  @override
  State<StaffCargoScreen> createState() => _StaffCargoScreenState();
}

class _StaffCargoScreenState extends State<StaffCargoScreen> {
  final _roomCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  String _carrier = 'Trendyol Express';
  List<dynamic> _items = [];
  bool _loading = true;
  bool _sending = false;

  static const _carriers = [
    'Trendyol Express',
    'Yurtiçi Kargo',
    'Aras Kargo',
    'MNG / DHL',
    'HepsiJet',
    'PTT Kargo',
    'Diğer',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/staff/cargo/list');
      if (mounted) setState(() => _items = (res['items'] as List?) ?? []);
    } catch (_) {} finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendCargoNotice() async {
    final target = _roomCtrl.text.trim();
    if (target.isEmpty) {
      SalyaHaptics.alert();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Oda numarası (ör. A-415) veya @kullaniciadi girin.')),
      );
      return;
    }
    setState(() => _sending = true);
    try {
      final isUser = target.startsWith('@');
      final res = await widget.api.post('/api/v1/staff/cargo/notify', {
        if (isUser) 'username': target.substring(1) else 'roomNo': target,
        'carrier': _carrier,
        'note': _noteCtrl.text.trim(),
      });
      SalyaHaptics.confirm();
      _roomCtrl.clear();
      _noteCtrl.clear();
      final notified = (res['notifiedUsers'] as num?)?.toInt() ?? 0;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              notified > 0
                  ? 'Kargo bildirimi $notified öğrenciye anında gönderildi!'
                  : 'Kargo kaydı oluşturuldu (oda eşleşen öğrenci giriş yapınca görecek).',
            ),
          ),
        );
      }
      _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _markDelivered(String id) async {
    try {
      await widget.api.post('/api/v1/staff/cargo/$id/delivered', {});
      SalyaHaptics.confirm();
      _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  void dispose() {
    _roomCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final body = RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Yeni Kargo Bildirimi Gönder', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                const SizedBox(height: 8),
                TextField(
                  controller: _roomCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Oda No (ör. A-415) veya @kullaniciadi',
                    prefixIcon: Icon(Icons.meeting_room_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _carriers.map((c) => ChoiceChip(
                    label: Text(c, style: const TextStyle(fontSize: 11.5)),
                    selected: _carrier == c,
                    onSelected: (_) {
                      SalyaHaptics.select();
                      setState(() => _carrier = c);
                    },
                  )).toList(),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Not (isteğe bağlı — ör. Büyük kutu / Kapıda)',
                  ),
                ),
                const SizedBox(height: 12),
                SalyaButton(
                  label: 'Kargonuz Danışmada Bildirimi Gönder',
                  icon: Icons.notifications_active_outlined,
                  loading: _sending,
                  onPressed: _sendCargoNotice,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text('Son Kargo Kayıtları (${_items.length})', style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurface)),
          const SizedBox(height: 8),
          if (_loading)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          else if (_items.isEmpty)
            const SalyaEmptyState(
              icon: Icons.inventory_2_outlined,
              title: 'Henüz kargo kaydı yok',
              subtitle: 'Danışmaya gelen kargoları yukarıdan tek dokunuşla öğrencilere bildirin.',
            )
          else
            ..._items.map((raw) {
              final it = raw as Map<String, dynamic>;
              final waiting = it['status'] == 'WAITING';
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SalyaCard(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text('Oda ${it['room_no'] ?? '-'} · ${it['carrier'] ?? 'Kargo'}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                const SizedBox(width: 8),
                                SalyaBadge(waiting ? 'BEKLİYOR' : 'TESLİM', inverted: waiting),
                              ],
                            ),
                            if ((it['recipient_name'] as String?)?.isNotEmpty == true)
                              Text('${it['recipient_name']} (@${it['recipient_username'] ?? ''})', style: const TextStyle(fontSize: 12)),
                            if ((it['note'] as String?)?.isNotEmpty == true)
                              Text('${it['note']}', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.7))),
                          ],
                        ),
                      ),
                      if (waiting)
                        SalyaButton(
                          label: 'Teslim',
                          outlined: true,
                          onPressed: () => _markDelivered('${it['id']}'),
                        ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );

    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: const Text('Kargo & Danışma')),
      body: body,
    );
  }
}
