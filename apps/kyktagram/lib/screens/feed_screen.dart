import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'extras_screens.dart';

class FeedScreen extends StatefulWidget {
  final SalyaApiClient api;
  const FeedScreen({super.key, required this.api});

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  List<dynamic> _posts = [];
  List<dynamic> _stories = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final pRes = await widget.api.get('/api/v1/posts');
      final sRes = await widget.api.get('/api/v1/stories');
      setState(() {
        _posts = (pRes['items'] as List?) ?? [];
        _stories = (sRes['items'] as List?) ?? [];
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openCreateMenu() {
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Oluştur', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Post'),
                subtitle: const Text('Günde en fazla 1 post • En fazla 3 fotoğraf (video yok)'),
                onTap: () async {
                  Navigator.pop(context);
                  final ok = await Navigator.push(context, MaterialPageRoute(builder: (_) => CreatePostScreen(api: widget.api)));
                  if (ok == true) _load();
                },
              ),
              ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: const Text('İlan'),
                subtitle: const Text('Yurt içi ikinci el satış ilanı oluştur'),
                onTap: () async {
                  Navigator.pop(context);
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => CreateListingScreen(api: widget.api)));
                },
              ),
              ListTile(
                leading: const Icon(Icons.groups_outlined),
                title: const Text('Gel'),
                subtitle: const Text('Halı saha, okey, kahve veya ders ekibi kur'),
                onTap: () async {
                  Navigator.pop(context);
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => CreateGelScreen(api: widget.api)));
                },
              ),
              ListTile(
                leading: const Icon(Icons.history_toggle_off),
                title: const Text('24 Saatlik Hikaye'),
                subtitle: const Text('Sadece fotoğraf • 24 saat sonra otomatik silinir'),
                onTap: () async {
                  Navigator.pop(context);
                  final ok = await Navigator.push(context, MaterialPageRoute(builder: (_) => CreateStoryScreen(api: widget.api)));
                  if (ok == true) _load();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleLike(Map<String, dynamic> post) async {
    try {
      final res = await widget.api.post('/api/v1/posts/${post['id']}/like');
      setState(() {
        post['liked_by_me'] = res['liked'];
        post['likes_count'] = res['likesCount'];
      });
    } catch (_) {}
  }

  Future<void> _toggleSave(Map<String, dynamic> post) async {
    try {
      final res = await widget.api.post('/api/v1/posts/${post['id']}/save');
      setState(() => post['saved_by_me'] = res['saved']);
    } catch (_) {}
  }

  Future<void> _reportPost(String postId) async {
    await widget.api.post('/api/v1/reports', {
      'entityType': 'POST',
      'entityId': postId,
      'reason': 'Uygunsuz içerik veya reklam',
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Şikayet PanelTagram moderasyonuna iletildi.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.add_box_outlined, size: 26), tooltip: 'Oluştur', onPressed: _openCreateMenu),
        title: const Text('KYKTagram'),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SearchScreen(api: widget.api))),
          ),
          IconButton(
            icon: const Icon(Icons.chat_bubble_outline),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DmThreadsScreen(api: widget.api))),
          ),
          IconButton(
            icon: const Icon(Icons.favorite_border),
            tooltip: 'Bildirimler',
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NotificationsScreen(api: widget.api))),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  if (_stories.isNotEmpty)
                    SizedBox(
                      height: 98,
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        scrollDirection: Axis.horizontal,
                        itemCount: _stories.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 12),
                        itemBuilder: (_, i) {
                          final s = _stories[i] as Map<String, dynamic>;
                          return Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
                                ),
                                child: CircleAvatar(
                                  radius: 26,
                                  backgroundImage: NetworkImage(widget.api.resolveMediaUrl(s['url'] as String?)),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text('@${s['username']}', style: const TextStyle(fontSize: 11)),
                            ],
                          );
                        },
                      ),
                    ),
                  if (_posts.isEmpty)
                    const SalyaEmptyState(
                      icon: Icons.photo_camera_outlined,
                      title: 'Henüz gönderi yok',
                      subtitle: 'Sol üstteki + butonundan günün ilk postunu paylaşabilirsin.',
                    )
                  else
                    ..._posts.map((raw) {
                      final p = raw as Map<String, dynamic>;
                      final media = (p['media'] as List?) ?? [];
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: SalyaCard(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(radius: 16, child: Text((p['username'] as String)[0].toUpperCase())),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('@${p['username']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                        Text('${p['dorm_name'] ?? 'Ahmet Bican Erkek KYK'}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                                      ],
                                    ),
                                  ),
                                  PopupMenuButton<String>(
                                    onSelected: (v) async {
                                      if (v == 'report') await _reportPost(p['id'] as String);
                                      if (v == 'mute') {
                                        await widget.api.post('/api/v1/users/${p['user_id']}/mute');
                                        _load();
                                      }
                                      if (v == 'block') {
                                        await widget.api.post('/api/v1/users/${p['user_id']}/block');
                                        _load();
                                      }
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(value: 'report', child: Text('Şikayet Et')),
                                      PopupMenuItem(value: 'mute', child: Text('Kullanıcıyı Sustur')),
                                      PopupMenuItem(value: 'block', child: Text('Kullanıcıyı Engelle')),
                                    ],
                                  ),
                                ],
                              ),
                              if (media.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                GestureDetector(
                                  onDoubleTap: () => _toggleLike(p),
                                  child: SizedBox(
                                    height: 280,
                                    child: PageView.builder(
                                      itemCount: media.length,
                                      itemBuilder: (_, idx) => ClipRRect(
                                        borderRadius: BorderRadius.circular(10),
                                        child: Image.network(
                                          widget.api.resolveMediaUrl(media[idx]['url'] as String?),
                                          fit: BoxFit.cover,
                                          width: double.infinity,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              GestureDetector(
                                onDoubleTap: () => _toggleLike(p),
                                child: Text((p['caption'] as String?) ?? '', style: const TextStyle(fontSize: 14)),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  IconButton(
                                    icon: Icon(p['liked_by_me'] == true ? Icons.favorite : Icons.favorite_border),
                                    onPressed: () => _toggleLike(p),
                                  ),
                                  Text('${p['likes_count'] ?? 0}'),
                                  const SizedBox(width: 12),
                                  IconButton(
                                    icon: const Icon(Icons.mode_comment_outlined),
                                    onPressed: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(builder: (_) => CommentsScreen(api: widget.api, postId: p['id'] as String)),
                                    ),
                                  ),
                                  Text('${p['comments_count'] ?? 0}'),
                                  const Spacer(),
                                  IconButton(
                                    icon: Icon(p['saved_by_me'] == true ? Icons.bookmark : Icons.bookmark_border),
                                    onPressed: () => _toggleSave(p),
                                  ),
                                ],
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
