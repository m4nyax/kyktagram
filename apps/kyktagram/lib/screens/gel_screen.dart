import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'profile_screen.dart';

class GelScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const GelScreen({super.key, required this.api, this.realtime});

  @override
  State<GelScreen> createState() => _GelScreenState();
}

class _GelScreenState extends State<GelScreen> {
  List<dynamic> _events = [];
  bool _loading = true;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'GEL_UPDATED') _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/gel');
      if (mounted) setState(() => _events = (res['items'] as List?) ?? []);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createEventSheet() async {
    String cat = 'Halı Saha';
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final locCtrl = TextEditingController(text: 'Ahmet Bican KYK Bahçe');
    final countCtrl = TextEditingController(text: '4');

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Yeni Gel Etkinliği', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: cat,
                items: const ['Halı Saha', 'Okey / Masa Oyunu', 'Ders Çalışma', 'Koşu / Spor', 'Kahve / Sohbet', 'Diğer']
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setSt(() => cat = v ?? cat),
              ),
              const SizedBox(height: 8),
              TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Etkinlik Başlığı')),
              const SizedBox(height: 8),
              TextField(controller: locCtrl, decoration: const InputDecoration(labelText: 'Konum')),
              const SizedBox(height: 8),
              TextField(controller: countCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Aranan Kişi Sayısı')),
              const SizedBox(height: 8),
              TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Açıklama')),
              const SizedBox(height: 12),
              SalyaButton(
                label: 'Etkinliği Aç',
                onPressed: () async {
                  try {
                    await widget.api.post('/api/v1/gel', {
                      'category': cat,
                      'title': titleCtrl.text.trim(),
                      'description': descCtrl.text.trim(),
                      'locationText': locCtrl.text.trim(),
                      'neededCount': int.tryParse(countCtrl.text.trim()) ?? 4,
                      'eventTime': DateTime.now().add(const Duration(hours: 3)).toIso8601String(),
                    });
                    if (ctx.mounted) Navigator.pop(ctx);
                    _load();
                  } catch (e) {
                    if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Gel (Etkinlik & Ekip)')),
      floatingActionButton: FloatingActionButton(onPressed: _createEventSheet, child: const Icon(Icons.add)),
      body: RefreshIndicator(
        onRefresh: () => _load(),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _events.isEmpty
                ? const SalyaEmptyState(icon: Icons.groups_outlined, title: 'Aktif etkinlik yok', subtitle: 'Halı saha, okey veya ders ekibi kurmak için + butonuna bas.')
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 80),
                    itemCount: _events.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final ev = _events[i] as Map<String, dynamic>;
                      return SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                SalyaBadge((ev['category'] as String?) ?? 'Etkinlik'),
                                const Spacer(),
                                Text('${ev['approved_count'] ?? 0} / ${ev['needed_count'] ?? 0} kişi', style: const TextStyle(fontWeight: FontWeight.w800)),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text((ev['title'] as String?) ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                            if ((ev['description'] as String?)?.isNotEmpty == true) Text(ev['description'] as String),
                            const SizedBox(height: 4),
                            Text('Konum: ${ev['location_text'] ?? ''}', style: const TextStyle(fontSize: 12)),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                GestureDetector(
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => ProfileScreen(
                                        api: widget.api,
                                        realtime: widget.realtime,
                                        userIdOrUsername: (ev['creator_id'] as String?) ?? (ev['creator_username'] as String),
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      SalyaAvatar(
                                        imageUrl: widget.api.resolveMediaUrl(ev['creator_avatar_url'] as String?),
                                        fallbackText: (ev['creator_username'] as String?) ?? '?',
                                        radius: 14,
                                      ),
                                      const SizedBox(width: 6),
                                      Text('@${ev['creator_username']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                    ],
                                  ),
                                ),
                                const Spacer(),
                                SalyaButton(
                                  label: ev['status'] == 'FULL' ? 'Dolu' : 'Katıl',
                                  outlined: true,
                                  onPressed: ev['status'] == 'FULL'
                                      ? null
                                      : () async {
                                          try {
                                            await widget.api.post('/api/v1/gel/${ev['id']}/join');
                                            if (mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Katılım isteğin kurucuya iletildi!')));
                                            }
                                          } catch (e) {
                                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                          }
                                        },
                                ),
                              ],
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
