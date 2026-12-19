import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'profile_screen.dart';

/// P0.6: Anlık WebSocket + Optimistic UI + kopma sonrası kaçırılan mesaj senkronlu DM sohbet ekranı
class DmChatScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;
  final String threadId;
  final String peerId;
  final String peerUsername;
  final String? peerDisplayName;
  final String? peerAvatarUrl;

  const DmChatScreen({
    super.key,
    required this.api,
    this.realtime,
    required this.threadId,
    required this.peerId,
    required this.peerUsername,
    this.peerDisplayName,
    this.peerAvatarUrl,
  });

  @override
  State<DmChatScreen> createState() => _DmChatScreenState();
}

class _DmChatScreenState extends State<DmChatScreen> {
  final _msgCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  List<Map<String, dynamic>> _messages = [];
  bool _loading = true;
  StreamSubscription? _wsSub;

  String get _myId => (widget.api.currentUser?['id'] as String?) ?? '';

  @override
  void initState() {
    super.initState();
    _loadMessages();
    _wsSub = widget.realtime?.events.listen(_onWsEvent);
  }

  void _onWsEvent(Map<String, dynamic> ev) {
    final type = ev['type'];
    if (type == 'CONNECTED') {
      _syncMissed();
      return;
    }
    if (type == 'DM_NEW') {
      final msg = ev['message'] as Map<String, dynamic>?;
      if (msg == null) return;
      final tid = (msg['threadId'] ?? msg['thread_id'])?.toString();
      if (tid != widget.threadId) return;
      final mid = msg['id']?.toString();
      final clientMid = msg['clientMessageId']?.toString();
      if (!mounted) return;
      setState(() {
        // Optimistic mesajı gerçek mesajla değiştir veya yeni mesajı ekle
        final idx = _messages.indexWhere(
          (m) => (mid != null && m['id'] == mid) || (clientMid != null && m['clientMessageId'] == clientMid),
        );
        if (idx >= 0) {
          _messages[idx] = {...msg, '_pending': false};
        } else {
          _messages.add({...msg, '_pending': false});
        }
      });
      _scrollToBottom();
    }
  }

  Future<void> _loadMessages() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/dm/threads/${widget.threadId}/messages');
      final items = (res['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (mounted) {
        setState(() => _messages = items);
        _scrollToBottom();
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _syncMissed() async {
    if (_messages.isEmpty) return _loadMessages();
    final lastTs = _messages.last['created_at']?.toString();
    if (lastTs == null || lastTs.isEmpty) return;
    try {
      final res = await widget.api.get('/api/v1/dm/threads/${widget.threadId}/messages', {'since': lastTs});
      final newer = (res['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (newer.isNotEmpty && mounted) {
        setState(() {
          for (final m in newer) {
            if (!_messages.any((x) => x['id'] == m['id'])) _messages.add(m);
          }
        });
        _scrollToBottom();
      }
    } catch (_) {}
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent + 60,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _send() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    _msgCtrl.clear();

    final clientMid = 'tmp_${DateTime.now().microsecondsSinceEpoch}';
    final optimistic = <String, dynamic>{
      'id': clientMid,
      'clientMessageId': clientMid,
      'sender_id': _myId,
      'body': text,
      'created_at': DateTime.now().toIso8601String(),
      '_pending': true,
    };

    // Optimistic UI: Basar basmaz baloncuk ekranda görünür
    setState(() => _messages.add(optimistic));
    _scrollToBottom();

    try {
      final res = await widget.api.post('/api/v1/dm/send', {
        'recipientId': widget.peerId,
        'body': text,
        'clientMessageId': clientMid,
      });
      if (!mounted) return;
      setState(() {
        final idx = _messages.indexWhere((m) => m['clientMessageId'] == clientMid);
        if (idx >= 0) {
          _messages[idx] = {...res, '_pending': false};
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((m) => m['clientMessageId'] == clientMid);
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ProfileScreen(
                api: widget.api,
                realtime: widget.realtime,
                userIdOrUsername: widget.peerId,
              ),
            ),
          ),
          child: Row(
            children: [
              SalyaAvatar(
                imageUrl: widget.api.resolveMediaUrl(widget.peerAvatarUrl),
                fallbackText: widget.peerUsername,
                radius: 16,
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('@${widget.peerUsername}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  if (widget.peerDisplayName != null && widget.peerDisplayName!.isNotEmpty)
                    Text(widget.peerDisplayName!, style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6))),
                ],
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                    ? const SalyaEmptyState(
                        icon: Icons.chat_bubble_outline,
                        title: 'Sohbeti Başlat',
                        subtitle: 'İlk mesajı gönder. Tüm mesajlar anlık iletilir.',
                      )
                    : ListView.builder(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.all(14),
                        itemCount: _messages.length,
                        itemBuilder: (ctx, i) {
                          final m = _messages[i];
                          final senderId = (m['sender_id'] ?? m['senderId'])?.toString() ?? '';
                          final isMe = senderId == _myId;
                          final isPending = m['_pending'] == true;
                          return Align(
                            alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.76),
                              decoration: BoxDecoration(
                                color: isMe ? cs.primary : cs.surface,
                                borderRadius: BorderRadius.circular(14),
                                border: isMe ? null : Border.all(color: cs.outline),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Flexible(
                                    child: Text(
                                      (m['body'] as String?) ?? '',
                                      style: TextStyle(color: isMe ? cs.onPrimary : cs.onSurface, fontSize: 14),
                                    ),
                                  ),
                                  if (isMe) ...[
                                    const SizedBox(width: 6),
                                    Icon(
                                      isPending ? Icons.access_time : Icons.done_all,
                                      size: 13,
                                      color: cs.onPrimary.withValues(alpha: 0.75),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
          SafeArea(
            top: false,
            bottom: true,
            child: Container(
              padding: EdgeInsets.fromLTRB(12, 8, 12, 10 + MediaQuery.viewPaddingOf(context).bottom),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outline))),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _msgCtrl,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(hintText: 'Mesaj yaz...'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _send,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
