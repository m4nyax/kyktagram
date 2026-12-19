import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'dm_chat_screen.dart';
import 'profile_screen.dart';

/// P0.5: Arama ekranı — çıkan tüm profiller tıklanabilir ve doğru user_id ile ProfileScreen açar
class SearchScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const SearchScreen({super.key, required this.api, this.realtime});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _ctrl = TextEditingController();
  List<dynamic> _users = [];
  List<dynamic> _posts = [];
  bool _loading = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search(String q) async {
    if (q.trim().length < 2) {
      setState(() {
        _users = [];
        _posts = [];
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/search', {'q': q.trim()});
      if (mounted) {
        setState(() {
          _users = (res['users'] as List?) ?? [];
          _posts = (res['posts'] as List?) ?? [];
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _ctrl,
          autofocus: true,
          onChanged: _search,
          decoration: const InputDecoration(hintText: 'Kullanıcı adı veya #etiket ara...', border: InputBorder.none),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (_users.isNotEmpty) ...[
                  const Text('Öğrenciler', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  ..._users.map((raw) {
                    final u = raw as Map<String, dynamic>;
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
                              userIdOrUsername: (u['id'] as String?) ?? (u['username'] as String),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            SalyaAvatar(
                              imageUrl: widget.api.resolveMediaUrl(u['avatar_url'] as String?),
                              fallbackText: (u['username'] as String?) ?? '?',
                              radius: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((u['display_name'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w800)),
                                  Text('@${u['username']}', style: const TextStyle(fontSize: 12)),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
                if (_posts.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text('Gönderiler', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  ..._posts.map((raw) {
                    final p = raw as Map<String, dynamic>;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SalyaCard(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ProfileScreen(
                              api: widget.api,
                              realtime: widget.realtime,
                              userIdOrUsername: (p['user_id'] as String?) ?? (p['username'] as String),
                            ),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('@${p['username']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                            const SizedBox(height: 4),
                            Text((p['caption'] as String?) ?? ''),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
                if (_users.isEmpty && _posts.isEmpty)
                  const SalyaEmptyState(icon: Icons.search, title: 'Arama Yap', subtitle: 'En az 2 karakter yazarak öğrenci veya gönderi ara.'),
              ],
            ),
    );
  }
}

/// P0.8 + P0.9: Anlık güncellenen Bildirimler ekranı
class NotificationsScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const NotificationsScreen({super.key, required this.api, this.realtime});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<dynamic> _items = [];
  bool _loading = true;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'NOTIFICATION_NEW') _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/notifications');
      final list = (res['items'] as List?) ?? [];
      if (mounted) setState(() => _items = list);
      // Bildirimler açıldığında okunmamış rozeti otomatik sıfırla
      widget.api.post('/api/v1/notifications/read-all', {}).catchError((_) => <String, dynamic>{});
    } finally {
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bildirimler'),
        actions: [
          TextButton(
            onPressed: () async {
              await widget.api.post('/api/v1/notifications/read-all');
              _load(silent: true);
            },
            child: const Text('Tümünü Oku'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _items.isEmpty
                ? const SalyaEmptyState(icon: Icons.notifications_none, title: 'Bildirim yok', subtitle: 'Yeni beğeni, yorum, ilan onayı veya duyurular burada görünür.')
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: _items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final n = _items[i] as Map<String, dynamic>;
                      return SalyaCard(
                        child: Row(
                          children: [
                            Icon(n['isRead'] == true ? Icons.notifications_none : Icons.notifications_active),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((n['title'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w800)),
                                  Text((n['body'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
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

/// P0.6: DM Sohbet Listesi — Tıklayınca anlık DmChatScreen açar
class DmThreadsScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const DmThreadsScreen({super.key, required this.api, this.realtime});

  @override
  State<DmThreadsScreen> createState() => _DmThreadsScreenState();
}

class _DmThreadsScreenState extends State<DmThreadsScreen> {
  List<dynamic> _threads = [];
  bool _loading = true;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'DM_NEW') _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/dm/threads');
      if (mounted) setState(() => _threads = (res['items'] as List?) ?? []);
    } finally {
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
    return Scaffold(
      appBar: AppBar(title: const Text('Mesajlar (DM)')),
      body: RefreshIndicator(
        onRefresh: () => _load(),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _threads.isEmpty
                ? const SalyaEmptyState(
                    icon: Icons.chat_bubble_outline,
                    title: 'Henüz sohbet yok',
                    subtitle: 'Herhangi bir öğrencinin profiline girip "Mesaj Gönder" diyerek sohbet başlatabilirsin.',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: _threads.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final t = _threads[i] as Map<String, dynamic>;
                      final unread = (t['unread_count'] as num?)?.toInt() ?? 0;
                      return SalyaCard(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DmChatScreen(
                              api: widget.api,
                              realtime: widget.realtime,
                              threadId: t['id'] as String,
                              peerId: t['peer_id'] as String,
                              peerUsername: (t['peer_username'] as String?) ?? '',
                              peerDisplayName: t['peer_display_name'] as String?,
                              peerAvatarUrl: t['peer_avatar_url'] as String?,
                            ),
                          ),
                        ).then((_) => _load(silent: true)),
                        child: Row(
                          children: [
                            SalyaAvatar(
                              imageUrl: widget.api.resolveMediaUrl(t['peer_avatar_url'] as String?),
                              fallbackText: (t['peer_username'] as String?) ?? '?',
                              radius: 22,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('@${t['peer_username']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                  Text(
                                    (t['last_message'] as String?) ?? 'Sohbeti aç',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                            if (unread > 0) SalyaBadge('$unread yeni'),
                          ],
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}

class SavedScreen extends StatefulWidget {
  final SalyaApiClient api;
  const SavedScreen({super.key, required this.api});

  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  List<dynamic> _posts = [];
  List<dynamic> _listings = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await widget.api.get('/api/v1/users/me/saved');
      if (mounted) {
        setState(() {
          _posts = (res['posts'] as List?) ?? [];
          _listings = (res['listings'] as List?) ?? [];
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Kaydedilenler'),
          bottom: TabBar(tabs: [Tab(text: 'Postlar (${_posts.length})'), Tab(text: 'İlanlar (${_listings.length})')]),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  _posts.isEmpty
                      ? const SalyaEmptyState(icon: Icons.bookmark_border, title: 'Kayıtlı post yok', subtitle: 'Beğendiğin gönderileri kaydedebilirsin.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _posts.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final p = _posts[i] as Map<String, dynamic>;
                            return SalyaCard(child: Text('@${p['username']}: ${p['caption'] ?? ''}'));
                          },
                        ),
                  _listings.isEmpty
                      ? const SalyaEmptyState(icon: Icons.storefront_outlined, title: 'Kayıtlı ilan yok', subtitle: 'İlgilendiğin ilanları kaydedebilirsin.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _listings.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final l = _listings[i] as Map<String, dynamic>;
                            return SalyaCard(child: Text('${l['title']} — ${l['price_try']} TL'));
                          },
                        ),
                ],
              ),
      ),
    );
  }
}
