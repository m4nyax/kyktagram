import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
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
    String listingType = 'PRODUCT';
    String category = _productCategories.first;
    String serviceCategory = _serviceCategories.first;
    String condition = 'AZ_KULLANILMIS';
    final titleCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final pricingNoteCtrl = TextEditingController();
    final hoursCtrl = TextEditingController();
    bool isSwap = false;
    final swapWantedCtrl = TextEditingController();
    final List<File> photos = [];
    bool sending = false;

    await showModalBottomSheet(
      context: context,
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
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'PRODUCT', label: Text('Ürün Satışı')),
                    ButtonSegment(value: 'SERVICE', label: Text('Hizmet / İş İlanı')),
                  ],
                  selected: {listingType},
                  onSelectionChanged: (s) => setSt(() => listingType = s.first),
                ),
                const SizedBox(height: 10),
                if (listingType == 'PRODUCT') ...[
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
                ] else ...[
                  DropdownButtonFormField<String>(
                    value: serviceCategory,
                    decoration: const InputDecoration(labelText: 'Hizmet Türü'),
                    items: _serviceCategories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                    onChanged: (v) => setSt(() => serviceCategory = v ?? serviceCategory),
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: pricingNoteCtrl, decoration: const InputDecoration(labelText: 'Tarife Notu (örn: Saç 100 TL, Sakal 50 TL)')),
                  const SizedBox(height: 8),
                  TextField(controller: hoursCtrl, decoration: const InputDecoration(labelText: 'Müsait Saatler (örn: Akşam 19:00-23:00)')),
                ],
                const SizedBox(height: 8),
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Başlık')),
                const SizedBox(height: 8),
                TextField(controller: priceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Fiyat / Başlangıç Ücreti (TL)')),
                const SizedBox(height: 8),
                if (listingType == 'PRODUCT') ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Takas / Değiş-Tokuş Açık', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    value: isSwap,
                    onChanged: (v) => setSt(() => isSwap = v),
                  ),
                  if (isSwap)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TextField(controller: swapWantedCtrl, decoration: const InputDecoration(labelText: 'Ne ile takas edersin? (örn: Masa lambası, kitap)')),
                    ),
                ],
                TextField(controller: descCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Açıklama (Telefon numarası veya link yasaktır)')),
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
                              final picker = ImagePicker();
                              final picked = await picker.pickMultiImage(imageQuality: 85);
                              if (picked.isNotEmpty) {
                                setSt(() {
                                  for (final p in picked) {
                                    if (photos.length < 4) photos.add(File(p.path));
                                  }
                                });
                              }
                            },
                    ),
                    const Spacer(),
                    SalyaButton(
                      label: 'Onaya Gönder',
                      loading: sending,
                      onPressed: () async {
                        setSt(() => sending = true);
                        try {
                          await widget.api.postMultipart(
                            '/api/v1/listings',
                            fields: {
                              'listingType': listingType,
                              'category': listingType == 'SERVICE' ? 'Hizmet / İş' : category,
                              'serviceCategory': listingType == 'SERVICE' ? serviceCategory : '',
                              'pricingNote': pricingNoteCtrl.text.trim(),
                              'availabilityHours': hoursCtrl.text.trim(),
                              'condition': listingType == 'SERVICE' ? 'HIZMET' : condition,
                              'title': titleCtrl.text.trim(),
                              'priceTry': priceCtrl.text.trim().isEmpty ? '0' : priceCtrl.text.trim(),
                              'description': descCtrl.text.trim(),
                              'isSwap': isSwap ? 'true' : 'false',
                              'swapWanted': isSwap ? swapWantedCtrl.text.trim() : '',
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('İlanlar & Hizmetler'),
        actions: [
          TextButton.icon(
            onPressed: _showMyListings,
            icon: const Icon(Icons.list_alt, size: 18),
            label: const Text('İlanlarım'),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createListingSheet,
        icon: const Icon(Icons.add),
        label: const Text('İlan Ver'),
      ),
      body: Column(
        children: [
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
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Hizmet / İş İlanları'),
                  selected: _typeFilter == 'SERVICE',
                  onSelected: (_) {
                    setState(() => _typeFilter = 'SERVICE');
                    _load();
                  },
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Takas'),
                  selected: _typeFilter == 'SWAP',
                  onSelected: (_) {
                    setState(() {
                      _typeFilter = 'SWAP';
                      _serviceCatFilter = '';
                    });
                    _load();
                  },
                ),
              ],
            ),
          ),
          if (_typeFilter == 'SERVICE')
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
                  ? const Center(child: CircularProgressIndicator())
                  : _items.isEmpty
                      ? const SalyaEmptyState(
                          icon: Icons.storefront_outlined,
                          title: 'Onaylı ilan bulunamadı',
                          subtitle: 'İlk ürün veya hizmet ilanını ver; PanelTagram onayından sonra burada yayınlanır.',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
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
                                      if (l['is_swap'] == 1 || l['is_swap'] == true) ...[const SizedBox(width: 6), const SalyaBadge('TAKAS')],
                                      const Spacer(),
                                      Text((l['is_swap'] == 1 && (l['price_try'] ?? 0) == 0) ? 'TAKASLIK' : '${l['price_try'] ?? 0} TL', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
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
                                      style: TextStyle(fontSize: 12, color: cs.onSurface.withOpacity(0.7)),
                                    ),
                                  ],
                                  if (urls.isNotEmpty) ...[
                                    const SizedBox(height: 10),
                                    SizedBox(
                                      height: 180,
                                      child: PageView.builder(
                                        itemCount: urls.length,
                                        itemBuilder: (_, idx) => GestureDetector(
                                          onTap: () => SalyaPhotoLightbox.open(context, imageUrls: urls, initialIndex: idx, caption: l['title'] as String?),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(10),
                                            child: Image.network(urls[idx], width: double.infinity, fit: BoxFit.cover),
                                          ),
                                        ),
                                      ),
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
