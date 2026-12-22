import 'dart:async';
import 'dart:ui';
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
  Map<String, dynamic>? _replyingTo;
  String? _highlightedMsgId;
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
    if (type == 'DM_DELETED') {
      final tid = ev['threadId']?.toString();
      final mid = ev['messageId']?.toString();
      if (tid == widget.threadId && mid != null && mounted) {
        setState(() => _messages.removeWhere((m) => m['id']?.toString() == mid));
      }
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
      final replyTo = _replyingTo;
      if (mounted && replyTo != null) setState(() => _replyingTo = null);
      final res = await widget.api.post('/api/v1/dm/send', {
        if (replyTo != null) 'replyToId': replyTo['id'],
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

  Future<void> _deleteMessage(Map<String, dynamic> m) async {
    final mid = m['id']?.toString();
    if (mid == null || mid.isEmpty) return;
    try {
      await widget.api.delete('/api/v1/dm/threads/${widget.threadId}/messages/$mid');
      if (mounted) {
        setState(() => _messages.removeWhere((x) => x['id']?.toString() == mid));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Mesaj silinemedi: $e')));
      }
    }
  }

  void _jumpToMessage(String? targetId) {
    if (targetId == null) return;
    final idx = _messages.indexWhere((x) => x['id']?.toString() == targetId);
    if (idx >= 0 && _scrollCtrl.hasClients) {
      setState(() => _highlightedMsgId = targetId);
      _scrollCtrl.animateTo(
        (idx * 68.0).clamp(0.0, _scrollCtrl.position.maxScrollExtent),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
      Future.delayed(const Duration(milliseconds: 1100), () {
        if (mounted && _highlightedMsgId == targetId) {
          setState(() => _highlightedMsgId = null);
        }
      });
    }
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
                          final replyBody = (m['reply_body'] ?? '').toString();
                          final replySender = (m['reply_sender_name'] ?? '').toString();
                          final replyToId = m['reply_to_id']?.toString();
                          final isHighlighted = _highlightedMsgId != null && _highlightedMsgId == m['id']?.toString();
                          return TweenAnimationBuilder<double>(
                            key: ValueKey('msg_${m['id'] ?? i}'),
                            tween: Tween(begin: 0.92, end: 1.0),
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutBack,
                            builder: (_, scale, child) => Transform.scale(
                              scale: scale,
                              alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                              child: child,
                            ),
                            child: GestureDetector(
                              onLongPress: isPending
                                  ? null
                                  : () => showSalyaMessageActionsSheet(
                                        context: context,
                                        messagePreview: (m['body'] as String?) ?? '',
                                        senderName: isMe ? 'Sen' : (widget.peerDisplayName ?? widget.peerUsername),
                                        canDelete: isMe,
                                        onReply: () => setState(() => _replyingTo = m),
                                        onDelete: isMe ? () => _deleteMessage(m) : null,
                                      ),
                              child: Align(
                                alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 240),
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                  constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
                                  decoration: BoxDecoration(
                                    color: isHighlighted
                                        ? cs.primary.withValues(alpha: 0.45)
                                        : (isMe ? cs.primary : cs.surface),
                                    borderRadius: BorderRadius.only(
                                      topLeft: const Radius.circular(18),
                                      topRight: const Radius.circular(18),
                                      bottomLeft: Radius.circular(isMe ? 18 : 5),
                                      bottomRight: Radius.circular(isMe ? 5 : 18),
                                    ),
                                    border: isMe && !isHighlighted ? null : Border.all(color: isHighlighted ? cs.primary : cs.outline, width: isHighlighted ? 2 : 1),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (replyBody.isNotEmpty)
                                        SalyaQuotedReplyBox(
                                          senderName: replySender.isNotEmpty ? replySender : 'Mesaj',
                                          bodyText: replyBody,
                                          isMine: isMe,
                                          onTap: () => _jumpToMessage(replyToId),
                                        ),
                                      Row(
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
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
          if (_replyingTo != null)
            SalyaReplyPreviewBar(
              senderName: (_replyingTo!['sender_id'] ?? _replyingTo!['senderId'])?.toString() == _myId
                  ? 'Sen'
                  : (widget.peerDisplayName ?? widget.peerUsername),
              previewText: (_replyingTo!['body'] as String?) ?? '',
              onCancel: () => setState(() => _replyingTo = null),
            ),
          SafeArea(
            top: false,
            bottom: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Colors.white.withValues(alpha: 0.09)
                          : Colors.white.withValues(alpha: 0.75),
                      border: Border.all(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? Colors.white.withValues(alpha: 0.18)
                            : Colors.black.withValues(alpha: 0.10),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _msgCtrl,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _send(),
                            decoration: const InputDecoration(
                              hintText: 'Mesaj yaz...',
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              contentPadding: EdgeInsets.symmetric(vertical: 10),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SalyaBouncyTap(
                          onTap: _send,
                          child: IconButton.filled(
                            onPressed: _send,
                            icon: const Icon(Icons.send_rounded, size: 19),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
