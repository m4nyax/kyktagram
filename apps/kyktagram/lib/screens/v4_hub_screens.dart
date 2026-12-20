import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import '../services/smart_reminders_service.dart';
import 'cargo_screen.dart';
import 'menu_screen.dart';
import 'v26_screens.dart';
import 'v3_hub_screen.dart';

// =============================================================================
// MADDE 3: ACİL DURUM & KESİNTİ BANNER BİLEŞENİ
// =============================================================================
class EmergencyBannerWidget extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const EmergencyBannerWidget({super.key, required this.api, this.realtime});

  @override
  State<EmergencyBannerWidget> createState() => _EmergencyBannerWidgetState();
}

class _EmergencyBannerWidgetState extends State<EmergencyBannerWidget> {
  List<dynamic> _items = [];
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'EMERGENCY_BROADCAST' || ev['type'] == 'EMERGENCY_RESOLVED') {
        _load();
      }
    });
  }

  Future<void> _load() async {
    try {
      final res = await widget.api.get('/api/v1/v4/emergencies');
      if (mounted) setState(() => _items = (res['items'] as List?) ?? []);
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      children: _items.take(2).map((raw) {
        final it = raw as Map<String, dynamic>;
        final crit = it['severity'] == 'CRITICAL';
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: crit
                ? (isDark ? const Color(0xFF2B0B0B) : const Color(0xFFFEE2E2))
                : (isDark ? const Color(0xFF1A1A1A) : const Color(0xFFF4F4F5)),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: crit ? Colors.redAccent : Theme.of(context).colorScheme.onSurface, width: 1.2),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, color: crit ? Colors.redAccent : Theme.of(context).colorScheme.onSurface, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ACİL DUYURU · ${(it['title'] as String?) ?? ''}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        color: crit ? (isDark ? Colors.redAccent.shade100 : Colors.red.shade900) : Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text((it['body'] as String?) ?? '', style: const TextStyle(fontSize: 12.5)),
                  ],
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

// =============================================================================
// MADDE 2: YEMEKHANE "BUGÜN YİYECEĞİM" OYLAMA KARTI (İSRAF ÖNLEME)
// =============================================================================
class MealAttendanceCard extends StatefulWidget {
  final SalyaApiClient api;
  final String? menuDate;

  const MealAttendanceCard({super.key, required this.api, this.menuDate});

  @override
  State<MealAttendanceCard> createState() => _MealAttendanceCardState();
}

class _MealAttendanceCardState extends State<MealAttendanceCard> {
  Map<String, dynamic> _stats = {};
  Map<String, dynamic> _myVotes = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant MealAttendanceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.menuDate != widget.menuDate) _load();
  }

  Future<void> _load() async {
    try {
      final res = await widget.api.get(
        '/api/v1/v4/meal-attendance',
        widget.menuDate != null ? {'date': widget.menuDate!} : null,
      );
      if (mounted) {
        setState(() {
          _stats = (res['stats'] as Map<String, dynamic>?) ?? {};
          _myVotes = (res['myVotes'] as Map<String, dynamic>?) ?? {};
        });
      }
    } catch (_) {}
  }

  Future<void> _vote(String mealType, bool willEat) async {
    setState(() => _busy = true);
    try {
      await widget.api.post('/api/v1/v4/meal-attendance', {
        if (widget.menuDate != null) 'menuDate': widget.menuDate,
        'mealType': mealType,
        'willEat': willEat,
      });
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bf = (_stats['BREAKFAST'] as Map?) ?? {'yes': 0, 'no': 0};
    final dn = (_stats['DINNER'] as Map?) ?? {'yes': 0, 'no': 0};
    final myBf = _myVotes['BREAKFAST'] as bool?;
    final myDn = _myVotes['DINNER'] as bool?;

    return SalyaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Bugün Yemekhanede Yiyeceğim', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
          const SizedBox(height: 3),
          Text(
            'İsrafı önlemek için öğün katılımını tek tıkla bildir.',
            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.65)),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SalyaButton(
                  label: 'Kahvaltı (${bf['yes'] ?? 0})',
                  outlined: myBf != true,
                  loading: _busy,
                  onPressed: () => _vote('BREAKFAST', myBf != true),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SalyaButton(
                  label: 'Akşam (${dn['yes'] ?? 0})',
                  outlined: myDn != true,
                  loading: _busy,
                  onPressed: () => _vote('DINNER', myDn != true),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// MADDE 9 (DERİN): BİCAN AI AKILLI YURT ASİSTANI (0 TL)
// =============================================================================
class BicanAiScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const BicanAiScreen({super.key, required this.api, this.realtime});

  @override
  State<BicanAiScreen> createState() => _BicanAiScreenState();
}

class _BicanAiScreenState extends State<BicanAiScreen> {
  final _ctrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  List<String> _suggestions = [];
  final List<Map<String, dynamic>> _messages = [
    {
      'from': 'ai',
      'text': 'Merhaba! Ben KYK AI — Ahmet Bican Erkek KYK Akıllı Yurt Asistanı. Bugünkü yemek menüsü, Biga otobüs saatleri, boş çamaşır makinesi, arıza kaydın, esnaf indirimleri veya yurt kuralları hakkında her şeyi sorabilirsin.',
      'source': 'SYSTEM',
      'actions': <dynamic>[],
    },
  ];
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _loadSuggestions();
  }

  Future<void> _loadSuggestions() async {
    try {
      final res = await widget.api.get('/api/v1/v5/kyk-ai/suggestions');
      if (mounted) {
        setState(() => _suggestions = ((res['suggestions'] as List?) ?? []).map((e) => e.toString()).toList());
      }
    } catch (_) {}
  }

  Future<void> _ask(String query) async {
    final q = query.trim();
    if (q.isEmpty || _sending) return;
    _ctrl.clear();
    setState(() {
      _messages.add({'from': 'user', 'text': q});
      _sending = true;
    });
    _scrollToBottom();
    try {
      final res = await widget.api.post('/api/v1/v5/kyk-ai/ask', {'query': q});
      if (mounted) {
        setState(() {
          _messages.add({
            'from': 'ai',
            'logId': res['logId'],
            'text': (res['answer'] as String?) ?? '',
            'source': res['source'] ?? 'FAQ_KB',
            'actions': (res['actions'] as List?) ?? [],
            'helpful': null,
          });
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _messages.add({'from': 'ai', 'text': 'Yanıt alınamadı: $e', 'source': 'ERROR', 'actions': <dynamic>[]});
        });
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _scrollToBottom();
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(_scrollCtrl.position.maxScrollExtent, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _sendFeedback(int idx, bool helpful) async {
    final msg = _messages[idx];
    final logId = msg['logId'] as String?;
    if (logId == null) return;
    setState(() => _messages[idx]['helpful'] = helpful);
    try {
      await widget.api.post('/api/v1/v5/kyk-ai/feedback', {'logId': logId, 'helpful': helpful});
    } catch (_) {}
  }

  Future<void> _handleAction(String route, {String? payload}) async {
    SalyaHaptics.tap();
    if (route == 'shuttle_alarm' && payload != null && payload.isNotEmpty) {
      await SmartRemindersService.scheduleQuickBusAlarm(payload);
      SalyaHaptics.confirm();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$payload otobüsü için 10 dk önce alarm kuruldu!')),
        );
      }
      return;
    }
    if (route == 'curfew_reminder') {
      await SmartRemindersService.setCurfewReminder(enabled: true, minBefore: 45);
      SalyaHaptics.confirm();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Her akşam 22:15 (son girişe 45 dk kala) hatırlatıcı aktif edildi!')),
        );
      }
      return;
    }
    if (route == 'cargo') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => StudentCargoScreen(api: widget.api, realtime: widget.realtime)));
      return;
    }
    if (route == 'menu') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => MenuScreen(api: widget.api, realtime: widget.realtime)));
    } else if (route == 'shuttle') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => ShuttleScheduleScreen(api: widget.api, realtime: widget.realtime)));
    } else if (route == 'merchants') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => BigaMerchantsScreen(api: widget.api)));
    } else if (route == 'academic_notes') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => AcademicNotesScreen(api: widget.api)));
    } else if (route == 'tournaments') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => TournamentsScreen(api: widget.api)));
    } else if (route == 'laundry') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => LaundryDensityScreen(api: widget.api)));
    } else if (route == 'home_leave') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => HomeLeaveScreen(api: widget.api)));
    } else if (route == 'tickets' || route == 'announcements' || route == 'crowd' || route == 'polls') {
      Navigator.push(context, MaterialPageRoute(builder: (_) => V3HubScreen(api: widget.api, realtime: widget.realtime)));
    } else {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('KYK AI', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            Text('Ahmet Bican Erkek KYK Asistanı', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
      body: Column(
        children: [
          if (_suggestions.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                scrollDirection: Axis.horizontal,
                itemCount: _suggestions.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, i) => ActionChip(
                  label: Text(_suggestions[i], style: const TextStyle(fontSize: 12)),
                  onPressed: () => _ask(_suggestions[i]),
                ),
              ),
            ),
          Expanded(
            child: ListView.builder(
              controller: _scrollCtrl,
              padding: const EdgeInsets.all(14),
              itemCount: _messages.length + (_sending ? 1 : 0),
              itemBuilder: (_, i) {
                if (i == _messages.length) {
                  return const Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('KYK AI yanıt hazırlıyor...', style: TextStyle(fontSize: 12)),
                    ),
                  );
                }
                final m = _messages[i];
                final isUser = m['from'] == 'user';
                final actions = (m['actions'] as List?) ?? [];
                final logId = m['logId'] as String?;
                final helpful = m['helpful'] as bool?;
                return Align(
                  alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.84),
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isUser ? cs.onSurface : cs.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: cs.onSurface.withValues(alpha: 0.14)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!isUser && (m['source'] == 'LIVE_DATA' || m['source'] == 'LIVE_SQLITE'))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text('● CANLI YURT VERİSİ', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: SalyaTheme.accentText(context))),
                          ),
                        Text(
                          (m['text'] as String?) ?? '',
                          style: TextStyle(color: isUser ? cs.surface : cs.onSurface, fontSize: 13.5, height: 1.4),
                        ),
                        if (!isUser && actions.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: actions.map((a) {
                              final am = a as Map<String, dynamic>;
                              final isQuick = am['route'] == 'shuttle_alarm' || am['route'] == 'curfew_reminder' || am['route'] == 'cargo';
                              return isQuick
                                  ? ElevatedButton(
                                      style: ElevatedButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      ),
                                      onPressed: () => _handleAction((am['route'] as String?) ?? '', payload: am['payload']?.toString()),
                                      child: Text((am['label'] as String?) ?? 'Aç', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                                    )
                                  : OutlinedButton(
                                      style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                                      onPressed: () => _handleAction((am['route'] as String?) ?? '', payload: am['payload']?.toString()),
                                      child: Text((am['label'] as String?) ?? 'Aç', style: const TextStyle(fontSize: 12)),
                                    );
                            }).toList(),
                          ),
                        ],
                        if (!isUser && logId != null) ...[
                          const SizedBox(height: 6),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('Faydalı mı?', style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.55))),
                              const SizedBox(width: 6),
                              InkWell(
                                onTap: () => _sendFeedback(i, true),
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(helpful == true ? Icons.thumb_up : Icons.thumb_up_outlined, size: 16),
                                ),
                              ),
                              InkWell(
                                onTap: () => _sendFeedback(i, false),
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(helpful == false ? Icons.thumb_down : Icons.thumb_down_outlined, size: 16),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      onSubmitted: _ask,
                      decoration: const InputDecoration(hintText: 'KYK AI’ya bir şey sor...'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(onPressed: () => _ask(_ctrl.text), icon: const Icon(Icons.send)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// MADDE 14 (ÜST DÜZEY): BİGA ESNAF & ÖĞRENCİ İNDİRİM KUPONLARI (30s TOTP QR)
// =============================================================================
class BigaMerchantsScreen extends StatefulWidget {
  final SalyaApiClient api;

  const BigaMerchantsScreen({super.key, required this.api});

  @override
  State<BigaMerchantsScreen> createState() => _BigaMerchantsScreenState();
}

class _BigaMerchantsScreenState extends State<BigaMerchantsScreen> {
  List<dynamic> _merchants = [];
  List<dynamic> _myCoupons = [];
  bool _loading = true;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await Future.wait([
        widget.api.get('/api/v1/v4/merchants'),
        widget.api.get('/api/v1/v4/merchants/my-coupons'),
      ]);
      if (mounted) {
        setState(() {
          _merchants = (res[0]['items'] as List?) ?? [];
          _myCoupons = (res[1]['items'] as List?) ?? [];
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openCouponSheet(Map<String, dynamic> m) async {
    try {
      final first = await widget.api.post('/api/v1/v4/merchants/${m['id']}/coupon');
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _LiveMerchantCouponSheet(api: widget.api, merchantId: m['id'] as String, initialData: first),
      );
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Biga Esnaf İndirimleri')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            child: Row(
              children: [
                Expanded(child: SalyaButton(label: 'Anlaşmalı İşletmeler', outlined: _tab != 0, onPressed: () => setState(() => _tab = 0))),
                const SizedBox(width: 8),
                Expanded(child: SalyaButton(label: 'Kuponlarım (${_myCoupons.length})', outlined: _tab != 1, onPressed: () => setState(() => _tab = 1))),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: _tab == 0
                        ? (_merchants.isEmpty
                            ? const SalyaEmptyState(icon: Icons.storefront_outlined, title: 'Henüz anlaşmalı işletme yok', subtitle: 'Biga esnaf indirimleri Yurt İdaresi tarafından eklendiğinde burada listelenir.')
                            : ListView.separated(
                                padding: const EdgeInsets.all(14),
                                itemCount: _merchants.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 10),
                                itemBuilder: (_, i) {
                                  final m = _merchants[i] as Map<String, dynamic>;
                                  return SalyaCard(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(child: Text((m['name'] as String?) ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
                                            SalyaBadge((m['category'] as String?) ?? 'Esnaf'),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text((m['discount_title'] as String?) ?? '', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                                        if (((m['discount_detail'] as String?) ?? '').isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Text((m['discount_detail'] as String?) ?? '', style: const TextStyle(fontSize: 12.5)),
                                        ],
                                        const SizedBox(height: 4),
                                        Text('📍 ${(m['address'] as String?) ?? 'Biga'} · ${m['total_redemptions'] ?? 0} kullanım', style: const TextStyle(fontSize: 11.5)),
                                        const SizedBox(height: 10),
                                        SalyaButton(label: 'Dinamik QR / İndirim Kuponu Al', onPressed: () => _openCouponSheet(m)),
                                      ],
                                    ),
                                  );
                                },
                              ))
                        : (_myCoupons.isEmpty
                            ? const SalyaEmptyState(icon: Icons.confirmation_number_outlined, title: 'Kupon geçmişi boş', subtitle: 'Aldığınız ve kullandığınız Biga esnaf indirim kuponları burada görünür.')
                            : ListView.separated(
                                padding: const EdgeInsets.all(14),
                                itemCount: _myCoupons.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 8),
                                itemBuilder: (_, i) {
                                  final c = _myCoupons[i] as Map<String, dynamic>;
                                  return SalyaCard(
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text((c['merchant_name'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w800)),
                                              Text('${c['discount_title'] ?? ''} · Kod: ${c['code_6digit'] ?? ''}', style: const TextStyle(fontSize: 12)),
                                            ],
                                          ),
                                        ),
                                        SalyaBadge(c['status'] == 'REDEEMED' ? 'Kullanıldı' : (c['status'] == 'ACTIVE' ? 'Aktif' : 'Süresi Doldu')),
                                      ],
                                    ),
                                  );
                                },
                              )),
                  ),
          ),
        ],
      ),
    );
  }
}

class _LiveMerchantCouponSheet extends StatefulWidget {
  final SalyaApiClient api;
  final String merchantId;
  final Map<String, dynamic> initialData;

  const _LiveMerchantCouponSheet({required this.api, required this.merchantId, required this.initialData});

  @override
  State<_LiveMerchantCouponSheet> createState() => _LiveMerchantCouponSheetState();
}

class _LiveMerchantCouponSheetState extends State<_LiveMerchantCouponSheet> {
  late Map<String, dynamic> _data;
  late int _secLeft;
  bool _refreshing = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _data = widget.initialData;
    _secLeft = ((_data['remainingSec'] as num?)?.toInt() ?? 30).clamp(1, 30);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted) return;
      if (_secLeft <= 1) {
        if (_refreshing) return;
        _refreshing = true;
        try {
          final fresh = await widget.api.post('/api/v1/v4/merchants/${widget.merchantId}/coupon');
          if (mounted) {
            setState(() {
              _data = fresh;
              _secLeft = ((fresh['remainingSec'] as num?)?.toInt() ?? 30).clamp(1, 30);
            });
          }
        } catch (_) {
          if (mounted) setState(() => _secLeft = 5);
        } finally {
          _refreshing = false;
        }
      } else {
        setState(() => _secLeft--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final qr = (_data['qrPayload'] as String?) ?? '';
    final code6 = (_data['code6'] as String?) ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text((_data['merchantName'] as String?) ?? '', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text((_data['discountTitle'] as String?) ?? '', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
            child: QrImageView(data: qr, version: QrVersions.auto, size: 196, backgroundColor: Colors.white),
          ),
          const SizedBox(height: 12),
          Text('QR $_secLeft saniye içinde otomatik yenilenir', style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _secLeft / 30.0),
          const SizedBox(height: 14),
          Text('6 Haneli Kasa Kodu', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.65))),
          const SizedBox(height: 4),
          Text(code6, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: 5)),
          const SizedBox(height: 12),
          SalyaButton(label: 'Kapat', outlined: true, onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }
}

// =============================================================================
// MADDE 5: BÖLÜM & DERS NOTU / ÇIKMIŞ SORU HAVUZU
// =============================================================================
class AcademicNotesScreen extends StatefulWidget {
  final SalyaApiClient api;

  const AcademicNotesScreen({super.key, required this.api});

  @override
  State<AcademicNotesScreen> createState() => _AcademicNotesScreenState();
}

class _AcademicNotesScreenState extends State<AcademicNotesScreen> {
  final _searchCtrl = TextEditingController();
  String _termFilter = '';
  List<dynamic> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/v4/academic-notes', {
        if (_searchCtrl.text.trim().isNotEmpty) 'q': _searchCtrl.text.trim(),
        if (_termFilter.isNotEmpty) 'termType': _termFilter,
      });
      if (mounted) setState(() => _items = (res['items'] as List?) ?? []);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createNoteSheet() async {
    final deptCtrl = TextEditingController();
    final courseCtrl = TextEditingController();
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    String termType = 'DERS_NOTU';
    bool busy = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Ders Notu / Çıkmış Soru Paylaş', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                TextField(controller: deptCtrl, decoration: const InputDecoration(labelText: 'Bölüm (örn: İktisat, Bilgisayar Prog.)')),
                const SizedBox(height: 8),
                TextField(controller: courseCtrl, decoration: const InputDecoration(labelText: 'Ders Adı (örn: Mikro İktisat)')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: termType,
                  items: const [
                    DropdownMenuItem(value: 'DERS_NOTU', child: Text('Ders Notu')),
                    DropdownMenuItem(value: 'VIZE', child: Text('Vize Çıkmış / Özet')),
                    DropdownMenuItem(value: 'FINAL', child: Text('Final Çıkmış / Özet')),
                    DropdownMenuItem(value: 'OZET', child: Text('Kısa Özet')),
                  ],
                  onChanged: (v) => setSt(() => termType = v ?? 'DERS_NOTU'),
                  decoration: const InputDecoration(labelText: 'Tür'),
                ),
                const SizedBox(height: 8),
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Başlık')),
                const SizedBox(height: 8),
                TextField(controller: descCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'İçerik / Açıklama')),
                const SizedBox(height: 8),
                TextField(controller: urlCtrl, decoration: const InputDecoration(labelText: 'Drive / PDF Bağlantısı (Opsiyonel)')),
                const SizedBox(height: 12),
                SalyaButton(
                  label: 'Paylaş',
                  loading: busy,
                  onPressed: () async {
                    setSt(() => busy = true);
                    try {
                      await widget.api.post('/api/v1/v4/academic-notes', {
                        'department': deptCtrl.text.trim(),
                        'courseName': courseCtrl.text.trim(),
                        'termType': termType,
                        'title': titleCtrl.text.trim(),
                        'description': descCtrl.text.trim(),
                        'resourceUrl': urlCtrl.text.trim(),
                      });
                      if (ctx.mounted) Navigator.pop(ctx);
                      _load();
                    } catch (e) {
                      if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                    } finally {
                      if (ctx.mounted) setSt(() => busy = false);
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    deptCtrl.dispose();
    courseCtrl.dispose();
    titleCtrl.dispose();
    descCtrl.dispose();
    urlCtrl.dispose();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ders Notu & Çıkmış Havuzu')),
      floatingActionButton: FloatingActionButton(onPressed: _createNoteSheet, child: const Icon(Icons.add)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            child: TextField(
              controller: _searchCtrl,
              onSubmitted: (_) => _load(),
              decoration: InputDecoration(
                hintText: 'Bölüm, ders veya konu ara...',
                suffixIcon: IconButton(icon: const Icon(Icons.search), onPressed: _load),
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Row(
              children: [
                for (final pair in [const MapEntry('', 'Tümü'), const MapEntry('VIZE', 'Vize'), const MapEntry('FINAL', 'Final'), const MapEntry('DERS_NOTU', 'Ders Notu'), const MapEntry('OZET', 'Özet')])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(pair.value),
                      selected: _termFilter == pair.key,
                      onSelected: (_) {
                        setState(() => _termFilter = pair.key);
                        _load();
                      },
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: _items.isEmpty
                        ? const SalyaEmptyState(icon: Icons.menu_book_outlined, title: 'Henüz ders notu yok', subtitle: 'Sağ alttaki + butonuyla ilk ders notunu veya çıkmış soruyu paylaş.')
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 80),
                            itemCount: _items.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (_, i) {
                              final n = _items[i] as Map<String, dynamic>;
                              final up = n['upvoted_by_me'] == true;
                              return SalyaCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        SalyaBadge((n['term_type'] as String?) ?? 'NOT'),
                                        const SizedBox(width: 6),
                                        Expanded(child: Text('${n['department']} · ${n['course_name']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text((n['title'] as String?) ?? '', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                                    if (((n['description'] as String?) ?? '').isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text((n['description'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
                                    ],
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        Text('@${n['username'] ?? ''}', style: const TextStyle(fontSize: 11.5)),
                                        const Spacer(),
                                        TextButton.icon(
                                          onPressed: () async {
                                            await widget.api.post('/api/v1/v4/academic-notes/${n['id']}/upvote');
                                            _load();
                                          },
                                          icon: Icon(up ? Icons.thumb_up : Icons.thumb_up_outlined, size: 16),
                                          label: Text('${n['upvotes_count'] ?? 0}'),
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

// =============================================================================
// MADDE 8: YURT TURNUVALARI & ETKİNLİK LİG TABLOSU
// =============================================================================
class TournamentsScreen extends StatefulWidget {
  final SalyaApiClient api;

  const TournamentsScreen({super.key, required this.api});

  @override
  State<TournamentsScreen> createState() => _TournamentsScreenState();
}

class _TournamentsScreenState extends State<TournamentsScreen> {
  List<dynamic> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/v4/tournaments');
      if (mounted) setState(() => _items = (res['items'] as List?) ?? []);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showStandings(Map<String, dynamic> t) async {
    try {
      final res = await widget.api.get('/api/v1/v4/tournaments/${t['id']}/standings');
      final standings = (res['standings'] as List?) ?? [];
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (_) => Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${t['title']} — Lig Puan Tablosu', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              if (standings.isEmpty)
                const Text('Henüz katılımcı yok.')
              else
                ...standings.asMap().entries.map((entry) {
                  final idx = entry.key + 1;
                  final s = entry.value as Map<String, dynamic>;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        SizedBox(width: 24, child: Text('#$idx', style: const TextStyle(fontWeight: FontWeight.w800))),
                        Expanded(child: Text((s['team_name'] as String?) ?? '')),
                        Text('O:${s['played']}  G:${s['won']}  P:${s['points']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Yurt Turnuvaları & Lig')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _items.isEmpty
                  ? const SalyaEmptyState(icon: Icons.emoji_events_outlined, title: 'Aktif turnuva yok', subtitle: 'İdare yeni satranç, masa tenisi veya halı saha turnuvası açtığında burada görünür.')
                  : ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: _items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        final t = _items[i] as Map<String, dynamic>;
                        final joined = t['joined_by_me'] == true;
                        return SalyaCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: Text((t['title'] as String?) ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
                                  SalyaBadge((t['sport_type'] as String?) ?? 'Turnuva'),
                                ],
                              ),
                              if (((t['description'] as String?) ?? '').isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text((t['description'] as String?) ?? '', style: const TextStyle(fontSize: 12.5)),
                              ],
                              const SizedBox(height: 6),
                              Text('Katılımcı: ${t['participant_count'] ?? 0}/${t['max_participants'] ?? 16}', style: const TextStyle(fontSize: 12)),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: SalyaButton(
                                      label: joined ? 'Katıldın ✓' : 'Turnuvaya Katıl',
                                      outlined: joined,
                                      onPressed: joined
                                          ? null
                                          : () async {
                                              try {
                                                await widget.api.post('/api/v1/v4/tournaments/${t['id']}/join');
                                                _load();
                                              } catch (e) {
                                                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                              }
                                            },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(child: SalyaButton(label: 'Puan Tablosu', outlined: true, onPressed: () => _showStandings(t))),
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

// =============================================================================
// MADDE 4: ÇAMAŞIRHANE AKILLI YOĞUNLUK TAHMİNİ & BİTİŞ TAKİBİ
// =============================================================================
class LaundryDensityScreen extends StatefulWidget {
  final SalyaApiClient api;

  const LaundryDensityScreen({super.key, required this.api});

  @override
  State<LaundryDensityScreen> createState() => _LaundryDensityScreenState();
}

class _LaundryDensityScreenState extends State<LaundryDensityScreen> {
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
      final res = await widget.api.get('/api/v1/v4/laundry/density');
      if (mounted) setState(() => _data = res);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final slots = (_data?['slots'] as List?) ?? [];
    final quiet = (_data?['recommendedQuietHours'] as List?) ?? [];
    final myRun = (_data?['myRunningMachines'] as List?) ?? [];

    return Scaffold(
      appBar: AppBar(title: const Text('Çamaşırhane Yoğunluk Tahmini')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Canlı Boş Makine Durumu', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(child: SalyaBadge('Boş Yıkama: ${_data?['liveFreeWashers'] ?? 0}')),
                            const SizedBox(width: 8),
                            Expanded(child: SalyaBadge('Boş Kurutma: ${_data?['liveFreeDryers'] ?? 0}')),
                          ],
                        ),
                        if (quiet.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text('Önerilen En Sakin Saatler: ${quiet.join(' · ')}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        ],
                      ],
                    ),
                  ),
                  if (myRun.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SalyaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Çalışan Makinelerin (Bitiş Alarmı Aktif)', style: TextStyle(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          ...myRun.map((m) => Text('• ${m['label']} — Bitiş: ${m['endsAt'] ?? '-'}')),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Saatlik Yoğunluk Dağılımı', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                        const SizedBox(height: 10),
                        ...slots.map((raw) {
                          final s = raw as Map<String, dynamic>;
                          final pct = ((s['loadPercent'] as num?)?.toDouble() ?? 0) / 100.0;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                SizedBox(width: 48, child: Text((s['hour'] as String?) ?? '', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                                Expanded(child: LinearProgressIndicator(value: pct.clamp(0.05, 1.0), minHeight: 8)),
                                const SizedBox(width: 8),
                                SizedBox(width: 46, child: Text((s['level'] as String?) ?? '', style: const TextStyle(fontSize: 11), textAlign: TextAlign.right)),
                              ],
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

// =============================================================================
// MADDE 11: TEK TIK "EV İZNİNDEYİM" MODU
// =============================================================================
class HomeLeaveScreen extends StatefulWidget {
  final SalyaApiClient api;

  const HomeLeaveScreen({super.key, required this.api});

  @override
  State<HomeLeaveScreen> createState() => _HomeLeaveScreenState();
}

class _HomeLeaveScreenState extends State<HomeLeaveScreen> {
  bool _isOnLeave = false;
  final _returnCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/v4/home-leave');
      if (mounted) {
        setState(() {
          _isOnLeave = res['isOnLeave'] == true;
          _returnCtrl.text = (res['returnDate'] as String?) ?? '';
          _noteCtrl.text = (res['note'] as String?) ?? '';
        });
      }
    } catch (_) {} finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.api.post('/api/v1/v4/home-leave', {
        'isOnLeave': _isOnLeave,
        'returnDate': _returnCtrl.text.trim(),
        'note': _noteCtrl.text.trim(),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_isOnLeave ? 'Ev İznindeyim modu açıldı.' : 'Yurttayım olarak güncellendi.')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _returnCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ev İznindeyim Modu')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SalyaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Ev İznindeyim', style: TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: const Text('Açıkken yurt içi kesinti/yemek bildirimleri sessize alınır.'),
                        value: _isOnLeave,
                        onChanged: (v) => setState(() => _isOnLeave = v),
                      ),
                      const SizedBox(height: 10),
                      TextField(controller: _returnCtrl, decoration: const InputDecoration(labelText: 'Tahmini Dönüş Tarihi (örn: 2026-12-25)')),
                      const SizedBox(height: 10),
                      TextField(controller: _noteCtrl, decoration: const InputDecoration(labelText: 'Not (Opsiyonel)')),
                      const SizedBox(height: 14),
                      SalyaButton(label: 'Durumu Kaydet', loading: _saving, onPressed: _save),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
