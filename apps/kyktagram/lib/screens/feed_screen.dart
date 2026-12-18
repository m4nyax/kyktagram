import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'extras_screens.dart';
import 'profile_screen.dart';
import 'story_viewer_screen.dart';
import 'v3_hub_screen.dart';

class FeedScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const FeedScreen({super.key, required this.api, this.realtime});

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  List<dynamic> _posts = [];
  List<dynamic> _stories = [];
  List<dynamic> _announcements = [];
  bool _loading = true;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      final t = ev['type'];
      if (t == 'FEED_UPDATED' || t == 'STORY_UPDATED' || t == 'ANNOUNCEMENT_UPDATED' || t == 'PROFILE_UPDATED') {
        _load(silent: true);
      }
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final results = await Future.wait([
        widget.api.get('/api/v1/posts'),
        widget.api.get('/api/v1/stories'),
        widget.api.get('/api/v1/v3/announcements').catchError((_) => {'items': []}),
      ]);
      if (mounted) {
        setState(() {
          _posts = (results[0]['items'] as List?) ?? [];
          _stories = (results[1]['items'] as List?) ?? [];
          _announcements = (results[2]['items'] as List?) ?? [];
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

  void _openProfile(String userIdOrUsername) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProfileScreen(api: widget.api, realtime: widget.realtime, userIdOrUsername: userIdOrUsername),
      ),
    );
  }

  Future<void> _createPostDialog() async {
    final captionCtrl = TextEditingController();
    final List<File> files = [];
    bool addPoll = false;
    final pollCtrls = [TextEditingController(), TextEditingController(), TextEditingController()];
    bool sending = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Yeni Gönderi (Günde 1 Post · Maks 3 Foto)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              TextField(
                controller: captionCtrl,
                maxLines: 3,
                decoration: const InputDecoration(hintText: 'Yurt gündemini paylaş (#etiket kullanabilirsin)'),
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Anket Ekle (2–3 seçenek)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                value: addPoll,
                onChanged: (v) => setSt(() => addPoll = v),
              ),
              if (addPoll) ...[
                ...List.generate(pollCtrls.length, (idx) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: TextField(controller: pollCtrls[idx], decoration: InputDecoration(hintText: 'Seçenek ${idx + 1}${idx == 2 ? ' (isteğe bağlı)' : ''}')),
                )),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  SalyaButton(
                    label: 'Fotoğraf Seç (${files.length}/3)',
                    outlined: true,
                    icon: Icons.photo_library_outlined,
                    onPressed: files.length >= 3
                        ? null
                        : () async {
                            final picker = ImagePicker();
                            final picked = await picker.pickMultiImage(imageQuality: 85);
                            if (picked.isNotEmpty) {
                              setSt(() {
                                for (final p in picked) {
                                  if (files.length < 3) files.add(File(p.path));
                                }
                              });
                            }
                          },
                  ),
                  const Spacer(),
                  SalyaButton(
                    label: 'Paylaş',
                    loading: sending,
                    onPressed: () async {
                      setSt(() => sending = true);
                      try {
                        final res = await widget.api.postMultipart(
                          '/api/v1/posts',
                          fields: {
                            'caption': captionCtrl.text.trim(),
                            if (addPoll) 'pollOptions': jsonEncode(pollCtrls.map((c) => c.text.trim()).where((t) => t.isNotEmpty).toList()),
                          },
                          imageFiles: files,
                          fileField: 'photos',
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                res['quarantined'] == true
                                    ? 'Gönderi inceleme kuyruğuna alındı.'
                                    : 'Gönderi paylaşıldı!',
                              ),
                            ),
                          );
                        }
                        _load();
                      } catch (e) {
                        setSt(() => sending = false);
                        if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _addStory() async {
    final picker = ImagePicker();
    final x = await picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (x == null) return;
    final capCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('24 Saatlik Hikaye Ekle'),
        content: TextField(controller: capCtrl, decoration: const InputDecoration(hintText: 'Kısa açıklama (isteğe bağlı)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          SalyaButton(label: 'Paylaş', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.postMultipart(
        '/api/v1/stories',
        fields: {'caption': capCtrl.text.trim()},
        imageFiles: [File(x.path)],
        fileField: 'photo',
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Hikaye paylaşıldı!')));
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _openComments(String postId) async {
    final ctrl = TextEditingController();
    List<dynamic> comments = [];
    bool loading = true;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          if (loading) {
            widget.api.get('/api/v1/posts/$postId/comments').then((res) {
              if (ctx.mounted) {
                setSt(() {
                  comments = (res['items'] as List?) ?? [];
                  loading = false;
                });
              }
            }).catchError((_) {
              if (ctx.mounted) setSt(() => loading = false);
            });
          }
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.65,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.of(ctx).viewInsets.bottom + 12),
              child: Column(
                children: [
                  const Text('Yorumlar', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  Expanded(
                    child: loading
                        ? const Center(child: CircularProgressIndicator())
                        : comments.isEmpty
                            ? const Center(child: Text('Henüz yorum yok. İlk yorumu sen yaz!'))
                            : ListView.builder(
                                itemCount: comments.length,
                                itemBuilder: (_, i) {
                                  final c = comments[i] as Map<String, dynamic>;
                                  return ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: SalyaAvatar(
                                      imageUrl: widget.api.resolveMediaUrl(c['avatar_url'] as String?),
                                      fallbackText: (c['username'] as String?) ?? '?',
                                      radius: 16,
                                      onTap: () {
                                        Navigator.pop(ctx);
                                        _openProfile((c['user_id'] as String?) ?? (c['username'] as String));
                                      },
                                    ),
                                    title: GestureDetector(
                                      onTap: () {
                                        Navigator.pop(ctx);
                                        _openProfile((c['user_id'] as String?) ?? (c['username'] as String));
                                      },
                                      child: Text('@${c['username']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                                    ),
                                    subtitle: Text((c['body'] as String?) ?? ''),
                                  );
                                },
                              ),
                  ),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: ctrl, decoration: const InputDecoration(hintText: 'Yorum yaz...'))),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        icon: const Icon(Icons.send),
                        onPressed: () async {
                          final body = ctrl.text.trim();
                          if (body.isEmpty) return;
                          ctrl.clear();
                          try {
                            await widget.api.post('/api/v1/posts/$postId/comments', {'body': body});
                            setSt(() => loading = true);
                            _load(silent: true);
                          } catch (e) {
                            if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _reportPost(String postId) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Gönderiyi Şikayet Et'),
        content: TextField(controller: ctrl, decoration: const InputDecoration(hintText: 'Şikayet nedeni (küfür, reklam, +18...)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          SalyaButton(label: 'Şikayet Et', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || ctrl.text.trim().isEmpty) return;
    try {
      await widget.api.post('/api/v1/reports', {
        'entityType': 'POST',
        'entityId': postId,
        'reason': ctrl.text.trim(),
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Şikayet PanelTagram\'a iletildi.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        // P1.5: Üst barda KYKTagram logosu + metin
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset('assets/logos/kyktagram_logo.jpg', width: 28, height: 28, fit: BoxFit.cover),
            ),
            const SizedBox(width: 8),
            const Text('KYKTagram', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.4)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.explore_outlined),
            tooltip: 'Yurt Merkezi (V3)',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => V3HubScreen(api: widget.api, realtime: widget.realtime)),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => SearchScreen(api: widget.api, realtime: widget.realtime)),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.notifications_none),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => NotificationsScreen(api: widget.api, realtime: widget.realtime)),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chat_bubble_outline),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => DmThreadsScreen(api: widget.api, realtime: widget.realtime)),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _createPostDialog,
        child: const Icon(Icons.add),
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.only(bottom: 84),
                children: [
                  // V3.3 Sabitlenmiş Duyuru Bannerı
                  if (_announcements.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: SalyaCard(
                        padding: const EdgeInsets.all(12),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => V3HubScreen(api: widget.api, realtime: widget.realtime)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.campaign_outlined, size: 22),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'DUYURU: ${_announcements.first['title'] ?? ''}',
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                                  ),
                                  Text(
                                    (_announcements.first['body'] as String?) ?? '',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, color: cs.onSurface.withOpacity(0.75)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                  // P0.3: 24 Saatlik Hikayeler Şeridi
                  SizedBox(
                    height: 98,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      itemCount: _stories.length + 1,
                      itemBuilder: (ctx, i) {
                        if (i == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: GestureDetector(
                              onTap: _addStory,
                              child: Column(
                                children: [
                                  Container(
                                    width: 58,
                                    height: 58,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(color: cs.primary, width: 1.8),
                                    ),
                                    child: const Icon(Icons.add, size: 26),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text('Hikaye Ekle', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                          );
                        }
                        final st = _stories[i - 1] as Map<String, dynamic>;
                        final thumbUrl = widget.api.resolveMediaUrl((st['avatar_url'] as String?) ?? (st['url'] as String?));
                        return Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: GestureDetector(
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => StoryViewerScreen(
                                  api: widget.api,
                                  realtime: widget.realtime,
                                  stories: _stories,
                                  initialIndex: i - 1,
                                ),
                              ),
                            ),
                            child: Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(color: cs.primary, width: 2),
                                  ),
                                  child: SalyaAvatar(
                                    imageUrl: thumbUrl,
                                    fallbackText: (st['username'] as String?) ?? '?',
                                    radius: 26,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                SizedBox(
                                  width: 64,
                                  child: Text(
                                    '@${st['username'] ?? ''}',
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                  if (_posts.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 40),
                      child: SalyaEmptyState(
                        icon: Icons.photo_camera_outlined,
                        title: 'Akış henüz boş',
                        subtitle: 'Ahmet Bican Erkek KYK akışında ilk gönderiyi sen paylaş!',
                      ),
                    )
                  else
                    ..._posts.map((raw) {
                      final p = raw as Map<String, dynamic>;
                      final media = (p['media'] as List?) ?? [];
                      final fullUrls = media
                          .map((m) => widget.api.resolveMediaUrl(m['url'] as String?))
                          .where((u) => u.isNotEmpty)
                          .toList();
                      final liked = p['liked_by_me'] == true;
                      final saved = p['saved_by_me'] == true;

                      return Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                        child: SalyaCard(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  SalyaAvatar(
                                    imageUrl: widget.api.resolveMediaUrl(p['avatar_url'] as String?),
                                    fallbackText: (p['username'] as String?) ?? '?',
                                    radius: 18,
                                    onTap: () => _openProfile((p['user_id'] as String?) ?? (p['username'] as String)),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () => _openProfile((p['user_id'] as String?) ?? (p['username'] as String)),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('@${p['username']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                                          Text('${p['dorm_name'] ?? ''}${(p['block_room'] as String?)?.isNotEmpty == true ? ' · Oda ${p['block_room']}' : ''}', style: TextStyle(fontSize: 11, color: cs.onSurface.withOpacity(0.6))),
                                          if ((p['custom_badge'] as String?)?.isNotEmpty == true) Padding(padding: const EdgeInsets.only(top: 3), child: SalyaBadge(p['custom_badge'] as String, inverted: true)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.flag_outlined, size: 20),
                                    tooltip: 'Şikayet Et',
                                    onPressed: () => _reportPost(p['id'] as String),
                                  ),
                                ],
                              ),
                              if (fullUrls.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                SizedBox(
                                  height: 250,
                                  child: PageView.builder(
                                    itemCount: fullUrls.length,
                                    itemBuilder: (_, idx) => GestureDetector(
                                      onTap: () => SalyaPhotoLightbox.open(
                                        context,
                                        imageUrls: fullUrls,
                                        initialIndex: idx,
                                        caption: p['caption'] as String?,
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: Image.network(
                                          fullUrls[idx],
                                          width: double.infinity,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (fullUrls.length > 1)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text('${fullUrls.length} fotoğraf (büyütmek için dokun, yana kaydır)', style: TextStyle(fontSize: 11, color: cs.onSurface.withOpacity(0.55))),
                                  ),
                              ],
                              if ((p['caption'] as String?)?.isNotEmpty == true) ...[
                                const SizedBox(height: 10),
                                Text(p['caption'] as String, style: const TextStyle(fontSize: 14)),
                              ],
                              if (p['poll'] is Map) ...[
                                const SizedBox(height: 10),
                                Builder(builder: (ctx) {
                                  final poll = p['poll'] as Map<String, dynamic>;
                                  final opts = (poll['options'] as List?) ?? [];
                                  final total = (poll['totalVotes'] as num?)?.toInt() ?? 0;
                                  final myVote = poll['myVote'] as int?;
                                  return Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      ...opts.map((oRaw) {
                                        final o = oRaw as Map<String, dynamic>;
                                        final oIdx = (o['index'] as num).toInt();
                                        final votes = (o['votes'] as num?)?.toInt() ?? 0;
                                        final pct = total > 0 ? ((votes / total) * 100).round() : 0;
                                        final isMine = myVote == oIdx;
                                        return Padding(
                                          padding: const EdgeInsets.only(bottom: 6),
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(10),
                                            onTap: () async {
                                              try {
                                                final r = await widget.api.post('/api/v1/posts/${p['id']}/poll/vote', {'optionIndex': oIdx});
                                                if (mounted) setState(() => p['poll'] = r['poll']);
                                              } catch (e) {
                                                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                              }
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                              decoration: BoxDecoration(
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(color: isMine ? cs.primary : cs.outline, width: isMine ? 1.6 : 1),
                                              ),
                                              child: Row(
                                                children: [
                                                  Expanded(child: Text('${isMine ? '✓ ' : ''}${o['text'] ?? ''}', style: TextStyle(fontSize: 13, fontWeight: isMine ? FontWeight.w800 : FontWeight.w500))),
                                                  Text('%$pct ($votes)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      }),
                                      Text('Toplam $total oy', style: TextStyle(fontSize: 11, color: cs.onSurface.withOpacity(0.55))),
                                    ],
                                  );
                                }),
                              ],

                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  IconButton(
                                    icon: Icon(liked ? Icons.favorite : Icons.favorite_border),
                                    onPressed: () async {
                                      final res = await widget.api.post('/api/v1/posts/${p['id']}/like');
                                      setState(() {
                                        p['liked_by_me'] = res['liked'];
                                        p['likes_count'] = res['likesCount'];
                                      });
                                    },
                                  ),
                                  Text('${p['likes_count'] ?? 0}'),
                                  const SizedBox(width: 8),
                                  IconButton(
                                    icon: const Icon(Icons.mode_comment_outlined),
                                    onPressed: () => _openComments(p['id'] as String),
                                  ),
                                  Text('${p['comments_count'] ?? 0}'),
                                  const Spacer(),
                                  IconButton(
                                    icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
                                    onPressed: () async {
                                      final res = await widget.api.post('/api/v1/posts/${p['id']}/save');
                                      setState(() => p['saved_by_me'] = res['saved']);
                                    },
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
