import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

class ProfileScreen extends StatefulWidget {
  final SalyaApiClient api;
  const ProfileScreen({super.key, required this.api});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Map<String, dynamic>? _data;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final uname = (widget.api.currentUser?['username'] as String?) ?? '';
      if (uname.isNotEmpty) {
        final res = await widget.api.get('/api/v1/profiles/$uname');
        setState(() => _data = res);
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = (_data?['user'] as Map?) ?? widget.api.currentUser ?? {};
    final posts = (_data?['posts'] as List?) ?? [];
    final listings = (_data?['listings'] as List?) ?? [];
    final events = (_data?['events'] as List?) ?? [];

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(title: Text('@${user['username'] ?? 'profil'}')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: SalyaCard(
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 28,
                            child: Text(
                              ((user['username'] as String?) ?? 'K')[0].toUpperCase(),
                              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((user['display_name'] as String?) ?? '', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                                Text((user['dorm_name'] as String?) ?? 'Ahmet Bican Erkek KYK',
                                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
                                if ((user['bio'] as String?)?.isNotEmpty == true) ...[
                                  const SizedBox(height: 6),
                                  Text(user['bio'] as String, style: const TextStyle(fontSize: 13)),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const TabBar(
                    tabs: [
                      Tab(text: 'Postlar'),
                      Tab(text: 'İlanlar'),
                      Tab(text: 'Gel'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _simpleList(posts, (e) => (e['caption'] as String?) ?? 'Fotoğraflı Post', (e) => 'Durum: ${e['moderation_status']}'),
                        _simpleList(listings, (e) => '${e['title']} • ${e['price_try']} ₺', (e) => '${e['category']} • ${e['status']}'),
                        _simpleList(events, (e) => e['title'] as String, (e) => '${e['category']} • ${e['location_text']}'),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _simpleList(List<dynamic> list, String Function(Map) title, String Function(Map) sub) {
    if (list.isEmpty) {
      return const SalyaEmptyState(icon: Icons.inbox_outlined, title: 'İçerik yok', subtitle: 'Henüz paylaşım bulunmuyor.');
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: list.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) {
          final m = list[i] as Map;
          return SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title(m), style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(sub(m), style: const TextStyle(fontSize: 12, color: Colors.grey)),
              ],
            ),
          );
        },
      ),
    );
  }
}
