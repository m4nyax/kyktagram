import 'v5_admin_modules.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import '../services/update_dialog.dart';
import 'panel_super_admin.dart';
import 'panel_v23_screens.dart';
import 'panel_v24_screens.dart';
import 'panel_v28_shuttle_screen.dart';

class PanelLoginScreen extends StatefulWidget {
  final SalyaApiClient api;
  final VoidCallback onLoggedIn;

  const PanelLoginScreen({super.key, required this.api, required this.onLoggedIn});

  @override
  State<PanelLoginScreen> createState() => _PanelLoginScreenState();
}

class _PanelLoginScreenState extends State<PanelLoginScreen> {
  final _serverCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _serverCtrl.text = widget.api.baseUrl;
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_serverCtrl.text.trim().isNotEmpty) {
        await widget.api.setBaseUrl(_serverCtrl.text.trim());
      }
      final res = await widget.api.post('/api/v1/auth/login', {
        'identifier': _userCtrl.text.trim(),
        'password': _passCtrl.text,
        'deviceId': 'paneltagram-v2',
        'deviceName': 'PanelTagram Admin',
      });
      final user = res['user'] as Map<String, dynamic>;
      if (user['role'] != 'SUPER_ADMIN' && user['role'] != 'MODERATOR') {
        throw Exception('Bu hesap PanelTagram yönetici yetkisine sahip değil.');
      }
      await widget.api.saveSession(res['accessToken'] as String, user, refreshToken: res['refreshToken'] as String?);
      widget.onLoggedIn();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(22),
          children: [
            const SizedBox(height: 24),
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Image.asset('assets/logos/studio_logo.jpg', width: 72, height: 72, fit: BoxFit.cover),
              ),
            ),
            const SizedBox(height: 12),
            const Text('PanelTagram', textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
            const Text('KYKTagram Yönetim, Moderasyon & Sunucu Kontrolü v5.2.0', textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(child: TextField(controller: _serverCtrl, decoration: const InputDecoration(labelText: 'Sunucu Adresi (Otomatik Keşif)'))),
                const SizedBox(width: 6),
                IconButton.outlined(
                  tooltip: 'Güncel adresi otomatik bul',
                  icon: const Icon(Icons.sync),
                  onPressed: () async {
                    final found = await widget.api.discoverServerUrl(apply: true);
                    if (mounted && found != null) {
                      _serverCtrl.text = found;
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Canlı sunucu adresi otomatik güncellendi!')));
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(controller: _userCtrl, decoration: const InputDecoration(labelText: 'Yönetici Kullanıcı Adı')),
            const SizedBox(height: 12),
            TextField(controller: _passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Yönetici Şifresi')),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ],
            const SizedBox(height: 18),
            SalyaButton(label: 'Panele Gir', loading: _loading, onPressed: _login),
          ],
        ),
      ),
    );
  }
}

/// P0.1 + P1.1: Şikayetler (tam önizleme + aksiyonlar), İlan Onay Kuyruğu ve Karantina
class PanelModerationTab extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const PanelModerationTab({super.key, required this.api, this.realtime});

  @override
  State<PanelModerationTab> createState() => _PanelModerationTabState();
}

class _PanelModerationTabState extends State<PanelModerationTab> with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  List<dynamic> _reports = [];
  List<dynamic> _pendingListings = [];
  List<dynamic> _modQueue = [];
  List<dynamic> _pendingConfessions = [];
  bool _loading = true;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this);
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      final t = ev['type'];
      if (t == 'ADMIN_QUEUE_UPDATED' || t == 'ADMIN_REPORT_NEW' || t == 'ADMIN_REPORT_UPDATED' || t == 'ADMIN_LISTING_PENDING' || t == 'ADMIN_CONFESSION_PENDING') {
        _load(silent: true);
      }
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await Future.wait([
        widget.api.get('/api/v1/admin/reports'),
        widget.api.get('/api/v1/admin/listings/pending'),
        widget.api.get('/api/v1/admin/moderation'),
        widget.api.get('/api/v1/admin/confessions/pending'),
      ]);
      if (mounted) {
        setState(() {
          _reports = (res[0]['items'] as List?) ?? [];
          _pendingListings = (res[1]['items'] as List?) ?? [];
          _modQueue = (res[2]['items'] as List?) ?? [];
          _pendingConfessions = (res[3]['items'] as List?) ?? [];
        });
      }
    } catch (e) {
      if (!silent && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resolveReport(String reportId, String action) async {
    try {
      await widget.api.post('/api/v1/admin/reports/$reportId/resolve', {'action': action});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Şikayet işlendi ($action).')));
      _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _reviewListing(String listingId, String decision) async {
    String reason = '';
    if (decision == 'REJECT') {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('İlanı Reddet'),
          content: TextField(controller: ctrl, decoration: const InputDecoration(hintText: 'Red nedeni yazın...')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
            SalyaButton(label: 'Reddet', onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      );
      if (ok != true) return;
      reason = ctrl.text.trim();
    }
    try {
      await widget.api.post('/api/v1/admin/listings/$listingId/review', {'decision': decision, 'reason': reason});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(decision == 'APPROVE' ? 'İlan onaylandı ve yayınlandı!' : 'İlan reddedildi.')),
        );
      }
      _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _decideQueue(String queueId, String action) async {
    try {
      await widget.api.post('/api/v1/admin/moderation/$queueId/decide', {'action': action});
      _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _tabCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Moderasyon & Onay'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: () => _load())],
        bottom: TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          tabs: [
            Tab(text: 'Şikayet (${_reports.length})'),
            Tab(text: 'İlanlar (${_pendingListings.length})'),
            Tab(text: 'Karantina (${_modQueue.length})'),
            Tab(text: 'İtiraflar (${_pendingConfessions.length})'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabCtrl,
              children: [
                // 1. Zenginleştirilmiş Şikayetler
                RefreshIndicator(
                  onRefresh: () => _load(),
                  child: _reports.isEmpty
                      ? const SalyaEmptyState(icon: Icons.check_circle_outline, title: 'Açık şikayet yok', subtitle: 'Tüm kullanıcı şikayetleri çözüldü.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _reports.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final r = _reports[i] as Map<String, dynamic>;
                            final prev = (r['targetPreview'] as Map<String, dynamic>?) ?? {};
                            final urls = ((prev['mediaUrls'] as List?) ?? [])
                                .map((u) => widget.api.resolveMediaUrl(u.toString()))
                                .where((u) => u.isNotEmpty)
                                .toList();
                            return SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SalyaBadge(r['entity_type']?.toString() ?? 'POST'),
                                      const SizedBox(width: 8),
                                      Expanded(child: Text('Şikayet eden: @${r['reporter_username']}', style: const TextStyle(fontSize: 12))),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text('Neden: ${r['reason']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                  const Divider(height: 16),
                                  Text((prev['title'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                  const SizedBox(height: 4),
                                  Text((prev['text'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
                                  if (urls.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    GestureDetector(
                                      onTap: () => SalyaPhotoLightbox.open(context, imageUrls: urls, caption: prev['text'] as String?),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(10),
                                        child: Image.network(urls.first, height: 150, width: double.infinity, fit: BoxFit.cover),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      SalyaButton(label: 'Onayla (Kalsın)', outlined: true, onPressed: () => _resolveReport(r['id'] as String, 'DISMISS')),
                                      SalyaButton(label: 'Sil', outlined: true, onPressed: () => _resolveReport(r['id'] as String, 'DELETE_CONTENT')),
                                      SalyaButton(label: 'Sil & Uyar', outlined: true, onPressed: () => _resolveReport(r['id'] as String, 'WARN_AUTHOR')),
                                      SalyaButton(label: 'Banla', onPressed: () => _resolveReport(r['id'] as String, 'BAN_AUTHOR')),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),

                // 2. İlan Onay Kuyruğu
                RefreshIndicator(
                  onRefresh: () => _load(),
                  child: _pendingListings.isEmpty
                      ? const SalyaEmptyState(icon: Icons.storefront_outlined, title: 'Onay bekleyen ilan yok', subtitle: 'Yeni öğrenci ilanları buraya düşer.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _pendingListings.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final l = _pendingListings[i] as Map<String, dynamic>;
                            final urls = ((l['media'] as List?) ?? [])
                                .map((m) => widget.api.resolveMediaUrl(m['url'] as String?))
                                .where((u) => u.isNotEmpty)
                                .toList();
                            return SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SalyaBadge('${l['category']}'),
                                      const Spacer(),
                                      Text('${l['price_try']} TL', style: const TextStyle(fontWeight: FontWeight.w900)),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text('${l['title']} (@${l['username']})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                  const SizedBox(height: 4),
                                  Text((l['description'] as String?) ?? ''),
                                  if (urls.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    GestureDetector(
                                      onTap: () => SalyaPhotoLightbox.open(context, imageUrls: urls, caption: l['title'] as String?),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(10),
                                        child: Image.network(urls.first, height: 150, width: double.infinity, fit: BoxFit.cover),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(child: SalyaButton(label: 'Onayla & Yayınla', onPressed: () => _reviewListing(l['id'] as String, 'APPROVE'))),
                                      const SizedBox(width: 8),
                                      Expanded(child: SalyaButton(label: 'Reddet', outlined: true, onPressed: () => _reviewListing(l['id'] as String, 'REJECT'))),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),

                // 3. Otomatik Karantina
                RefreshIndicator(
                  onRefresh: () => _load(),
                  child: _modQueue.isEmpty
                      ? const SalyaEmptyState(icon: Icons.verified_user_outlined, title: 'Karantina boş', subtitle: 'Filtreye takılan içerik yok.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _modQueue.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final q = _modQueue[i] as Map<String, dynamic>;
                            return SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${q['entity_type']} · @${q['username']} (${q['reason']})', style: const TextStyle(fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 4),
                                  Text(q['snapshot']?.toString() ?? '', style: const TextStyle(fontSize: 12)),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    children: [
                                      SalyaButton(label: 'Onayla', outlined: true, onPressed: () => _decideQueue(q['id'] as String, 'APPROVE')),
                                      SalyaButton(label: 'Reddet', outlined: true, onPressed: () => _decideQueue(q['id'] as String, 'REJECT')),
                                      SalyaButton(label: 'Uyar', outlined: true, onPressed: () => _decideQueue(q['id'] as String, 'REJECT_AND_WARN')),
                                      SalyaButton(label: 'Banla', onPressed: () => _decideQueue(q['id'] as String, 'REJECT_AND_BAN')),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
                // 4. V2.1 Panel Onaylı İtiraf / Öneri Kuyruğu (Gerçek yazar sadece admine görünür)
                RefreshIndicator(
                  onRefresh: () => _load(),
                  child: _pendingConfessions.isEmpty
                      ? const SalyaEmptyState(icon: Icons.masks_outlined, title: 'Bekleyen itiraf yok', subtitle: 'Onay bekleyen anonim paylaşım bulunmuyor.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _pendingConfessions.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final c = _pendingConfessions[i] as Map<String, dynamic>;
                            return SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SalyaBadge('Anonim #${c['anon_number']}', inverted: true),
                                      const SizedBox(width: 6),
                                      SalyaBadge((c['category'] as String?) ?? 'İtiraf'),
                                      const Spacer(),
                                      Text('Yazar: @${c['username']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text((c['body'] as String?) ?? '', style: const TextStyle(fontSize: 14)),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: SalyaButton(
                                          label: 'Onayla (Anonim Yayınla)',
                                          onPressed: () async {
                                            await widget.api.post('/api/v1/admin/confessions/${c['id']}/review', {'decision': 'APPROVE'});
                                            _load(silent: true);
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SalyaButton(
                                        label: 'Reddet',
                                        outlined: true,
                                        onPressed: () async {
                                          await widget.api.post('/api/v1/admin/confessions/${c['id']}/review', {'decision': 'REJECT', 'reason': 'Kurallara uygun değil'});
                                          _load(silent: true);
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
              ],
            ),
    );
  }
}

class PanelUsersTab extends StatefulWidget {
  final SalyaApiClient api;
  const PanelUsersTab({super.key, required this.api});

  @override
  State<PanelUsersTab> createState() => _PanelUsersTabState();
}

class _PanelUsersTabState extends State<PanelUsersTab> {
  final _searchCtrl = TextEditingController();
  List<dynamic> _users = [];
  bool _loading = true;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load([String q = '']) async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/admin/users', q.isNotEmpty ? {'q': q} : null);
      if (mounted) setState(() => _users = (res['items'] as List?) ?? []);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Üyeler yüklenemedi: $e')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Üyeler (Gizli İletişim Panelde)')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _searchCtrl,
              onSubmitted: _load,
              decoration: InputDecoration(
                hintText: 'Kullanıcı adı, e-posta veya telefon ara...',
                suffixIcon: IconButton(icon: const Icon(Icons.search), onPressed: () => _load(_searchCtrl.text.trim())),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    itemCount: _users.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final u = _users[i] as Map<String, dynamic>;
                      final banned = u['status'] == 'BANNED';
                      return SalyaCard(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PanelUser360Screen(api: widget.api, userId: u['id'].toString()),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(child: Text('@${u['username']} (${u['display_name']})', style: const TextStyle(fontWeight: FontWeight.w800))),
                                SalyaBadge(banned ? 'BANLI' : '${u['role']}'),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text('Tel: ${u['phone_e164']} · E-posta: ${u['email']}', style: const TextStyle(fontSize: 12)),
                            Text('Uyarı: ${u['warning_count'] ?? 0}', style: const TextStyle(fontSize: 12)),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              children: [
                                if (!banned)
                                  SalyaButton(
                                    label: 'Banla',
                                    outlined: true,
                                    onPressed: () async {
                                      await widget.api.post('/api/v1/admin/users/${u['id']}/ban', {'reason': 'PanelTagram yöneticisi tarafından yasaklandı'});
                                      _load(_searchCtrl.text.trim());
                                    },
                                  )
                                else
                                  SalyaButton(
                                    label: 'Banı Kaldır',
                                    outlined: true,
                                    onPressed: () async {
                                      await widget.api.post('/api/v1/admin/users/${u['id']}/unban');
                                      _load(_searchCtrl.text.trim());
                                    },
                                  ),
                                SalyaButton(
                                  label: 'Geçici Kod Üret',
                                  outlined: true,
                                  onPressed: () async {
                                    final res = await widget.api.post('/api/v1/admin/users/${u['id']}/temp-login-code');
                                    if (context.mounted) {
                                      showDialog(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: Text('@${u['username']} Geçici Kod'),
                                          content: SelectableText('Kod: ${res['tempLoginCode']}\n(15 dk geçerli)'),
                                          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tamam'))],
                                        ),
                                      );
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
        ],
      ),
    );
  }
}

class PanelCampusTab extends StatefulWidget {
  final SalyaApiClient api;
  const PanelCampusTab({super.key, required this.api});

  @override
  State<PanelCampusTab> createState() => _PanelCampusTabState();
}

class _PanelCampusTabState extends State<PanelCampusTab> {
  final _bTitleCtrl = TextEditingController();
  final _bBodyCtrl = TextEditingController();
  final _annTitleCtrl = TextEditingController();
  final _annBodyCtrl = TextEditingController();
  final _pollQCtrl = TextEditingController();
  final _pollOptsCtrl = TextEditingController(text: '20:00\n21:00\n22:00');
  final _breakfastCtrl = TextEditingController();
  final _dinnerCtrl = TextEditingController();
  Map<String, dynamic>? _menuStats;

  String get _todayKey {
    final tr = DateTime.now().toUtc().add(const Duration(hours: 3));
    return '${tr.year}-${tr.month.toString().padLeft(2, '0')}-${tr.day.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    _loadMenuStats();
  }

  @override
  void dispose() {
    _bTitleCtrl.dispose();
    _bBodyCtrl.dispose();
    _annTitleCtrl.dispose();
    _annBodyCtrl.dispose();
    _pollQCtrl.dispose();
    _pollOptsCtrl.dispose();
    _breakfastCtrl.dispose();
    _dinnerCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMenuStats() async {
    try {
      final res = await widget.api.get('/api/v1/admin/menu/$_todayKey/stats');
      if (mounted) setState(() => _menuStats = res);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final comments = (_menuStats?['comments'] as List?) ?? [];
    return Scaffold(
      appBar: AppBar(title: const Text('Yurt, Menü & Bildirimler')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
                SalyaCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('v5.0 Yönetim Merkezi', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)), const SizedBox(height: 8), V5QuickToolsBar(api: widget.api, showTeamDirectory: true)])),
                const SizedBox(height: 12),
          // Toplu Bildirim (Telemetrili)
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Anlık Toplu Bildirim Gönder', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                TextField(controller: _bTitleCtrl, decoration: const InputDecoration(labelText: 'Bildirim Başlığı')),
                const SizedBox(height: 8),
                TextField(controller: _bBodyCtrl, decoration: const InputDecoration(labelText: 'Bildirim Metni')),
                const SizedBox(height: 10),
                SalyaButton(
                  label: 'Tüm Öğrencilere Gönder',
                  onPressed: () async {
                    try {
                      final res = await widget.api.post('/api/v1/admin/notifications/broadcast', {
                        'targetType': 'ALL',
                        'title': _bTitleCtrl.text.trim(),
                        'body': _bBodyCtrl.text.trim(),
                      });
                      _bTitleCtrl.clear();
                      _bBodyCtrl.clear();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Gönderildi! Hedef: ${res['totalTargets']} · Canlı WS: ${res['wsDelivered']} · FCM: ${res['fcmDelivered']} · Tercih Kapalı: ${res['skippedByPrefs']}',
                            ),
                          ),
                        );
                      }
                    } catch (e) {
                      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // V3.3 Sabitlenmiş Duyuru
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Sabitlenmiş Yurt Duyurusu (V3)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                TextField(controller: _annTitleCtrl, decoration: const InputDecoration(labelText: 'Duyuru Başlığı')),
                const SizedBox(height: 8),
                TextField(controller: _annBodyCtrl, decoration: const InputDecoration(labelText: 'Duyuru İçeriği')),
                const SizedBox(height: 10),
                SalyaButton(
                  label: 'Duyuruyu Sabitle',
                  outlined: true,
                  onPressed: () async {
                    await widget.api.post('/api/v1/admin/announcements', {
                      'title': _annTitleCtrl.text.trim(),
                      'body': _annBodyCtrl.text.trim(),
                      'priority': 'URGENT',
                      'isPinned': true,
                    });
                    _annTitleCtrl.clear();
                    _annBodyCtrl.clear();
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Duyuru sabitlendi!')));
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // V3.6 Hızlı Anket
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Hızlı Yurt Anketi Aç (V3)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                TextField(controller: _pollQCtrl, decoration: const InputDecoration(labelText: 'Anket Sorusu')),
                const SizedBox(height: 8),
                TextField(controller: _pollOptsCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Seçenekler (her satıra bir seçenek)')),
                const SizedBox(height: 10),
                SalyaButton(
                  label: 'Anketi Başlat',
                  outlined: true,
                  onPressed: () async {
                    final opts = _pollOptsCtrl.text.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
                    await widget.api.post('/api/v1/admin/polls', {'question': _pollQCtrl.text.trim(), 'options': opts});
                    _pollQCtrl.clear();
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Anket yayınlandı!')));
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Günün Menüsü Güncelle & İstatistik
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('KYK Menü ($_todayKey) · Ort: ${_menuStats?['avgRating'] ?? 0}/5 (${_menuStats?['ratingCount'] ?? 0} oy)', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                TextField(controller: _breakfastCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Kahvaltı (virgülle ayır)')),
                const SizedBox(height: 8),
                TextField(controller: _dinnerCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Akşam Yemeği (virgülle ayır)')),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SalyaButton(
                        label: 'Çanakkale Menüsünü Çek',
                        onPressed: () async {
                          try {
                            final res = await widget.api.post('/api/v1/admin/menu/sync', {'days': 2, 'force': true});
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('yurtmenu.net: ${res['statusText'] ?? 'Güncellendi'}')),
                              );
                            }
                            _loadMenuStats();
                          } catch (e) {
                            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    SalyaButton(
                      label: 'Toplu Yapıştır',
                      outlined: true,
                      onPressed: () async {
                        final bulkCtrl = TextEditingController();
                        await showDialog(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Toplu Aylık Menü'),
                            content: TextField(
                              controller: bulkCtrl,
                              maxLines: 6,
                              decoration: const InputDecoration(
                                hintText: '2026-12-20 | Yumurta, Peynir | Mercimek, Tavuk Pilav',
                              ),
                            ),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
                              SalyaButton(
                                label: 'Aktar',
                                onPressed: () async {
                                  try {
                                    final r = await widget.api.post('/api/v1/admin/menu/bulk', {'text': bulkCtrl.text});
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${r['importedCount']} gün menüsü aktarıldı!')));
                                    }
                                  } catch (e) {
                                    if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                                  }
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SalyaButton(
                  label: 'Elle Güncelle (Kilitle)',
                  outlined: true,
                  onPressed: () async {
                    await widget.api.put('/api/v1/admin/menu/$_todayKey', {
                      'breakfast': _breakfastCtrl.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
                      'dinner': _dinnerCtrl.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
                    });
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Günün menüsü güncellendi!')));
                  },
                ),
                if (comments.isNotEmpty) ...[
                  const Divider(height: 20),
                  const Text('Bugünkü Menü Yorumları', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  ...comments.map((raw) {
                    final c = raw as Map<String, dynamic>;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('@${c['username']}: ${c['body']}', style: const TextStyle(fontSize: 13)),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () async {
                          await widget.api.delete('/api/v1/admin/menu/comments/${c['id']}');
                          _loadMenuStats();
                        },
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PanelServerTab extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode themeMode;
  final Future<void> Function(ThemeMode) onThemeChanged;
  final VoidCallback onLoggedOut;

  const PanelServerTab({
    super.key,
    required this.api,
    required this.themeMode,
    required this.onThemeChanged,
    required this.onLoggedOut,
  });

  @override
  State<PanelServerTab> createState() => _PanelServerTabState();
}

class _PanelServerTabState extends State<PanelServerTab> {
  Map<String, dynamic>? _health;
  String? _error;
  bool _loading = true;
  final _minKykCtrl = TextEditingController(text: '1.0.0');

  @override
  void dispose() {
    _minKykCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.get('/api/v1/admin/server/health');
      if (mounted) {
        setState(() {
          _health = res;
          final s = res['settings'] as Map<String, dynamic>?;
          if (s?['min_required_version_kyktagram'] != null) {
            _minKykCtrl.text = s!['min_required_version_kyktagram'].toString();
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mem = (_health?['memory'] as Map?) ?? {};
    final st = (_health?['storage'] as Map?) ?? {};
    final bat = (_health?['battery'] as Map?) ?? {};
    final stats = (_health?['stats'] as Map?) ?? {};
    final settings = (_health?['settings'] as Map?) ?? {};
    final maint = settings['maintenance_mode'] == 'true';
    final reqApproval = settings['require_admin_approval_for_signup'] == 'true';
    final isSuperAdmin = widget.api.currentUser?['role'] == 'SUPER_ADMIN';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sunucu & OTA Kontrol'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                SalyaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Canlı Sunucu Durumu', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text('Veri alınamadı: $_error', style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                        ),
                      Text('Uptime: ${_health?['uptimeSeconds'] ?? 0} sn · CPU (1dk): ${_health?['cpuLoad1m'] ?? 0}'),
                      Text('Toplam Üye: ${stats['totalUsers'] ?? 0} · Çevrimiçi: ${stats['onlineUsers'] ?? 0} · Aktif Oturum: ${stats['activeSessions'] ?? 0}'),
                      Text('RAM: ${mem['processRssMb'] ?? 0} MB (Sistem: ${mem['systemUsedMb'] ?? 0}/${mem['systemTotalMb'] ?? 0} MB)'),
                      Text('Depolama: ${st['usedMb'] ?? 0} MB / ${st['quotaGb'] ?? 45} GB (%${st['usedPercent'] ?? 0})'),
                      Text('Pil: ${bat['available'] == true ? '%${bat['percentage']} · ${bat['temperatureC']}°C' : 'Bulut Sunucu (AC)'}'),
                      Text('FCM: ${stats['fcmConfigured'] == true ? 'Aktif' : 'WS + Yerel Bildirim Modu (0 TL)'}'),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SalyaCard(
                  child: Column(
                    children: [
                      if (isSuperAdmin) ...[
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Bakım Modu (Öğrencileri Duraklat)'),
                          value: maint,
                          onChanged: (v) async {
                            await widget.api.patch('/api/v1/admin/server/settings', {'maintenance_mode': v.toString()});
                            _load();
                          },
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Yeni Üye Yönetici Onayı Zorunlu'),
                          subtitle: const Text('Açıkken yeni kayıtlar PanelTagram onayına düşer'),
                          value: reqApproval,
                          onChanged: (v) async {
                            await widget.api.patch('/api/v1/admin/server/settings', {'require_admin_approval_for_signup': v.toString()});
                            _load();
                          },
                        ),
                      ],
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Koyu Volt Limon Tema'),
                        value: widget.themeMode == ThemeMode.dark,
                        onChanged: (v) => widget.onThemeChanged(v ? ThemeMode.dark : ThemeMode.light),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SalyaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (isSuperAdmin) ...[
                        const Text('GitHub OTA Zorunlu Sürüm Eşiği', style: TextStyle(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(child: TextField(controller: _minKykCtrl, decoration: const InputDecoration(labelText: 'Min KYKTagram Sürümü'))),
                            const SizedBox(width: 8),
                            SalyaButton(
                              label: 'Kaydet',
                              outlined: true,
                              onPressed: () async {
                                await widget.api.patch('/api/v1/admin/server/settings', {'min_required_version_kyktagram': _minKykCtrl.text.trim()});
                                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Zorunlu sürüm eşiği güncellendi.')));
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                      ],
                      SalyaButton(
                        label: 'PanelTagram Güncellemesini Kontrol Et',
                        outlined: true,
                        onPressed: () => showSalyaUpdateDialog(context, api: widget.api, currentVersion: kSalyaAppVersion, appKeyword: 'paneltagram'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SalyaButton(
                      label: 'Çamaşırhane & İdare',
                      icon: Icons.local_laundry_service_outlined,
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PanelLaundryMgmtScreen(api: widget.api))),
                    ),
                    SalyaButton(
                      label: 'Otobüs Saatleri Yönetimi',
                      icon: Icons.directions_bus_outlined,
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PanelShuttleMgmtScreen(api: widget.api))),
                    ),
                    SalyaButton(
                      label: 'Test Bildirimi Gönder',
                      icon: Icons.notifications_active_outlined,
                      outlined: true,
                      onPressed: () async {
                        try {
                          final res = await widget.api.post('/api/v1/admin/notifications/test-push', {
                            'title': 'PanelTagram Canlı Test Bildirimi',
                            'body': 'Anlık FCM ve WebSocket bildirim hattı doğrulandı.',
                          });
                          if (!context.mounted) return;
                          final targetUser = (res['targetUser'] as Map?) ?? {};
                          final target = targetUser['username'] ?? '-';
                          final wsOk = res['wsDelivered'] == true ? 'İletildi' : 'Çevrimdışı';
                          final fcmCfg = res['fcmConfigured'] == true ? 'Aktif' : 'Eksik (firebase-service-account.json yok)';
                          final tokCount = res['activeTokenCount'] ?? 0;
                          final fcmOk = res['fcmDelivered'] == true ? 'Başarılı' : 'Gönderilmedi';
                          final diag = res['diagnosis'] ?? '-';
                          await showDialog(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Canlı Bildirim Teşhis Sonucu'),
                              content: Text(
                                'Hedef hesap: @$target\n'
                                'Kayıtlı aktif cihaz / token: $tokCount\n'
                                'Canlı WebSocket teslimi: $wsOk\n'
                                'Firebase (FCM) sunucu durumu: $fcmCfg\n'
                                'FCM teslimi: $fcmOk\n\n'
                                'Teşhis: $diag',
                              ),
                              actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tamam'))],
                            ),
                          );
                        } catch (e) {
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Test bildirimi hatası: $e')));
                        }
                      },
                    ),
                    SalyaButton(
                      label: 'İstatistik & Grafikler',
                      icon: Icons.bar_chart,
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PanelAnalyticsScreen(api: widget.api))),
                    ),
                    SalyaButton(
                      label: 'Üye Onay Kuyruğu',
                      outlined: true,
                      icon: Icons.how_to_reg_outlined,
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PanelPendingSignupsScreen(api: widget.api))),
                    ),
                    SalyaButton(
                      label: 'Kelime Kara Listesi',
                      outlined: true,
                      icon: Icons.block_outlined,
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PanelBannedWordsScreen(api: widget.api))),
                    ),
                    if (isSuperAdmin) ...[
                      SalyaButton(
                        label: 'Yedeği Telegrama Gönder',
                        outlined: true,
                        icon: Icons.cloud_upload_outlined,
                        onPressed: () async {
                          final r = await widget.api.post('/api/v1/admin/server/backup-telegram');
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(r['sent'] == true ? 'SQLite yedek dosyası Telegrama gönderildi (${r['sizeKb']} KB)!' : 'Yedek alındı (${r['backupFile']}), Telegram: ${r['reason'] ?? 'gönderilemedi'}')),
                            );
                          }
                        },
                      ),
                      SalyaButton(
                        label: 'Canlı Loglar',
                        outlined: true,
                        onPressed: () async {
                          try {
                            final res = await widget.api.get('/api/v1/admin/server/logs');
                            final logs = (res['items'] as List?) ?? [];
                            if (!context.mounted) return;
                            await showDialog(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: Text('Son İstek & Hata Logları (${logs.length})'),
                                content: SizedBox(
                                  width: double.maxFinite,
                                  height: 320,
                                  child: logs.isEmpty
                                      ? const Center(child: Text('Kayıtlı hata/admin isteği yok.'))
                                      : ListView.builder(
                                          itemCount: logs.length,
                                          itemBuilder: (_, idx) {
                                            final lg = logs[idx] as Map<String, dynamic>;
                                            return Padding(
                                              padding: const EdgeInsets.only(bottom: 6),
                                              child: Text(
                                                '[${lg['statusCode']}] ${lg['method']} ${lg['url']}${(lg['message'] as String?)?.isNotEmpty == true ? ' — ${lg['message']}' : ''}',
                                                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                                              ),
                                            );
                                          },
                                        ),
                                ),
                                actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Kapat'))],
                              ),
                            );
                          } catch (e) {
                            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                          }
                        },
                      ),
                      SalyaButton(
                        label: 'SQLite Yedek Al',
                        outlined: true,
                        onPressed: () async {
                          await widget.api.post('/api/v1/admin/server/backup');
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Yedek alındı!')));
                        },
                      ),
                      SalyaButton(
                        label: 'TTL Temizlik',
                        outlined: true,
                        onPressed: () async {
                          await widget.api.post('/api/v1/admin/server/cleanup');
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Temizlik tamamlandı!')));
                        },
                      ),
                    ],
                    SalyaButton(
                      label: 'Telegram Özeti Gönder',
                      outlined: true,
                      onPressed: () async {
                        final r = await widget.api.post('/api/v1/admin/server/telegram-summary');
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(r['ok'] == true ? 'Telegram özeti gönderildi!' : 'Önce bota /adminbagla yazın.')),
                          );
                        }
                      },
                    ),
                    SalyaButton(
                      label: 'Çıkış Yap',
                      outlined: true,
                      onPressed: () async {
                        await widget.api.clearSession();
                        widget.onLoggedOut();
                      },
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}
