import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'profile_screen.dart';

class ListingsScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const ListingsScreen({super.key, required this.api, this.realtime});

  @override
  State<ListingsScreen> createState() => _ListingsScreenState();
}

class _ListingsScreenState extends State<ListingsScreen> {
  List<dynamic> _items = [];
  bool _loading = true;
  String _typeFilter = 'ALL'; // ALL | PRODUCT | SERVICE | SWAP
  String _serviceCatFilter = '';
  bool _gridMode = true;
  StreamSubscription? _wsSub;

  static const _serviceCategories = [
    'Yurt Berberi',
    'Özel Ders',
    'Teknik Tamir',
    'Terzi / Ütü',
    'Çeviri / Sunum',
    'Diğer Hizmet',
  ];

  static const _productCategories = [
    'Elektronik',
    'Kitap & Ders',
    'Oda & Ev Eşyası',
    'Giyim',
    'Spor',
    'Diğer',
  ];

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'LISTING_UPDATED') _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final q = <String, String>{};
      if (_typeFilter == 'SWAP') {
        q['swapOnly'] = 'true';
      } else if (_typeFilter != 'ALL') {
        q['listingType'] = _typeFilter;
      }
      if (_typeFilter == 'SERVICE' && _serviceCatFilter.isNotEmpty) q['serviceCategory'] = _serviceCatFilter;
      final res = await widget.api.get('/api/v1/listings', q.isEmpty ? null : q);
      if (mounted) setState(() => _items = (res['items'] as List?) ?? []);
    } catch (e) {
      if (!silent && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showMyListings() async {
    try {
      final res = await widget.api.get('/api/v1/listings/mine');
      final mine = (res['items'] as List?) ?? [];
      if (!mounted) return;
      showModalBottomSheet(
        context: context,
      useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.65,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('İlanlarım (Onay Durumları)', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                Expanded(
                  child: mine.isEmpty
                      ? const SalyaEmptyState(icon: Icons.storefront_outlined, title: 'İlanın yok', subtitle: 'Yeni ilan oluşturduğunda burada onay durumunu görebilirsin.')
                      : ListView.separated(
                          itemCount: mine.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final l = mine[i] as Map<String, dynamic>;
                            final st = l['moderation_status'] as String?;
                            final label = st == 'PENDING_MODERATION'
                                ? 'Onay Bekliyor'
                                : (st == 'REJECTED' ? 'Reddedildi' : 'Yayında');
                            return SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(child: Text((l['title'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w800))),
                                      SalyaBadge(label),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text('${l['price_try'] ?? 0} TL · ${l['category'] ?? ''}'),
                                  if ((l['rejection_reason'] as String?)?.isNotEmpty == true)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text('Red nedeni: ${l['rejection_reason']}', style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _createListingSheet() async {
    String category = _productCategories.first;
    String condition = 'AZ_KULLANILMIS';
    final titleCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final List<File> photos = [];
    bool sending = false;
    String? formError;

    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Yeni İlan Oluştur (Panel Onaylı)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                if (formError != null) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.12),
                      border: Border.all(color: Colors.redAccent),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      formError!,
                      style: const TextStyle(color: Colors.redAccent, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                DropdownButtonFormField<String>(
                  value: category,
                  decoration: const InputDecoration(labelText: 'Ürün Kategorisi'),
                  items: _productCategories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: (v) => setSt(() => category = v ?? category),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: condition,
                  decoration: const InputDecoration(labelText: 'Durum'),
                  items: const [
                    DropdownMenuItem(value: 'SIFIR', child: Text('Sıfır')),
                    DropdownMenuItem(value: 'AZ_KULLANILMIS', child: Text('Az Kullanılmış')),
                    DropdownMenuItem(value: 'IYI', child: Text('İyi')),
                    DropdownMenuItem(value: 'ORTA', child: Text('Orta')),
                  ],
                  onChanged: (v) => setSt(() => condition = v ?? condition),
                ),
                const SizedBox(height: 8),
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Başlık (en az 3 karakter)')),
                const SizedBox(height: 8),
                TextField(controller: priceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Fiyat (TL)')),
                const SizedBox(height: 8),
                TextField(controller: descCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Açıklama (en az 5 karakter; telefon/link yasak)')),
                if (photos.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 74,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: photos.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) => Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.file(photos[idx], width: 74, height: 74, fit: BoxFit.cover),
                          ),
                          Positioned(
                            top: 2,
                            right: 2,
                            child: GestureDetector(
                              onTap: () => setSt(() => photos.removeAt(idx)),
                              child: Container(
                                decoration: const BoxDecoration(color: Colors.black87, shape: BoxShape.circle),
                                padding: const EdgeInsets.all(2),
                                child: const Icon(Icons.close, size: 14, color: Colors.white),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    SalyaButton(
                      label: 'Fotoğraf (${photos.length}/4)',
                      outlined: true,
                      icon: Icons.add_a_photo_outlined,
                      onPressed: photos.length >= 4
                          ? null
                          : () async {
                              final edited = await SalyaPhotoPicker.pickAndEdit(
                                ctx,
                                mode: SalyaCropMode.post,
                                title: 'İlan Fotoğrafı Ekle',
                              );
                              if (edited != null && photos.length < 4) {
                                setSt(() => photos.add(edited));
                              }
                            },
                    ),
                    const Spacer(),
                    SalyaButton(
                      label: 'Onaya Gönder',
                      loading: sending,
                      onPressed: () async {
                        final title = titleCtrl.text.trim();
                        final desc = descCtrl.text.trim();
                        if (title.length < 3) {
                          setSt(() => formError = 'Başlık en az 3 karakter olmalıdır.');
                          return;
                        }
                        if (desc.length < 5) {
                          setSt(() => formError = 'Açıklama en az 5 karakter olmalıdır.');
                          return;
                        }
                        setSt(() {
                          sending = true;
                          formError = null;
                        });
                        try {
                          final cleanPrice = priceCtrl.text.trim().replaceAll(RegExp(r'[^0-9]'), '');
                          await widget.api.postMultipart(
                            '/api/v1/listings',
                            fields: {
                              'listingType': 'PRODUCT',
                              'category': category,
                              'condition': condition,
                              'title': title,
                              'priceTry': cleanPrice.isEmpty ? '0' : cleanPrice,
                              'description': desc,
                              'isSwap': 'false',
                            },
                            imageFiles: photos,
                            fileField: 'photos',
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('İlanın PanelTagram onay kuyruğuna gönderildi! Onaylandığında bildirim alacaksın.')),
                            );
                          }
                        } catch (e) {
                          setSt(() {
                            sending = false;
                            formError = e.toString().replaceFirst('Exception: ', '');
                          });
                        }
                      },
                    ),
                  ],
                ),
              ],
            ),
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final topInset = MediaQuery.paddingOf(context).top + kToolbarHeight;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: SalyaGlassAppBar(
        title: const Text('İlanlar'),
        actions: [
          IconButton(
            icon: Icon(_gridMode ? Icons.view_agenda_outlined : Icons.grid_view_rounded, size: 20),
            tooltip: _gridMode ? 'Liste Görünümü' : 'Vitrin Görünümü',
            onPressed: () {
              SalyaHaptics.select();
              setState(() => _gridMode = !_gridMode);
            },
          ),
          TextButton.icon(
            onPressed: _showMyListings,
            icon: const Icon(Icons.list_alt, size: 18),
            label: const Text('İlanlarım'),
          ),
        ],
      ),
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 76),
        child: FloatingActionButton.extended(
          onPressed: _createListingSheet,
          icon: const Icon(Icons.add),
          label: const Text('İlan Ver'),
        ),
      ),
      body: Column(
        children: [
          SizedBox(height: topInset),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('Tümü'),
                  selected: _typeFilter == 'ALL',
                  onSelected: (_) {
                    setState(() {
                      _typeFilter = 'ALL';
                      _serviceCatFilter = '';
                    });
                    _load();
                  },
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Ürün İlanları'),
                  selected: _typeFilter == 'PRODUCT',
                  onSelected: (_) {
                    setState(() {
                      _typeFilter = 'PRODUCT';
                      _serviceCatFilter = '';
                    });
                    _load();
                  },
                ),

              ],
            ),
          ),
          if (false)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
              child: Row(
                children: [
                  FilterChip(
                    label: const Text('Tüm Hizmetler'),
                    selected: _serviceCatFilter.isEmpty,
                    onSelected: (_) {
                      setState(() => _serviceCatFilter = '');
                      _load();
                    },
                  ),
                  ..._serviceCategories.map((sc) => Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: FilterChip(
                          label: Text(sc),
                          selected: _serviceCatFilter == sc,
                          onSelected: (_) {
                            setState(() => _serviceCatFilter = sc);
                            _load();
                          },
                        ),
                      )),
                ],
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _load(),
              child: _loading
                  ? const SalyaListSkeleton()
                  : _items.isEmpty
                      ? const SalyaEmptyState(
                          icon: Icons.storefront_outlined,
                          title: 'Onaylı ilan bulunamadı',
                          subtitle: 'İlk ürün veya hizmet ilanını ver; PanelTagram onayından sonra burada yayınlanır.',
                        )
                      : _gridMode
                          ? GridView.builder(
                              padding: EdgeInsets.fromLTRB(12, 8, 12, MediaQuery.viewPaddingOf(context).bottom + 156),
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 10,
                                childAspectRatio: 0.72,
                              ),
                              itemCount: _items.length,
                              itemBuilder: (ctx, i) {
                                final l = _items[i] as Map<String, dynamic>;
                                final media = (l['media'] as List?) ?? [];
                                final urls = media
                                    .map((m) => widget.api.resolveMediaUrl(m['url'] as String?))
                                    .where((u) => u.isNotEmpty)
                                    .toList();
                                final isService = l['listing_type'] == 'SERVICE';
                                final priceText = l['price_text'] as String?;
                                final cs = Theme.of(ctx).colorScheme;
                                final accent = SalyaTheme.accentText(ctx);
                                final heroPrefix = 'listing_${l['id']}';

                                return SalyaStaggeredItem(
                                  index: i,
                                  child: SalyaCard(
                                    padding: EdgeInsets.zero,
                                    onTap: () {
                                      if (urls.isNotEmpty) {
                                        SalyaPhotoLightbox.open(
                                          ctx,
                                          imageUrls: urls,
                                          caption: '${l['title'] ?? ''}${priceText != null && priceText.isNotEmpty ? ' · $priceText' : ''}',
                                          heroTagPrefix: heroPrefix,
                                        );
                                      } else {
                                        Navigator.push(
                                          ctx,
                                          MaterialPageRoute(
                                            builder: (_) => ProfileScreen(
                                              api: widget.api,
                                              realtime: widget.realtime,
                                              userIdOrUsername: (l['seller_id'] as String?) ?? (l['seller_username'] as String),
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          flex: 5,
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              ClipRRect(
                                                borderRadius: const BorderRadius.vertical(top: Radius.circular(13)),
                                                child: urls.isNotEmpty
                                                    ? Hero(
                                                        tag: '${heroPrefix}_0',
                                                        child: Image.network(
                                                          urls.first,
                                                          fit: BoxFit.cover,
                                                          errorBuilder: (_, __, ___) => Container(
                                                            color: cs.surfaceContainerHighest,
                                                            child: Icon(Icons.storefront_outlined, size: 32, color: cs.onSurface.withValues(alpha: 0.4)),
                                                          ),
                                                        ),
                                                      )
                                                    : Container(
                                                        color: SalyaTheme.accentSoft(ctx),
                                                        child: Icon(
                                                          isService ? Icons.handyman_outlined : Icons.storefront_outlined,
                                                          size: 36,
                                                          color: accent,
                                                        ),
                                                      ),
                                              ),
                                              if (priceText != null && priceText.isNotEmpty)
                                                Positioned(
                                                  top: 8,
                                                  right: 8,
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                    decoration: BoxDecoration(
                                                      color: Colors.black.withValues(alpha: 0.72),
                                                      borderRadius: BorderRadius.circular(12),
                                                      border: Border.all(color: SalyaTheme.voltLime.withValues(alpha: 0.65), width: 0.9),
                                                    ),
                                                    child: Text(
                                                      priceText,
                                                      style: const TextStyle(
                                                        color: SalyaTheme.voltLime,
                                                        fontSize: 11,
                                                        fontWeight: FontWeight.w900,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              if (isService)
                                                Positioned(
                                                  top: 8,
                                                  left: 8,
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: Colors.black.withValues(alpha: 0.68),
                                                      borderRadius: BorderRadius.circular(8),
                                                    ),
                                                    child: const Text(
                                                      'HİZMET',
                                                      style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w800),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        Expanded(
                                          flex: 4,
                                          child: Padding(
                                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      '${l['title'] ?? ''}',
                                                      maxLines: 2,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, height: 1.2),
                                                    ),
                                                    const SizedBox(height: 3),
                                                    Text(
                                                      '${l['category'] ?? ''}',
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6)),
                                                    ),
                                                  ],
                                                ),
                                                Row(
                                                  children: [
                                                    SalyaAvatar(
                                                      imageUrl: widget.api.resolveMediaUrl(l['seller_avatar_url'] as String?),
                                                      fallbackText: (l['seller_username'] as String?) ?? '?',
                                                      radius: 10,
                                                    ),
                                                    const SizedBox(width: 5),
                                                    Expanded(
                                                      child: Text(
                                                        '@${l['seller_username'] ?? ''}',
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: cs.onSurface.withValues(alpha: 0.8)),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            )
                          : ListView.separated(
                              padding: EdgeInsets.fromLTRB(12, 8, 12, MediaQuery.viewPaddingOf(context).bottom + 156),
                          itemCount: _items.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (ctx, i) {
                            final l = _items[i] as Map<String, dynamic>;
                            final media = (l['media'] as List?) ?? [];
                            final urls = media
                                .map((m) => widget.api.resolveMediaUrl(m['url'] as String?))
                                .where((u) => u.isNotEmpty)
                                .toList();
                            final isService = l['listing_type'] == 'SERVICE';

                            return SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SalyaBadge(isService ? (l['service_category'] as String? ?? 'Hizmet') : (l['category'] as String? ?? 'Ürün')),
                                      
                                      const Spacer(),
                                      Text('${l['price_try'] ?? 0} TL', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text((l['title'] as String?) ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 4),
                                  Text((l['description'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
                                  if ((l['swap_wanted'] as String?)?.isNotEmpty == true)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text('Takas beklentisi: ${l['swap_wanted']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                    ),
                                  if (isService && ((l['pricing_note'] as String?)?.isNotEmpty == true || (l['availability_hours'] as String?)?.isNotEmpty == true)) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      '${l['pricing_note'] ?? ''} ${(l['availability_hours'] as String?)?.isNotEmpty == true ? '· Saat: ${l['availability_hours']}' : ''}'.trim(),
                                      style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.7)),
                                    ),
                                  ],
                                  if (urls.isNotEmpty) ...[
                                    const SizedBox(height: 10),
                                    SalyaPhotoCarousel(
                                      imageUrls: urls,
                                      height: 180,
                                      borderRadius: 10,
                                      onTapImage: (idx) => SalyaPhotoLightbox.open(context, imageUrls: urls, initialIndex: idx, caption: l['title'] as String?),
                                    ),
                                  ],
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
                                              userIdOrUsername: (l['user_id'] as String?) ?? (l['username'] as String),
                                            ),
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            SalyaAvatar(
                                              imageUrl: widget.api.resolveMediaUrl(l['avatar_url'] as String?),
                                              fallbackText: (l['username'] as String?) ?? '?',
                                              radius: 14,
                                            ),
                                            const SizedBox(width: 6),
                                            Text('@${l['username']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                            if ((l['custom_badge'] as String?)?.isNotEmpty == true) ...[const SizedBox(width: 6), SalyaBadge(l['custom_badge'] as String, inverted: true)],
                                          ],
                                        ),
                                      ),
                                      const Spacer(),
                                      if (l['user_id'] == widget.api.currentUser?['id'])
                                        SalyaButton(
                                          label: 'İlanı Sil',
                                          icon: Icons.delete_outline,
                                          outlined: true,
                                          onPressed: () async {
                                            final ok = await showDialog<bool>(
                                              context: context,
                                              builder: (ctx) => AlertDialog(
                                                title: const Text('İlanı Sil'),
                                                content: const Text('Bu ilanı kalıcı olarak silmek istediğinize emin misiniz?'),
                                                actions: [
                                                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
                                                  SalyaButton(label: 'Sil', onPressed: () => Navigator.pop(ctx, true)),
                                                ],
                                              ),
                                            );
                                            if (ok != true) return;
                                            try {
                                              await widget.api.delete('/api/v1/listings/${l['id']}');
                                              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('İlan silindi.')));
                                              _load();
                                            } catch (e) {
                                              if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                            }
                                          },
                                        )
                                      else
                                        SalyaButton(
                                          label: 'Talep Gönder',
                                        outlined: true,
                                        onPressed: () async {
                                          try {
                                            await widget.api.post('/api/v1/listings/${l['id']}/inquire', {
                                              'message': 'Merhaba, "${l['title']}" ilanınızla ilgileniyorum.',
                                            });
                                            if (mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Satıcıya bildirim gönderildi.')));
                                            }
                                          } catch (e) {
                                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}
