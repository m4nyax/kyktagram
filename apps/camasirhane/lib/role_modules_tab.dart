import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

/// PersonelPanel — Kat Sorumlusu & Teknik Bakım Arıza Takip Modülü
class PersonelTicketsTab extends StatefulWidget {
  final SalyaApiClient api;
  const PersonelTicketsTab({super.key, required this.api});

  @override
  State<PersonelTicketsTab> createState() => _PersonelTicketsTabState();
}

class _PersonelTicketsTabState extends State<PersonelTicketsTab> {
  List<dynamic> _tickets = [];
  bool _loading = true;
  String? _error;

  static const _statusLabels = {
    'OPEN': 'Yeni',
    'NEW': 'Yeni',
    'REVIEWING': 'İnceleniyor',
    'IN_PROGRESS': 'İşlemde',
    'WAITING_PARTS': 'Parça Bekliyor',
    'RESOLVED': 'Çözüldü',
    'REJECTED': 'Reddedildi',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.get('/api/v1/idare/tickets');
      if (mounted) {
        setState(() {
          _tickets = (res['items'] as List?) ?? [];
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

  Future<void> _updateTicket(Map<String, dynamic> t) async {
    String selected = (t['status'] as String?) ?? 'IN_PROGRESS';
    final noteCtrl = TextEditingController(text: (t['admin_note'] as String?) ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text('Oda ${t['room_no'] ?? '-'} Arıza Güncelle'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: _statusLabels.containsKey(selected) ? selected : 'IN_PROGRESS',
                decoration: const InputDecoration(labelText: 'Durum'),
                items: _statusLabels.entries
                    .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setSt(() => selected = v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: noteCtrl,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Teknik / Görevli Notu'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
            SalyaButton(label: 'Kaydet', onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      ),
    );
    if (ok == true) {
      try {
        await widget.api.patch('/api/v1/idare/tickets/${t['id']}', {
          'status': selected,
          'adminNote': noteCtrl.text.trim(),
        });
        _load();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Güncellenemedi: $e')));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 10),
              SalyaButton(label: 'Tekrar Dene', onPressed: _load),
            ],
          ),
        ),
      );
    }
    if (_tickets.isEmpty) {
      return const SalyaEmptyState(
        icon: Icons.build_circle_outlined,
        title: 'Açık arıza kaydı yok',
        subtitle: 'Sorumlu olduğunuz alanda yeni arıza bildirildiğinde burada görünür.',
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(14),
        itemCount: _tickets.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final t = _tickets[i] as Map<String, dynamic>;
          final st = (t['status'] as String?) ?? 'OPEN';
          return SalyaCard(
            onTap: () => _updateTicket(t),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    SalyaBadge('Oda ${t['room_no'] ?? '-'}'),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        (t['category'] as String?) ?? 'Arıza',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    SalyaBadge(_statusLabels[st] ?? st),
                  ],
                ),
                const SizedBox(height: 6),
                Text((t['title'] as String?) ?? '', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                if ((t['description'] as String?)?.isNotEmpty == true) ...[
                  const SizedBox(height: 4),
                  Text(t['description'] as String, style: TextStyle(fontSize: 12.5, color: cs.onSurface.withOpacity(0.75))),
                ],
                if ((t['admin_note'] as String?)?.isNotEmpty == true) ...[
                  const SizedBox(height: 6),
                  Text('Not: ${t['admin_note']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// PersonelPanel — Yemekhane / Aşçıbaşı Günlük Menü & Katılım Özeti
class PersonelKitchenTab extends StatefulWidget {
  final SalyaApiClient api;
  const PersonelKitchenTab({super.key, required this.api});

  @override
  State<PersonelKitchenTab> createState() => _PersonelKitchenTabState();
}

class _PersonelKitchenTabState extends State<PersonelKitchenTab> {
  Map<String, dynamic>? _data;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.get('/api/v1/idare/kitchen/overview');
      if (mounted) {
        setState(() {
          _data = res is Map<String, dynamic> ? res : {};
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

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 10),
            SalyaButton(label: 'Yenile', onPressed: _load),
          ],
        ),
      );
    }
    final d = _data ?? {};
    final todayKey = (d['today'] ?? '').toString();
    final menus = (d['menus'] as List?) ?? const [];
    Map<String, dynamic> todayMenu = (d['todayMenu'] as Map<String, dynamic>?) ?? {};
    if (todayMenu.isEmpty && menus.isNotEmpty) {
      final matched = menus.cast<Map<String, dynamic>>().where(
        (m) => (m['menuDate'] ?? m['menu_date'] ?? '').toString() == todayKey,
      );
      todayMenu = matched.isNotEmpty ? matched.first : (menus.first as Map<String, dynamic>);
    }
    final bf = (todayMenu['breakfast'] as List?) ?? [];
    final dn = (todayMenu['dinner'] as List?) ?? [];
    final todaySummary = (d['todaySummary'] as Map<String, dynamic>?) ?? {};
    final willEat = todaySummary['votes'] ?? d['willEatToday'] ?? d['attendanceCount'] ?? 0;
    final avgRating = todaySummary['avgStars'] ?? d['avgRating'] ?? '-';

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Yemekhane Günlük Özeti', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: SalyaBadge('Yiyecek Öğrenci: $willEat')),
                    const SizedBox(width: 8),
                    Expanded(child: SalyaBadge('Ortalama Puan: ★ $avgRating')),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Bugünün Kahvaltı Menüsü', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(bf.isEmpty ? 'Henüz girilmedi' : bf.map((x) => '• $x').join('\n')),
                const SizedBox(height: 12),
                const Text('Bugünün Akşam Menüsü', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(dn.isEmpty ? 'Henüz girilmedi' : dn.map((x) => '• $x').join('\n')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
