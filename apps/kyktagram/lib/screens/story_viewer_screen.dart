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

  static const _tickMs = 50;
  static const _storyDurationMs = 6000;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.stories.length - 1);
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
    } else {
      _timer?.cancel();
      if (mounted) Navigator.of(context).pop();
    }
  }

  void _prev() {
    if (_index > 0) {
      setState(() {
        _index--;
        _progress = 0.0;
      });
    } else {
      setState(() => _progress = 0.0);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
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
            Navigator.of(context).pop();
          } else {
            setState(() => _dragY = 0);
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
          offset: Offset(0, _dragY.clamp(0, 260)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: Image.network(
                  imgUrl,
                  fit: BoxFit.contain,
                  loadingBuilder: (c, child, prog) => prog == null
                      ? child
                      : const Center(child: CircularProgressIndicator(color: Colors.white)),
                  errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 54),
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
                  bottom: 34,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.75),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Text(caption, style: const TextStyle(color: Colors.white, fontSize: 14)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
