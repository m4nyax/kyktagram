import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'extras_screens.dart';

class ListingsScreen extends StatefulWidget {
  final SalyaApiClient api;
  const ListingsScreen({super.key, required this.api});

  @override
  State<ListingsScreen> createState() => _ListingsScreenState();
}

class _ListingsScreenState extends State<ListingsScreen> {
  List<dynamic> _items = [];
  bool _loading = true;
  String _category = '';
  String _sort = 'newest';
  final _searchCtrl = TextEditingController();
  final _maxPriceCtrl = TextEditingController();

  static const _categories = ['', 'Elektronik', 'Kitap & Ders', 'Oda Eşyası', 'Giyim', 'Diğer'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final q = <String, String>{'sort': _sort};
      if (_category.isNotEmpty) q['category'] = _category;
      if (_searchCtrl.text.trim().isNotEmpty) q['q'] = _searchCtrl.text.trim();
      if (_maxPriceCtrl.text.trim().isNotEmpty) q['maxPrice'] = _maxPriceCtrl.text.trim();
      final res = await widget.api.get('/api/v1/listings', q);
      setState(() => _items = (res['items'] as List?) ?? []);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendInquiry(String listingId) async {
    try {
      await widget.api.post('/api/v1/listings/$listingId/inquire', {
        'message': 'Merhaba, ürün hala satılık mı? Yurt içinde görüşebiliriz.',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Güvenli uygulama içi talebiniz satıcıya iletildi.')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('İlanlar'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () async {
              final ok = await Navigator.push(context, MaterialPageRoute(builder: (_) => CreateListingScreen(api: widget.api)));
              if (ok == true) _load();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: const InputDecoration(hintText: 'Ürün ara...', prefixIcon: Icon(Icons.search)),
                    onSubmitted: (_) => _load(),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 96,
                  child: TextField(
                    controller: _maxPriceCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(hintText: 'Max ₺'),
                    onSubmitted: (_) => _load(),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                ..._categories.map((c) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(c.isEmpty ? 'Tümü' : c),
                        selected: _category == c,
                        onSelected: (_) {
                          setState(() => _category = c);
                          _load();
                        },
                      ),
                    )),
                ChoiceChip(
                  label: Text(_sort == 'price_asc' ? 'Ucuzdan Pahalıya' : 'En Yeni'),
                  selected: _sort == 'price_asc',
                  onSelected: (_) {
                    setState(() => _sort = _sort == 'price_asc' ? 'newest' : 'price_asc');
                    _load();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _items.isEmpty
                      ? const SalyaEmptyState(
                          icon: Icons.storefront_outlined,
                          title: 'İlan bulunamadı',
                          subtitle: 'Filtreyi değiştirin veya sağ üstteki + ile yeni ilan verin.',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _items.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final l = _items[i] as Map<String, dynamic>;
                            return SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Text(l['title'] as String,
                                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                      ),
                                      Text('${l['price_try']} ₺',
                                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    children: [
                                      SalyaBadge(l['category'] as String),
                                      SalyaBadge(l['condition'] as String),
                                      SalyaBadge('@${l['username']}'),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(l['description'] as String, style: const TextStyle(fontSize: 13)),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: SalyaButton(
                                          label: 'İlgileniyorum (Uygulama İçi)',
                                          outlined: true,
                                          onPressed: () => _sendInquiry(l['id'] as String),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      IconButton(
                                        icon: Icon(l['saved_by_me'] == true ? Icons.bookmark : Icons.bookmark_border),
                                        onPressed: () async {
                                          final res = await widget.api.post('/api/v1/listings/${l['id']}/save');
                                          setState(() => l['saved_by_me'] = res['saved']);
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
