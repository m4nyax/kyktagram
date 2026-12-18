import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

/// V2.3: Yeni Üye Onay Kuyruğu (PanelTagram)
class PanelPendingSignupsScreen extends StatefulWidget {
  final SalyaApiClient api;

  const PanelPendingSignupsScreen({super.key, required this.api});

  @override
  State<PanelPendingSignupsScreen> createState() => _PanelPendingSignupsScreenState();
}

class _PanelPendingSignupsScreenState extends State<PanelPendingSignupsScreen> {
  List<dynamic> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/admin/users/pending-approval');
      if (mounted) setState(() => _items = (res['items'] as List?) ?? []);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _decide(String userId, String decision) async {
    try {
      await widget.api.post('/api/v1/admin/users/$userId/approve-signup', {'decision': decision});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(decision == 'APPROVE' ? 'Üyelik onaylandı!' : 'Üyelik reddedildi.')),
        );
      }
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Yeni Üye Onay Kuyruğu'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const SalyaEmptyState(
                  icon: Icons.verified_user_outlined,
                  title: 'Bekleyen üyelik yok',
                  subtitle: 'Yeni Üye Onayı Modu açıkken kayıt olan öğrenciler burada listelenir.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(14),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final u = _items[i] as Map<String, dynamic>;
                    return SalyaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text('${u['display_name']} (@${u['username']})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                              ),
                              if ((u['block_room'] as String?)?.isNotEmpty == true) SalyaBadge('Oda ${u['block_room']}'),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text('Tel: ${u['phone_e164'] ?? '-'} · E-posta: ${u['email'] ?? '-'}', style: const TextStyle(fontSize: 12)),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: SalyaButton(
                                  label: 'Onayla',
                                  onPressed: () => _decide(u['id'] as String, 'APPROVE'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: SalyaButton(
                                  label: 'Reddet',
                                  outlined: true,
                                  onPressed: () => _decide(u['id'] as String, 'REJECT'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}

/// V2.3: Canlı Kelime Kara Listesi Yönetimi (PanelTagram)
class PanelBannedWordsScreen extends StatefulWidget {
  final SalyaApiClient api;

  const PanelBannedWordsScreen({super.key, required this.api});

  @override
  State<PanelBannedWordsScreen> createState() => _PanelBannedWordsScreenState();
}

class _PanelBannedWordsScreenState extends State<PanelBannedWordsScreen> {
  List<dynamic> _words = [];
  bool _loading = true;
  final _wordCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/admin/moderation/banned-words');
      if (mounted) setState(() => _words = (res['items'] as List?) ?? []);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addWord() async {
    final w = _wordCtrl.text.trim();
    if (w.length < 2) return;
    try {
      await widget.api.post('/api/v1/admin/moderation/banned-words', {
        'word': w,
        'note': _noteCtrl.text.trim(),
      });
      _wordCtrl.clear();
      _noteCtrl.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Kelime canlı kara listeye eklendi!')));
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _deleteWord(String id) async {
    try {
      await widget.api.delete('/api/v1/admin/moderation/banned-words/$id');
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  void dispose() {
    _wordCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Canlı Kelime Kara Listesi')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: SalyaCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Yeni Yasaklı Kelime / İfade Ekle', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  TextField(controller: _wordCtrl, decoration: const InputDecoration(hintText: 'Yasaklanacak kelime (sunucuyu yeniden başlatmadan aktif olur)')),
                  const SizedBox(height: 8),
                  TextField(controller: _noteCtrl, decoration: const InputDecoration(hintText: 'Kısa not (isteğe bağlı)')),
                  const SizedBox(height: 10),
                  SalyaButton(label: 'Kara Listeye Ekle', onPressed: _addWord),
                ],
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _words.isEmpty
                    ? const SalyaEmptyState(icon: Icons.block_outlined, title: 'Özel kelime yok', subtitle: 'Standart küfür/reklam/link filtresine ek olarak buradan anlık kelime ekleyebilirsin.')
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
                        itemCount: _words.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final item = _words[i] as Map<String, dynamic>;
                          return SalyaCard(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text((item['word'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                      if ((item['note'] as String?)?.isNotEmpty == true)
                                        Text(item['note'] as String, style: const TextStyle(fontSize: 12)),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () => _deleteWord(item['id'] as String),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

/// V2.3: PanelTagram 7 Günlük İstatistikler & Menü Puan Grafikleri
class PanelAnalyticsScreen extends StatefulWidget {
  final SalyaApiClient api;

  const PanelAnalyticsScreen({super.key, required this.api});

  @override
  State<PanelAnalyticsScreen> createState() => _PanelAnalyticsScreenState();
}

class _PanelAnalyticsScreenState extends State<PanelAnalyticsScreen> {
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
      final res = await widget.api.get('/api/v1/admin/analytics');
      if (mounted) setState(() => _data = res);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final days = (_data?['days'] as List?) ?? [];
    final totals = (_data?['totals'] as Map<String, dynamic>?) ?? {};
    final topMenus = (_data?['topRatedMenus'] as List?) ?? [];

    final labels = days.map((d) {
      final s = (d['date'] as String?) ?? '';
      return s.length >= 10 ? s.substring(5) : s;
    }).toList();
    final postVals = days.map((d) => (d['newPosts'] as num?)?.toInt() ?? 0).toList();
    final userVals = days.map((d) => (d['newUsers'] as num?)?.toInt() ?? 0).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Yurt İstatistikleri & Grafikler'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                SalyaCard(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SalyaBadge('Üye: ${totals['totalUsers'] ?? 0}'),
                      SalyaBadge('Onay Bekleyen: ${totals['pendingSignups'] ?? 0}'),
                      SalyaBadge('Post: ${totals['totalPosts'] ?? 0}'),
                      SalyaBadge('İlan: ${totals['totalListings'] ?? 0}'),
                      SalyaBadge('Takas: ${totals['totalSwapListings'] ?? 0}'),
                      SalyaBadge('Kara Liste: ${totals['customBannedWords'] ?? 0}'),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SalyaMiniBarChart(title: 'Son 7 Gün — Yeni Gönderiler', labels: labels, values: postVals),
                const SizedBox(height: 12),
                SalyaMiniBarChart(title: 'Son 7 Gün — Yeni Üye Kayıtları', labels: labels, values: userVals),
                const SizedBox(height: 12),
                SalyaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('En Yüksek Puanlı Yemek Günleri', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 8),
                      if (topMenus.isEmpty)
                        const Text('Henüz oylanmış menü yok.')
                      else
                        ...topMenus.map((m) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  Text((m['menu_date'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                                  const Spacer(),
                                  SalyaBadge('★ ${m['avg_rating']} (${m['votes']} oy)'),
                                ],
                              ),
                            )),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
