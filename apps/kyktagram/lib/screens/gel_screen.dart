import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'extras_screens.dart';

class GelScreen extends StatefulWidget {
  final SalyaApiClient api;
  const GelScreen({super.key, required this.api});

  @override
  State<GelScreen> createState() => _GelScreenState();
}

class _GelScreenState extends State<GelScreen> {
  List<dynamic> _events = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/gel');
      setState(() => _events = (res['items'] as List?) ?? []);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _join(String id) async {
    try {
      await widget.api.post('/api/v1/gel/$id/join');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Katılım isteğin kurucuya gönderildi!')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Gel • Ekip Bul'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () async {
              final ok = await Navigator.push(context, MaterialPageRoute(builder: (_) => CreateGelScreen(api: widget.api)));
              if (ok == true) _load();
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _events.isEmpty
                ? const SalyaEmptyState(
                    icon: Icons.groups_outlined,
                    title: 'Aktif etkinlik yok',
                    subtitle: 'Halı saha, okey, kahve veya ders çalışmak için ilk ilanı aç!',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: _events.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final ev = _events[i] as Map<String, dynamic>;
                      return SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                SalyaBadge(ev['category'] as String),
                                Text('${ev['approved_count'] ?? 0} / ${ev['needed_count']} kişi',
                                    style: const TextStyle(fontWeight: FontWeight.w800)),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(ev['title'] as String, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            Text((ev['description'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
                            const SizedBox(height: 8),
                            Text('Konum: ${ev['location_text']}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                            Text('Kurucu: @${ev['creator_username']}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: SalyaButton(
                                label: ev['status'] == 'FULL' ? 'Kontenjan Dolu' : 'Katılım İsteği Gönder',
                                outlined: ev['status'] == 'FULL',
                                onPressed: ev['status'] == 'FULL' ? null : () => _join(ev['id'] as String),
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
