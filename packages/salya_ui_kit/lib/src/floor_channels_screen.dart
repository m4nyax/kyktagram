import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:salya_core/salya_core.dart';
import 'widgets.dart';
import 'chat_actions.dart';
import 'lightbox.dart';
import 'photo_picker_editor.dart';

/// v5.0.0 — Kat Kanalları (Kat 0, 1, 2, 3) + Sıkıştırılmış Fotoğraf Paylaşımı +
/// Animasyonlu Uzun Basma Mesaj Silme + Alıntılı Yanıtlama (Reply)
class FloorChannelsScreen extends StatefulWidget {
  final SalyaApiClient api;
  final String title;
  final bool embedded;

  const FloorChannelsScreen({
    super.key,
    required this.api,
    this.title = 'Kat Kanalları (0–3)',
    this.embedded = false,
  });

  @override
  State<FloorChannelsScreen> createState() => _FloorChannelsScreenState();
}

class _FloorChannelsScreenState extends State<FloorChannelsScreen> {
  List<dynamic> _channels = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.get('/api/v1/v5/floor-channels');
      if (!mounted) return;
      setState(() {
        _channels = (res['items'] as List?) ?? [];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      SalyaButton(label: 'Tekrar Dene', onPressed: _load),
                    ],
                  ),
                ),
              )
            : _channels.isEmpty
                ? const SalyaEmptyState(
                    icon: Icons.layers_outlined,
                    title: 'Atanmış kat kanalı yok',
                    subtitle: 'Yönetim tarafından bir kata atandığınızda ilgili kat sohbet kanalı burada görünür.',
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: _channels.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        final ch = _channels[i] as Map<String, dynamic>;
                        final fnum = ch['floor_number'] ?? i;
                        final count = ch['message_count'] ?? 0;
                        final lastMsg = (ch['last_message'] as String?) ?? (ch['description'] as String? ?? '');
                        return SalyaCard(
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => _FloorChannelChatScreen(
                                  api: widget.api,
                                  slug: ch['slug'].toString(),
                                  title: (ch['title'] as String?) ?? 'Kat $fnum Kanalı',
                                ),
                              ),
                            );
                            if (mounted) _load();
                          },
                          child: Row(
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  color: cs.primary,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  'K$fnum',
                                  style: TextStyle(
                                    color: cs.onPrimary,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            (ch['title'] as String?) ?? 'Kat $fnum Kanalı',
                                            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                                          ),
                                        ),
                                        SalyaBadge('$count mesaj'),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      lastMsg.isEmpty ? 'Henüz mesaj yok' : lastMsg,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12.5, color: cs.onSurface.withValues(alpha: 0.68)),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.chevron_right_rounded),
                            ],
                          ),
                        );
                      },
                    ),
                  );

    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
      ),
      body: body,
    );
  }
}

class _FloorChannelChatScreen extends StatefulWidget {
  final SalyaApiClient api;
  final String slug;
  final String title;

  const _FloorChannelChatScreen({
    required this.api,
    required this.slug,
    required this.title,
  });

  @override
  State<_FloorChannelChatScreen> createState() => _FloorChannelChatScreenState();
}

class _FloorChannelChatScreenState extends State<_FloorChannelChatScreen> {
  final _msgCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _picker = ImagePicker();

  List<Map<String, dynamic>> _messages = [];
  bool _loading = true;
  bool _sending = false;
  Map<String, dynamic>? _replyingTo;
  String? _highlightedId;
  Timer? _pollTimer;

  String get _myId => (widget.api.currentUser?['id'] ?? '').toString();
  bool get _isManager {
    final role = (widget.api.currentUser?['role'] ?? '').toString();
    final cat = (widget.api.currentUser?['roleCategory'] ?? '').toString();
    final staffRole = (widget.api.currentUser?['staffRole'] ?? widget.api.currentUser?['staff_role'] ?? '').toString();
    return role == 'SUPER_ADMIN' ||
        role == 'MODERATOR' ||
        cat == 'SUPER_ADMIN' ||
        cat == 'DORM_OFFICER' ||
        staffRole == 'DORM_OFFICER' ||
        staffRole == 'DORM_ADMIN';
  }

  @override
  void initState() {
    super.initState();
    _loadMessages();
    _pollTimer = Timer.periodic(const Duration(seconds: 6), (_) => _loadMessages(silent: true));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMessages({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/v5/floor-channels/${widget.slug}/messages');
      final list = ((res['items'] as List?) ?? []).cast<Map<String, dynamic>>();
      if (mounted) {
        final shouldScroll = _messages.length != list.length;
        setState(() {
          _messages = list;
          _loading = false;
        });
        if (shouldScroll) _scrollToBottom();
      }
    } catch (_) {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _send({String? imageBase64}) async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty && imageBase64 == null) return;
    if (_sending) return;
    if (!mounted) return;
    setState(() => _sending = true);
    final replyTo = _replyingTo;

    try {
      final msg = await widget.api.post('/api/v1/v5/floor-channels/${widget.slug}/messages', {
        'body': text,
        if (replyTo != null) 'replyToId': replyTo['id'],
        if (imageBase64 != null) 'imageBase64': imageBase64,
      });
      _msgCtrl.clear();
      if (mounted) {
        setState(() {
          if (replyTo != null && _replyingTo == replyTo) _replyingTo = null;
          if (msg is Map<String, dynamic>) _messages.add(msg);
        });
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Mesaj gönderilemedi: $e')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickAndSendPhoto(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(source: source, maxWidth: 1280, maxHeight: 1280, imageQuality: 76);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      final b64 = base64Encode(bytes);
      await _send(imageBase64: b64);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Fotoğraf seçilemedi: $e')));
      }
    }
  }

  Future<void> _deleteMessage(Map<String, dynamic> m) async {
    final id = m['id']?.toString();
    if (id == null) return;
    try {
      await widget.api.delete('/api/v1/v5/floor-channels/${widget.slug}/messages/$id');
      if (mounted) {
        setState(() => _messages.removeWhere((x) => x['id']?.toString() == id));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Silinemedi: $e')));
      }
    }
  }

  void _jumpToMessage(String? id) {
    if (id == null) return;
    final idx = _messages.indexWhere((x) => x['id']?.toString() == id);
    if (idx >= 0 && _scrollCtrl.hasClients) {
      setState(() => _highlightedId = id);
      _scrollCtrl.animateTo(
        (idx * 82.0).clamp(0.0, _scrollCtrl.position.maxScrollExtent),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
      Future.delayed(const Duration(milliseconds: 1100), () {
        if (mounted && _highlightedId == id) setState(() => _highlightedId = null);
      });
    }
  }

  void _showPhotoPickerMenu() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Kameradan Fotoğraf Çek', style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendPhoto(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Galeriden Fotoğraf Seç', style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndSendPhoto(ImageSource.gallery);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _loadMessages)],
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                    ? const SalyaEmptyState(
                        icon: Icons.chat_bubble_outline,
                        title: 'Henüz mesaj yok',
                        subtitle: 'Bu kat kanalında fotoğraf veya mesaj paylaşabilirsiniz.',
                      )
                    : ListView.builder(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.all(14),
                        itemCount: _messages.length,
                        itemBuilder: (_, i) {
                          final m = _messages[i];
                          final isMe = m['sender_id']?.toString() == _myId;
                          final senderName = (m['sender_name'] ?? m['sender_username'] ?? 'Görevli').toString();
                          final senderRole = (m['sender_role'] ?? '').toString();
                          final bodyText = (m['body'] ?? '').toString();
                          final imgPath = (m['image_url'] ?? '').toString();
                          final fullImgUrl = imgPath.isNotEmpty ? widget.api.mediaUrl(imgPath) : '';
                          final replyBody = (m['reply_body'] ?? '').toString();
                          final replySender = (m['reply_sender_name'] ?? '').toString();
                          final replyToId = m['reply_to_id']?.toString();
                          final isHl = _highlightedId != null && _highlightedId == m['id']?.toString();

                          return GestureDetector(
                            onLongPress: () => showSalyaMessageActionsSheet(
                              context: context,
                              messagePreview: bodyText,
                              senderName: senderName,
                              canDelete: isMe || _isManager,
                              onReply: () => setState(() => _replyingTo = m),
                              onDelete: (isMe || _isManager) ? () => _deleteMessage(m) : null,
                            ),
                            child: Align(
                              alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 240),
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(11),
                                constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
                                decoration: BoxDecoration(
                                  color: isHl
                                      ? cs.primary.withValues(alpha: 0.42)
                                      : (isMe ? cs.primary : cs.surface),
                                  borderRadius: BorderRadius.circular(14),
                                  border: isMe && !isHl ? null : Border.all(color: isHl ? cs.primary : cs.outline),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!isMe)
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 4),
                                        child: Text(
                                          '$senderName${senderRole.isNotEmpty ? ' · $senderRole' : ''}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: cs.onSurface.withValues(alpha: 0.65),
                                          ),
                                        ),
                                      ),
                                    if (replyBody.isNotEmpty || replyToId != null)
                                      SalyaQuotedReplyBox(
                                        senderName: replySender.isNotEmpty ? replySender : 'Mesaj',
                                        bodyText: replyBody,
                                        isMine: isMe,
                                        onTap: () => _jumpToMessage(replyToId),
                                      ),
                                    if (fullImgUrl.isNotEmpty)
                                      Padding(
                                        padding: EdgeInsets.only(bottom: bodyText.isNotEmpty ? 8 : 0),
                                        child: GestureDetector(
                                          onTap: () => SalyaPhotoLightbox.open(context, imageUrls: [fullImgUrl], caption: bodyText.isNotEmpty ? bodyText : null),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(10),
                                            child: Image.network(
                                              fullImgUrl,
                                              height: 190,
                                              width: double.infinity,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined),
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (bodyText.isNotEmpty)
                                      Text(
                                        bodyText,
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: isMe ? cs.onPrimary : cs.onSurface,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
          if (_replyingTo != null)
            SalyaReplyPreviewBar(
              senderName: (_replyingTo!['sender_name'] ?? 'Mesaj').toString(),
              previewText: (_replyingTo!['body'] ?? '').toString(),
              onCancel: () => setState(() => _replyingTo = null),
            ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 8, 10, 10),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outline))),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.add_a_photo_outlined),
                    tooltip: 'Fotoğraf Gönder',
                    onPressed: _sending ? null : _showPhotoPickerMenu,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _msgCtrl,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(hintText: 'Kat kanalına mesaj yaz...'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    onPressed: _sending ? null : () => _send(),
                    icon: _sending
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.send_rounded),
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
