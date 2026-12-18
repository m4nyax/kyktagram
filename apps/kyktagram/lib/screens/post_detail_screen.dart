import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'profile_screen.dart';

/// P1.1: Profildeki veya bildirimdeki herhangi bir posta tıklandığında açılan tam Post Detay ekranı
class PostDetailScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;
  final String postId;

  const PostDetailScreen({
    super.key,
    required this.api,
    this.realtime,
    required this.postId,
  });

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  Map<String, dynamic>? _post;
  List<dynamic> _comments = [];
  bool _loading = true;
  bool _sending = false;
  final _commentCtrl = TextEditingController();
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'FEED_UPDATED') _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/posts/${widget.postId}');
      if (mounted) {
        setState(() {
          _post = res['post'] as Map<String, dynamic>?;
          _comments = (res['comments'] as List?) ?? [];
        });
      }
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleLike() async {
    if (_post == null) return;
    try {
      final res = await widget.api.post('/api/v1/posts/${widget.postId}/like');
      if (mounted) {
        setState(() {
          final liked = res['liked'] == true;
          _post!['liked_by_me'] = liked;
          final cur = (_post!['likes_count'] as num?)?.toInt() ?? 0;
          _post!['likes_count'] = liked ? cur + 1 : (cur > 0 ? cur - 1 : 0);
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _toggleSave() async {
    if (_post == null) return;
    try {
      final res = await widget.api.post('/api/v1/posts/${widget.postId}/save');
      if (mounted) {
        setState(() => _post!['saved_by_me'] = res['saved'] == true);
      }
    } catch (_) {}
  }

  Future<void> _sendComment() async {
    final text = _commentCtrl.text.trim();
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      final res = await widget.api.post('/api/v1/posts/${widget.postId}/comments', {'body': text});
      _commentCtrl.clear();
      if (mounted && res['quarantined'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Yorum incelemeye alındı.')));
      }
      await _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _sending = false);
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
    final p = _post;
    final media = (p?['media'] as List?) ?? [];
    final urls = media
        .map((m) => widget.api.resolveMediaUrl(m['url'] as String?))
        .where((u) => u.isNotEmpty)
        .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Gönderi Detayı')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : p == null
              ? const SalyaEmptyState(icon: Icons.broken_image_outlined, title: 'Gönderi bulunamadı', subtitle: 'Bu gönderi silinmiş veya kaldırılmış olabilir.')
              : Column(
                  children: [
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: () => _load(),
                        child: ListView(
                          padding: const EdgeInsets.all(14),
                          children: [
                            // Yazar Satırı
                            GestureDetector(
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
                              child: Row(
                                children: [
                                  SalyaAvatar(
                                    imageUrl: widget.api.resolveMediaUrl(p['avatar_url'] as String?),
                                    fallbackText: (p['username'] as String?) ?? '?',
                                    radius: 20,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text((p['display_name'] as String?) ?? '@${p['username']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                        Text('@${p['username']}', style: TextStyle(fontSize: 12, color: cs.onSurface.withOpacity(0.6))),
                                        if ((p['custom_badge'] as String?)?.isNotEmpty == true) Padding(padding: const EdgeInsets.only(top: 2), child: SalyaBadge(p['custom_badge'] as String, inverted: true)),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),

                            // Fotoğraf Galerisi (Büyütülebilir Lightbox)
                            if (urls.isNotEmpty) ...[
                              SizedBox(
                                height: 300,
                                child: PageView.builder(
                                  itemCount: urls.length,
                                  itemBuilder: (_, idx) => GestureDetector(
                                    onTap: () => SalyaPhotoLightbox.open(
                                      context,
                                      imageUrls: urls,
                                      initialIndex: idx,
                                      caption: p['caption'] as String?,
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: Image.network(
                                        urls[idx],
                                        width: double.infinity,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined, size: 42)),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (urls.length > 1)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text('${urls.length} fotoğraf · Yakınlaştırmak için dokun', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: cs.onSurface.withOpacity(0.6))),
                                ),
                              const SizedBox(height: 12),
                            ],

                            // Metin
                            if ((p['caption'] as String?)?.isNotEmpty == true)
                              Text(p['caption'] as String, style: const TextStyle(fontSize: 15)),
                            const SizedBox(height: 12),

                            // Beğeni & Kaydet Çubuğu
                            Row(
                              children: [
                                IconButton(
                                  icon: Icon(p['liked_by_me'] == true ? Icons.favorite : Icons.favorite_border),
                                  onPressed: _toggleLike,
                                ),
                                Text('${p['likes_count'] ?? 0} beğeni', style: const TextStyle(fontWeight: FontWeight.w700)),
                                const SizedBox(width: 16),
                                const Icon(Icons.chat_bubble_outline, size: 20),
                                const SizedBox(width: 6),
                                Text('${_comments.length} yorum', style: const TextStyle(fontWeight: FontWeight.w700)),
                                const Spacer(),
                                IconButton(
                                  icon: Icon(p['saved_by_me'] == true ? Icons.bookmark : Icons.bookmark_border),
                                  onPressed: _toggleSave,
                                ),
                              ],
                            ),
                            const Divider(height: 20),

                            // Yorumlar
                            const Text('Yorumlar', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 8),
                            if (_comments.isEmpty)
                              Text('İlk yorumu sen yaz.', style: TextStyle(color: cs.onSurface.withOpacity(0.6)))
                            else
                              ..._comments.map((raw) {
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
                                          radius: 15,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [Text('@${c['username']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)), if ((c['custom_badge'] as String?)?.isNotEmpty == true) SalyaBadge(c['custom_badge'] as String, inverted: true)]),
                                              const SizedBox(height: 2),
                                              Text((c['body'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
                                            ],
                                          ),
                                        ),
                                        if (c['user_id'] == widget.api.currentUser?['id'])
                                          IconButton(
                                            icon: const Icon(Icons.delete_outline, size: 18),
                                            tooltip: 'Yorumu Sil',
                                            onPressed: () async {
                                              final ok = await showDialog<bool>(
                                                context: context,
                                                builder: (ctx) => AlertDialog(
                                                  title: const Text('Yorumu Sil'),
                                                  content: const Text('Bu yorumu kalıcı olarak silmek istediğinize emin misiniz?'),
                                                  actions: [
                                                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
                                                    SalyaButton(label: 'Sil', onPressed: () => Navigator.pop(ctx, true)),
                                                  ],
                                                ),
                                              );
                                              if (ok != true) return;
                                              try {
                                                await widget.api.delete('/api/v1/comments/${c['id']}');
                                                if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Yorum silindi.')));
                                                _load(silent: true);
                                              } catch (e) {
                                                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                              }
                                            },
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                          ],
                        ),
                      ),
                    ),
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _commentCtrl,
                                onSubmitted: (_) => _sendComment(),
                                decoration: const InputDecoration(hintText: 'Yorum yaz...'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SalyaButton(label: 'Gönder', loading: _sending, onPressed: _sendComment),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}
