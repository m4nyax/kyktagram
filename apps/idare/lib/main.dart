import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SalyaPushService.init(appName: 'idare');
  final api = SalyaApiClient();
  await api.init();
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
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KYK İdare Yönetim',
      debugShowCheckedModeBanner: false,
      themeMode: _mode,
      theme: SalyaTheme.light(),
      darkTheme: SalyaTheme.dark(),
      home: _loggedIn
          ? IdareHomeMenu(
              api: widget.api,
              themeMode: _mode,
              onToggleTheme: () => setState(() => _mode = _mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark),
              onLogout: () async {
                await widget.api.clearSession();
                if (mounted) setState(() => _loggedIn = false);
              },
            )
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
      await widget.api.saveSession(res['accessToken'] as String, res['user'] as Map<String, dynamic>);
      widget.onLoggedIn();
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(Icons.apartment_outlined, size: 56, color: cs.onSurface),
                const SizedBox(height: 12),
                Text('KYK İdare Yönetim', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: cs.onSurface)),
                const SizedBox(height: 4),
                Text('Ahmet Bican Erkek KYK · Salyasümükoğulları Studio', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurface.withOpacity(0.65))),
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

class IdareHomeMenu extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = <Map<String, dynamic>>[
      {'icon': Icons.analytics_outlined, 'title': 'Anonim İstatistikler', 'sub': 'Öğrenci, arıza ve kullanım özetleri', 'id': 'stats'},
      {'icon': Icons.restaurant_menu_outlined, 'title': 'Günlük Yemek Menüsü', 'sub': 'Kahvaltı/akşam yemeği düzenleme', 'id': 'menu'},
      {'icon': Icons.star_outline, 'title': 'Memnuniyet & Puan Raporu', 'sub': 'Anonim yemekhane yıldız ortalamaları', 'id': 'ratings'},
      {'icon': Icons.campaign_outlined, 'title': 'Resmi Yurt Duyuruları', 'sub': 'Duyuru yayınlama ve okundu sayıları', 'id': 'announcements'},
      {'icon': Icons.build_outlined, 'title': 'Arıza Bildirimleri', 'sub': 'Oda arıza durum güncelleme', 'id': 'tickets'},
      {'icon': Icons.inbox_outlined, 'title': 'Talep / Öneri Kutusu', 'sub': 'Öğrenci taleplerine resmi yanıt', 'id': 'feedback'},
      {'icon': Icons.local_laundry_service_outlined, 'title': 'Çamaşırhane Rapor', 'sub': 'Genel doluluk ve makine durumu (salt izleme)', 'id': 'laundry'},
      {'icon': Icons.checkroom_outlined, 'title': 'Unutulan Eşya Takibi', 'sub': 'Açık ve teslim edilen kayıtlar', 'id': 'lost'},
      {'icon': Icons.poll_outlined, 'title': 'Yurt Anketleri', 'sub': 'Resmi anket oluşturma ve sonuçlar', 'id': 'polls'},
      {'icon': Icons.directions_bus_outlined, 'title': 'Dolmuş / Kampüs Ring', 'sub': 'Sefer saatlerini yönetme', 'id': 'shuttle'},
      {'icon': Icons.notifications_active_outlined, 'title': 'Acil / Toplu Bildirim', 'sub': 'Tüm öğrencilere anında bildirim', 'id': 'notify'},
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Yurt İdaresi'),
        actions: [
          IconButton(icon: Icon(themeMode == ThemeMode.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined), onPressed: onToggleTheme),
          IconButton(icon: const Icon(Icons.logout), onPressed: onLogout),
        ],
      ),
      body: ListView.separated(
        padding: const EdgeInsets.all(14),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final it = items[i];
          return SalyaCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => IdareModuleScreen(api: api, moduleId: it['id'] as String, title: it['title'] as String),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: cs.onSurface.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cs.onSurface.withOpacity(0.16)),
                  ),
                  child: Icon(it['icon'] as IconData, color: cs.onSurface),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(it['title'] as String, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: cs.onSurface)),
                      Text(it['sub'] as String, style: TextStyle(fontSize: 12, color: cs.onSurface.withOpacity(0.65))),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: cs.onSurface.withOpacity(0.6)),
              ],
            ),
          );
        },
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

  @override
  void initState() {
    super.initState();
    _load();
    _realtime = SalyaRealtimeClient(widget.api)..connect();
    _realtime!.events.listen((ev) {
      if (ev['type'] == 'V3_UPDATED' && mounted) _load();
    });
  }

  @override
  void dispose() {
    _realtime?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      String path;
      switch (widget.moduleId) {
        case 'stats': path = '/api/v1/idare/stats'; break;
        case 'menu': path = '/api/v1/idare/menu'; break;
        case 'ratings': path = '/api/v1/idare/menu/ratings'; break;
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
        final res = await widget.api.get(path);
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (widget.moduleId != 'notify') IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                if (widget.moduleId == 'notify') ...[
                  const SalyaCard(
                    child: Text(
                      'Bu bölümden tüm aktif öğrencilere acil durum veya resmi duyuru bildirimi gönderebilirsin.',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SalyaButton(label: 'Yeni Toplu Bildirim Gönder', icon: Icons.send_outlined, onPressed: _notifyAllDialog),
                ] else if (widget.moduleId == 'stats') ...[
                  for (final entry in {
                    'Toplam Aktif Öğrenci': _data['totalStudents'],
                    'Bugünkü Gönderi': _data['todayPosts'],
                    'Açık Arıza Bildirimi': _data['openTickets'],
                    'Yanıt Bekleyen Talep': _data['pendingFeedback'],
                    'Aktif Duyuru': _data['activeAnnouncements'],
                    'Açık Unutulan Eşya': _data['openLostItems'],
                    'Bugünkü Çamaşır Randevusu': _data['todayLaundryBookings'],
                  }.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SalyaCard(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(entry.key, style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text('${entry.value ?? 0}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                          ],
                        ),
                      ),
                    ),
                ] else if (widget.moduleId == 'laundry') ...[
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Tarih: ${_data['date'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 6),
                        Text('Toplam: ${_data['todayTotal'] ?? 0} · Tamamlanan: ${_data['todayCompleted'] ?? 0} · Gelmedi: ${_data['todayNoShow'] ?? 0}'),
                      ],
                    ),
                  ),
                ] else if (_items.isEmpty && widget.moduleId != 'menu') ...[
                  const SalyaEmptyState(icon: Icons.inbox_outlined, title: 'Kayıt yok', subtitle: 'Bu modülde henüz veri bulunmuyor.'),
                ] else if (widget.moduleId == 'menu') ...[
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Tarih: ${_data['menuDate'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        Text('Kahvaltı: ${((_data['breakfast'] as List?) ?? []).join(', ')}'),
                        const SizedBox(height: 6),
                        Text('Akşam: ${((_data['dinner'] as List?) ?? []).join(', ')}'),
                      ],
                    ),
                  ),
                ] else ...[
                  ..._items.map((raw) {
                    final it = raw as Map<String, dynamic>;
                    final headline = '${it['title'] ?? it['subject'] ?? it['question'] ?? it['routeName'] ?? it['menu_date'] ?? it['item_type'] ?? 'Kayıt'}';
                    final detail = '${it['body'] ?? it['description'] ?? it['direction'] ?? (it['avg_rating'] != null ? 'Ortalama: ★ ${it['avg_rating']} (${it['vote_count']} oy)' : '')}';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(headline, style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurface)),
                            if (detail.trim().isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(detail, style: TextStyle(fontSize: 12, color: cs.onSurface.withOpacity(0.75))),
                            ],
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ],
            ),
    );
  }
}
