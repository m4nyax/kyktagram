import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'profile_screen.dart';

/// P1.4: KYK Günün Menüsü + En Üstte Genel Ortalama Puan + 1-5 Yıldız Oylama + Yorum Sistemi
class MenuScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const MenuScreen({super.key, required this.api, this.realtime});

  @override
  State<MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends State<MenuScreen> {
  Map<String, dynamic>? _menu;
  bool _loading = true;
  final _commentCtrl = TextEditingController();
  bool _sendingComment = false;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'MENU_UPDATED') _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/menu/today');
      if (mounted) setState(() => _menu = res);
    } catch (e) {
      if (!silent && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _rate(int stars) async {
    final date = _menu?['menuDate'] as String?;
    if (date == null) return;
    try {
      final res = await widget.api.post('/api/v1/menu/$date/rate', {'rating': stars});
      if (mounted) {
        setState(() {
          _menu?['myRating'] = res['myRating'];
          _menu?['avgRating'] = res['avgRating'];
          _menu?['ratingCount'] = res['ratingCount'];
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Günün menüsüne $stars yıldız verdin!')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _sendComment() async {
    final date = _menu?['menuDate'] as String?;
    final body = _commentCtrl.text.trim();
    if (date == null || body.isEmpty) return;
    setState(() => _sendingComment = true);
    try {
      final res = await widget.api.post('/api/v1/menu/$date/comments', {'body': body});
      _commentCtrl.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res['quarantined'] == true ? 'Yorum incelemeye alındı.' : 'Menü yorumun yayınlandı!')),
        );
      }
      _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _sendingComment = false);
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _commentCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final avg = (_menu?['avgRating'] as num?)?.toDouble() ?? 0.0;
    final count = (_menu?['ratingCount'] as num?)?.toInt() ?? 0;
    final myRating = (_menu?['myRating'] as num?)?.toInt() ?? 0;
    final breakfast = (_menu?['breakfast'] as List?) ?? [];
    final dinner = (_menu?['dinner'] as List?) ?? [];
    final comments = (_menu?['comments'] as List?) ?? [];

    return Scaffold(
      appBar: AppBar(title: const Text('KYK Günün Menüsü')),
      body: RefreshIndicator(
        onRefresh: () => _load(),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  // EN ÜSTTE: Günün Genel Ortalama Puanı ve Oylama Kartı
                  SalyaCard(
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((_menu?['dormName'] as String?) ?? 'Ahmet Bican Erkek KYK', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                                Text('Tarih: ${_menu?['menuDate'] ?? ''}', style: TextStyle(fontSize: 12, color: cs.onSurface.withOpacity(0.6))),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.star, size: 22),
                                    const SizedBox(width: 4),
                                    Text(
                                      count > 0 ? avg.toStringAsFixed(1) : '-',
                                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
                                    ),
                                    const Text(' / 5', style: TextStyle(fontSize: 12)),
                                  ],
                                ),
                                Text('$count öğrenci oyladı', style: TextStyle(fontSize: 11, color: cs.onSurface.withOpacity(0.6))),
                              ],
                            ),
                          ],
                        ),
                        const Divider(height: 20),
                        Text(
                          myRating > 0 ? 'Senin puanın: $myRating yıldız (dokunarak güncelleyebilirsin)' : 'Bugünün menüsünü puanla (1–5 yıldız):',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        SalyaStarBar(rating: myRating, onSelect: _rate, size: 32),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('SABAH KAHVALTISI', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.6)),
                        const SizedBox(height: 8),
                        if (breakfast.isEmpty)
                          const Text('Henüz girilmedi.')
                        else
                          ...breakfast.map((item) => Padding(
                                padding: const EdgeInsets.symmetric(vertical: 3),
                                child: Text('• $item', style: const TextStyle(fontSize: 14)),
                              )),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('AKŞAM YEMEĞİ', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.6)),
                        const SizedBox(height: 8),
                        if (dinner.isEmpty)
                          const Text('Henüz girilmedi.')
                        else
                          ...dinner.map((item) => Padding(
                                padding: const EdgeInsets.symmetric(vertical: 3),
                                child: Text('• $item', style: const TextStyle(fontSize: 14)),
                              )),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text('Günün Menüsü Yorumları', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _commentCtrl,
                          decoration: const InputDecoration(hintText: 'Bugünkü yemekler nasıldı?'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SalyaButton(label: 'Yaz', loading: _sendingComment, onPressed: _sendComment),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (comments.isEmpty)
                    Text('Henüz yorum yapılmadı.', style: TextStyle(color: cs.onSurface.withOpacity(0.6)))
                  else
                    ...comments.map((raw) {
                      final c = raw as Map<String, dynamic>;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SalyaCard(
                          padding: const EdgeInsets.all(10),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ProfileScreen(
                                api: widget.api,
                                realtime: widget.realtime,
                                userIdOrUsername: (c['user_id'] as String?) ?? (c['username'] as String),
                              ),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SalyaAvatar(
                                imageUrl: widget.api.resolveMediaUrl(c['avatar_url'] as String?),
                                fallbackText: (c['username'] as String?) ?? '?',
                                radius: 16,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('@${c['username']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                                    const SizedBox(height: 2),
                                    Text((c['body'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                ],
              ),
      ),
    );
  }
}
