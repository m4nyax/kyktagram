import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

/// Tam Yetkili Süper Yönetici İçerik & Gel Katılım İstekleri Kontrol Merkezi
class PanelContentControlTab extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const PanelContentControlTab({super.key, required this.api, this.realtime});

  @override
  State<PanelContentControlTab> createState() => _PanelContentControlTabState();
}

class _PanelContentControlTabState extends State<PanelContentControlTab> with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  StreamSubscription? _wsSub;
  bool _loading = true;
  final _searchCtrl = TextEditingController();

  List<dynamic> _posts = [];
  List<dynamic> _comments = [];
  List<dynamic> _stories = [];
  List<dynamic> _listings = [];
  List<dynamic> _gelEvents = [];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 5, vsync: this);
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      final t = ev['type'];
      if (t == 'FEED_UPDATED' || t == 'STORY_UPDATED' || t == 'LISTING_UPDATED' || t == 'GEL_UPDATED') {
        _load(silent: true);
      }
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final q = _searchCtrl.text.trim();
      final res = await Future.wait([
        widget.api.get('/api/v1/admin/content/posts', q.isNotEmpty ? {'q': q} : null),
        widget.api.get('/api/v1/admin/content/comments'),
        widget.api.get('/api/v1/admin/content/stories'),
        widget.api.get('/api/v1/admin/content/listings'),
        widget.api.get('/api/v1/admin/gel'),
      ]);
      if (mounted) {
        setState(() {
          _posts = (res[0]['items'] as List?) ?? [];
          _comments = (res[1]['items'] as List?) ?? [];
          _stories = (res[2]['items'] as List?) ?? [];
          _listings = (res[3]['items'] as List?) ?? [];
          _gelEvents = (res[4]['items'] as List?) ?? [];
        });
      }
    } catch (e) {
      if (!silent && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _deleteItem(String path, String label) async {
    try {
      await widget.api.delete(path);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$label kalıcı olarak silindi (disk temizlendi).')));
      _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _gelAction(String eventId, String userId, String action) async {
    try {
      await widget.api.post('/api/v1/admin/gel/$eventId/participants/$userId/action', {'action': action});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gel katılım durumu güncellendi ($action).')));
      _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tam İçerik & Gel Kontrolü'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: () => _load())],
        bottom: TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          tabs: [
            Tab(text: 'Postlar (${_posts.length})'),
            Tab(text: 'Yorumlar (${_comments.length})'),
            Tab(text: 'Hikayeler (${_stories.length})'),
            Tab(text: 'Tüm İlanlar (${_listings.length})'),
            Tab(text: 'Gel & İstekler (${_gelEvents.length})'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabCtrl,
              children: [
                // 1. Tüm Postlar
                Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                      child: Row(
                        children: [
                          Expanded(child: TextField(controller: _searchCtrl, onSubmitted: (_) => _load(), decoration: const InputDecoration(hintText: 'Post veya @kullanıcı ara...'))),
                          const SizedBox(width: 6),
                          IconButton.outlined(icon: const Icon(Icons.search), onPressed: () => _load()),
                        ],
                      ),
                    ),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: () => _load(),
                        child: _posts.isEmpty
                            ? const SalyaEmptyState(icon: Icons.photo_library_outlined, title: 'Post yok', subtitle: 'Gösterilecek gönderi bulunamadı.')
                            : ListView.separated(
                                padding: const EdgeInsets.all(12),
                                itemCount: _posts.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 10),
                                itemBuilder: (_, i) {
                                  final p = _posts[i] as Map<String, dynamic>;
                                  final media = (p['media'] as List?) ?? [];
                                  final urls = media.map((m) => widget.api.resolveMediaUrl(m['url'] as String?)).where((u) => u.isNotEmpty).toList();
                                  return SalyaCard(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(child: Text('@${p['username']} · ${p['moderation_status']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13))),
                                            IconButton(
                                              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                              onPressed: () => _deleteItem('/api/v1/admin/posts/${p['id']}', 'Post'),
                                            ),
                                          ],
                                        ),
                                        if (urls.isNotEmpty) ...[
                                          GestureDetector(
                                            onTap: () => SalyaPhotoLightbox.open(context, imageUrls: urls, caption: p['caption'] as String?),
                                            child: ClipRRect(
                                              borderRadius: BorderRadius.circular(8),
                                              child: Image.network(urls.first, height: 140, width: double.infinity, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                        ],
                                        Text((p['caption'] as String?) ?? ''),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                    ),
                  ],
                ),

                // 2. Tüm Post Yorumları
                RefreshIndicator(
                  onRefresh: () => _load(),
                  child: _comments.isEmpty
                      ? const SalyaEmptyState(icon: Icons.comment_outlined, title: 'Yorum yok', subtitle: 'Henüz post yorumu yok.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _comments.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final c = _comments[i] as Map<String, dynamic>;
                            return SalyaCard(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('@${c['username']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                                        Text((c['body'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
                                        if (c['post_caption'] != null)
                                          Text('Post: ${(c['post_caption'] as String).substring(0, ((c['post_caption'] as String).length > 40 ? 40 : (c['post_caption'] as String).length))}', style: const TextStyle(fontSize: 11)),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                    onPressed: () => _deleteItem('/api/v1/admin/comments/${c['id']}', 'Yorum'),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),

                // 3. Tüm Hikayeler
                RefreshIndicator(
                  onRefresh: () => _load(),
                  child: _stories.isEmpty
                      ? const SalyaEmptyState(icon: Icons.auto_stories_outlined, title: 'Hikaye yok', subtitle: 'Aktif hikaye bulunmuyor.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _stories.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final st = _stories[i] as Map<String, dynamic>;
                            final u = widget.api.resolveMediaUrl(st['url'] as String?);
                            return SalyaCard(
                              child: Row(
                                children: [
                                  if (u.isNotEmpty)
                                    GestureDetector(
                                      onTap: () => SalyaPhotoLightbox.open(context, imageUrls: [u], caption: st['caption'] as String?),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.network(u, width: 56, height: 56, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.image)),
                                      ),
                                    ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('@${st['username']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                        if ((st['caption'] as String?)?.isNotEmpty == true) Text(st['caption'] as String, maxLines: 2, overflow: TextOverflow.ellipsis),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                    onPressed: () => _deleteItem('/api/v1/admin/stories/${st['id']}', 'Hikaye'),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),

                // 4. Tüm İlanlar
                RefreshIndicator(
                  onRefresh: () => _load(),
                  child: _listings.isEmpty
                      ? const SalyaEmptyState(icon: Icons.storefront_outlined, title: 'İlan yok', subtitle: 'Sistemde ilan bulunmuyor.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _listings.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final l = _listings[i] as Map<String, dynamic>;
                            return SalyaCard(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            SalyaBadge((l['moderation_status'] as String?) ?? ''),
                                            const SizedBox(width: 6),
                                            Text('@${l['username']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text('${l['title']} · ${l['price_try']} TL', style: const TextStyle(fontWeight: FontWeight.w800)),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                    onPressed: () => _deleteItem('/api/v1/admin/listings/${l['id']}', 'İlan'),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),

                // 5. Gel Etkinlikleri & Katılım İstekleri (Tam Panel Müdahalesi)
                RefreshIndicator(
                  onRefresh: () => _load(),
                  child: _gelEvents.isEmpty
                      ? const SalyaEmptyState(icon: Icons.groups_outlined, title: 'Gel etkinliği yok', subtitle: 'Sistemde aktif veya geçmiş Gel etkinliği bulunmuyor.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _gelEvents.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final ev = _gelEvents[i] as Map<String, dynamic>;
                            final parts = (ev['participants'] as List?) ?? [];
                            final wait = (ev['waitlist'] as List?) ?? [];
                            final allReqs = [...parts, ...wait];
                            return SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SalyaBadge((ev['category'] as String?) ?? 'Gel'),
                                      const SizedBox(width: 6),
                                      SalyaBadge((ev['status'] as String?) ?? '', inverted: true),
                                      const Spacer(),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                        tooltip: 'Etkinliği Sil',
                                        onPressed: () => _deleteItem('/api/v1/admin/gel/${ev['id']}', 'Gel Etkinliği'),
                                      ),
                                    ],
                                  ),
                                  Text((ev['title'] as String?) ?? '', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                                  Text('Kurucu: @${ev['creator_username']} · Konum: ${ev['location_text']} · Kontenjan: ${ev['needed_count']}', style: const TextStyle(fontSize: 12)),
                                  const Divider(height: 16),
                                  Text('Katılım İstekleri & Kadro (${allReqs.length}):', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                                  if (allReqs.isEmpty)
                                    const Padding(padding: EdgeInsets.only(top: 4), child: Text('Henüz katılım isteği yok.', style: TextStyle(fontSize: 12)))
                                  else
                                    ...allReqs.map((raw) {
                                      final req = raw as Map<String, dynamic>;
                                      final st = (req['request_status'] as String?) ?? 'PENDING';
                                      return Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: Row(
                                          children: [
                                            Expanded(child: Text('@${req['username']} ($st)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                                            if (st != 'APPROVED')
                                              TextButton(
                                                onPressed: () => _gelAction(ev['id'] as String, req['user_id'] as String, 'APPROVE'),
                                                child: const Text('Onayla', style: TextStyle(fontSize: 11)),
                                              ),
                                            TextButton(
                                              onPressed: () => _gelAction(ev['id'] as String, req['user_id'] as String, 'REMOVE'),
                                              child: const Text('Çıkar', style: TextStyle(fontSize: 11, color: Colors.redAccent)),
                                            ),
                                          ],
                                        ),
                                      );
                                    }),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

/// Kullanıcı 360° Kontrol Ekranı: Telefon, e-posta, tüm içerikler, PP/Biyo sıfırlama, uyarı, susturma, ban
class PanelUser360Screen extends StatefulWidget {
  final SalyaApiClient api;
  final String userId;

  const PanelUser360Screen({super.key, required this.api, required this.userId});

  @override
  State<PanelUser360Screen> createState() => _PanelUser360ScreenState();
}

class _PanelUser360ScreenState extends State<PanelUser360Screen> {
  Map<String, dynamic>? _data;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/admin/users/${widget.userId}/full');
      if (mounted) setState(() => _data = res);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = _data?['user'] as Map<String, dynamic>?;
    final posts = (_data?['posts'] as List?) ?? [];
    final comments = (_data?['comments'] as List?) ?? [];
    final listings = (_data?['listings'] as List?) ?? [];
    final gelEvents = (_data?['gelEvents'] as List?) ?? [];
    final gelParts = (_data?['gelParticipations'] as List?) ?? [];

    return Scaffold(
      appBar: AppBar(title: Text(u != null ? '360° · @${u['username']}' : 'Kullanıcı 360°')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : u == null
              ? const SalyaEmptyState(icon: Icons.person_off_outlined, title: 'Kullanıcı bulunamadı', subtitle: '')
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                SalyaAvatar(
                                  imageUrl: widget.api.resolveMediaUrl(u['avatar_url'] as String?),
                                  fallbackText: (u['username'] as String?) ?? '?',
                                  radius: 26,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('${u['display_name']} (@${u['username']})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                      Text('Durum: ${u['status']} · Uyarı: ${u['warning_count']}', style: const TextStyle(fontSize: 12)),
                                      if ((u['custom_badge'] as String?)?.isNotEmpty == true) Padding(padding: const EdgeInsets.only(top: 4), child: SalyaBadge(u['custom_badge'] as String, inverted: true)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text('Tel: ${u['phone_e164'] ?? '-'}', style: const TextStyle(fontSize: 12)),
                            Text('E-posta: ${u['email'] ?? '-'}', style: const TextStyle(fontSize: 12)),
                            if ((u['bio'] as String?)?.isNotEmpty == true) Text('Biyo: ${u['bio']}', style: const TextStyle(fontSize: 12)),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                SalyaButton(
                                  label: 'Etiket / Rol Ver',
                                  onPressed: () async {
                                    final badgeCtrl = TextEditingController(text: (u['custom_badge'] as String?) ?? '');
                                    const validRoles = <String>{
                                      '',
                                      'DORM_OFFICER',
                                      'LAUNDRY_STAFF',
                                      'TECH_STAFF',
                                      'FLOOR_REP',
                                      'technical_staff',
                                      'kitchen_staff',
                                    };
                                    final rawRole = (u['staff_role'] as String?) ?? '';
                                    String role = validRoles.contains(rawRole) ? rawRole : '';
                                    await showDialog(
                                      context: context,
                                      builder: (ctx) => StatefulBuilder(
                                        builder: (ctx, setSt) => AlertDialog(
                                          title: const Text('Resmi Etiket & Görevli Rolü'),
                                          content: SingleChildScrollView(
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 6,
                                                  children: ['Yönetici', 'Yurt Memuru', 'Çamaşırhane Görevlisi', 'Teknik Personel', 'Kat Sorumlusu', 'Blok Temsilcisi', 'Yemekhane Görevlisi', 'Kurucu']
                                                      .map((preset) => ActionChip(label: Text(preset), onPressed: () => setSt(() => badgeCtrl.text = preset)))
                                                      .toList(),
                                                ),
                                                const SizedBox(height: 10),
                                                TextField(controller: badgeCtrl, decoration: const InputDecoration(labelText: 'Profil Etiketi (boş bırakırsan kaldırılır)')),
                                                const SizedBox(height: 10),
                                                DropdownButtonFormField<String>(
                                                  value: validRoles.contains(role) ? role : '',
                                                  decoration: const InputDecoration(labelText: 'Web Panel Yetkisi'),
                                                  items: const [
                                                    DropdownMenuItem(value: '', child: Text('Yok (Sadece Etiket)')),
                                                    DropdownMenuItem(value: 'DORM_OFFICER', child: Text('Yurt Memuru (/yurt-yonetimi)')),
                                                    DropdownMenuItem(value: 'LAUNDRY_STAFF', child: Text('Çamaşırhane Görevlisi (/camasirhane-ekrani)')),
                                                    DropdownMenuItem(value: 'TECH_STAFF', child: Text('Teknik Personel (/yurt-yonetimi)')),
                                                    DropdownMenuItem(value: 'technical_staff', child: Text('Teknik Bakım Ekibi (İdare App)')),
                                                    DropdownMenuItem(value: 'FLOOR_REP', child: Text('Kat & Blok Sorumlusu')),
                                                    DropdownMenuItem(value: 'kitchen_staff', child: Text('Yemekhane Görevlisi (Salt-Okunur)')),
                                                  ],
                                                  onChanged: (v) => setSt(() => role = v ?? ''),
                                                ),
                                              ],
                                            ),
                                          ),
                                          actions: [
                                            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
                                            SalyaButton(
                                              label: 'Kaydet',
                                              onPressed: () async {
                                                await widget.api.patch('/api/v1/admin/users/${u['id']}/badge', {
                                                  'customBadge': badgeCtrl.text.trim(),
                                                  'staffRole': role,
                                                });
                                                if (ctx.mounted) Navigator.pop(ctx);
                                                _load();
                                              },
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                SalyaButton(
                                  label: 'PP Sıfırla',
                                  outlined: true,
                                  onPressed: () async {
                                    await widget.api.delete('/api/v1/admin/users/${u['id']}/avatar');
                                    _load();
                                  },
                                ),
                                SalyaButton(
                                  label: 'Biyo Sil',
                                  outlined: true,
                                  onPressed: () async {
                                    await widget.api.delete('/api/v1/admin/users/${u['id']}/bio');
                                    _load();
                                  },
                                ),
                                SalyaButton(
                                  label: 'Uyar',
                                  outlined: true,
                                  onPressed: () async {
                                    await widget.api.post('/api/v1/admin/users/${u['id']}/warn', {});
                                    _load();
                                  },
                                ),
                                SalyaButton(
                                  label: '24s Sustur',
                                  outlined: true,
                                  onPressed: () async {
                                    await widget.api.post('/api/v1/admin/users/${u['id']}/restrict', {'hours': 24});
                                    _load();
                                  },
                                ),
                                SalyaButton(
                                  label: u['status'] == 'BANNED' ? 'Ban Kaldır' : 'Banla',
                                  onPressed: () async {
                                    if (u['status'] == 'BANNED') {
                                      await widget.api.post('/api/v1/admin/users/${u['id']}/unban');
                                    } else {
                                      await widget.api.post('/api/v1/admin/users/${u['id']}/ban', {'reason': 'Panel 360° müdahalesi'});
                                    }
                                    _load();
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text('Postlar (${posts.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
                      ...posts.map((raw) {
                        final p = raw as Map<String, dynamic>;
                        return ListTile(
                          dense: true,
                          title: Text((p['caption'] as String?) ?? '(Fotoğraflı post)', maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                            onPressed: () async {
                              await widget.api.delete('/api/v1/admin/posts/${p['id']}');
                              _load();
                            },
                          ),
                        );
                      }),
                      const Divider(),
                      Text('Yorumlar (${comments.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
                      ...comments.map((raw) {
                        final c = raw as Map<String, dynamic>;
                        return ListTile(
                          dense: true,
                          title: Text((c['body'] as String?) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                            onPressed: () async {
                              await widget.api.delete('/api/v1/admin/comments/${c['id']}');
                              _load();
                            },
                          ),
                        );
                      }),
                      const Divider(),
                      Text('İlanlar (${listings.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
                      ...listings.map((raw) {
                        final l = raw as Map<String, dynamic>;
                        return ListTile(
                          dense: true,
                          title: Text('${l['title']} (${l['moderation_status']})', maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                            onPressed: () async {
                              await widget.api.delete('/api/v1/admin/listings/${l['id']}');
                              _load();
                            },
                          ),
                        );
                      }),
                      const Divider(),
                      Text('Gel Etkinlikleri (${gelEvents.length}) & Katılımları (${gelParts.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
                      ...gelEvents.map((raw) {
                        final g = raw as Map<String, dynamic>;
                        return ListTile(
                          dense: true,
                          title: Text('${g['title']} (${g['status']})', maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                            onPressed: () async {
                              await widget.api.delete('/api/v1/admin/gel/${g['id']}');
                              _load();
                            },
                          ),
                        );
                      }),
                      ...gelParts.map((raw) {
                        final gp = raw as Map<String, dynamic>;
                        return ListTile(
                          dense: true,
                          title: Text('Katılım: ${gp['title']} (${gp['request_status']})', maxLines: 1, overflow: TextOverflow.ellipsis),
                        );
                      }),
                    ],
                  ),
                ),
    );
  }
}
