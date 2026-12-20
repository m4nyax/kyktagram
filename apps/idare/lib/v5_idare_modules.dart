import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'floor_channels_screen.dart';

/// 1. %100 TÜRKÇE RAPORLAMA & İSTATİSTİKLER EKRANI (İdare + PanelTagram)
class TurkishStatsAndReportsScreen extends StatefulWidget {
  final SalyaApiClient api;
  const TurkishStatsAndReportsScreen({super.key, required this.api});

  @override
  State<TurkishStatsAndReportsScreen> createState() => _TurkishStatsAndReportsScreenState();
}

class _TurkishStatsAndReportsScreenState extends State<TurkishStatsAndReportsScreen> {
  Map<String, dynamic> _stats = {};
  Map<String, dynamic> _laundry = {};
  Map<String, dynamic> _aiStats = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.api.get('/api/v1/idare/stats').catchError((_) => <String, dynamic>{}),
        widget.api.get('/api/v1/idare/laundry/report').catchError((_) => <String, dynamic>{}),
        widget.api.get('/api/v1/idare/kyk-ai/question-pool').catchError((_) => <String, dynamic>{}),
      ]);
      if (mounted) {
        setState(() {
          _stats = results[0] is Map<String, dynamic> ? results[0] as Map<String, dynamic> : {};
          _laundry = results[1] is Map<String, dynamic> ? results[1] as Map<String, dynamic> : {};
          final aiRes = results[2] is Map<String, dynamic> ? results[2] as Map<String, dynamic> : {};
          _aiStats = (aiRes['stats'] as Map<String, dynamic>?) ?? {};
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  int _n(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is num) return v.toInt();
      if (v != null && int.tryParse('$v') != null) return int.parse('$v');
    }
    return 0;
  }

  Widget _kpiTile(BuildContext context, String label, String value, IconData icon, {String? sub}) {
    final cs = Theme.of(context).colorScheme;
    return SalyaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: cs.onSurface.withValues(alpha: 0.7)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: cs.onSurface.withValues(alpha: 0.7))),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          if (sub != null && sub.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(sub, style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6))),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Rapor yüklenemedi: $_error', textAlign: TextAlign.center),
            const SizedBox(height: 10),
            SalyaButton(label: 'Tekrar Dene', onPressed: _load),
          ],
        ),
      );
    }

    final totalUsers = _n(_stats, ['totalUsers', 'users', 'studentCount']);
    final openTickets = _n(_stats, ['openTickets', 'pendingTickets']);
    final resolvedTickets = _n(_stats, ['resolvedTickets', 'closedTickets']);
    final totalTickets = openTickets + resolvedTickets;
    final resolvePct = totalTickets > 0 ? ((resolvedTickets / totalTickets) * 100).round() : 100;
    final totalBookings = _n(_laundry, ['todayTotal', 'totalBookings', 'weekBookings', 'completedBookings']);
    final machinesList = (_laundry['machines'] as List?) ?? const [];
    final activeMachines = machinesList.isNotEmpty
        ? machinesList.where((m) => m is Map && m['is_out_of_order'] != 1).length
        : (_n(_stats, ['totalMachines']) - _n(_stats, ['brokenMachines'])).clamp(0, 9999);
    final aiTotal = _n(_aiStats, ['total']);
    final aiUnanswered = _n(_aiStats, ['unanswered']);

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          const Text('Yurt Genel İstatistikleri', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          const Text('Tüm veriler canlı veritabanından anlık hesaplanır.', style: TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.45,
            children: [
              _kpiTile(context, 'Kayıtlı Öğrenci', '$totalUsers', Icons.people_outline, sub: 'Aktif yurt hesabı'),
              _kpiTile(context, 'Açık Arıza', '$openTickets', Icons.build_outlined, sub: 'Çözüm oranı: %$resolvePct'),
              _kpiTile(context, 'Çözülen Arıza', '$resolvedTickets', Icons.check_circle_outline, sub: 'Toplam $totalTickets kayıt'),
              _kpiTile(context, 'Çamaşır Randevusu', '$totalBookings', Icons.local_laundry_service_outlined, sub: '$activeMachines aktif makine'),
              _kpiTile(context, 'KYK AI Soruları', '$aiTotal', Icons.auto_awesome_outlined, sub: '$aiUnanswered incelenecek'),
              _kpiTile(context, 'Duyuru & Anket', '${_n(_stats, ['activeAnnouncements']) + _n(_stats, ['activePolls'])}', Icons.campaign_outlined, sub: 'Yurt içi iletişim'),
            ],
          ),
          const SizedBox(height: 14),
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Arıza Çözüm Performansı', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(value: resolvePct / 100.0, minHeight: 9),
                ),
                const SizedBox(height: 6),
                Text('%$resolvePct çözüldü · $openTickets açık talep · $resolvedTickets tamamlandı',
                    style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 2. ESNAF YÖNETİMİ + ONAYLANAN KODLAR + AYRINTILI İSTATİSTİK EKRANI
class MerchantsManageAndStatsScreen extends StatefulWidget {
  final SalyaApiClient api;
  const MerchantsManageAndStatsScreen({super.key, required this.api});

  @override
  State<MerchantsManageAndStatsScreen> createState() => _MerchantsManageAndStatsScreenState();
}

class _MerchantsManageAndStatsScreenState extends State<MerchantsManageAndStatsScreen> {
  List<dynamic> _merchants = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/idare/merchants');
      if (mounted) {
        setState(() {
          _merchants = (res['items'] as List?) ?? [];
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openCreateDialog({Map<String, dynamic>? existing}) async {
    final userCtrl = TextEditingController(text: (existing?['username'] ?? '').toString());
    final nameCtrl = TextEditingController(text: (existing?['name'] ?? '').toString());
    final catCtrl = TextEditingController(text: (existing?['category'] ?? 'Kafe / Yeme-İçme').toString());
    final titleCtrl = TextEditingController(text: (existing?['discount_title'] ?? '').toString());
    final detailCtrl = TextEditingController(text: (existing?['discount_detail'] ?? '').toString());
    final addrCtrl = TextEditingController(text: (existing?['address'] ?? 'Biga Merkez').toString());
    final phoneCtrl = TextEditingController(text: (existing?['phone'] ?? '').toString());
    final pinCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Yeni Esnaf İşletmesi Ekle' : 'Esnaf Düzenle'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (existing == null)
                TextField(controller: userCtrl, decoration: const InputDecoration(labelText: 'Giriş Kullanıcı Adı')),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'İşletme Adı')),
              TextField(controller: catCtrl, decoration: const InputDecoration(labelText: 'Kategori (Kafe, Berber, Kırtasiye...)')),
              TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'İndirim Başlığı (Örn: %15 Öğrenci İndirimi)')),
              TextField(controller: detailCtrl, decoration: const InputDecoration(labelText: 'İndirim Detayı / Koşullar')),
              TextField(controller: addrCtrl, decoration: const InputDecoration(labelText: 'Adres')),
              TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'Telefon')),
              TextField(
                controller: pinCtrl,
                decoration: InputDecoration(
                  labelText: existing == null ? 'Esnaf Paneli PIN / Şifre (en az 6 karakter)' : 'Yeni PIN / Şifre (opsiyonel)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          SalyaButton(label: 'Kaydet', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );

    if (ok == true) {
      try {
        if (existing == null) {
          await widget.api.post('/api/v1/idare/merchants', {
            'username': userCtrl.text.trim(),
            'name': nameCtrl.text.trim(),
            'category': catCtrl.text.trim(),
            'discountTitle': titleCtrl.text.trim(),
            'discountDetail': detailCtrl.text.trim(),
            'address': addrCtrl.text.trim(),
            'phone': phoneCtrl.text.trim(),
            'pin': pinCtrl.text.trim(),
          });
        } else {
          await widget.api.patch('/api/v1/idare/merchants/${existing['id']}', {
            'name': nameCtrl.text.trim(),
            'category': catCtrl.text.trim(),
            'discountTitle': titleCtrl.text.trim(),
            'discountDetail': detailCtrl.text.trim(),
            'address': addrCtrl.text.trim(),
            'phone': phoneCtrl.text.trim(),
            if (pinCtrl.text.trim().length >= 6) 'pin': pinCtrl.text.trim(),
          });
        }
        _load();
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Hata: $e')));
      }
    }
  }

  Future<void> _openMerchantDetail(Map<String, dynamic> m) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => _MerchantDetailSheet(api: widget.api, merchant: m),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Esnaf & İndirim Yönetimi'),
        actions: [
          IconButton(icon: const Icon(Icons.add_business_outlined), onPressed: () => _openCreateDialog()),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _merchants.isEmpty
              ? SalyaEmptyState(
                  icon: Icons.storefront_outlined,
                  title: 'Kayıtlı esnaf yok',
                  subtitle: 'Sağ üstteki + butonundan Biga anlaşmalı işletme ekleyebilirsiniz.',
                  action: SalyaButton(label: 'Esnaf Ekle', onPressed: () => _openCreateDialog()),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: _merchants.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final m = _merchants[i] as Map<String, dynamic>;
                      final active = m['is_active'] == 1 || m['is_active'] == true;
                      return SalyaCard(
                        onTap: () => _openMerchantDetail(m),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text('${m['name'] ?? ''}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900)),
                                ),
                                SalyaBadge(active ? 'Aktif' : 'Pasif'),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text('${m['category'] ?? ''} · ${m['discount_title'] ?? ''}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                SalyaBadge('${m['total_redemptions'] ?? 0} onaylı kod'),
                                const Spacer(),
                                TextButton.icon(
                                  icon: const Icon(Icons.edit_outlined, size: 16),
                                  label: const Text('Düzenle'),
                                  onPressed: () => _openCreateDialog(existing: m),
                                ),
                                TextButton.icon(
                                  icon: const Icon(Icons.bar_chart_rounded, size: 16),
                                  label: const Text('Kodlar & İstatistik'),
                                  onPressed: () => _openMerchantDetail(m),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}

class _MerchantDetailSheet extends StatefulWidget {
  final SalyaApiClient api;
  final Map<String, dynamic> merchant;
  const _MerchantDetailSheet({required this.api, required this.merchant});

  @override
  State<_MerchantDetailSheet> createState() => _MerchantDetailSheetState();
}

class _MerchantDetailSheetState extends State<_MerchantDetailSheet> {
  Map<String, dynamic> _stats = {};
  List<dynamic> _redemptions = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final id = widget.merchant['id'];
      final res = await Future.wait([
        widget.api.get('/api/v1/idare/merchants/$id/stats'),
        widget.api.get('/api/v1/idare/merchants/$id/redemptions'),
      ]);
      if (mounted) {
        setState(() {
          _stats = res[0] as Map<String, dynamic>;
          _redemptions = ((res[1] as Map<String, dynamic>)['items'] as List?) ?? [];
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.82,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text('${widget.merchant['name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            const TabBar(
              tabs: [
                Tab(text: 'Onaylanan Kodlar'),
                Tab(text: 'Ayrıntılı İstatistik'),
              ],
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(
                      children: [
                        // 1. Onaylanan Kodlar Listesi
                        _redemptions.isEmpty
                            ? const SalyaEmptyState(
                                icon: Icons.qr_code_2_outlined,
                                title: 'Henüz onaylanan kod yok',
                                subtitle: 'Öğrenciler bu işletmede indirim kodu kullandığında tüm kayıtlar burada listelenir.',
                              )
                            : ListView.separated(
                                padding: const EdgeInsets.all(14),
                                itemCount: _redemptions.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 8),
                                itemBuilder: (_, i) {
                                  final r = _redemptions[i] as Map<String, dynamic>;
                                  return SalyaCard(
                                    child: Row(
                                      children: [
                                        SalyaBadge('${r['code_6digit'] ?? '------'}'),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text('${r['display_name'] ?? r['username'] ?? 'Öğrenci'}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                              Text('@${r['username'] ?? ''} · Oda ${r['block_room'] ?? '-'} · ${(r['redeemed_at'] ?? '').toString().replaceAll('T', ' ').substring(0, (r['redeemed_at'] ?? '').toString().length >= 16 ? 16 : (r['redeemed_at'] ?? '').toString().length)}',
                                                  style: const TextStyle(fontSize: 11.5, color: Colors.grey)),
                                            ],
                                          ),
                                        ),
                                        const SalyaBadge('Onaylandı'),
                                      ],
                                    ),
                                  );
                                },
                              ),
                        // 2. Ayrıntılı İstatistik
                        ListView(
                          padding: const EdgeInsets.all(14),
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                SalyaBadge('Bugün: ${_stats['todayRedemptions'] ?? 0}'),
                                SalyaBadge('Bu Hafta: ${_stats['weekRedemptions'] ?? 0}'),
                                SalyaBadge('Bu Ay: ${_stats['monthRedemptions'] ?? 0}'),
                                SalyaBadge('Toplam: ${_stats['totalRedemptions'] ?? 0}'),
                                SalyaBadge('Tekil Öğrenci: ${_stats['uniqueStudents'] ?? 0}'),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('En Yoğun Kullanım Saati', style: TextStyle(fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 4),
                                  Text('${_stats['peakHour'] ?? 'Henüz veri yok'} (${_stats['peakHourCount'] ?? 0} işlem)',
                                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Son 14 Günlük Kullanım Trendi', style: TextStyle(fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 8),
                                  ...((_stats['dailyTrend'] as List?) ?? []).reversed.take(7).map((d) {
                                    final day = d as Map<String, dynamic>;
                                    final c = (day['count'] as num?)?.toInt() ?? 0;
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Row(
                                        children: [
                                          SizedBox(width: 86, child: Text('${day['date']}', style: const TextStyle(fontSize: 12))),
                                          Expanded(
                                            child: LinearProgressIndicator(value: (c / 20.0).clamp(0.0, 1.0), minHeight: 7),
                                          ),
                                          const SizedBox(width: 8),
                                          Text('$c', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                                        ],
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 3. KYK AI SESSİZ SORU HAVUZU (Manuel soru girişi yok — soran kullanıcı bilgisiyle otomatik düşer!)
class KykAiQuestionPoolScreen extends StatefulWidget {
  final SalyaApiClient api;
  const KykAiQuestionPoolScreen({super.key, required this.api});

  @override
  State<KykAiQuestionPoolScreen> createState() => _KykAiQuestionPoolScreenState();
}

class _KykAiQuestionPoolScreenState extends State<KykAiQuestionPoolScreen> {
  List<dynamic> _items = [];
  Map<String, dynamic> _stats = {};
  String _filter = 'ALL';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/idare/kyk-ai/question-pool', {'filter': _filter});
      if (mounted) {
        setState(() {
          _items = (res['items'] as List?) ?? [];
          _stats = (res['stats'] as Map<String, dynamic>?) ?? {};
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _answerDialog(Map<String, dynamic> item) async {
    final ansCtrl = TextEditingController(text: (item['admin_answer'] ?? '').toString());
    final catCtrl = TextEditingController(text: 'Yurt Bilgisi');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('KYK AI Bilgi Tabanına Cevap Ekle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Soru: "${item['query_text']}"', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
            const SizedBox(height: 10),
            TextField(controller: catCtrl, decoration: const InputDecoration(labelText: 'Kategori')),
            const SizedBox(height: 8),
            TextField(controller: ansCtrl, maxLines: 4, decoration: const InputDecoration(labelText: 'Resmi KYK AI Yanıtı')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          SalyaButton(label: 'Kaydet & Yayınla', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok == true && ansCtrl.text.trim().length >= 5) {
      await widget.api.post('/api/v1/idare/kyk-ai/question-pool/${item['id']}/answer', {
        'category': catCtrl.text.trim(),
        'answer': ansCtrl.text.trim(),
      });
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('KYK AI Soru Havuzu'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            child: Row(
              children: [
                ChoiceChip(
                  label: Text('Tümü (${_stats['total'] ?? 0})'),
                  selected: _filter == 'ALL',
                  onSelected: (_) {
                    _filter = 'ALL';
                    _load();
                  },
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text('Cevapsız (${_stats['unanswered'] ?? 0})'),
                  selected: _filter == 'UNANSWERED',
                  onSelected: (_) {
                    _filter = 'UNANSWERED';
                    _load();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _items.isEmpty
                    ? const SalyaEmptyState(
                        icon: Icons.auto_awesome_outlined,
                        title: 'Soru havuzu boş',
                        subtitle: 'Öğrenciler KYK AI\'ya soru sorduğunda sessizce burada toplanır.',
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: _items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          final it = _items[i] as Map<String, dynamic>;
                          final isUnanswered = it['intent'] == 'UNANSWERED' && it['status'] != 'PROMOTED';
                          return SalyaCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${it['display_name'] ?? it['username'] ?? 'Öğrenci'} · Oda ${it['block_room'] ?? '-'}',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                                      ),
                                    ),
                                    SalyaBadge(isUnanswered ? 'Cevapsız' : (it['status'] == 'PROMOTED' ? 'Bilgi Tabanında' : 'Yanıtlandı')),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text('"${it['query_text'] ?? ''}"', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    SalyaButton(
                                      label: 'Cevapla & Ekle',
                                      outlined: true,
                                      onPressed: () => _answerDialog(it),
                                    ),
                                    const SizedBox(width: 8),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                      onPressed: () async {
                                        await widget.api.delete('/api/v1/idare/kyk-ai/question-pool/${it['id']}');
                                        _load();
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
        ],
      ),
    );
  }
}

/// 4. MERKEZİ EKİP, İDARE & ESNAF YÖNETİMİ (PanelTagram + İdare)
class TeamDirectoryScreen extends StatefulWidget {
  final SalyaApiClient api;
  const TeamDirectoryScreen({super.key, required this.api});

  @override
  State<TeamDirectoryScreen> createState() => _TeamDirectoryScreenState();
}

class _TeamDirectoryScreenState extends State<TeamDirectoryScreen> {
  List<dynamic> _laundryStaff = [];
  List<dynamic> _dormStaff = [];
  List<dynamic> _merchants = [];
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
      final res = await widget.api.get('/api/v1/admin/team-directory');
      if (!mounted) return;
      setState(() {
        _laundryStaff = (res['laundryStaff'] as List?) ?? [];
        _dormStaff = (res['dormStaff'] as List?) ?? [];
        _merchants = (res['merchants'] as List?) ?? [];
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

  Future<void> _toggleLaundryStaff(Map<String, dynamic> st, bool nextActive) async {
    try {
      await widget.api.patch('/api/v1/admin/laundry/staff/${st['id']}', {
        'isActive': nextActive,
        'is_active': nextActive,
      });
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Güncellenemedi: $e')));
    }
  }

  Future<void> _toggleDormStaff(Map<String, dynamic> u, bool nextActive) async {
    try {
      await widget.api.patch('/api/v1/admin/team-directory/staff/${u['id']}', {
        'source': 'users',
        'isActive': nextActive,
      });
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Güncellenemedi: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Ekip, İdare & Esnaf Yönetimi'),
          actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Görevliler'),
              Tab(text: 'İdare & Kat'),
              Tab(text: 'Esnaflar'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Ekip listesi yüklenemedi: $_error', textAlign: TextAlign.center),
                          const SizedBox(height: 10),
                          SalyaButton(label: 'Tekrar Dene', onPressed: _load),
                        ],
                      ),
                    ),
                  )
                : TabBarView(
                children: [
                  // 1. Çamaşırhane & PersonelPanel Görevlileri
                  ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: _laundryStaff.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final st = _laundryStaff[i] as Map<String, dynamic>;
                      final active = st['is_active'] == 1 || st['is_active'] == true;
                      return SalyaCard(
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${st['display_name'] ?? st['username']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text('@${st['username']} · Kategori: ${st['roleCategory'] ?? 'LAUNDRY'}'),
                          value: active,
                          onChanged: (v) => _toggleLaundryStaff(st, v),
                        ),
                      );
                    },
                  ),
                  // 2. İdare, Kat Sorumluları, Teknik & Yemekhane
                  ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: _dormStaff.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final u = _dormStaff[i] as Map<String, dynamic>;
                      final active = u['isActive'] == true || u['status'] == 'ACTIVE';
                      final floors = ((u['assignedFloors'] as List?) ?? []).join(', ');
                      final blocks = ((u['assignedBlocks'] as List?) ?? []).join(', ');
                      final isSuper = u['role'] == 'SUPER_ADMIN';
                      return SalyaCard(
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${u['display_name'] ?? u['username']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text(
                            '@${u['username']} · ${u['effectiveRole'] ?? u['role']}${floors.isNotEmpty ? ' · Kat: $floors' : ''}${blocks.isNotEmpty ? ' · Blok: $blocks' : ''}',
                          ),
                          value: active,
                          onChanged: isSuper ? null : (v) => _toggleDormStaff(u, v),
                        ),
                      );
                    },
                  ),
                  // 3. Anlaşmalı Esnaflar
                  ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: _merchants.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final m = _merchants[i] as Map<String, dynamic>;
                      final active = m['is_active'] == 1 || m['is_active'] == true;
                      return SalyaCard(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => MerchantsManageAndStatsScreen(api: widget.api)),
                        ),
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${m['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text('${m['category']} · ${m['discount_title']} · ${m['total_redemptions'] ?? 0} onay'),
                          value: active,
                          onChanged: (v) async {
                            await widget.api.patch('/api/v1/idare/merchants/${m['id']}', {'isActive': v});
                            _load();
                          },
                        ),
                      );
                    },
                  ),
                ],
              ),
      ),
    );
  }
}

/// 5. HIZLI V5 MERKEZİ (Kat Kanalları + Esnaf + KYK AI Havuzu + Ekip + İstatistik)
class V5QuickToolsBar extends StatelessWidget {
  final SalyaApiClient api;
  final bool showTeamDirectory;
  const V5QuickToolsBar({super.key, required this.api, this.showTeamDirectory = true});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ActionChip(
          avatar: const Icon(Icons.layers_outlined, size: 17),
          label: const Text('Kat Kanalları (0–3)'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FloorChannelsScreen(api: api))),
        ),
        ActionChip(
          avatar: const Icon(Icons.storefront_outlined, size: 17),
          label: const Text('Esnaf & İstatistik'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MerchantsManageAndStatsScreen(api: api))),
        ),
        ActionChip(
          avatar: const Icon(Icons.auto_awesome_outlined, size: 17),
          label: const Text('KYK AI Havuzu'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => KykAiQuestionPoolScreen(api: api))),
        ),
        ActionChip(
          avatar: const Icon(Icons.analytics_outlined, size: 17),
          label: const Text('Türkçe Raporlar'),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('Yurt Rapor & İstatistikleri')),
                body: TurkishStatsAndReportsScreen(api: api),
              ),
            ),
          ),
        ),
        if (showTeamDirectory)
          ActionChip(
            avatar: const Icon(Icons.groups_2_outlined, size: 17),
            label: const Text('Ekip, İdare & Esnaf'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TeamDirectoryScreen(api: api))),
          ),
      ],
    );
  }
}
