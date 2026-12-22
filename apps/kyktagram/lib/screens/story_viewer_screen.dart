import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'profile_screen.dart';

/// P0.3: Tam ekran hikaye oynatıcısı (ilerleme çubuğu, ileri/geri dokunma, basılı tutunca duraklatma, aşağı çekince kapatma)
class StoryViewerScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;
  final List<dynamic> stories;
  final int initialIndex;

  const StoryViewerScreen({
    super.key,
    required this.api,
    this.realtime,
    required this.stories,
    this.initialIndex = 0,
  });

  @override
  State<StoryViewerScreen> createState() => _StoryViewerScreenState();
}

class _StoryViewerScreenState extends State<StoryViewerScreen> {
  late int _index;
  double _progress = 0.0;
  bool _paused = false;
  Timer? _timer;
  double _dragY = 0;
  final _replyCtrl = TextEditingController();
  bool _sendingReply = false;

  static const _tickMs = 50;
  static const _storyDurationMs = 6000;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.stories.length - 1);
    _recordView();
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _progress = 0.0;
    _timer = Timer.periodic(const Duration(milliseconds: _tickMs), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_paused) return;
      setState(() {
        _progress += _tickMs / _storyDurationMs;
        if (_progress >= 1.0) {
          _next();
        }
      });
    });
  }

  void _next() {
    if (_index < widget.stories.length - 1) {
      setState(() {
        _index++;
        _progress = 0.0;
      });
      _recordView();
    } else {
      _timer?.cancel();
      if (mounted) Navigator.of(context).pop(true);
    }
  }

  void _prev() {
    if (_index > 0) {
      setState(() {
        _index--;
        _progress = 0.0;
      });
      _recordView();
    } else {
      setState(() => _progress = 0.0);
    }
  }

  Future<void> _sendReply(String storyId) async {
    final body = _replyCtrl.text.trim();
    if (body.isEmpty || _sendingReply) return;
    setState(() => _sendingReply = true);
    try {
      await widget.api.post('/api/v1/stories/$storyId/reply', {'body': body});
      _replyCtrl.clear();
      if (mounted) {
        FocusScope.of(context).unfocus();
        setState(() => _paused = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Hikaye yanıtı DM olarak gönderildi!')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _sendingReply = false);
    }
  }

  Future<void> _recordView() async {
    if (widget.stories.isEmpty) return;
    final s = widget.stories[_index] as Map<String, dynamic>;
    final sid = s['id']?.toString();
    if (sid == null || sid.isEmpty) return;
    s['viewed_by_me'] = 1;
    try {
      final res = await widget.api.post('/api/v1/stories/$sid/view', {});
      if (mounted && res['viewCount'] != null) {
        setState(() => s['view_count'] = res['viewCount']);
      }
    } catch (_) {}
  }

  Future<void> _openViewersSheet(String storyId) async {
    setState(() => _paused = true);
    List<dynamic> viewers = [];
    String? err;
    try {
      final res = await widget.api.get('/api/v1/stories/$storyId/viewers');
      viewers = (res['viewers'] as List?) ?? [];
    } catch (e) {
      err = e.toString();
    }
    if (!mounted) return;
    final pickedUserId = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Hikayeyi Görenler (${viewers.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              if (err != null)
                Text(err, style: const TextStyle(fontSize: 13))
              else if (viewers.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('Henüz kimse görmedi.', style: TextStyle(fontSize: 13)),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: viewers.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      final v = viewers[idx] as Map<String, dynamic>;
                      final av = widget.api.resolveMediaUrl(v['avatarUrl'] as String?);
                      final uname = (v['username'] as String?) ?? '';
                      final dname = (v['displayName'] as String?) ?? uname;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: SalyaAvatar(imageUrl: av, fallbackText: uname, radius: 18),
                        title: Text(dname, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        subtitle: Text('@$uname', style: const TextStyle(fontSize: 12)),
                        onTap: () => Navigator.pop(ctx, (v['id'] as String?) ?? uname),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (pickedUserId != null && pickedUserId.isNotEmpty && mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ProfileScreen(
            api: widget.api,
            realtime: widget.realtime,
            userIdOrUsername: pickedUserId,
          ),
        ),
      );
    }
    if (mounted) setState(() => _paused = false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _replyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.stories[_index] as Map<String, dynamic>;
    final imgUrl = widget.api.resolveMediaUrl(s['url'] as String?);
    final avUrl = widget.api.resolveMediaUrl(s['avatar_url'] as String?);
    final username = (s['username'] as String?) ?? '';
    final caption = (s['caption'] as String?) ?? '';

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onLongPressStart: (_) => setState(() => _paused = true),
        onLongPressEnd: (_) => setState(() => _paused = false),
        onVerticalDragUpdate: (d) => setState(() => _dragY += d.delta.dy),
        onVerticalDragEnd: (d) {
          if (_dragY > 100 || (d.primaryVelocity ?? 0) > 650) {
            Navigator.of(context).pop(true);
          } else {
            setState(() => _dragY = 0);
          }
        },
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v < -300) {
            _next();
          } else if (v > 300) {
            _prev();
          }
        },
        onTapUp: (d) {
          final w = MediaQuery.of(context).size.width;
          if (d.globalPosition.dx < w * 0.35) {
            _prev();
          } else {
            _next();
          }
        },
        child: Transform.translate(
          offset: Offset(0, _dragY.clamp(0.0, 260.0).toDouble()),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 340),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) {
                  return AnimatedBuilder(
                    animation: anim,
                    child: child,
                    builder: (context, c) {
                      final isIncoming = child.key == ValueKey<int>(_index);
                      final angle = isIncoming
                          ? (1.0 - anim.value) * 0.65
                          : -(1.0 - anim.value) * 0.65;
                      final mat = Matrix4.identity()
                        ..setEntry(3, 2, 0.0016)
                        ..rotateY(angle);
                      return Transform(
                        alignment: isIncoming ? Alignment.centerRight : Alignment.centerLeft,
                        transform: mat,
                        child: FadeTransition(opacity: anim, child: c),
                      );
                    },
                  );
                },
                child: Center(
                  key: ValueKey<int>(_index),
                  child: Image.network(
                    imgUrl,
                    fit: BoxFit.contain,
                    loadingBuilder: (c, child, prog) => prog == null
                        ? child
                        : const Center(child: CircularProgressIndicator(color: Colors.white)),
                    errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 54),
                  ),
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // İlerleme çubukları
                      Row(
                        children: List.generate(widget.stories.length, (i) {
                          final val = i < _index ? 1.0 : (i == _index ? _progress.clamp(0.0, 1.0) : 0.0);
                          return Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              child: LinearProgressIndicator(
                                value: val,
                                minHeight: 3,
                                backgroundColor: Colors.white24,
                                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                              ),
                            ),
                          );
                        }),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          GestureDetector(
                            onTap: () {
                              setState(() => _paused = true);
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ProfileScreen(
                                    api: widget.api,
                                    realtime: widget.realtime,
                                    userIdOrUsername: (s['user_id'] as String?) ?? username,
                                  ),
                                ),
                              ).then((_) {
                                if (mounted) setState(() => _paused = false);
                              });
                            },
                            child: Row(
                              children: [
                                SalyaAvatar(imageUrl: avUrl, fallbackText: username, radius: 18),
                                const SizedBox(width: 10),
                                Text(
                                  '@$username',
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          if (s['user_id'] == widget.api.currentUser?['id'])
                            IconButton(
                              icon: const Icon(Icons.delete_outline, color: Colors.white),
                              tooltip: 'Hikayeyi Sil',
                              onPressed: () async {
                                setState(() => _paused = true);
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('Hikayeyi Sil'),
                                    content: const Text('Bu hikayeyi kalıcı olarak silmek istediğinize emin misiniz?'),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
                                      SalyaButton(label: 'Sil', onPressed: () => Navigator.pop(ctx, true)),
                                    ],
                                  ),
                                );
                                if (ok != true) {
                                  if (mounted) setState(() => _paused = false);
                                  return;
                                }
                                try {
                                  await widget.api.delete('/api/v1/stories/${s['id']}');
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Hikaye silindi.')));
                                    Navigator.of(context).pop(true);
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    setState(() => _paused = false);
                                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                  }
                                }
                              },
                            ),
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.white),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (caption.trim().isNotEmpty)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 92,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Text(caption, style: const TextStyle(color: Colors.white, fontSize: 14)),
                  ),
                ),

              if ((s['user_id'] as String?) == widget.api.currentUser?['id'])
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 18,
                  child: SafeArea(
                    top: false,
                    child: Center(
                      child: InkWell(
                        onTap: () => _openViewersSheet(s['id'] as String),
                        borderRadius: BorderRadius.circular(24),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.8),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: Colors.white38),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.visibility_outlined, color: Colors.white, size: 18),
                              const SizedBox(width: 8),
                              Text(
                                '${s['view_count'] ?? 0} kişi gördü · Listeyi gör',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              if ((s['user_id'] as String?) != widget.api.currentUser?['id'])
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 14,
                  child: SafeArea(
                    top: false,
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _replyCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 14),
                            onTap: () => setState(() => _paused = true),
                            onSubmitted: (_) => _sendReply(s['id'] as String),
                            decoration: InputDecoration(
                              hintText: 'Hikayeye yanıt yaz...',
                              hintStyle: const TextStyle(color: Colors.white60),
                              filled: true,
                              fillColor: Colors.black87,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: const BorderSide(color: Colors.white38),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: const BorderSide(color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          style: IconButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                          icon: _sendingReply
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                              : const Icon(Icons.send, size: 18),
                          onPressed: _sendingReply ? null : () => _sendReply(s['id'] as String),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
