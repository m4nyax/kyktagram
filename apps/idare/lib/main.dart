import 'package:flutter/material.dart';
import 'weekly_report_pdf.dart';
import 'floor_channels_screen.dart';
import 'v5_idare_modules.dart';
import 'role_screens.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'services/update_dialog.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = SalyaApiClient();
  await api.init();
  await SalyaPushService.init(appName: 'idare', api: api);
  runApp(IdareApp(api: api));
}

class IdareApp extends StatefulWidget {
  final SalyaApiClient api;
  const IdareApp({super.key, required this.api});

  @override
  State<IdareApp> createState() => _IdareAppState();
}

class _IdareAppState extends State<IdareApp> {
  ThemeMode _mode = ThemeMode.dark;
  bool _loggedIn = false;

  @override
  void initState() {
    super.initState();
    _loggedIn = widget.api.isAuthenticated;
    widget.api.loadThemeMode().then((m) {
      if (!mounted) return;
      setState(() {
        _mode = m == 'light'
            ? ThemeMode.light
            : (m == 'system' ? ThemeMode.system : ThemeMode.dark);
      });
    });
    if (_loggedIn) {
      SalyaPushService.syncToken(api: widget.api, appName: 'idare');
    }
  }

  @override
  Widget build(BuildContext context) {
    final staffRole = (widget.api.currentUser?['staffRole'] ?? widget.api.currentUser?['staff_role'] ?? '').toString();
    void toggleTheme() {
      final next = _mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
      setState(() => _mode = next);
      widget.api.saveThemeMode(next == ThemeMode.light ? 'light' : 'dark');
    }
    Future<void> doLogout() async {
      await widget.api.clearSession();
      if (mounted) setState(() => _loggedIn = false);
    }
    Widget authedHome;
    if (staffRole == 'kitchen_staff') {
      authedHome = KitchenReadOnlyScreen(api: widget.api, themeMode: _mode, onToggleTheme: toggleTheme, onLogout: doLogout);
    } else if (staffRole == 'technical_staff' || staffRole == 'TECH_STAFF') {
      authedHome = TechnicalMaintenanceScreen(api: widget.api, roleTitle: 'Teknik Bakım Ekibi', themeMode: _mode, onToggleTheme: toggleTheme, onLogout: doLogout);
    } else if (staffRole == 'FLOOR_REP') {
      authedHome = TechnicalMaintenanceScreen(api: widget.api, roleTitle: 'Kat & Blok Sorumlusu', isFloorRep: true, themeMode: _mode, onToggleTheme: toggleTheme, onLogout: doLogout);
    } else if (staffRole == 'LAUNDRY_STAFF') {
      authedHome = Scaffold(
        appBar: AppBar(
          title: const Text('KYK Personel & İdare'),
          actions: [IconButton(icon: const Icon(Icons.logout), onPressed: doLogout)],
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SalyaCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.local_laundry_service_outlined, size: 42),
                  const SizedBox(height: 12),
                  const Text('Çamaşırhane Görevlisi Hesabı', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 8),
                  const Text(
                    'Bu hesap çamaşırhane görevlisi yetkisine sahip olduğu için lütfen PersonelPanel uygulamasından giriş yapın.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  SalyaButton(label: 'Çıkış Yap', onPressed: doLogout),
                ],
              ),
            ),
          ),
        ),
      );
    } else {
      authedHome = IdareHomeMenu(api: widget.api, themeMode: _mode, onToggleTheme: toggleTheme, onLogout: doLogout);
    }
    return MaterialApp(
      title: 'KYK Personel & İdare',
      debugShowCheckedModeBanner: false,
      themeMode: _mode,
      theme: SalyaTheme.light(),
      darkTheme: SalyaTheme.dark(),
      home: _loggedIn
          ? authedHome
          : IdareLoginScreen(
              api: widget.api,
              onLoggedIn: () => setState(() => _loggedIn = true),
            ),
    );
  }
}

class IdareLoginScreen extends StatefulWidget {
  final SalyaApiClient api;
  final VoidCallback onLoggedIn;
  const IdareLoginScreen({super.key, required this.api, required this.onLoggedIn});

  @override
  State<IdareLoginScreen> createState() => _IdareLoginScreenState();
}

class _IdareLoginScreenState extends State<IdareLoginScreen> {
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.post('/api/v1/idare/auth/login', {
        'identifier': _userCtrl.text.trim(),
        'password': _passCtrl.text,
      });
      await widget.api.saveSession(
        res['accessToken'] as String,
        res['user'] as Map<String, dynamic>,
        refreshToken: res['refreshToken'] as String?,
      );
      SalyaPushService.syncToken(api: widget.api, appName: 'idare');
      widget.onLoggedIn();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    return Scaffold(
      body: SafeArea(
        bottom: true,
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(24, 24, 24, 24 + bottomPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(Icons.apartment_outlined, size: 56, color: cs.onSurface),
                const SizedBox(height: 12),
                Text('KYK Personel & İdare', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: cs.onSurface)),
                const SizedBox(height: 4),
                Text('Ahmet Bican Erkek KYK · Sayın Studio', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65))),
                const SizedBox(height: 24),
                TextField(controller: _userCtrl, decoration: const InputDecoration(labelText: 'Kullanıcı Adı / E-posta')),
                const SizedBox(height: 12),
                TextField(controller: _passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Şifre')),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
                ],
                const SizedBox(height: 20),
                SalyaButton(label: 'Giriş Yap', loading: _loading, onPressed: _login),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class IdareHomeMenu extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode themeMode;
  final VoidCallback onToggleTheme;
  final VoidCallback onLogout;

  const IdareHomeMenu({
    super.key,
    required this.api,
    required this.themeMode,
    required this.onToggleTheme,
    required this.onLogout,
  });

  @override
  State<IdareHomeMenu> createState() => _IdareHomeMenuState();
}

class _IdareHomeMenuState extends State<IdareHomeMenu> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        showSalyaUpdateDialog(context, api: widget.api, currentVersion: kSalyaAppVersion, appKeyword: 'idare', silentIfUpToDate: true);
      }
    });
  }

  SalyaApiClient get api => widget.api;
  ThemeMode get themeMode => widget.themeMode;
  VoidCallback get onToggleTheme => widget.onToggleTheme;
  VoidCallback get onLogout => widget.onLogout;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    final items = <Map<String, dynamic>>[
      {'icon': Icons.layers_outlined, 'title': 'Kat Kanalları (0, 1, 2, 3)', 'sub': 'Görevli & idare resimli kat sohbet kanalları', 'id': 'floor_channels'},
      {'icon': Icons.inventory_2_outlined, 'title': 'Kargo & Danışma Bildirimi', 'sub': 'Oda seçip tek tıkla kargo ulaştı bildirimi gönder', 'id': 'cargo_staff'},
      {'icon': Icons.analytics_outlined, 'title': 'Canlı İstatistikler & Rapor', 'sub': '%100 Türkçe öğrenci, arıza, çamaşırhane ve AI özetleri', 'id': 'stats_v5'},
      {'icon': Icons.storefront_outlined, 'title': 'Esnaf, Onaylı Kodlar & İstatistik', 'sub': 'Biga esnaf yönetimi, kullanılan kuponlar ve trendler', 'id': 'merchants_v5'},
      {'icon': Icons.auto_awesome_outlined, 'title': 'KYK AI Soru Havuzu', 'sub': 'Öğrencilerin KYK AI sorularını incele & bilgi tabanına ekle', 'id': 'kyk_ai_pool'},
      {'icon': Icons.groups_2_outlined, 'title': 'Ekip, İdare & Esnaf Rehberi', 'sub': 'Görevli kategorileri, kat/blok atamaları ve aktif/pasif kontrolü', 'id': 'team_dir'},
      {'icon': Icons.apartment_outlined, 'title': 'Bina / Kat / Blok & Görevli Atama', 'sub': 'Dinamik blok, kat, personel ve kat sorumlusu eşleştirme', 'id': 'building_config'},
      {'icon': Icons.engineering_outlined, 'title': 'Teknik Bakım Kuyruğu', 'sub': 'Yeni → İnceleniyor → İşlemde → Parça Bekliyor / Çözüldü', 'id': 'tech_queue'},
      {'icon': Icons.restaurant_outlined, 'title': 'Yemekhane Kalite (Salt-Okunur)', 'sub': 'Günlük/haftalık menü, yıldız ortalamaları ve yorumlar', 'id': 'kitchen_ro'},
      {'icon': Icons.people_outline, 'title': 'Üye Listesi & Detaylar', 'sub': 'Tüm yurt üyeleri, iletişim ve kullanım bilgileri', 'id': 'users'},
      {'icon': Icons.analytics_outlined, 'title': 'Haftalık Yurt Raporu', 'sub': 'Menü puanı, arıza özeti, çamaşırhane & usulsüzlük', 'id': 'weekly_report'},
      {'icon': Icons.gpp_maybe_outlined, 'title': 'Çamaşırhane Usulsüzlükleri', 'sub': 'Başkası adına işlem & çoklu cihaz denetim kayıtları', 'id': 'abuse_logs'},
      {'icon': Icons.campaign_outlined, 'title': 'Sabit Duyurular', 'sub': 'Sabitleme, bitiş tarihi, anlık push ve düzenleme', 'id': 'announcements'},
      {'icon': Icons.poll_outlined, 'title': 'Yurt Anketleri', 'sub': 'Anket oluşturma ve anlık oy yüzdeleri', 'id': 'polls'},
      {'icon': Icons.directions_bus_outlined, 'title': 'Otobüs / Kampüs Ring', 'sub': 'Sefer saatleri, toplu periyot ve anlık yayın', 'id': 'shuttle'},
      {'icon': Icons.restaurant_menu_outlined, 'title': 'Günlük Yemek Menüsü', 'sub': 'Kahvaltı/akşam yemeği düzenleme', 'id': 'menu'},
      {'icon': Icons.star_outline, 'title': 'Memnuniyet & Puan Raporu', 'sub': 'Yemekhane yıldız ortalamaları ve yorumlar', 'id': 'ratings'},
      {'icon': Icons.build_outlined, 'title': 'Arıza Bildirimleri', 'sub': 'Oda arıza durum güncelleme', 'id': 'tickets'},
      {'icon': Icons.inbox_outlined, 'title': 'Talep / Öneri Kutusu', 'sub': 'Öğrenci taleplerine resmi yanıt', 'id': 'feedback'},
      {'icon': Icons.local_laundry_service_outlined, 'title': 'Çamaşırhane Raporu', 'sub': 'Genel doluluk ve makine durumu', 'id': 'laundry'},
      {'icon': Icons.checkroom_outlined, 'title': 'Unutulan Eşya Takibi', 'sub': 'Açık ve teslim edilen kayıtlar', 'id': 'lost'},
      {'icon': Icons.notifications_active_outlined, 'title': 'Acil / Toplu Bildirim', 'sub': 'Tüm öğrencilere anında bildirim', 'id': 'notify'},
    ];

    return SalyaBackGuard(
      currentIndex: 0,
      onNavigateHome: (_) {},
      child: Scaffold(
      appBar: AppBar(
        title: const Text('KYK Personel & İdare'),
        actions: [
          IconButton(icon: Icon(themeMode == ThemeMode.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined), onPressed: () { SalyaHaptics.select(); onToggleTheme(); }),
          IconButton(icon: const Icon(Icons.system_update_outlined), tooltip: 'Güncelleme Kontrol Et', onPressed: () { SalyaHaptics.tap(); showSalyaUpdateDialog(context, api: api, currentVersion: kSalyaAppVersion, appKeyword: 'idare'); }),
          IconButton(icon: const Icon(Icons.logout), onPressed: () { SalyaHaptics.confirm(); onLogout(); }),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        child: ListView.separated(
          padding: EdgeInsets.fromLTRB(14, 14, 14, 18 + bottomPad),
          itemCount: items.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (_, i) {
            final it = items[i];
            return SalyaCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              onTap: () {
                final id = it['id'] as String;
                Widget target;
                if (id == 'floor_channels') {
                  target = FloorChannelsScreen(api: api);
                } else if (id == 'cargo_staff') {
                  target = StaffCargoScreen(api: api);
                } else if (id == 'stats_v5') {
                  target = Scaffold(appBar: AppBar(title: const Text('Canlı İstatistikler & Rapor')), body: TurkishStatsAndReportsScreen(api: api));
                } else if (id == 'merchants_v5') {
                  target = MerchantsManageAndStatsScreen(api: api);
                } else if (id == 'kyk_ai_pool') {
                  target = KykAiQuestionPoolScreen(api: api);
                } else if (id == 'team_dir') {
                  target = TeamDirectoryScreen(api: api);
                } else if (id == 'building_config') {
                  target = BuildingAndStaffSettingsScreen(api: api);
                } else if (id == 'tech_queue') {
                  target = TechnicalMaintenanceScreen(api: api, roleTitle: 'Teknik Bakım Kuyruğu');
                } else if (id == 'kitchen_ro') {
                  target = KitchenReadOnlyScreen(api: api);
                } else {
                  target = IdareModuleScreen(api: api, moduleId: id, title: it['title'] as String);
                }
                Navigator.push(context, MaterialPageRoute(builder: (_) => target));
              },
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: cs.onSurface.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: cs.onSurface.withValues(alpha: 0.16)),
                    ),
                    child: Icon(it['icon'] as IconData, color: cs.onSurface),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(it['title'] as String, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: cs.onSurface)),
                        Text(it['sub'] as String, style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65))),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: cs.onSurface.withValues(alpha: 0.6)),
                ],
              ),
            );
          },
        ),
      ),
    ),
    );
  }
}

class IdareModuleScreen extends StatefulWidget {
  final SalyaApiClient api;
  final String moduleId;
  final String title;

  const IdareModuleScreen({super.key, required this.api, required this.moduleId, required this.title});

  @override
  State<IdareModuleScreen> createState() => _IdareModuleScreenState();
}

class _IdareModuleScreenState extends State<IdareModuleScreen> {
  bool _loading = true;
  Map<String, dynamic> _data = {};
  List<dynamic> _items = [];
  SalyaRealtimeClient? _realtime;

  // Users search/filter
  final _userSearchCtrl = TextEditingController();
  String _userStatusFilter = '';

  // Shuttle day selector
  String _shuttleDay = 'WEEKDAY';

  @override
  void initState() {
    super.initState();
    _load();
    _realtime = SalyaRealtimeClient(widget.api)..connect();
    _realtime!.events.listen((ev) {
      final t = ev['type'];
      if ((t == 'V3_UPDATED' || t == 'SHUTTLE_UPDATED' || t == 'ANNOUNCEMENT_UPDATED' || t == 'MENU_UPDATED') && mounted) {
        _load();
      }
    });
  }

  @override
  void dispose() {
    _userSearchCtrl.dispose();
    _realtime?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      String path;
      Map<String, String>? query;
      switch (widget.moduleId) {
        case 'stats': path = '/api/v1/idare/stats'; break;
        case 'users':
          path = '/api/v1/idare/users';
          query = {};
          if (_userSearchCtrl.text.trim().isNotEmpty) query['q'] = _userSearchCtrl.text.trim();
          if (_userStatusFilter.isNotEmpty) query['status'] = _userStatusFilter;
          break;
        case 'menu': path = '/api/v1/idare/menu'; break;
        case 'ratings': path = '/api/v1/idare/menu/ratings'; break;
        case 'weekly_report': path = '/api/v1/idare/weekly-report'; break;
      case 'abuse_logs': path = '/api/v1/idare/laundry/abuse-logs'; break;
      case 'announcements': path = '/api/v1/idare/announcements'; break;
        case 'tickets': path = '/api/v1/idare/tickets'; break;
        case 'feedback': path = '/api/v1/idare/feedback'; break;
        case 'laundry': path = '/api/v1/idare/laundry/report'; break;
        case 'lost': path = '/api/v1/idare/lost-items'; break;
        case 'polls': path = '/api/v1/idare/polls'; break;
        case 'shuttle': path = '/api/v1/idare/shuttle'; break;
        default: path = '';
      }
      if (path.isNotEmpty) {
        final res = await widget.api.get(path, query);
        if (mounted) {
          setState(() {
            _data = res;
            _items = (res['items'] as List?) ?? [];
          });
        }
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showUserDetailSheet(String userId) async {
    try {
      final d = await widget.api.get('/api/v1/idare/users/$userId');
      if (!mounted) return;
      final u = (d['user'] as Map<String, dynamic>?) ?? {};
      final st = (d['stats'] as Map<String, dynamic>?) ?? {};
      await showModalBottomSheet(
        context: context,
      useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          bottom: true,
          child: Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 18, 18 + MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.viewPaddingOf(ctx).bottom),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${u['display_name'] ?? u['username']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                  Text('@${u['username'] ?? ''} · ${u['role'] ?? ''} · ${u['status'] ?? ''}', style: const TextStyle(fontSize: 12)),
                  const Divider(height: 22),
                  _kv('Telefon', '${u['phone'] ?? '—'}'),
                  _kv('E-posta', '${u['email'] ?? '—'}'),
                  _kv('Oda / Blok', '${u['block_room'] ?? '—'}'),
                  _kv('Bölüm', '${u['department'] ?? '—'}'),
                  _kv('Kayıt Tarihi', '${(u['created_at'] ?? '').toString().replaceFirst('T', ' ').split('.').first}'),
                  const Divider(height: 22),
                  const Text('Kullanım Özeti', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text('Gönderi: ${st['posts'] ?? 0} · Yorum: ${st['comments'] ?? 0} · Arıza: ${st['tickets'] ?? 0} · Çamaşır: ${st['laundryBookings'] ?? 0} · Anket Oyu: ${st['pollVotes'] ?? 0}'),
                  const SizedBox(height: 16),
                  SalyaButton(label: 'Kapat', onPressed: () => Navigator.pop(ctx)),
                ],
              ),
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(width: 110, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
          Expanded(child: Text(v, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }

  Future<void> _openAnnouncementDialog({Map<String, dynamic>? existing}) async {
    final tCtrl = TextEditingController(text: existing?['title']?.toString() ?? '');
    final bCtrl = TextEditingController(text: existing?['body']?.toString() ?? '');
    final expHoursCtrl = TextEditingController();
    bool isPinned = existing == null ? true : (existing['is_pinned'] == 1);
    bool sendPush = existing == null;
    const allowedPriorities = <String>{'NORMAL', 'IMPORTANT', 'URGENT'};
    final rawPriority = existing?['priority']?.toString() ?? 'NORMAL';
    String priority = allowedPriorities.contains(rawPriority) ? rawPriority : 'NORMAL';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text(existing == null ? 'Yeni Sabit Duyuru' : 'Duyuruyu Düzenle'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: tCtrl, decoration: const InputDecoration(labelText: 'Duyuru Başlığı')),
                const SizedBox(height: 8),
                TextField(controller: bCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Duyuru İçeriği')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: priority,
                  decoration: const InputDecoration(labelText: 'Öncelik'),
                  items: const [
                    DropdownMenuItem(value: 'NORMAL', child: Text('Bilgilendirme')),
                    DropdownMenuItem(value: 'IMPORTANT', child: Text('Önemli')),
                    DropdownMenuItem(value: 'URGENT', child: Text('Acil')),
                  ],
                  onChanged: (v) => setSt(() => priority = v ?? 'NORMAL'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: expHoursCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Geçerlilik Süresi (Saat, opsiyonel)'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('En Üste Sabitle'),
                  value: isPinned,
                  onChanged: (v) => setSt(() => isPinned = v),
                ),
                if (existing == null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Anlık Push Bildirim Gönder'),
                    value: sendPush,
                    onChanged: (v) => setSt(() => sendPush = v),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
            SalyaButton(
              label: 'Kaydet',
              onPressed: () async {
                try {
                  final hrs = int.tryParse(expHoursCtrl.text.trim());
                  final expiresAt = (hrs != null && hrs > 0)
                      ? DateTime.now().toUtc().add(Duration(hours: hrs)).toIso8601String()
                      : null;
                  if (existing == null) {
                    await widget.api.post('/api/v1/idare/announcements', {
                      'title': tCtrl.text.trim(),
                      'body': bCtrl.text.trim(),
                      'priority': priority,
                      'isPinned': isPinned,
                      'sendPush': sendPush,
                      if (expiresAt != null) 'expiresAt': expiresAt,
                    });
                  } else {
                    await widget.api.patch('/api/v1/idare/announcements/${existing['id']}', {
                      'title': tCtrl.text.trim(),
                      'body': bCtrl.text.trim(),
                      'priority': priority,
                      'isPinned': isPinned,
                      if (expiresAt != null) 'expiresAt': expiresAt,
                    });
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                } catch (e) {
                  if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('$e')));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openPollDialog() async {
    final qCtrl = TextEditingController();
    final oCtrl = TextEditingController();
    final hCtrl = TextEditingController(text: '24');
    bool sendPush = true;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: const Text('Yeni Yurt Anketi'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: qCtrl, decoration: const InputDecoration(labelText: 'Anket Sorusu')),
                const SizedBox(height: 8),
                TextField(
                  controller: oCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: 'Şıklar (Her satıra 1 seçenek, en az 2)'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: hCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Bitiş Süresi (Saat, opsiyonel)'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Anlık Bildirim Gönder'),
                  value: sendPush,
                  onChanged: (v) => setSt(() => sendPush = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
            SalyaButton(
              label: 'Yayınla',
              onPressed: () async {
                try {
                  final opts = oCtrl.text
                      .split(RegExp(r'[\n,]'))
                      .map((e) => e.trim())
                      .where((e) => e.isNotEmpty)
                      .toList();
                  if (opts.length < 2) {
                    ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('En az 2 seçenek girin.')));
                    return;
                  }
                  final hrs = int.tryParse(hCtrl.text.trim());
                  await widget.api.post('/api/v1/idare/polls', {
                    'question': qCtrl.text.trim(),
                    'options': opts,
                    if (hrs != null && hrs > 0) 'durationHours': hrs,
                    'sendPush': sendPush,
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                } catch (e) {
                  if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('$e')));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openShuttleDialog({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(text: existing?['routeName']?.toString() ?? '');
    final dirCtrl = TextEditingController(text: existing?['direction']?.toString() ?? '');
    final existingTrips = ((existing?['schedule'] as Map<String, dynamic>?)?[_shuttleDay] as List?)
            ?.map((e) => (e is Map ? e['time'] : e).toString())
            .join(', ') ??
        ((existing?['times'] as List?)?.join(', ') ?? '');
    final timesCtrl = TextEditingController(text: existingTrips);
    final noteCtrl = TextEditingController(text: existing?['note']?.toString() ?? '');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Yeni Otobüs / Ring Hattı' : 'Saatleri Düzenle ($_shuttleDay)'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Hat Adı (örn: KYK → Kampüs)')),
              const SizedBox(height: 8),
              TextField(controller: dirCtrl, decoration: const InputDecoration(labelText: 'Yön / Kalkış Noktası')),
              const SizedBox(height: 8),
              TextField(controller: timesCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Saatler (virgülle: 07:30, 08:00)')),
              const SizedBox(height: 8),
              TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Not (opsiyonel)')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          SalyaButton(
            label: 'Kaydet',
            onPressed: () async {
              try {
                if (existing == null) {
                  await widget.api.post('/api/v1/idare/shuttle', {
                    'routeName': nameCtrl.text.trim(),
                    'direction': dirCtrl.text.trim(),
                    'times': timesCtrl.text.trim(),
                    'note': noteCtrl.text.trim(),
                  });
                } else {
                  await widget.api.patch('/api/v1/idare/shuttle/${existing['id']}', {
                    'routeName': nameCtrl.text.trim(),
                    'direction': dirCtrl.text.trim(),
                    'dayType': _shuttleDay,
                    'times': timesCtrl.text.trim(),
                    'note': noteCtrl.text.trim(),
                  });
                }
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('$e')));
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _openShuttleGenerateDialog(Map<String, dynamic> route) async {
    final startCtrl = TextEditingController(text: '07:30');
    final endCtrl = TextEditingController(text: '23:00');
    final intCtrl = TextEditingController(text: '30');
    final noteCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Toplu Periyot (${route['routeName']})'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Gün Tipi: $_shuttleDay', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              TextField(controller: startCtrl, decoration: const InputDecoration(labelText: 'Başlangıç (HH:MM)')),
              const SizedBox(height: 8),
              TextField(controller: endCtrl, decoration: const InputDecoration(labelText: 'Bitiş (HH:MM)')),
              const SizedBox(height: 8),
              TextField(controller: intCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Aralık (Dakika)')),
              const SizedBox(height: 8),
              TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Not (opsiyonel)')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          SalyaButton(
            label: 'Üret & Yayınla',
            onPressed: () async {
              try {
                await widget.api.post('/api/v1/idare/shuttle/${route['id']}/generate', {
                  'dayType': _shuttleDay,
                  'startTime': startCtrl.text.trim(),
                  'endTime': endCtrl.text.trim(),
                  'intervalMin': int.tryParse(intCtrl.text.trim()) ?? 30,
                  'note': noteCtrl.text.trim(),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('$e')));
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _notifyAllDialog() async {
    final tCtrl = TextEditingController();
    final bCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Acil / Toplu Bildirim'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: tCtrl, decoration: const InputDecoration(labelText: 'Başlık')),
            const SizedBox(height: 8),
            TextField(controller: bCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Mesaj')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          SalyaButton(
            label: 'Tüm Öğrencilere Gönder',
            onPressed: () async {
              try {
                final r = await widget.api.post('/api/v1/idare/notify-all', {'title': tCtrl.text.trim(), 'body': bCtrl.text.trim()});
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gönderildi: ${r['sentCount'] ?? 0} öğrenci')));
              } catch (e) {
                if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('$e')));
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _openCreateDialog() async {
    if (widget.moduleId == 'announcements') return _openAnnouncementDialog();
    if (widget.moduleId == 'polls') return _openPollDialog();
    if (widget.moduleId == 'shuttle') return _openShuttleDialog();
    if (widget.moduleId == 'menu') {
      final c1 = TextEditingController(text: ((_data['breakfast'] as List?) ?? []).join(', '));
      final c2 = TextEditingController(text: ((_data['dinner'] as List?) ?? []).join(', '));
      final c3 = TextEditingController(text: _data['breakfastKcal']?.toString() ?? '');
      final c4 = TextEditingController(text: _data['dinnerKcal']?.toString() ?? '');
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Günün Menüsünü Güncelle'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: c1, maxLines: 3, decoration: const InputDecoration(labelText: 'Kahvaltı (virgülle)')),
                const SizedBox(height: 8),
                TextField(controller: c3, decoration: const InputDecoration(labelText: 'Kahvaltı Kalori')),
                const SizedBox(height: 8),
                TextField(controller: c2, maxLines: 3, decoration: const InputDecoration(labelText: 'Akşam Yemeği (virgülle)')),
                const SizedBox(height: 8),
                TextField(controller: c4, decoration: const InputDecoration(labelText: 'Akşam Kalori')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
            SalyaButton(
              label: 'Kaydet',
              onPressed: () async {
                try {
                  await widget.api.post('/api/v1/idare/menu', {
                    'breakfast': c1.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
                    'dinner': c2.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
                    'breakfastKcal': c3.text.trim(),
                    'dinnerKcal': c4.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                } catch (e) {
                  if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('$e')));
                }
              },
            ),
          ],
        ),
      );
    }
  }

  Future<void> _respondItemDialog(Map<String, dynamic> it) async {
    final noteCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Yanıtla / Çözüldü İşaretle'),
        content: TextField(controller: noteCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'İdare Yanıtı')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          SalyaButton(
            label: 'Kaydet',
            onPressed: () async {
              try {
                if (widget.moduleId == 'tickets') {
                  await widget.api.patch('/api/v1/idare/tickets/${it['id']}', {'status': 'RESOLVED', 'adminNote': noteCtrl.text.trim()});
                } else if (widget.moduleId == 'feedback') {
                  await widget.api.patch('/api/v1/idare/feedback/${it['id']}', {'status': 'REPLIED', 'adminReply': noteCtrl.text.trim()});
                }
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('$e')));
              }
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (['menu', 'announcements', 'polls', 'shuttle'].contains(widget.moduleId))
            IconButton(
              icon: const Icon(Icons.add_circle_outline),
              tooltip: 'Yeni Ekle / Güncelle',
              onPressed: _openCreateDialog,
            ),
          if (widget.moduleId != 'notify') IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: EdgeInsets.fromLTRB(14, 14, 14, 24 + bottomPad),
                children: [
                  if (widget.moduleId == 'notify') ...[
                    const SalyaCard(
                      child: Text('Bu bölümden tüm aktif öğrencilere acil durum veya resmi duyuru bildirimi gönderebilirsin.'),
                    ),
                    const SizedBox(height: 12),
                    SalyaButton(label: 'Yeni Toplu Bildirim Gönder', icon: Icons.send, onPressed: _notifyAllDialog),
                  ] else if (widget.moduleId == 'users') ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _userSearchCtrl,
                            decoration: const InputDecoration(hintText: 'Ad, @kullanıcı, telefon, oda ara...', prefixIcon: Icon(Icons.search)),
                            onSubmitted: (_) => _load(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(onPressed: _load, icon: const Icon(Icons.search)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: [
                        ChoiceChip(label: const Text('Tümü'), selected: _userStatusFilter.isEmpty, onSelected: (_) { setState(() => _userStatusFilter = ''); _load(); }),
                        ChoiceChip(label: const Text('Aktif'), selected: _userStatusFilter == 'ACTIVE', onSelected: (_) { setState(() => _userStatusFilter = 'ACTIVE'); _load(); }),
                        ChoiceChip(label: const Text('Yasaklı'), selected: _userStatusFilter == 'BANNED', onSelected: (_) { setState(() => _userStatusFilter = 'BANNED'); _load(); }),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text('Toplam ${_data['total'] ?? _items.length} üye (${_data['activeCount'] ?? 0} aktif)', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65))),
                    const SizedBox(height: 8),
                    ..._items.map((raw) {
                      final u = raw as Map<String, dynamic>;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SalyaCard(
                          onTap: () => _showUserDetailSheet('${u['id']}'),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('${u['display_name'] ?? u['username']} (@${u['username']})', style: const TextStyle(fontWeight: FontWeight.w800)),
                                    Text('${u['phone'] ?? 'Tel yok'} · ${u['email'] ?? 'E-posta yok'}', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.7))),
                                    Text('Oda: ${u['block_room'] ?? '—'} · Gönderi: ${u['post_count'] ?? 0} · Çamaşır: ${u['laundry_count'] ?? 0}', style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6))),
                                  ],
                                ),
                              ),
                              SalyaBadge('${u['status'] ?? 'ACTIVE'}'),
                            ],
                          ),
                        ),
                      );
                    }),
                  ] else if (widget.moduleId == 'weekly_report') ...[
                Builder(builder: (ctx) {
                  final menu = (_data['menu'] as Map?) ?? {};
                  final tickets = (_data['tickets'] as Map?) ?? {};
                  final lnd = (_data['laundry'] as Map?) ?? {};
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SalyaCard(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Haftalık Yurt Özeti (Son 7 Gün)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                            const SizedBox(height: 10),
                            Text('Menü Memnuniyeti: ${menu['avgRating'] ?? 0} / 5 (${menu['ratingCount'] ?? 0} oy · ${menu['commentCount'] ?? 0} yorum)', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 6),
                            Text('Arıza & Talepler: ${tickets['OPEN'] ?? 0} Açık · ${tickets['IN_PROGRESS'] ?? 0} İşlemde · ${tickets['RESOLVED'] ?? 0} Çözüldü', style: const TextStyle(fontSize: 13.5)),
                            const SizedBox(height: 6),
                            Text('Çamaşırhane: ${lnd['totalBookings'] ?? 0} Randevu · ${lnd['noShows'] ?? 0} Gelmedi · ${lnd['abuseLogs'] ?? 0} Usulsüzlük', style: const TextStyle(fontSize: 13.5)),
                            const SizedBox(height: 6),
                            Text('Aktif Anket: ${_data['activePolls'] ?? 0} · Aktif Öğrenci: ${_data['totalStudents'] ?? 0}', style: const TextStyle(fontSize: 13.5)),
                            const SizedBox(height: 14),
                            SalyaButton(
                              label: 'PDF Olarak İndir / Yazdır',
                              icon: Icons.picture_as_pdf_outlined,
                              onPressed: () async {
                                try {
                                  await exportIdareWeeklyReportPdf(
                                    api: widget.api,
                                    report: Map<String, dynamic>.from(_data),
                                  );
                                } catch (e) {
                                  if (ctx.mounted) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      SnackBar(content: Text('PDF oluşturulamadı: $e')),
                                    );
                                  }
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                }),
              ] else if (widget.moduleId == 'abuse_logs') ...[
                ...((_data['items'] as List?) ?? []).map((raw) {
                  final x = raw as Map<String, dynamic>;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SalyaCard(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${x['display_name'] ?? x['username'] ?? 'Öğrenci'} · Oda ${x['block_room'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                          const SizedBox(height: 3),
                          Text('${x['reason'] ?? ''}', style: const TextStyle(fontSize: 13)),
                          const SizedBox(height: 3),
                          Text('Kayıt: ${x['staff_name'] ?? 'Sistem'} · ${(x['created_at'] as String? ?? '').replaceFirst('T', ' ')}', style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6))),
                        ],
                      ),
                    ),
                  );
                }),
              ] else if (widget.moduleId == 'announcements') ...[
                    ..._items.map((raw) {
                      final a = raw as Map<String, dynamic>;
                      final pinned = a['is_pinned'] == 1;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: SalyaCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: Text('${a['title']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                                  if (pinned) const SalyaBadge('SABİT', inverted: true),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text('${a['body']}'),
                              const SizedBox(height: 6),
                              Text('Okunma: ${a['read_count'] ?? 0}', style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6))),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                children: [
                                  OutlinedButton(
                                    onPressed: () async {
                                      await widget.api.patch('/api/v1/idare/announcements/${a['id']}', {'isPinned': !pinned});
                                      _load();
                                    },
                                    child: Text(pinned ? 'Sabitlemeyi Kaldır' : 'Sabitle'),
                                  ),
                                  OutlinedButton(onPressed: () => _openAnnouncementDialog(existing: a), child: const Text('Düzenle')),
                                  TextButton(
                                    onPressed: () async {
                                      await widget.api.delete('/api/v1/idare/announcements/${a['id']}');
                                      _load();
                                    },
                                    child: Text('Sil', style: TextStyle(color: cs.error)),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ] else if (widget.moduleId == 'polls') ...[
                    ..._items.map((raw) {
                      final p = raw as Map<String, dynamic>;
                      final opts = (p['options'] as List?) ?? [];
                      final isActive = p['isActive'] == true;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: SalyaCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: Text('${p['question']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                                  SalyaBadge(isActive ? 'AKTİF' : 'KAPALI'),
                                ],
                              ),
                              Text('Toplam Oy: ${p['totalVotes'] ?? 0}', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65))),
                              const SizedBox(height: 8),
                              ...opts.map((o) {
                                final om = o as Map<String, dynamic>;
                                final pct = (om['percent'] as num?)?.toInt() ?? 0;
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(child: Text('${om['text']}')),
                                          Text('${om['votes']} oy (%$pct)', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      LinearProgressIndicator(value: pct / 100.0, minHeight: 6),
                                    ],
                                  ),
                                );
                              }),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  OutlinedButton(
                                    onPressed: () async {
                                      await widget.api.patch('/api/v1/idare/polls/${p['id']}', {'isActive': !isActive});
                                      _load();
                                    },
                                    child: Text(isActive ? 'Kapat' : 'Tekrar Aç'),
                                  ),
                                  const SizedBox(width: 8),
                                  TextButton(
                                    onPressed: () async {
                                      await widget.api.delete('/api/v1/idare/polls/${p['id']}');
                                      _load();
                                    },
                                    child: Text('Sil', style: TextStyle(color: cs.error)),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ] else if (widget.moduleId == 'shuttle') ...[
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(label: const Text('Hafta İçi'), selected: _shuttleDay == 'WEEKDAY', onSelected: (_) => setState(() => _shuttleDay = 'WEEKDAY')),
                        ChoiceChip(label: const Text('Cumartesi'), selected: _shuttleDay == 'SATURDAY', onSelected: (_) => setState(() => _shuttleDay = 'SATURDAY')),
                        ChoiceChip(label: const Text('Pazar'), selected: _shuttleDay == 'SUNDAY', onSelected: (_) => setState(() => _shuttleDay = 'SUNDAY')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ..._items.map((raw) {
                      final r = raw as Map<String, dynamic>;
                      final trips = ((r['schedule'] as Map<String, dynamic>?)?[_shuttleDay] as List?) ?? [];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: SalyaCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${r['routeName']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                              if ((r['direction'] ?? '').toString().isNotEmpty)
                                Text('${r['direction']}', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65))),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: trips.isEmpty
                                    ? [const Text('Bu gün için sefer yok.')]
                                    : trips.map((t) => SalyaBadge('${(t is Map ? t['time'] : t)}')).toList(),
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                children: [
                                  OutlinedButton(onPressed: () => _openShuttleDialog(existing: r), child: const Text('Saatleri Düzenle')),
                                  OutlinedButton(onPressed: () => _openShuttleGenerateDialog(r), child: const Text('Toplu Periyot')),
                                  TextButton(
                                    onPressed: () async {
                                      await widget.api.delete('/api/v1/idare/shuttle/${r['id']}');
                                      _load();
                                    },
                                    child: Text('Sil', style: TextStyle(color: cs.error)),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ] else if (widget.moduleId == 'menu') ...[
                    ...((_data['items'] as List?) ?? []).map((raw) {
                      final m = raw as Map<String, dynamic>;
                      final bf = (m['breakfast'] as List?) ?? [];
                      final dn = (m['dinner'] as List?) ?? [];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: SalyaCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: Text('${m['menuDate'] ?? m['menu_date'] ?? 'Menü'}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
                                  if (m['source'] != null) SalyaBadge('${m['source']}'),
                                ],
                              ),
                              const SizedBox(height: 8),
                              const Text('Kahvaltı', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                              Text(bf.isEmpty ? 'Girilmedi' : bf.map((x) => '• $x').join('\n'), style: const TextStyle(fontSize: 13)),
                              const SizedBox(height: 8),
                              const Text('Akşam Yemeği', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                              Text(dn.isEmpty ? 'Girilmedi' : dn.map((x) => '• $x').join('\n'), style: const TextStyle(fontSize: 13)),
                            ],
                          ),
                        ),
                      );
                    }),
                  ] else if (widget.moduleId == 'laundry') ...[
                    Builder(builder: (_) {
                      final machines = (_data['machines'] as List?) ?? [];
                      final activeCount = machines.where((m) => m is Map && m['is_out_of_order'] != 1).length;
                      final outCount = machines.where((m) => m is Map && m['is_out_of_order'] == 1).length;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SalyaCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Çamaşırhane Günlük Özeti', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                                const SizedBox(height: 8),
                                Text('Bugünkü Randevu: ${_data['todayTotal'] ?? 0}'),
                                Text('Tamamlanan: ${_data['todayCompleted'] ?? 0}'),
                                Text('Gelmedi (No-Show): ${_data['todayNoShow'] ?? 0}'),
                                Text('Aktif Makine: $activeCount · Arızalı: $outCount'),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          ...machines.map((raw) {
                            final m = raw as Map<String, dynamic>;
                            final ooo = m['is_out_of_order'] == 1;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: SalyaCard(
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('${m['label'] ?? m['name'] ?? m['id']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                          Text('${m['kind'] == 'DRYER' ? 'Kurutma' : 'Yıkama'} · ${m['status'] ?? '-'}', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.7))),
                                        ],
                                      ),
                                    ),
                                    SalyaBadge(ooo ? 'ARIZALI' : 'AKTİF'),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ],
                      );
                    }),
                  ] else if (widget.moduleId == 'stats') ...[
                    ..._data.entries.map((e) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: SalyaCard(
                            child: Row(
                              children: [
                                Expanded(child: Text(e.key, style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurface.withValues(alpha: 0.75)))),
                                Flexible(child: Text('${e.value}', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800))),
                              ],
                            ),
                          ),
                        )),
                  ] else if (_items.isEmpty) ...[
                    const SalyaEmptyState(icon: Icons.inbox_outlined, title: 'Kayıt bulunamadı', subtitle: 'Bu modülde henüz veri yok.'),
                  ] else ...[
                    ..._items.map((raw) {
                      final it = raw as Map<String, dynamic>;
                      final title = it['title'] ?? it['subject'] ?? it['item_type'] ?? it['menu_date'] ?? 'Kayıt';
                      final sub = it['body'] ?? it['description'] ?? 'Puan: ${it['avg_rating'] ?? '-'} (${it['vote_count'] ?? 0} oy)';
                      final canRespond = widget.moduleId == 'tickets' || widget.moduleId == 'feedback';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: SalyaCard(
                          onTap: canRespond ? () => _respondItemDialog(it) : null,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: Text('$title', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
                                  if (it['status'] != null) SalyaBadge('${it['status']}'),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text('$sub', style: TextStyle(fontSize: 13, color: cs.onSurface.withValues(alpha: 0.75))),
                              if (canRespond) ...[
                                const SizedBox(height: 6),
                                Text('Yanıtlamak için dokunun', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: cs.onSurface.withValues(alpha: 0.6))),
                              ],
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              ),
      ),
    );
  }
}
