import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'dm_chat_screen.dart';
import 'extras_screens.dart';
import 'post_detail_screen.dart';
import 'settings_screen.dart';
import 'v3_hub_screen.dart';

/// P0.5 + P1.3 + V3.5: Kendi profilin (avatar yükleme + İlanlarım + Kaydedilenler) VEYA başkasının profili (Mesaj/Engelle/Sustur/Şikayet)
class ProfileScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;
  final String? userIdOrUsername;
  final ThemeMode? themeMode;
  final Future<void> Function(ThemeMode)? onThemeChanged;
  final VoidCallback? onLoggedOut;

  const ProfileScreen({
    super.key,
    required this.api,
    this.realtime,
    this.userIdOrUsername,
    this.themeMode,
    this.onThemeChanged,
    this.onLoggedOut,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> with SingleTickerProviderStateMixin {
  Map<String, dynamic>? _profile;
  Map<String, dynamic>? _laundryMyActive;
  String? _error;
  bool _loading = true;
  bool _uploadingAvatar = false;
  StreamSubscription? _wsSub;
  late TabController _tabCtrl;

  String get _targetIdent {
    final raw = widget.userIdOrUsername?.trim().replaceAll(RegExp(r'^@+'), '').trim();
    if (raw != null && raw.isNotEmpty) return Uri.encodeComponent(raw);
    final uid = (widget.api.currentUser?['id']?.toString() ?? '').trim();
    if (uid.isNotEmpty) return Uri.encodeComponent(uid);
    final uname = (widget.api.currentUser?['username']?.toString() ?? '').trim();
    return uname.isNotEmpty ? Uri.encodeComponent(uname) : 'me';
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userIdOrUsername != widget.userIdOrUsername) {
      _load();
    }
  }

  bool get _isOwnTab => widget.userIdOrUsername == null;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 3, vsync: this);
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      final t = ev['type'];
      if (t == 'FEED_UPDATED' || t == 'LISTING_UPDATED' || t == 'PROFILE_UPDATED' || t == 'GEL_UPDATED') {
        _load(silent: true);
      }
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (_targetIdent.isEmpty || !mounted) return;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await widget.api.get('/api/v1/profiles/$_targetIdent');
      Map<String, dynamic>? lnd;
      if (_isOwnTab) {
        try {
          lnd = await widget.api.get('/api/v1/laundry/my-active');
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _profile = res;
          _laundryMyActive = lnd;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirmAndDelete(String title, String path) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: const Text('Bu içeriği kalıcı olarak silmek istediğinize emin misiniz?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          SalyaButton(label: 'Sil', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.delete(path);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('İçerik kalıcı olarak silindi.')));
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _pickAndUploadAvatar() async {
    final edited = await SalyaPhotoPicker.pickAndEdit(
      context,
      mode: SalyaCropMode.avatar,
      title: 'Profil Fotoğrafı',
    );
    if (edited == null || !mounted) return;
    final x = edited;
    setState(() => _uploadingAvatar = true);
    try {
      final res = await widget.api.postMultipart(
        '/api/v1/users/me/avatar',
        fields: {},
        imageFiles: [File(x.path)],
        fileField: 'avatar',
      );
      await widget.api.updateCachedUser({'avatar_url': res['avatarUrl']});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profil fotoğrafı güncellendi.')));
      }
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  Future<void> _startDm(Map<String, dynamic> u) async {
    try {
      final res = await widget.api.post('/api/v1/dm/start', {'recipientId': u['id']});
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => DmChatScreen(
            api: widget.api,
            realtime: widget.realtime,
            threadId: res['threadId'] as String,
            peerId: u['id'] as String,
            peerUsername: u['username'] as String,
            peerDisplayName: u['display_name'] as String?,
            peerAvatarUrl: u['avatar_url'] as String?,
          ),
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _toggleBlock(String uid) async {
    try {
      final res = await widget.api.post('/api/v1/users/$uid/block');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res['blocked'] == true ? 'Kullanıcı engellendi.' : 'Engel kaldırıldı.')),
        );
      }
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _toggleMute(String uid) async {
    try {
      final res = await widget.api.post('/api/v1/users/$uid/mute');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res['muted'] == true ? 'Kullanıcı susturuldu.' : 'Susturma kaldırıldı.')),
        );
      }
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _reportUser(String uid) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kullanıcıyı Şikayet Et'),
        content: TextField(controller: ctrl, decoration: const InputDecoration(hintText: 'Şikayet nedeni')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          SalyaButton(label: 'Gönder', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || ctrl.text.trim().isEmpty) return;
    try {
      await widget.api.post('/api/v1/reports', {
        'entityType': 'USER',
        'entityId': uid,
        'reason': ctrl.text.trim(),
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Şikayet PanelTagram\'a iletildi.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  String _statusLabel(String? st) {
    if (st == 'PENDING_MODERATION') return 'Onay Bekliyor';
    if (st == 'REJECTED') return 'Reddedildi';
    return 'Yayında';
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _tabCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final u = _profile?['user'] as Map<String, dynamic>?;
    final isSelf = _profile?['isSelf'] == true || _isOwnTab;
    final isBlocked = _profile?['isBlocked'] == true;
    final isMuted = _profile?['isMuted'] == true;
    final posts = (_profile?['posts'] as List?) ?? [];
    final listings = (_profile?['listings'] as List?) ?? [];
    final events = (_profile?['events'] as List?) ?? [];
    final avUrl = widget.api.resolveMediaUrl(u?['avatar_url'] as String?);

    final appBarActions = <Widget>[
      if (isSelf)
        IconButton(
          icon: const Icon(Icons.bookmark_border),
          tooltip: 'Kaydedilenler',
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SavedScreen(api: widget.api))),
        ),
      if (isSelf && widget.onThemeChanged != null && widget.onLoggedOut != null)
        IconButton(
          icon: const Icon(Icons.settings_outlined),
          tooltip: 'Profil & Uygulama Ayarları',
          onPressed: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SettingsScreen(
                  api: widget.api,
                  themeMode: widget.themeMode ?? ThemeMode.system,
                  onThemeChanged: widget.onThemeChanged!,
                  onLoggedOut: widget.onLoggedOut!,
                ),
              ),
            );
            if (mounted && widget.api.isAuthenticated) {
              _load(silent: true);
            }
          },
        ),
    ];

    if (_loading || u == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(u != null ? '@${u['username']}' : 'Profil'),
          actions: appBarActions,
        ),
        body: _loading
            ? const SalyaListSkeleton()
            : Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SalyaEmptyState(
                        icon: _error != null ? Icons.wifi_off_outlined : Icons.person_off_outlined,
                        title: _error != null ? 'Profil yüklenemedi' : 'Profil bulunamadı',
                        subtitle: _error ?? 'Kullanıcı hesabı aktif olmayabilir.',
                      ),
                      const SizedBox(height: 12),
                      SalyaButton(label: 'Tekrar Dene', icon: Icons.refresh, onPressed: _load),
                    ],
                  ),
                ),
              ),
      );
    }

    final avatarHeroTag = 'profile_avatar_${u['id'] ?? u['username']}_0';

    return Scaffold(
      body: RefreshIndicator(
        notificationPredicate: (n) => n.depth == 2,
        onRefresh: () => _load(silent: true),
        child: NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) => [
            SliverAppBar(
              pinned: true,
              floating: false,
              elevation: 0,
              scrolledUnderElevation: 0.5,
              title: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: 1.0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (innerBoxIsScrolled) ...[
                      SalyaAvatar(
                        imageUrl: avUrl,
                        fallbackText: (u['username'] as String?) ?? '?',
                        radius: 13,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        '@${u['username']}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              actions: appBarActions,
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                child: Container(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: cs.outline.withValues(alpha: 0.25)),
                  ),
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                    Row(
                      children: [
                        Stack(
                          children: [
                            Hero(
                              tag: avatarHeroTag,
                              child: SalyaAvatar(
                                imageUrl: avUrl,
                                fallbackText: (u['username'] as String?) ?? '?',
                                radius: 36,
                                onTap: avUrl.isNotEmpty
                                    ? () => SalyaPhotoLightbox.open(
                                          context,
                                          imageUrls: [avUrl],
                                          caption: '@${u['username']}',
                                          heroTagPrefix: 'profile_avatar_${u['id'] ?? u['username']}',
                                        )
                                    : (isSelf ? _pickAndUploadAvatar : null),
                              ),
                            ),
                                    if (isSelf)
                                      Positioned(
                                        right: 0,
                                        bottom: 0,
                                        child: GestureDetector(
                                          onTap: _uploadingAvatar ? null : _pickAndUploadAvatar,
                                          child: Container(
                                            padding: const EdgeInsets.all(5),
                                            decoration: BoxDecoration(
                                              color: cs.primary,
                                              shape: BoxShape.circle,
                                              border: Border.all(color: cs.surface, width: 2),
                                            ),
                                            child: _uploadingAvatar
                                                ? SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                                                : Icon(Icons.camera_alt, size: 13, color: cs.onPrimary),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text((u['display_name'] as String?) ?? '', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                                      Text('@${u['username']} · ${u['dorm_name'] ?? ''}', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65))),
                                      const SizedBox(height: 6),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        children: [
                                          if ((u['custom_badge'] as String?)?.isNotEmpty == true) SalyaBadge(u['custom_badge'] as String, inverted: true),
                                          if ((u['block_room'] as String?)?.isNotEmpty == true) SalyaBadge('Oda ${u['block_room']}'),
                                          if (u['trustBadge'] != null) SalyaBadge('${u['trustBadge']} (${u['reputationScore'] ?? 0})'),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if ((u['bio'] as String?)?.isNotEmpty == true) ...[
                              const SizedBox(height: 10),
                              Text(u['bio'] as String, style: const TextStyle(fontSize: 13)),
                            ],
                            if (!isSelf) ...[
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  SalyaButton(label: 'Mesaj Gönder', icon: Icons.chat_bubble_outline, onPressed: () => _startDm(u)),
                                  SalyaButton(
                                    label: isBlocked ? 'Engeli Kaldır' : 'Engelle',
                                    outlined: true,
                                    onPressed: () => _toggleBlock(u['id'] as String),
                                  ),
                                  SalyaButton(
                                    label: isMuted ? 'Sesi Aç' : 'Sustur',
                                    outlined: true,
                                    onPressed: () => _toggleMute(u['id'] as String),
                                  ),
                                  SalyaButton(
                                    label: 'Şikayet Et',
                                    outlined: true,
                                    onPressed: () => _reportUser(u['id'] as String),
                                  ),
                                ],
                              ),
                            ],
                              if (isSelf && _laundryMyActive != null) ...[
                                const SizedBox(height: 10),
                                Builder(builder: (ctx) {
                                  final bookings = (_laundryMyActive?['bookings'] as List?) ?? [];
                                  final q = _laundryMyActive?['weeklyQuotaStatus'] as Map<String, dynamic>?;
                                  final pen = _laundryMyActive?['penalty'] as Map<String, dynamic>?;
                                  final hasActive = bookings.isNotEmpty;
                                  final label = hasActive
                                      ? 'Aktif Çamaşır Randevun Var · QR Kodunu Aç'
                                      : (pen != null
                                          ? (pen['mode'] == 'BLOCKED_WEEK'
                                              ? 'Haftalık Çamaşır Hakkı Kapalı (Ceza)'
                                              : 'Bu Hafta Sadece Yedek Listesi Aktif')
                                          : (q?['canBook'] == true
                                              ? 'Haftalık Çamaşır Hakkın: 1 / 1 Hazır'
                                              : 'Haftalık Çamaşır Hakkın Kullanıldı'));
                                  return InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(builder: (_) => V3HubScreen(api: widget.api, realtime: widget.realtime)),
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                      decoration: BoxDecoration(
                                        color: hasActive ? cs.primary : cs.surface,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            hasActive ? Icons.qr_code_2 : Icons.local_laundry_service_outlined,
                                            size: 18,
                                            color: hasActive ? cs.onPrimary : cs.onSurface,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              label,
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w800,
                                                color: hasActive ? cs.onPrimary : cs.onSurface,
                                              ),
                                            ),
                                          ),
                                          Icon(
                                            Icons.chevron_right,
                                            size: 18,
                                            color: hasActive ? cs.onPrimary : cs.onSurface.withValues(alpha: 0.5),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }),
                              ],
                            ],
                      ),
                    ),
                  ),
                ),
                SliverPersistentHeader(
                    pinned: true,
                    delegate: _StickyTabBarDelegate(
                      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
                      tabBar: TabBar(
                        controller: _tabCtrl,
                        tabs: [
                          Tab(text: 'Postlar (${posts.length})'),
                          Tab(text: isSelf ? 'İlanlarım (${listings.length})' : 'İlanlar (${listings.length})'),
                          Tab(text: 'Gel (${events.length})'),
                        ],
                      ),
                    ),
                  ),
                ],
                body: TabBarView(
                  controller: _tabCtrl,
                  children: [
                    posts.isEmpty
                        ? const SalyaEmptyState(icon: Icons.photo_library_outlined, title: 'Gönderi yok', subtitle: 'Henüz paylaşılmış gönderi bulunmuyor.')
                        : GridView.builder(
                            padding: EdgeInsets.fromLTRB(10, 10, 10, MediaQuery.viewPaddingOf(context).bottom + 104),
                                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 2,
                                      crossAxisSpacing: 8,
                                      mainAxisSpacing: 8,
                                      childAspectRatio: 0.85,
                                    ),
                                    itemCount: posts.length,
                                    itemBuilder: (ctx, i) {
                                      final p = posts[i] as Map<String, dynamic>;
                                      final media = (p['media'] as List?) ?? [];
                                      final urls = media
                                          .map((m) => widget.api.resolveMediaUrl((m['thumb_url'] as String?) ?? (m['url'] as String?)))
                                          .where((e) => e.isNotEmpty)
                                          .toList();
                                      return SalyaCard(
                                        padding: EdgeInsets.zero,
                                        onTap: () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => PostDetailScreen(
                                              api: widget.api,
                                              realtime: widget.realtime,
                                              postId: p['id'] as String,
                                            ),
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Expanded(
                                              child: urls.isNotEmpty
                                                  ? Stack(
                                                      fit: StackFit.expand,
                                                      children: [
                                                        ClipRRect(
                                                          borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                                                          child: Image.network(
                                                            urls.first,
                                                            fit: BoxFit.cover,
                                                            errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
                                                          ),
                                                        ),
                                                        if (urls.length > 1)
                                                          const Positioned(
                                                            right: 6,
                                                            top: 6,
                                                            child: SalyaBadge('Çoklu', inverted: true),
                                                          ),
                                                      ],
                                                    )
                                                  : Padding(
                                                      padding: const EdgeInsets.all(10),
                                                      child: Center(
                                                        child: Text(
                                                          (p['caption'] as String?) ?? '',
                                                          maxLines: 5,
                                                          overflow: TextOverflow.ellipsis,
                                                          style: const TextStyle(fontSize: 13),
                                                        ),
                                                      ),
                                                    ),
                                            ),
                                            Padding(
                                              padding: const EdgeInsets.all(8),
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  if (urls.isNotEmpty && ((p['caption'] as String?)?.isNotEmpty == true))
                                                    Text(
                                                      p['caption'] as String,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                                    ),
                                                  Text(
                                                    '${p['likes_count'] ?? 0} beğeni · ${p['comments_count'] ?? 0} yorum',
                                                    style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6)),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                            listings.isEmpty
                                ? const SalyaEmptyState(icon: Icons.storefront_outlined, title: 'İlan yok', subtitle: 'Henüz oluşturulmuş ilan bulunmuyor.')
                                : ListView.separated(
                                    padding: const EdgeInsets.all(12),
                                    itemCount: listings.length,
                                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                                    itemBuilder: (ctx, i) {
                                      final l = listings[i] as Map<String, dynamic>;
                                      final media = (l['media'] as List?) ?? [];
                                      final urls = media.map((m) => widget.api.resolveMediaUrl(m['url'] as String?)).where((e) => e.isNotEmpty).toList();
                                      return SalyaCard(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(child: Text((l['title'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w800))),
                                                SalyaBadge(_statusLabel(l['moderation_status'] as String?)),
                                                if (isSelf)
                                                  IconButton(
                                                    icon: const Icon(Icons.delete_outline, size: 18),
                                                    tooltip: 'İlanı Sil',
                                                    onPressed: () => _confirmAndDelete('İlanı Sil', '/api/v1/listings/${l['id']}'),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Text('${l['price_try'] ?? 0} TL · ${l['category'] ?? ''}'),
                                            if ((l['rejection_reason'] as String?)?.isNotEmpty == true) ...[
                                              const SizedBox(height: 6),
                                              Text('Red nedeni: ${l['rejection_reason']}', style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                                            ],
                                            if (urls.isNotEmpty) ...[
                                              const SizedBox(height: 8),
                                              GestureDetector(
                                                onTap: () => SalyaPhotoLightbox.open(context, imageUrls: urls, caption: l['title'] as String?),
                                                child: ClipRRect(
                                                  borderRadius: BorderRadius.circular(10),
                                                  child: Image.network(urls.first, height: 140, width: double.infinity, fit: BoxFit.cover),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                            events.isEmpty
                                ? const SalyaEmptyState(icon: Icons.groups_outlined, title: 'Etkinlik yok', subtitle: 'Henüz oluşturulmuş Gel etkinliği yok.')
                                : ListView.separated(
                                    padding: const EdgeInsets.all(12),
                                    itemCount: events.length,
                                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                                    itemBuilder: (ctx, i) {
                                      final ev = events[i] as Map<String, dynamic>;
                                      return SalyaCard(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(child: Text((ev['title'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w800))),
                                                if (isSelf)
                                                  IconButton(
                                                    icon: const Icon(Icons.delete_outline, size: 18),
                                                    tooltip: 'Etkinliği Sil',
                                                    onPressed: () => _confirmAndDelete('Etkinliği Sil', '/api/v1/gel/${ev['id']}'),
                                                  ),
                                              ],
                                            ),
                                            Text('${ev['category']} · ${ev['location_text']}'),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                          ],
                        ),
                      ),
                    ),
    );
  }
}

class _StickyTabBarDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;
  final Color backgroundColor;

  const _StickyTabBarDelegate({
    required this.tabBar,
    required this.backgroundColor,
  });

  @override
  double get minExtent => tabBar.preferredSize.height;

  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      color: backgroundColor,
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(covariant _StickyTabBarDelegate oldDelegate) {
    return tabBar != oldDelegate.tabBar || backgroundColor != oldDelegate.backgroundColor;
  }
}
