import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'profile_screen.dart';
import 'dm_chat_screen.dart';

/// Gel V2: Kontenjanlı Kadro Tamamlama + Otomatik Yedek Sırası (Waitlist) + Ayrılınca Otomatik Terfi
class GelScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const GelScreen({super.key, required this.api, this.realtime});

  @override
  State<GelScreen> createState() => _GelScreenState();
}

class _GelScreenState extends State<GelScreen> {
  List<dynamic> _events = [];
  bool _loading = true;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'GEL_UPDATED') _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/gel');
      if (mounted) setState(() => _events = (res['items'] as List?) ?? []);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createEventSheet() async {
    String cat = 'Halı Saha';
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final locCtrl = TextEditingController(text: 'Ahmet Bican KYK Bahçe');
    final countCtrl = TextEditingController(text: '4');

    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Yeni Gel Etkinliği / Kadro Kur', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: cat,
                items: const ['Halı Saha', 'Okey / Masa Oyunu', 'FIFA / Oyun Turnuvası', 'Masa Tenisi', 'Ders Çalışma', 'Koşu / Spor', 'Kahve / Sohbet', 'Diğer']
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setSt(() => cat = v ?? cat),
              ),
              const SizedBox(height: 8),
              TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Etkinlik Başlığı (ör. 21:00 Halı Saha 1 Kişi Eksik)')),
              const SizedBox(height: 8),
              TextField(controller: locCtrl, decoration: const InputDecoration(labelText: 'Konum')),
              const SizedBox(height: 8),
              TextField(controller: countCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Kontenjan (Aranan Kişi Sayısı)')),
              const SizedBox(height: 8),
              TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Açıklama')),
              const SizedBox(height: 12),
              SalyaButton(
                label: 'Etkinliği Aç',
                onPressed: () async {
                  try {
                    await widget.api.post('/api/v1/gel', {
                      'category': cat,
                      'title': titleCtrl.text.trim(),
                      'description': descCtrl.text.trim(),
                      'locationText': locCtrl.text.trim(),
                      'neededCount': int.tryParse(countCtrl.text.trim()) ?? 4,
                      'eventTime': DateTime.now().add(const Duration(hours: 3)).toIso8601String(),
                    });
                    if (ctx.mounted) Navigator.pop(ctx);
                    _load();
                  } catch (e) {
                    if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    super.dispose();
  }

  Future<void> _sendGelMessage(Map<String, dynamic> ev) async {
    final msgCtrl = TextEditingController();
    final sentText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Mesaj Yaz · ${ev['title'] ?? 'Gel İlanı'}'),
        content: TextField(
          controller: msgCtrl,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Mesajını yaz (doğrudan DM sohbetine gider)...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          SalyaButton(label: 'Gönder', onPressed: () => Navigator.pop(ctx, msgCtrl.text.trim())),
        ],
      ),
    );
    if (sentText == null || sentText.isEmpty) return;
    try {
      final res = await widget.api.post('/api/v1/gel/${ev['id']}/message', {'message': sentText});
      final tid = res['threadId']?.toString();
      final peer = (res['peerUser'] as Map<String, dynamic>?) ?? {};
      if (mounted && tid != null && tid.isNotEmpty) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => DmChatScreen(
              api: widget.api,
              realtime: widget.realtime,
              threadId: tid,
              peerId: (peer['id'] as String?) ?? (ev['creator_id'] as String?) ?? '',
              peerUsername: (peer['username'] as String?) ?? (ev['creator_username'] as String?) ?? '',
              peerDisplayName: peer['display_name'] as String?,
              peerAvatarUrl: peer['avatar_url'] as String?,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final myId = widget.api.currentUser?['id'];
    final cs = Theme.of(context).colorScheme;
    final accent = SalyaTheme.accentText(context);
    final topInset = MediaQuery.paddingOf(context).top + kToolbarHeight;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: const SalyaGlassAppBar(title: Text('Gel (Kadro & Etkinlik)')),
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 76),
        child: FloatingActionButton(onPressed: _createEventSheet, child: const Icon(Icons.add)),
      ),
      body: RefreshIndicator(
        edgeOffset: topInset,
        onRefresh: () => _load(),
        child: _loading
            ? Padding(padding: EdgeInsets.only(top: topInset), child: const SalyaListSkeleton())
            : _events.isEmpty
                ? const SalyaEmptyState(icon: Icons.groups_outlined, title: 'Aktif etkinlik yok', subtitle: 'Halı saha, okey veya FIFA kadrosu kurmak için + butonuna bas.')
                : ListView.separated(
                    padding: EdgeInsets.fromLTRB(12, topInset + 12, 12, MediaQuery.viewPaddingOf(context).bottom + 156),
                    itemCount: _events.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final ev = _events[i] as Map<String, dynamic>;
                      final isCreator = ev['creator_id'] == myId;
                      final myStatus = ev['my_status'] as String?;
                      final isFull = ev['status'] == 'FULL';
                      final waitlistCount = (ev['waitlist_count'] as num?)?.toInt() ?? 0;
                      final approved = (ev['approved_count'] as num?)?.toInt() ?? 0;
                      final needed = ((ev['needed_count'] as num?)?.toInt() ?? 1).clamp(1, 999);
                      final ratio = (approved / needed).clamp(0.0, 1.0);
                      final dotCount = approved.clamp(0, 4);

                      return SalyaStaggeredItem(
                        index: i,
                        child: SalyaCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  SalyaBadge((ev['category'] as String?) ?? 'Etkinlik'),
                                  const SizedBox(width: 6),
                                  if (isFull) const SalyaBadge('DOLU', inverted: true),
                                  const Spacer(),
                                  if (dotCount > 0) ...[
                                    SizedBox(
                                      width: 14.0 + (dotCount - 1) * 10.0 + 4,
                                      height: 18,
                                      child: Stack(
                                        children: List.generate(dotCount, (d) {
                                          return Positioned(
                                            left: d * 10.0,
                                            child: Container(
                                              width: 18,
                                              height: 18,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: d == 0 ? accent : cs.surfaceContainerHighest,
                                                border: Border.all(color: cs.surface, width: 1.5),
                                              ),
                                              child: Icon(
                                                Icons.person,
                                                size: 11,
                                                color: d == 0 ? cs.onPrimary : cs.onSurface.withValues(alpha: 0.7),
                                              ),
                                            ),
                                          );
                                        }),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Text(
                                    '$approved / $needed kişi${waitlistCount > 0 ? ' · Yedek: $waitlistCount' : ''}',
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              // Animasyonlu Kadro Doluluk Çubuğu
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: SizedBox(
                                  height: 6,
                                  child: Stack(
                                    children: [
                                      Container(color: cs.onSurface.withValues(alpha: 0.10)),
                                      TweenAnimationBuilder<double>(
                                        tween: Tween(begin: 0, end: ratio),
                                        duration: const Duration(milliseconds: 520),
                                        curve: Curves.easeOutCubic,
                                        builder: (_, val, __) => FractionallySizedBox(
                                          widthFactor: val,
                                          child: Container(
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(999),
                                              gradient: LinearGradient(
                                                colors: isFull
                                                    ? [const Color(0xFFFF6B6B), const Color(0xFFFF3B5C)]
                                                    : [accent, accent.withValues(alpha: 0.65)],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text((ev['title'] as String?) ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                              if ((ev['description'] as String?)?.isNotEmpty == true) Text(ev['description'] as String),
                              const SizedBox(height: 4),
                              Text('Konum: ${ev['location_text'] ?? ''}', style: const TextStyle(fontSize: 12)),
                              const SizedBox(height: 10),
                            Row(
                              children: [
                                GestureDetector(
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => ProfileScreen(
                                        api: widget.api,
                                        realtime: widget.realtime,
                                        userIdOrUsername: (ev['creator_id'] as String?) ?? (ev['creator_username'] as String),
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      SalyaAvatar(
                                        imageUrl: widget.api.resolveMediaUrl(ev['creator_avatar_url'] as String?),
                                        fallbackText: (ev['creator_username'] as String?) ?? '?',
                                        radius: 14,
                                      ),
                                      const SizedBox(width: 6),
                                      Text('@${ev['creator_username']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                    ],
                                  ),
                                ),
                                const Spacer(),
                                if (isCreator)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SalyaBadge('Kurucu'),
                                      const SizedBox(width: 6),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline, size: 20),
                                        tooltip: 'Etkinliği Sil',
                                        onPressed: () async {
                                          final ok = await showDialog<bool>(
                                            context: context,
                                            builder: (ctx) => AlertDialog(
                                              title: const Text('Etkinliği Sil'),
                                              content: const Text('Bu Gel etkinliğini kalıcı olarak silmek istediğinize emin misiniz?'),
                                              actions: [
                                                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
                                                SalyaButton(label: 'Sil', onPressed: () => Navigator.pop(ctx, true)),
                                              ],
                                            ),
                                          );
                                          if (ok != true) return;
                                          try {
                                            await widget.api.delete('/api/v1/gel/${ev['id']}');
                                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Etkinlik silindi.')));
                                            _load(silent: true);
                                          } catch (e) {
                                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                          }
                                        },
                                      ),
                                    ],
                                  )
                                else
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.chat_bubble_outline, size: 20),
                                        tooltip: 'İlan Sahibine Mesaj Yaz (DM)',
                                        onPressed: () => _sendGelMessage(ev),
                                      ),
                                      if (myStatus == 'APPROVED' || myStatus == 'WAITLIST')
                                  SalyaButton(
                                    label: myStatus == 'APPROVED' ? 'Kadrodasın (Ayrıl)' : 'Yedektesin (Çık)',
                                    outlined: true,
                                    onPressed: () async {
                                      try {
                                        await widget.api.post('/api/v1/gel/${ev['id']}/leave');
                                        if (mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Etkinlikten ayrıldın.')));
                                        }
                                        _load(silent: true);
                                      } catch (e) {
                                        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                      }
                                    },
                                  )
                                else
                                  SalyaButton(
                                    label: isFull ? 'Yedek Sırasına Gir' : 'Kadroya Katıl',
                                    outlined: isFull,
                                    onPressed: () async {
                                      try {
                                        final res = await widget.api.post('/api/v1/gel/${ev['id']}/join');
                                        final st = res['status'];
                                        if (mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                st == 'WAITLIST'
                                                    ? 'Kadro doluydu — Yedek sırasına (#${res['waitlistPosition'] ?? 1}) alındın!'
                                                    : 'Kadroya katıldın!',
                                              ),
                                            ),
                                          );
                                        }
                                        _load(silent: true);
                                      } catch (e) {
                                        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                      }
                                    },
                                  ),
                                    ],
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      );
                    },
                  ),
      ),
    );
  }
}
