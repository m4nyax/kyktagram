import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'profile_screen.dart';
import 'v21_tabs.dart';
import 'v24_screens.dart';
import 'v26_screens.dart';
import 'v4_hub_screens.dart';

/// V3 Yurt Merkezi: Yoğunluk, Kayıp-Buluntu, Blok Kanalları, Anketler, Ders Notları, Duyurular
class V3HubScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const V3HubScreen({super.key, required this.api, this.realtime});

  @override
  State<V3HubScreen> createState() => _V3HubScreenState();
}

class _V3HubScreenState extends State<V3HubScreen> with SingleTickerProviderStateMixin {
  int _selectedModule = -1; // -1: Simgeli Ana Menü, 0..10: Modül Ekranı
  StreamSubscription? _wsSub;

  List<dynamic> _crowd = [];
  List<dynamic> _lostFound = [];
  List<dynamic> _channels = [];
  List<dynamic> _polls = [];
  List<dynamic> _notes = [];
  List<dynamic> _announcements = [];
  List<dynamic> _laundry = [];
  List<dynamic> _groupOrders = [];
  List<dynamic> _confessions = [];
  List<dynamic> _studyMatches = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadAll();
    _wsSub = widget.realtime?.events.listen((ev) {
      final t = ev['type'];
      if (t == 'V3_UPDATED' || t == 'ANNOUNCEMENT_UPDATED' || t == 'BLOCK_MSG_NEW') {
        _loadAll(silent: true);
      }
    });
  }

  Future<void> _loadAll({bool silent = false}) async {
    if (!mounted) return;
    if (!silent) setState(() => _loading = true);
    Future<Map<String, dynamic>> safeGet(Future<Map<String, dynamic>> req) =>
        req.catchError((_) => <String, dynamic>{});
    try {
      final res = await Future.wait([
        safeGet(widget.api.get('/api/v1/v3/crowd')),
        safeGet(widget.api.get('/api/v1/v3/lost-found')),
        safeGet(widget.api.get('/api/v1/v3/channels')),
        safeGet(widget.api.get('/api/v1/v3/polls')),
        safeGet(widget.api.get('/api/v1/v3/notes')),
        safeGet(widget.api.getCached('/api/v1/v3/announcements')),
        safeGet(widget.api.get('/api/v1/v3/laundry')),
        safeGet(widget.api.get('/api/v1/v3/group-orders')),
        safeGet(widget.api.get('/api/v1/v3/confessions')),
        safeGet(widget.api.get('/api/v1/v3/study-matches')),
      ]);
      if (mounted) {
        setState(() {
          _crowd = (res[0]['areas'] as List?) ?? [];
          _lostFound = (res[1]['items'] as List?) ?? [];
          _channels = (res[2]['items'] as List?) ?? [];
          _polls = (res[3]['items'] as List?) ?? [];
          _notes = (res[4]['items'] as List?) ?? [];
          _announcements = (res[5]['items'] as List?) ?? [];
          _laundry = (res[6]['items'] as List?) ?? [];
          _groupOrders = (res[7]['items'] as List?) ?? [];
          _confessions = (res[8]['items'] as List?) ?? [];
          _studyMatches = (res[9]['items'] as List?) ?? [];
        });
      }
    } catch (e) {
      if (!silent && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _reportCrowd(String area, String level) async {
    try {
      await widget.api.post('/api/v1/v3/crowd', {'area': area, 'level': level});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Yoğunluk bildirimin paylaşıldı!')));
      _loadAll(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _createLostFoundDialog() async {
    String kind = 'LOST';
    final titleCtrl = TextEditingController();
    final locCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    File? photo;
    bool sending = false;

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
              const Text('Kayıp / Buluntu İlanı (7 Gün)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'LOST', label: Text('Kaybettim')),
                  ButtonSegment(value: 'FOUND', label: Text('Buldum')),
                ],
                selected: {kind},
                onSelectionChanged: (s) => setSt(() => kind = s.first),
              ),
              const SizedBox(height: 8),
              TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Eşya Adı')),
              const SizedBox(height: 8),
              TextField(controller: locCtrl, decoration: const InputDecoration(labelText: 'Konum (örn: 2. Kat Etüt / Yemekhane)')),
              const SizedBox(height: 8),
              TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Açıklama')),
              const SizedBox(height: 10),
              Row(
                children: [
                  SalyaButton(
                    label: photo == null ? 'Fotoğraf (Opsiyonel)' : '1 Foto Seçildi',
                    outlined: true,
                    onPressed: () async {
                      final edited = await SalyaPhotoPicker.pickAndEdit(
                        ctx,
                        mode: SalyaCropMode.post,
                        title: 'Eşya Fotoğrafı',
                      );
                      if (edited != null) setSt(() => photo = edited);
                    },
                  ),
                  const Spacer(),
                  SalyaButton(
                    label: 'Paylaş',
                    loading: sending,
                    onPressed: () async {
                      setSt(() => sending = true);
                      try {
                        await widget.api.postMultipart(
                          '/api/v1/v3/lost-found',
                          fields: {
                            'kind': kind,
                            'title': titleCtrl.text.trim(),
                            'locationText': locCtrl.text.trim(),
                            'description': descCtrl.text.trim(),
                          },
                          imageFiles: photo != null ? [photo!] : [],
                          fileField: 'photo',
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        _loadAll(silent: true);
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
    );
  }

  Future<void> _createNoteDialog() async {
    String kind = 'SHARE';
    final deptCtrl = TextEditingController();
    final courseCtrl = TextEditingController();
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();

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
              const Text('Ders Notu Paylaşımı', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'SHARE', label: Text('Not Paylaşıyorum')),
                  ButtonSegment(value: 'REQUEST', label: Text('Not Arıyorum')),
                ],
                selected: {kind},
                onSelectionChanged: (s) => setSt(() => kind = s.first),
              ),
              const SizedBox(height: 8),
              TextField(controller: deptCtrl, decoration: const InputDecoration(labelText: 'Bölüm')),
              const SizedBox(height: 8),
              TextField(controller: courseCtrl, decoration: const InputDecoration(labelText: 'Ders Adı')),
              const SizedBox(height: 8),
              TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Başlık (örn: Vize Çıkmışları)')),
              const SizedBox(height: 8),
              TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Açıklama (Hangi blok/oda veya DM)')),
              const SizedBox(height: 10),
              SalyaButton(
                label: 'Yayınla',
                onPressed: () async {
                  try {
                    await widget.api.post('/api/v1/v3/notes', {
                      'kind': kind,
                      'department': deptCtrl.text.trim(),
                      'courseName': courseCtrl.text.trim(),
                      'title': titleCtrl.text.trim(),
                      'description': descCtrl.text.trim(),
                    });
                    if (ctx.mounted) Navigator.pop(ctx);
                    _loadAll(silent: true);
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final menuItems = <Map<String, dynamic>>[
      {'page': 'bican_ai', 'icon': Icons.auto_awesome, 'title': 'KYK AI Asistan', 'subtitle': 'Menü, otobüs, çamaşırhane ve yurt kuralları için anlık cevap'},
      {'page': 'merchants', 'icon': Icons.local_offer_outlined, 'title': 'Biga Esnaf İndirimleri', 'subtitle': 'Anlaşmalı işletmelerde 30 sn dinamik QR & 6 haneli kupon'},
      {'page': 'academic_notes', 'icon': Icons.menu_book_outlined, 'title': 'Ders Notu & Çıkmış Havuzu', 'subtitle': 'Bölüm bazlı vize/final notları ve çıkmış soru arşivi'},
      {'page': 'tournaments', 'icon': Icons.emoji_events_outlined, 'title': 'Yurt Turnuvaları & Lig', 'subtitle': 'Satranç, masa tenisi, FIFA turnuvaları ve canlı puan tablosu'},
      {'page': 'laundry_density', 'icon': Icons.bar_chart_outlined, 'title': 'Çamaşırhane Yoğunluk Tahmini', 'subtitle': 'En sakin saatler, canlı boş makine ve bitiş takibi'},
      {'page': 'home_leave', 'icon': Icons.home_outlined, 'title': 'Ev İznindeyim Modu', 'subtitle': 'Yurtta değilken yurt içi bildirimleri tek tıkla sessize al'},
      {'icon': Icons.local_laundry_service_outlined, 'title': 'Çamaşırhane', 'subtitle': 'Randevu takvimi, boş makine ve unutulan eşyalar', 'idx': 6},
      {'icon': Icons.directions_bus_outlined, 'title': 'Dolmuş / Kampüs Ring', 'subtitle': 'Canlı geri sayımlı sefer saatleri', 'page': 'shuttle'},
      {'icon': Icons.campaign_outlined, 'title': 'Duyurular', 'subtitle': 'Resmi yurt duyuruları ve bilgilendirmeler', 'idx': 5},
      {'icon': Icons.groups_outlined, 'title': 'Canlı Yoğunluk', 'subtitle': 'Yemekhane, etüt ve çamaşırhane doluluk durumu', 'idx': 0},
      {'icon': Icons.search_outlined, 'title': 'Kayıp / Buluntu', 'subtitle': 'Kaybedilen veya bulunan yurt eşyaları', 'idx': 1},
      {'icon': Icons.poll_outlined, 'title': 'Anketler', 'subtitle': 'Yurt içi oylamalar ve sonuçlar', 'idx': 3},
      {'icon': Icons.menu_book_outlined, 'title': 'Ders Notları', 'subtitle': 'Ders notu ve çıkmış soru paylaşımı', 'idx': 4},
      {'icon': Icons.shopping_bag_outlined, 'title': 'Ortak Sipariş', 'subtitle': 'Grup sipariş ve kargo paylaşımı', 'idx': 7},
      {'icon': Icons.chat_bubble_outline, 'title': 'İtiraf / Öneri', 'subtitle': 'Anonim yurt öneri ve itiraf köşesi', 'idx': 8},
      {'icon': Icons.school_outlined, 'title': 'Ders Eşleşme', 'subtitle': 'Birlikte çalışacak arkadaş bul', 'idx': 9},
      {'icon': Icons.build_outlined, 'title': 'Arıza & İdare', 'subtitle': 'Oda arıza bildirimi ve gizli talep kutusu', 'idx': 10},
    ];
    final moduleTitles = const [
      'Canlı Yoğunluk',
      'Kayıp / Buluntu',
      'Blok Kanalları',
      'Anketler',
      'Ders Notları',
      'Duyurular',
      'Çamaşırhane',
      'Ortak Sipariş',
      'İtiraf / Öneri',
      'Ders Eşleşme',
      'Arıza & İdare',
    ];

    final isMenu = _selectedModule == -1;
    final accent = SalyaTheme.accentText(context);
    final accentSoft = SalyaTheme.accentSoft(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    void openItem(Map<String, dynamic> item) {
      final page = item['page'] as String?;
      if (page == 'shuttle') {
        Navigator.push(context, MaterialPageRoute(builder: (_) => ShuttleScheduleScreen(api: widget.api, realtime: widget.realtime)));
      } else if (page == 'bican_ai') {
        Navigator.push(context, MaterialPageRoute(builder: (_) => BicanAiScreen(api: widget.api, realtime: widget.realtime)));
      } else if (page == 'merchants') {
        Navigator.push(context, MaterialPageRoute(builder: (_) => BigaMerchantsScreen(api: widget.api)));
      } else if (page == 'academic_notes') {
        Navigator.push(context, MaterialPageRoute(builder: (_) => AcademicNotesScreen(api: widget.api)));
      } else if (page == 'tournaments') {
        Navigator.push(context, MaterialPageRoute(builder: (_) => TournamentsScreen(api: widget.api)));
      } else if (page == 'laundry_density') {
        Navigator.push(context, MaterialPageRoute(builder: (_) => LaundryDensityScreen(api: widget.api)));
      } else if (page == 'home_leave') {
        Navigator.push(context, MaterialPageRoute(builder: (_) => HomeLeaveScreen(api: widget.api)));
      } else {
        setState(() => _selectedModule = item['idx'] as int);
      }
    }

    final aiItem = menuItems.firstWhere((e) => e['page'] == 'bican_ai');
    final bentoKeys = {'shuttle', 'merchants'};
    final bentoIdx = {6, 5}; // Çamaşırhane, Duyurular
    final bentoItems = menuItems.where((e) => bentoKeys.contains(e['page']) || bentoIdx.contains(e['idx'])).toList();
    final restItems = menuItems
        .where((e) => e['page'] != 'bican_ai' && !bentoKeys.contains(e['page']) && !bentoIdx.contains(e['idx']))
        .toList();

    final topInset = MediaQuery.paddingOf(context).top + kToolbarHeight;
    return Scaffold(
      extendBodyBehindAppBar: isMenu,
      appBar: SalyaGlassAppBar(
        leading: isMenu
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => setState(() => _selectedModule = -1),
              ),
        title: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: Text(
            isMenu ? 'Yurt Merkezi' : moduleTitles[_selectedModule],
            key: ValueKey<int>(_selectedModule),
          ),
        ),
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 240),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: isMenu
            ? ListView(
                key: const ValueKey('v3_bento_menu'),
                padding: EdgeInsets.fromLTRB(14, topInset + 10, 14, MediaQuery.viewPaddingOf(context).bottom + 104),
                children: [
                  EmergencyBannerWidget(api: widget.api, realtime: widget.realtime),
                  const SizedBox(height: 10),
                  // 1. Öne Çıkan Tam Genişlik Bento Hero Kartı: KYK AI Asistan
                  SalyaStaggeredItem(
                    index: 0,
                    child: SalyaBouncyTap(
                      onTap: () => openItem(aiItem),
                      pressedScale: 0.975,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: () {
                            SalyaHaptics.select();
                            openItem(aiItem);
                          },
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(18),
                              gradient: LinearGradient(
                                colors: isDark
                                    ? [
                                        SalyaTheme.voltLime.withValues(alpha: 0.22),
                                        const Color(0xFF121216),
                                      ]
                                    : [
                                        SalyaTheme.lightLimeSoft,
                                        Colors.white,
                                      ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              border: Border.all(
                                color: accent.withValues(alpha: isDark ? 0.55 : 0.4),
                                width: 1.3,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 50,
                                  height: 50,
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: isDark ? 0.2 : 0.14),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: accent.withValues(alpha: 0.45)),
                                  ),
                                  child: Icon(Icons.auto_awesome, color: accent, size: 26),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(
                                            'KYK AI Asistan',
                                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: cs.onSurface),
                                          ),
                                          const SizedBox(width: 6),
                                          SalyaPulsingDot(color: accent, size: 6),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        aiItem['subtitle'] as String,
                                        style: TextStyle(fontSize: 12.5, color: cs.onSurface.withValues(alpha: 0.75)),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(Icons.arrow_forward_ios_rounded, size: 16, color: accent),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // 2. 2x2 Hızlı Erişim Bento Grid
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 1.32,
                    ),
                    itemCount: bentoItems.length,
                    itemBuilder: (_, idx) {
                      final item = bentoItems[idx];
                      return SalyaStaggeredItem(
                        index: idx + 1,
                        child: SalyaCard(
                          padding: const EdgeInsets.all(14),
                          onTap: () => openItem(item),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: accentSoft,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Icon(item['icon'] as IconData, size: 21, color: accent),
                                  ),
                                  Icon(Icons.north_east_rounded, size: 16, color: cs.onSurface.withValues(alpha: 0.45)),
                                ],
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item['title'] as String,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: cs.onSurface),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item['subtitle'] as String,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11, height: 1.25, color: cs.onSurface.withValues(alpha: 0.62)),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.only(left: 2, bottom: 10),
                    child: Text(
                      'TÜM YURT ARAÇLARI',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                        color: cs.onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                  ),
                  // 3. Diğer Modüller (Kademeli Giriş)
                  ...restItems.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final item = entry.value;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: SalyaStaggeredItem(
                        index: idx + 5,
                        child: SalyaCard(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          onTap: () => openItem(item),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: cs.onSurface.withValues(alpha: 0.07),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: cs.onSurface.withValues(alpha: 0.14)),
                                ),
                                child: Icon(item['icon'] as IconData, size: 21, color: cs.onSurface),
                              ),
                              const SizedBox(width: 13),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(item['title'] as String, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: cs.onSurface)),
                                    const SizedBox(height: 2),
                                    Text(item['subtitle'] as String, style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65))),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right_rounded, color: cs.onSurface.withValues(alpha: 0.5)),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              )
            : _loading
                ? const SalyaListSkeleton(key: ValueKey('v3_loading'))
                : IndexedStack(
                    key: ValueKey('v3_mod_$_selectedModule'),
                    index: _selectedModule,
                    children: [
                // 1. Yoğunluk
                RefreshIndicator(
                  onRefresh: () => _loadAll(),
                  child: ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: _crowd.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final a = _crowd[i] as Map<String, dynamic>;
                      final lvl = a['currentLevel'] as String? ?? 'BOS';
                      final score = (a['score'] as num?)?.toInt() ?? 20;
                      final confidence = (a['confidence'] as String?) ?? 'Tahmini';
                      final signalSummary = (a['liveSignalSummary'] as String?) ?? '';
                      final label = lvl == 'BOS' ? 'SAKİN' : (lvl == 'ORTA' ? 'ORTA' : 'YOĞUN');
                      return SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text((a['label'] as String?) ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                                      if (signalSummary.isNotEmpty)
                                        Text(signalSummary, style: TextStyle(fontSize: 11.5, color: cs.onSurface.withValues(alpha: 0.65))),
                                    ],
                                  ),
                                ),
                                SalyaBadge('$label · %$score'),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: TweenAnimationBuilder<double>(
                                tween: Tween(begin: 0, end: (score / 100.0).clamp(0.05, 1.0)),
                                duration: const Duration(milliseconds: 550),
                                curve: Curves.easeOutCubic,
                                builder: (_, val, __) => LinearProgressIndicator(
                                  value: val,
                                  minHeight: 7,
                                  backgroundColor: cs.outline.withValues(alpha: 0.25),
                                  color: cs.primary,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('Güven: $confidence · ${a['reportCount'] ?? 0} öğrenci bildirimi',
                                    style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6))),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(child: SalyaButton(label: 'Sakin', outlined: true, onPressed: () => _reportCrowd(a['area'] as String, 'BOS'))),
                                const SizedBox(width: 6),
                                Expanded(child: SalyaButton(label: 'Orta', outlined: true, onPressed: () => _reportCrowd(a['area'] as String, 'ORTA'))),
                                const SizedBox(width: 6),
                                Expanded(child: SalyaButton(label: 'Yoğun', outlined: true, onPressed: () => _reportCrowd(a['area'] as String, 'DOLU'))),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),

                // 2. Kayıp / Buluntu
                Scaffold(
                  floatingActionButton: Padding(
                    padding: const EdgeInsets.only(bottom: 76),
                    child: FloatingActionButton(onPressed: _createLostFoundDialog, child: const Icon(Icons.add)),
                  ),
                  body: RefreshIndicator(
                    onRefresh: () => _loadAll(),
                    child: _lostFound.isEmpty
                        ? const SalyaEmptyState(icon: Icons.search_off, title: 'Kayıp/Buluntu yok', subtitle: 'Kaybettiğin veya bulduğun eşyaları buradan paylaş.')
                        : ListView.separated(
                            padding: EdgeInsets.fromLTRB(12, 12, 12, MediaQuery.viewPaddingOf(context).bottom + 156),
                            itemCount: _lostFound.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (_, i) {
                              final lf = _lostFound[i] as Map<String, dynamic>;
                              final photoUrl = widget.api.resolveMediaUrl(lf['photo_url'] as String?);
                              return SalyaCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        SalyaBadge(lf['kind'] == 'FOUND' ? 'BULDUM' : 'KAYIP'),
                                        const SizedBox(width: 6),
                                        if (lf['status'] == 'RESOLVED') const SalyaBadge('TESLİM EDİLDİ'),
                                        const Spacer(),
                                        GestureDetector(
                                          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(api: widget.api, realtime: widget.realtime, userIdOrUsername: (lf['user_id'] ?? lf['username'])?.toString()))),
                                          child: Text('@${lf['username']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text((lf['title'] as String?) ?? '', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                                    Text('${lf['location_text']} · ${lf['description']}'),
                                    if (photoUrl.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      GestureDetector(
                                        onTap: () => SalyaPhotoLightbox.open(context, imageUrls: [photoUrl], caption: lf['title'] as String?),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(10),
                                          child: Image.network(photoUrl, height: 150, width: double.infinity, fit: BoxFit.cover),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ),

                // 3. Blok Kanalları
                ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _channels.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final ch = _channels[i] as Map<String, dynamic>;
                    return SalyaCard(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => _BlockChannelChatScreen(
                            api: widget.api,
                            realtime: widget.realtime,
                            slug: ch['slug'] as String,
                            name: ch['name'] as String,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.forum_outlined, size: 28),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((ch['name'] as String?) ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                Text((ch['last_message'] as String?) ?? (ch['description'] as String? ?? ''), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65))),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                    );
                  },
                ),

                // 4. Anketler
                RefreshIndicator(
                  onRefresh: () => _loadAll(),
                  child: _polls.isEmpty
                      ? const SalyaEmptyState(icon: Icons.poll_outlined, title: 'Aktif anket yok', subtitle: 'Yönetim yeni bir yurt anketi açtığında burada görünür.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _polls.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final p = _polls[i] as Map<String, dynamic>;
                            final opts = (p['options'] as List?) ?? [];
                            final myVote = p['myVote'];
                            final endsAtStr = (p['ends_at'] ?? p['endsAt'] ?? '').toString();
                            String expiryLabel = 'Aktif Oylama';
                            if (endsAtStr.isNotEmpty) {
                              final dt = DateTime.tryParse(endsAtStr);
                              if (dt != null) {
                                final diff = dt.difference(DateTime.now());
                                if (diff.isNegative) {
                                  expiryLabel = 'Süresi Doldu';
                                } else if (diff.inDays > 0) {
                                  expiryLabel = '${diff.inDays} gün kaldı';
                                } else if (diff.inHours > 0) {
                                  expiryLabel = '${diff.inHours} saat kaldı';
                                } else {
                                  expiryLabel = '${diff.inMinutes.clamp(1, 59)} dk kaldı';
                                }
                              }
                            }
                            return SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SalyaBadge(expiryLabel),
                                      const Spacer(),
                                      Icon(Icons.people_outline, size: 14, color: cs.onSurface.withValues(alpha: 0.65)),
                                      const SizedBox(width: 4),
                                      Text(
                                        '${p['totalVotes'] ?? 0} katılımcı',
                                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: cs.onSurface.withValues(alpha: 0.7)),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Text((p['question'] as String?) ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, height: 1.3)),
                                  const SizedBox(height: 12),
                                  ...opts.map((raw) {
                                    final o = raw as Map<String, dynamic>;
                                    final idx = o['index'] as int;
                                    final pct = (o['percent'] as num?)?.toInt() ?? 0;
                                    final selected = myVote == idx;
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 9),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(12),
                                        onTap: () async {
                                          await widget.api.post('/api/v1/v3/polls/${p['id']}/vote', {'optionIndex': idx});
                                          _loadAll(silent: true);
                                        },
                                        child: AnimatedContainer(
                                          duration: const Duration(milliseconds: 220),
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(12),
                                            border: Border.all(
                                              color: selected ? cs.primary : cs.outline.withValues(alpha: 0.55),
                                              width: selected ? 2.0 : 1.0,
                                            ),
                                          ),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(10.5),
                                            child: Stack(
                                              children: [
                                                Positioned.fill(
                                                  child: TweenAnimationBuilder<double>(
                                                    tween: Tween(begin: 0.0, end: (pct / 100.0).clamp(0.0, 1.0)),
                                                    duration: const Duration(milliseconds: 520),
                                                    curve: Curves.easeOutCubic,
                                                    builder: (_, val, __) => FractionallySizedBox(
                                                      alignment: Alignment.centerLeft,
                                                      widthFactor: val,
                                                      child: Container(
                                                        color: cs.primary.withValues(alpha: selected ? 0.22 : 0.09),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                Padding(
                                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                                  child: Row(
                                                    children: [
                                                      Icon(
                                                        selected ? Icons.check_circle : Icons.radio_button_unchecked,
                                                        size: 18,
                                                        color: selected ? cs.primary : cs.onSurface.withValues(alpha: 0.45),
                                                      ),
                                                      const SizedBox(width: 9),
                                                      Expanded(
                                                        child: Text(
                                                          (o['text'] as String?) ?? '',
                                                          style: TextStyle(
                                                            fontSize: 13.5,
                                                            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                                                          ),
                                                        ),
                                                      ),
                                                      const SizedBox(width: 8),
                                                      Text(
                                                        '%$pct',
                                                        style: TextStyle(
                                                          fontSize: 13,
                                                          fontWeight: FontWeight.w900,
                                                          color: selected ? cs.primary : cs.onSurface,
                                                        ),
                                                      ),
                                                      const SizedBox(width: 4),
                                                      Text(
                                                        '(${o['votes']})',
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          color: cs.onSurface.withValues(alpha: 0.6),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            );
                          },
                        ),
                ),

                // 5. Ders Notları
                Scaffold(
                  floatingActionButton: Padding(
                    padding: const EdgeInsets.only(bottom: 76),
                    child: FloatingActionButton(onPressed: _createNoteDialog, child: const Icon(Icons.add)),
                  ),
                  body: RefreshIndicator(
                    onRefresh: () => _loadAll(),
                    child: _notes.isEmpty
                        ? const SalyaEmptyState(icon: Icons.menu_book_outlined, title: 'Ders notu ilanı yok', subtitle: 'Bölümüne ait ders notu veya çıkmış soru paylaş.')
                        : ListView.separated(
                            padding: EdgeInsets.fromLTRB(12, 12, 12, MediaQuery.viewPaddingOf(context).bottom + 156),
                            itemCount: _notes.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (_, i) {
                              final n = _notes[i] as Map<String, dynamic>;
                              return SalyaCard(
                                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(api: widget.api, realtime: widget.realtime, userIdOrUsername: (n['user_id'] ?? n['username'])?.toString()))),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        SalyaBadge(n['kind'] == 'SHARE' ? 'PAYLAŞIYOR' : 'ARIYOR'),
                                        const SizedBox(width: 6),
                                        Expanded(child: Text('${n['department']} · ${n['course_name']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text((n['title'] as String?) ?? '', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                                    Text((n['description'] as String?) ?? ''),
                                    const SizedBox(height: 4),
                                    Text('@${n['username']} (profile gitmek için dokun)', style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6))),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ),

                // 6. Duyurular
                RefreshIndicator(
                  onRefresh: () => _loadAll(),
                  child: _announcements.isEmpty
                      ? const SalyaEmptyState(icon: Icons.campaign_outlined, title: 'Duyuru yok', subtitle: 'Yurt yönetimi duyuru yayınladığında burada görünür.')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _announcements.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final a = _announcements[i] as Map<String, dynamic>;
                            return SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (a['priority'] == 'URGENT') const SalyaBadge('ACİL'),
                                      if (a['priority'] == 'URGENT') const SizedBox(width: 6),
                                      Expanded(child: Text((a['title'] as String?) ?? '', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800))),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text((a['body'] as String?) ?? ''),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Text('${a['read_count'] ?? 0} öğrenci okudu', style: const TextStyle(fontSize: 11)),
                                      const Spacer(),
                                      TextButton(
                                        onPressed: () async {
                                          try {
                                            await widget.api.post('/api/v1/v3/announcements/${a['id']}/read');
                                            _loadAll(silent: true);
                                          } catch (_) {}
                                        },
                                        child: const Text('Okudum'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),

                // 7. Çamaşırhane Randevu Takvimi (V2.4)
                LaundryCalendarTab(api: widget.api, realtime: widget.realtime),

                // 8. Ortak Sipariş
                GroupOrdersTab(api: widget.api, realtime: widget.realtime, orders: _groupOrders, onRefresh: () => _loadAll(silent: true)),

                // 9. İtiraf / Öneri
                ConfessionsTab(api: widget.api, confessions: _confessions, onRefresh: () => _loadAll(silent: true)),

                // 10. Ders Eşleşme
                StudyMatchesTab(api: widget.api, realtime: widget.realtime, matches: _studyMatches, onRefresh: () => _loadAll(silent: true)),

                // 11. Arıza & İdare (V2.4)
                DormManagementStudentTab(api: widget.api),
              ],
            ),
      ),
    );
  }
}

class _BlockChannelChatScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;
  final String slug;
  final String name;

  const _BlockChannelChatScreen({required this.api, this.realtime, required this.slug, required this.name});

  @override
  State<_BlockChannelChatScreen> createState() => _BlockChannelChatScreenState();
}

class _BlockChannelChatScreenState extends State<_BlockChannelChatScreen> {
  final _ctrl = TextEditingController();
  List<dynamic> _msgs = [];
  bool _loading = true;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'BLOCK_MSG_NEW' && ev['channelSlug'] == widget.slug) {
        final m = ev['message'];
        if (m != null && mounted && !_msgs.any((x) => x['id'] == m['id'])) {
          setState(() => _msgs.add(m));
        }
      }
    });
  }

  Future<void> _load() async {
    try {
      final res = await widget.api.get('/api/v1/v3/channels/${widget.slug}/messages');
      if (mounted) setState(() => _msgs = (res['items'] as List?) ?? []);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    _ctrl.clear();
    try {
      final res = await widget.api.post('/api/v1/v3/channels/${widget.slug}/messages', {'body': text});
      if (mounted && !_msgs.any((x) => x['id'] == res['id'])) {
        setState(() => _msgs.add(res));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('# ${widget.name}')),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _msgs.length,
                    itemBuilder: (_, i) {
                      final m = _msgs[i] as Map<String, dynamic>;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SalyaCard(
                          padding: const EdgeInsets.all(10),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ProfileScreen(api: widget.api, realtime: widget.realtime, userIdOrUsername: (m['user_id'] ?? m['username'])?.toString()),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('@${m['username']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                              const SizedBox(height: 2),
                              Text((m['body'] as String?) ?? ''),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  Expanded(child: TextField(controller: _ctrl, onSubmitted: (_) => _send(), decoration: InputDecoration(hintText: '${widget.name} kanalına yaz...'))),
                  const SizedBox(width: 8),
                  IconButton.filled(onPressed: _send, icon: const Icon(Icons.send)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
