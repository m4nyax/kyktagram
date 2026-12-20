import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'cargo_screen.dart';
import 'extras_screens.dart';
import 'profile_screen.dart';
import 'story_viewer_screen.dart';
import 'v26_screens.dart';
import 'v3_hub_screen.dart';
import 'v4_hub_screens.dart';

class FeedScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;
  final ValueChanged<int>? onJumpTab;

  const FeedScreen({super.key, required this.api, this.realtime, this.onJumpTab});

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  List<dynamic> _posts = [];
  List<dynamic> _stories = [];
  List<dynamic> _announcements = [];
  Map<String, dynamic>? _liveSummary;
  int _unreadNotifications = 0;
  int _unreadDmMessages = 0;
  bool _loading = true;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      final t = ev['type'];
      if (t == 'FEED_UPDATED' || t == 'STORY_UPDATED' || t == 'ANNOUNCEMENT_UPDATED' || t == 'PROFILE_UPDATED' || t == 'DM_NEW' || t == 'NOTIFICATION_NEW' || t == 'MENU_UPDATED' || t == 'CARGO_UPDATED' || t == 'laundry:state_changed') {
        _load(silent: true);
      }
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      final cachedSum = await widget.api.readLocalCache('/api/v1/v5/live-summary');
      if (cachedSum != null && mounted) {
        setState(() => _liveSummary = cachedSum);
      }
      if (mounted) setState(() => _loading = true);
    }
    try {
      final results = await Future.wait([
        widget.api.get('/api/v1/posts'),
        widget.api.get('/api/v1/stories'),
        widget.api.get('/api/v1/v3/announcements').catchError((_) => {'items': []}),
        widget.api.get('/api/v1/me/unread-counts').catchError((_) => {'unreadNotifications': 0, 'unreadDmMessages': 0}),
        widget.api.getCached('/api/v1/v5/live-summary').catchError((_) => <String, dynamic>{}),
      ]);
      if (mounted) {
        setState(() {
          _posts = (results[0]['items'] as List?) ?? [];
          _stories = (results[1]['items'] as List?) ?? [];
          _announcements = (results[2]['items'] as List?) ?? [];
          _unreadNotifications = (results[3]['unreadNotifications'] as num?)?.toInt() ?? 0;
          _unreadDmMessages = (results[3]['unreadDmMessages'] as num?)?.toInt() ?? 0;
          if (results[4].isNotEmpty) _liveSummary = results[4];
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

  Future<void> _toggleLike(Map<String, dynamic> post, {bool onlyLike = false}) async {
    if (onlyLike && post['liked_by_me'] == true) return;
    try {
      final res = await widget.api.post('/api/v1/posts/${post['id']}/like');
      if (mounted) {
        setState(() {
          post['liked_by_me'] = res['liked'];
          post['likes_count'] = res['likesCount'];
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _toggleSave(Map<String, dynamic> post) async {
    try {
      final res = await widget.api.post('/api/v1/posts/${post['id']}/save');
      if (mounted) {
        setState(() => post['saved_by_me'] = res['saved']);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _toggleFollow(String targetUserId) async {
    try {
      final res = await widget.api.post('/api/v1/users/$targetUserId/follow');
      final following = res['following'] == true;
      if (mounted) {
        setState(() {
          for (final raw in _posts) {
            if (raw is Map<String, dynamic> && raw['user_id'] == targetUserId) {
              raw['following_by_me'] = following;
            }
          }
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _deletePost(String postId) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Gönderiyi Sil'),
        content: const Text('Bu gönderi kalıcı olarak silinecek. Emin misin?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          SalyaButton(label: 'Sil', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.delete('/api/v1/posts/$postId');
      if (mounted) {
        setState(() => _posts.removeWhere((p) => (p as Map)['id'] == postId));
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gönderi silindi.')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _muteUser(String targetUserId, String username) async {
    try {
      await widget.api.post('/api/v1/users/$targetUserId/mute');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('@$username sessize alındı.')));
        _load(silent: true);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _sharePost(Map<String, dynamic> post) async {
    final username = (post['username'] as String?) ?? '';
    final caption = (post['caption'] as String?) ?? '';
    final shareText = caption.isNotEmpty
        ? 'KYKTagram · @$username: $caption'
        : 'KYKTagram · @$username bir gönderi paylaştı';
    await Clipboard.setData(ClipboardData(text: shareText));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gönderi bilgisi panoya kopyalandı.')),
      );
    }
  }

  Future<void> _createPostDialog() async {
    final captionCtrl = TextEditingController();
    final List<File> files = [];
    bool addPoll = false;
    final pollCtrls = [TextEditingController(), TextEditingController(), TextEditingController()];
    bool sending = false;

    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.viewPaddingOf(ctx).bottom + 20),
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
              if (files.isNotEmpty) ...[
                const SizedBox(height: 10),
                SizedBox(
                  height: 74,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: files.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) => Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(files[idx], width: 74, height: 74, fit: BoxFit.cover),
                        ),
                        Positioned(
                          right: -6,
                          top: -6,
                          child: GestureDetector(
                            onTap: () => setSt(() => files.removeAt(idx)),
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: const BoxDecoration(color: Colors.black87, shape: BoxShape.circle),
                              child: const Icon(Icons.close, size: 14, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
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
                            final edited = await SalyaPhotoPicker.pickAndEdit(
                              ctx,
                              mode: SalyaCropMode.post,
                              title: 'Gönderi Fotoğrafı Ekle',
                            );
                            if (edited != null && files.length < 3) {
                              setSt(() => files.add(edited));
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
    final edited = await SalyaPhotoPicker.pickAndEdit(
      context,
      mode: SalyaCropMode.post,
      title: 'Hikaye Fotoğrafı',
    );
    if (edited == null || !mounted) return;
    final x = edited;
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
    bool fetchTriggered = false;

    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          if (loading && !fetchTriggered) {
            fetchTriggered = true;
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
              padding: EdgeInsets.fromLTRB(
                16,
                14,
                16,
                MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.viewPaddingOf(ctx).bottom + 14,
              ),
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
                            if (ctx.mounted) {
                              setSt(() {
                                loading = true;
                                fetchTriggered = false;
                              });
                            }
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

  Future<void> _openPostMenu(Map<String, dynamic> post, bool isOwnPost) async {
    final postId = post['id'] as String;
    final userId = (post['user_id'] as String?) ?? '';
    final username = (post['username'] as String?) ?? '';

    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        top: false,
        bottom: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.onSurface.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text('@$username profilini gör'),
              onTap: () {
                Navigator.pop(ctx);
                _openProfile(userId.isNotEmpty ? userId : username);
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: const Text('Gönderi metnini kopyala'),
              onTap: () {
                Navigator.pop(ctx);
                _sharePost(post);
              },
            ),
            if (isOwnPost)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Color(0xFFFF3040)),
                title: const Text('Gönderiyi Sil', style: TextStyle(color: Color(0xFFFF3040), fontWeight: FontWeight.w700)),
                onTap: () {
                  Navigator.pop(ctx);
                  _deletePost(postId);
                },
              )
            else ...[
              ListTile(
                leading: const Icon(Icons.volume_off_outlined),
                title: Text('@$username kullanıcısını sessize al'),
                onTap: () {
                  Navigator.pop(ctx);
                  if (userId.isNotEmpty) _muteUser(userId, username);
                },
              ),
              ListTile(
                leading: const Icon(Icons.flag_outlined, color: Color(0xFFFF3040)),
                title: const Text('Şikayet Et', style: TextStyle(color: Color(0xFFFF3040), fontWeight: FontWeight.w700)),
                onTap: () {
                  Navigator.pop(ctx);
                  _reportPost(postId);
                },
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    super.dispose();
  }

  Widget _buildIconBadge(IconData icon, int count) {
    if (count <= 0) return Icon(icon);
    final label = count > 99 ? '99+' : '$count';
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(icon),
        Positioned(
          right: -6,
          top: -5,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
            constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
            decoration: BoxDecoration(
              color: const Color(0xFFE53935),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                height: 1.1,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLiveSummaryStrip(BuildContext context, ColorScheme cs) {
    final sum = _liveSummary!;
    final nb = sum['nextBus'] as Map<String, dynamic>?;
    final busLabel = nb != null
        ? '${nb['time']} (${nb['minutesLeft']} dk)'
        : 'Seferler';
    final dinner = (sum['dinnerSummary'] as String?)?.trim().isNotEmpty == true
        ? sum['dinnerSummary'] as String
        : 'Günün Menüsü';
    final freeW = (sum['freeWashing'] as num?)?.toInt() ?? 0;
    final totalW = (sum['totalWashing'] as num?)?.toInt() ?? 0;
    final cargoCount = (sum['pendingCargoCount'] as num?)?.toInt() ?? 0;
    final accent = SalyaTheme.accentText(context);
    final soft = SalyaTheme.accentSoft(context);

    Widget chip({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      bool highlight = false,
      bool liveDot = false,
    }) {
      return Material(
        color: highlight ? cs.primary : cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
          side: BorderSide(color: highlight ? cs.primary : cs.outline, width: 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: () {
            SalyaHaptics.tap();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (liveDot) ...[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: highlight ? cs.onPrimary : accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Icon(icon, size: 14, color: highlight ? cs.onPrimary : accent),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: highlight ? cs.onPrimary : cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
      decoration: BoxDecoration(
        color: soft.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (cargoCount > 0) ...[
              chip(
                icon: Icons.inventory_2,
                label: '$cargoCount Kargon Danışmada',
                highlight: true,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => StudentCargoScreen(api: widget.api, realtime: widget.realtime)),
                ),
              ),
              const SizedBox(width: 6),
            ],
            chip(
              icon: Icons.directions_bus_outlined,
              label: busLabel,
              liveDot: true,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => ShuttleScheduleScreen(api: widget.api, realtime: widget.realtime)),
              ),
            ),
            const SizedBox(width: 6),
            chip(
              icon: Icons.restaurant_menu_outlined,
              label: dinner,
              onTap: () {
                if (widget.onJumpTab != null) {
                  widget.onJumpTab!(1);
                } else {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => V3HubScreen(api: widget.api, realtime: widget.realtime)));
                }
              },
            ),
            const SizedBox(width: 6),
            chip(
              icon: Icons.local_laundry_service_outlined,
              label: totalW > 0 ? '$freeW/$totalW Boş' : 'Çamaşırhane',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => LaundryDensityScreen(api: widget.api)),
              ),
            ),
            const SizedBox(width: 6),
            chip(
              icon: Icons.auto_awesome,
              label: 'KYK AI',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => BicanAiScreen(api: widget.api, realtime: widget.realtime)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final myUserId = widget.api.currentUser?['id'] as String?;

    return Scaffold(
      appBar: AppBar(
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
            icon: _buildIconBadge(Icons.notifications_none, _unreadNotifications),
            tooltip: 'Bildirimler',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => NotificationsScreen(api: widget.api, realtime: widget.realtime)),
              );
              if (mounted) setState(() => _unreadNotifications = 0);
              _load(silent: true);
            },
          ),
          IconButton(
            icon: _buildIconBadge(Icons.chat_bubble_outline, _unreadDmMessages),
            tooltip: 'Mesajlar',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => DmThreadsScreen(api: widget.api, realtime: widget.realtime)),
              );
              _load(silent: true);
            },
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
                padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(context).bottom + 84),
                children: [
                  // v5.2.0 — Ana Sayfa "Canlı Yurt Özet Şeridi" (İlk 1 Saniye Canlı Dashboard)
                  if (_liveSummary != null)
                    _buildLiveSummaryStrip(context, cs),
                  // V3.2 Resmi Yurt İdaresi Duyuru Şeridi (Yüksek Kontrastlı & Belirgin)
                  if (_announcements.isNotEmpty)
                    Builder(builder: (ctx) {
                      final ann = _announcements.first as Map<String, dynamic>;
                      final pri = (ann['priority'] as String? ?? 'NORMAL').toUpperCase();
                      final isUrgent = pri == 'URGENT';
                      final isImportant = pri == 'IMPORTANT';
                      final accentColor = isUrgent
                          ? const Color(0xFFE53935)
                          : (isImportant ? const Color(0xFFF59E0B) : cs.primary);
                      final accentFg = (isUrgent || isImportant) ? Colors.white : cs.onPrimary;
                      final badgeText = isUrgent
                          ? 'ACİL · YURT İDARESİ'
                          : (isImportant ? 'ÖNEMLİ · YURT İDARESİ' : 'RESMİ DUYURU · YURT İDARESİ');
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                        child: Material(
                          color: isUrgent
                              ? const Color(0xFFE53935).withValues(alpha: 0.12)
                              : cs.surfaceContainerHighest.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => showModalBottomSheet(
                              context: context,
                              useSafeArea: true,
                              builder: (mCtx) => SafeArea(
                                top: false,
                                bottom: true,
                                child: Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: accentColor,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(badgeText, style: TextStyle(color: accentFg, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 0.5)),
                                      ),
                                      const SizedBox(height: 12),
                                      Text('${ann['title'] ?? ''}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                                      const SizedBox(height: 8),
                                      Text('${ann['body'] ?? ''}', style: const TextStyle(fontSize: 14.5, height: 1.45)),
                                      const SizedBox(height: 16),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: SalyaButton(
                                          label: 'Tüm Duyurular',
                                          onPressed: () {
                                            Navigator.pop(mCtx);
                                            Navigator.push(context, MaterialPageRoute(builder: (_) => V3HubScreen(api: widget.api, realtime: widget.realtime)));
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: accentColor.withValues(alpha: 0.75), width: 1.5),
                              ),
                              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: accentColor,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      isUrgent ? Icons.warning_amber_rounded : Icons.campaign_rounded,
                                      size: 20,
                                      color: accentFg,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: accentColor.withValues(alpha: 0.16),
                                                borderRadius: BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                badgeText,
                                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: accentColor, letterSpacing: 0.4),
                                              ),
                                            ),
                                            if (_announcements.length > 1) ...[
                                              const Spacer(),
                                              Text('+${_announcements.length - 1} daha', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: cs.onSurface.withValues(alpha: 0.6))),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          '${ann['title'] ?? ''}',
                                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          (ann['body'] as String?) ?? '',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 12.5, height: 1.35, color: cs.onSurface.withValues(alpha: 0.82)),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(Icons.chevron_right, size: 20, color: cs.onSurface.withValues(alpha: 0.45)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),

                  // 24 Saatlik Hikayeler Şeridi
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
                        final isViewed = st['viewed_by_me'] == 1 || st['viewed_by_me'] == true;
                        final thumbUrl = widget.api.resolveMediaUrl((st['avatar_url'] as String?) ?? (st['url'] as String?));
                        return Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: GestureDetector(
                            onTap: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => StoryViewerScreen(
                                    api: widget.api,
                                    realtime: widget.realtime,
                                    stories: _stories,
                                    initialIndex: i - 1,
                                  ),
                                ),
                              );
                              if (mounted) setState(() {});
                              _load(silent: true);
                            },
                            child: Column(
                              children: [
                                Container(
                                  padding: EdgeInsets.all(isViewed ? 1.5 : 2),
                                  decoration: isViewed
                                      ? BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: cs.onSurface.withValues(alpha: 0.22),
                                            width: 1.5,
                                          ),
                                        )
                                      : const BoxDecoration(
                                          shape: BoxShape.circle,
                                          gradient: LinearGradient(
                                            colors: [Color(0xFFFEDA75), Color(0xFFFA7E1E), Color(0xFFD62976), Color(0xFF962FBF)],
                                            begin: Alignment.bottomLeft,
                                            end: Alignment.topRight,
                                          ),
                                        ),
                                  child: Container(
                                    padding: const EdgeInsets.all(2),
                                    decoration: BoxDecoration(shape: BoxShape.circle, color: cs.surface),
                                    child: SalyaAvatar(
                                      imageUrl: thumbUrl,
                                      fallbackText: (st['username'] as String?) ?? '?',
                                      radius: 25,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                SizedBox(
                                  width: 64,
                                  child: Text(
                                    '${st['username'] ?? ''}',
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isViewed ? cs.onSurface.withValues(alpha: 0.55) : null,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                  Divider(height: 1, thickness: 0.4, color: cs.onSurface.withValues(alpha: 0.12)),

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
                      final isOwnPost = myUserId != null && p['user_id'] == myUserId;

                      return _InstagramPostCard(
                        key: ValueKey(p['id']),
                        post: p,
                        imageUrls: fullUrls,
                        avatarUrl: widget.api.resolveMediaUrl(p['avatar_url'] as String?),
                        isOwnPost: isOwnPost,
                        onOpenProfile: () => _openProfile((p['user_id'] as String?) ?? (p['username'] as String)),
                        onToggleFollow: () {
                          final uid = p['user_id'] as String?;
                          if (uid != null && uid.isNotEmpty) _toggleFollow(uid);
                        },
                        onOpenMenu: () => _openPostMenu(p, isOwnPost),
                        onToggleLike: ({bool onlyLike = false}) => _toggleLike(p, onlyLike: onlyLike),
                        onOpenComments: () => _openComments(p['id'] as String),
                        onShare: () => _sharePost(p),
                        onToggleSave: () => _toggleSave(p),
                        onVotePoll: (optionIdx) async {
                          try {
                            final r = await widget.api.post('/api/v1/posts/${p['id']}/poll/vote', {'optionIndex': optionIdx});
                            if (mounted) setState(() => p['poll'] = r['poll']);
                          } catch (e) {
                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                          }
                        },
                        onTapImage: (idx) => SalyaPhotoLightbox.open(
                          context,
                          imageUrls: fullUrls,
                          initialIndex: idx,
                          caption: p['caption'] as String?,
                        ),
                      );
                    }),
                ],
              ),
      ),
    );
  }
}

class _InstagramPostCard extends StatefulWidget {
  final Map<String, dynamic> post;
  final List<String> imageUrls;
  final String avatarUrl;
  final bool isOwnPost;
  final VoidCallback onOpenProfile;
  final VoidCallback onToggleFollow;
  final VoidCallback onOpenMenu;
  final void Function({bool onlyLike}) onToggleLike;
  final VoidCallback onOpenComments;
  final VoidCallback onShare;
  final VoidCallback onToggleSave;
  final Future<void> Function(int optionIndex) onVotePoll;
  final void Function(int index) onTapImage;

  const _InstagramPostCard({
    super.key,
    required this.post,
    required this.imageUrls,
    required this.avatarUrl,
    required this.isOwnPost,
    required this.onOpenProfile,
    required this.onToggleFollow,
    required this.onOpenMenu,
    required this.onToggleLike,
    required this.onOpenComments,
    required this.onShare,
    required this.onToggleSave,
    required this.onVotePoll,
    required this.onTapImage,
  });

  @override
  State<_InstagramPostCard> createState() => _InstagramPostCardState();
}

class _InstagramPostCardState extends State<_InstagramPostCard> with SingleTickerProviderStateMixin {
  int _pageIndex = 0;
  bool _showHeartOverlay = false;
  late final AnimationController _heartCtrl;
  late final Animation<double> _heartScale;

  @override
  void initState() {
    super.initState();
    _heartCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
    _heartScale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.3, end: 1.15).chain(CurveTween(curve: Curves.easeOutBack)), weight: 45),
      TweenSequenceItem(tween: Tween(begin: 1.15, end: 1.0), weight: 20),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0).chain(CurveTween(curve: Curves.easeIn)), weight: 35),
    ]).animate(_heartCtrl);
  }

  @override
  void dispose() {
    _heartCtrl.dispose();
    super.dispose();
  }

  void _triggerDoubleTapLike() {
    HapticFeedback.lightImpact();
    widget.onToggleLike(onlyLike: true);
    setState(() => _showHeartOverlay = true);
    _heartCtrl.forward(from: 0).whenComplete(() {
      if (mounted) setState(() => _showHeartOverlay = false);
    });
  }

  String _formatRelativeTime(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 60) return 'az önce';
    if (diff.inMinutes < 60) return '${diff.inMinutes} dk önce';
    if (diff.inHours < 24) return '${diff.inHours} saat önce';
    if (diff.inDays < 7) return '${diff.inDays} gün önce';
    return '${dt.day}.${dt.month.toString().padLeft(2, '0')}.${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final p = widget.post;

    final username = (p['username'] as String?) ?? '';
    final dormName = (p['dorm_name'] as String?) ?? '';
    final blockRoom = (p['block_room'] as String?) ?? '';
    final customBadge = (p['custom_badge'] as String?) ?? '';
    final caption = (p['caption'] as String?) ?? '';
    final liked = p['liked_by_me'] == true;
    final saved = p['saved_by_me'] == true;
    final following = p['following_by_me'] == true;
    final likesCount = (p['likes_count'] as num?)?.toInt() ?? 0;
    final commentsCount = (p['comments_count'] as num?)?.toInt() ?? 0;
    final viewCount = (p['view_count'] as num?)?.toInt() ?? 0;
    final relativeTime = _formatRelativeTime(p['created_at'] as String?);

    final subtitleParts = <String>[
      if (dormName.isNotEmpty) dormName,
      if (blockRoom.isNotEmpty) 'Oda $blockRoom',
      if (customBadge.isNotEmpty) customBadge,
    ];
    final subtitleText = subtitleParts.join(' · ');

    final postBg = isDark ? const Color(0xFF000000) : cs.surface;
    final followBg = isDark ? const Color(0xFF262626) : const Color(0xFFEFEFEF);
    final iconColor = cs.onSurface;

    return Container(
      color: postBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. ÜST HEADER (Avatar + Kullanıcı Adı + Alt Bilgi + Takip Et + Menü)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
            child: Row(
              children: [
                GestureDetector(
                  onTap: widget.onOpenProfile,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [Color(0xFFFEDA75), Color(0xFFFA7E1E), Color(0xFFD62976), Color(0xFF962FBF)],
                        begin: Alignment.bottomLeft,
                        end: Alignment.topRight,
                      ),
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(1.8),
                      decoration: BoxDecoration(shape: BoxShape.circle, color: postBg),
                      child: SalyaAvatar(
                        imageUrl: widget.avatarUrl,
                        fallbackText: username.isNotEmpty ? username : '?',
                        radius: 16,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: widget.onOpenProfile,
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: cs.onSurface,
                            letterSpacing: -0.1,
                          ),
                        ),
                        if (subtitleText.isNotEmpty) ...[
                          const SizedBox(height: 1),
                          Row(
                            children: [
                              Icon(
                                Icons.apartment_rounded,
                                size: 12,
                                color: cs.onSurface.withValues(alpha: 0.72),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  subtitleText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurface.withValues(alpha: 0.72),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (!widget.isOwnPost) ...[
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: widget.onToggleFollow,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6.5),
                      decoration: BoxDecoration(
                        color: following ? Colors.transparent : followBg,
                        borderRadius: BorderRadius.circular(8),
                        border: following
                            ? Border.all(color: cs.onSurface.withValues(alpha: 0.28), width: 1)
                            : null,
                      ),
                      child: Text(
                        following ? 'Takiptesin' : 'Takip Et',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ),
                ],
                IconButton(
                  onPressed: widget.onOpenMenu,
                  icon: Icon(Icons.short_text_rounded, size: 24, color: cs.onSurface),
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Seçenekler',
                ),
              ],
            ),
          ),

          // 2. TAM GENİŞLİK (EDGE-TO-EDGE) MEDYA ALANI (4:5 + 1/N ROZETİ + ÇİFT DOKUNMA BEĞENİ)
          if (widget.imageUrls.isNotEmpty) ...[
            AspectRatio(
              aspectRatio: 4 / 5,
              child: GestureDetector(
                onDoubleTap: _triggerDoubleTapLike,
                onTap: () => widget.onTapImage(_pageIndex),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PageView.builder(
                      itemCount: widget.imageUrls.length,
                      onPageChanged: (i) => setState(() => _pageIndex = i),
                      itemBuilder: (_, idx) {
                        return Container(
                          color: isDark ? const Color(0xFF121212) : const Color(0xFFF3F3F3),
                          child: Image.network(
                            widget.imageUrls[idx],
                            fit: BoxFit.cover,
                            width: double.infinity,
                            height: double.infinity,
                            loadingBuilder: (context, child, progress) {
                              if (progress == null) return child;
                              return Center(
                                child: SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: cs.onSurface.withValues(alpha: 0.35),
                                  ),
                                ),
                              );
                            },
                            errorBuilder: (_, __, ___) => Center(
                              child: Icon(
                                Icons.broken_image_outlined,
                                size: 36,
                                color: cs.onSurface.withValues(alpha: 0.35),
                              ),
                            ),
                          ),
                        );
                      },
                    ),

                    // Sağ Üst Sayfa Sayacı Rozeti (ör. 1/3)
                    if (widget.imageUrls.length > 1)
                      Positioned(
                        top: 12,
                        right: 12,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            '${_pageIndex + 1}/${widget.imageUrls.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ),
                      ),

                    // Çift Dokunma Kalp Animasyonu
                    if (_showHeartOverlay)
                      Center(
                        child: ScaleTransition(
                          scale: _heartScale,
                          child: Icon(
                            Icons.favorite_rounded,
                            size: 92,
                            color: SalyaTheme.voltLime,
                            shadows: const [
                              Shadow(blurRadius: 24, color: Colors.black87),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // 3. MEDYA ALTI ORTALANMIŞ KAYDIRMA NOKTALARI (• • ● • •)
            if (widget.imageUrls.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(widget.imageUrls.length, (idx) {
                    final active = idx == _pageIndex;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                      width: active ? 6.5 : 5,
                      height: active ? 6.5 : 5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: active
                            ? SalyaTheme.accentText(context)
                            : cs.onSurface.withValues(alpha: 0.28),
                      ),
                    );
                  }),
                ),
              ),
          ],

          // 4. ALT AKSİYON ÇUBUĞU (İKON + YANINDA SAYI, SAĞDA KAYDET)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => widget.onToggleLike(onlyLike: false),
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Icon(
                          liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                          size: 25,
                          color: liked ? const Color(0xFFFF3040) : iconColor,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '$likesCount',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: cs.onSurface),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                GestureDetector(
                  onTap: widget.onOpenComments,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Icon(Icons.mode_comment_outlined, size: 23, color: iconColor),
                        const SizedBox(width: 5),
                        Text(
                          '$commentsCount',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: cs.onSurface),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                GestureDetector(
                  onTap: widget.onShare,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Icon(Icons.send_outlined, size: 22, color: iconColor),
                  ),
                ),
                const SizedBox(width: 16),
                Row(
                  children: [
                    Icon(Icons.visibility_outlined, size: 20, color: iconColor.withValues(alpha: 0.8)),
                    const SizedBox(width: 4),
                    Text(
                      '$viewCount',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                GestureDetector(
                  onTap: widget.onToggleSave,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Icon(
                      saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                      size: 26,
                      color: iconColor,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 5. AÇIKLAMA (CAPTION)
          if (caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$username ',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: cs.onSurface),
                    ),
                    TextSpan(
                      text: caption,
                      style: TextStyle(fontSize: 14, height: 1.35, color: cs.onSurface.withValues(alpha: 0.94)),
                    ),
                  ],
                ),
              ),
            ),

          // 6. GÖNDERİ İÇİ ANKET (VARSA)
          if (p['poll'] is Map)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Builder(builder: (ctx) {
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
                          onTap: () => widget.onVotePoll(oIdx),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              color: isMine
                                  ? cs.primary.withValues(alpha: isDark ? 0.16 : 0.08)
                                  : (isDark ? const Color(0xFF181818) : const Color(0xFFF6F6F6)),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isMine ? cs.primary : cs.onSurface.withValues(alpha: 0.16),
                                width: isMine ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${isMine ? '✓ ' : ''}${o['text'] ?? ''}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: isMine ? FontWeight.w700 : FontWeight.w500,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                ),
                                Text(
                                  '%$pct ($votes)',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface.withValues(alpha: 0.8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                    Text(
                      'Toplam $total oy',
                      style: TextStyle(fontSize: 11.5, color: cs.onSurface.withValues(alpha: 0.55)),
                    ),
                  ],
                );
              }),
            ),

          // 7. GÖRELİ ZAMAN DAMGASI (ör. 2 saat önce)
          if (relativeTime.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
              child: Text(
                relativeTime,
                style: TextStyle(
                  fontSize: 12,
                  color: cs.onSurface.withValues(alpha: 0.5),
                ),
              ),
            )
          else
            const SizedBox(height: 10),

          Divider(height: 1, thickness: 0.4, color: cs.onSurface.withValues(alpha: 0.12)),
        ],
      ),
    );
  }
}
