import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'services/update_dialog.dart';
import 'qr_checkin_tab.dart';
import 'floor_channels_screen.dart';
import 'role_modules_tab.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SalyaPushService.init(appName: 'personelpanel');
  final api = SalyaApiClient();
  await api.init();
  runApp(CamasirhaneApp(api: api));
}

class CamasirhaneApp extends StatefulWidget {
  final SalyaApiClient api;
  const CamasirhaneApp({super.key, required this.api});

  @override
  State<CamasirhaneApp> createState() => _CamasirhaneAppState();
}

class _CamasirhaneAppState extends State<CamasirhaneApp> {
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
      title: 'PersonelPanel',
      debugShowCheckedModeBanner: false,
      themeMode: _mode,
      theme: SalyaTheme.light(),
      darkTheme: SalyaTheme.dark(),
      home: _loggedIn
          ? StaffHomeScreen(
              api: widget.api,
              themeMode: _mode,
              onToggleTheme: () => setState(() => _mode = _mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark),
              onLogout: () async {
                await widget.api.clearSession();
                if (mounted) setState(() => _loggedIn = false);
              },
            )
          : StaffLoginScreen(
              api: widget.api,
              onLoggedIn: () => setState(() => _loggedIn = true),
            ),
    );
  }
}

class StaffLoginScreen extends StatefulWidget {
  final SalyaApiClient api;
  final VoidCallback onLoggedIn;
  const StaffLoginScreen({super.key, required this.api, required this.onLoggedIn});

  @override
  State<StaffLoginScreen> createState() => _StaffLoginScreenState();
}

class _StaffLoginScreenState extends State<StaffLoginScreen> {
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
      final res = await widget.api.post('/api/v1/personel/auth/login', {
        'username': _userCtrl.text.trim(),
        'password': _passCtrl.text,
      });
      final token = (res['accessToken'] ?? res['token']) as String?;
      final personel = (res['personel'] as Map<String, dynamic>?) ?? (res['staff'] as Map<String, dynamic>?) ?? {'username': _userCtrl.text.trim(), 'roleCategory': 'UNKNOWN'};
      final staff = {...personel, 'role': personel['role'] ?? 'STAFF'};
      if (token == null || token.isEmpty) throw Exception('Giriş anahtarı alınamadı.');
      await widget.api.saveSession(token, staff, refreshToken: res['refreshToken'] as String?);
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
                Icon(Icons.badge_outlined, size: 56, color: cs.onSurface),
                const SizedBox(height: 12),
                Text('PersonelPanel', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: cs.onSurface)),
                const SizedBox(height: 4),
                Text('Sayın Studio · Yurt Personel Sistemi', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65))),
                const SizedBox(height: 24),
                TextField(controller: _userCtrl, decoration: const InputDecoration(labelText: 'Görevli Kullanıcı Adı')),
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

class StaffHomeScreen extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode themeMode;
  final VoidCallback onToggleTheme;
  final VoidCallback onLogout;
  const StaffHomeScreen({
    super.key,
    required this.api,
    required this.themeMode,
    required this.onToggleTheme,
    required this.onLogout,
  });

  @override
  State<StaffHomeScreen> createState() => _StaffHomeScreenState();
}

class _StaffHomeScreenState extends State<StaffHomeScreen> with TickerProviderStateMixin {
  late TabController _tab;
  SalyaRealtimeClient? _realtime;
  bool _loading = true;
  bool _onDuty = false;
  int _selectedDay = -1;
  List<dynamic> _bookings = [];
  List<dynamic> _machines = [];
  List<dynamic> _periods = [];
  List<dynamic> _lostItems = [];

  static const _days = [
    {'v': -1, 'l': 'Varsayılan'},
    {'v': 1, 'l': 'Pzt'},
    {'v': 2, 'l': 'Sal'},
    {'v': 3, 'l': 'Çar'},
    {'v': 4, 'l': 'Per'},
    {'v': 5, 'l': 'Cum'},
    {'v': 6, 'l': 'Cmt'},
    {'v': 0, 'l': 'Paz'},
  ];

  String? _superAdminModule;

  String get _rawRoleCategory {
    final u = widget.api.currentUser ?? {};
    final role = (u['role'] ?? '').toString().toUpperCase();
    if (role == 'SUPER_ADMIN' || role == 'MODERATOR') return 'SUPER_ADMIN';
    final cat = (u['roleCategory'] ?? '').toString().toUpperCase();
    if (cat.isNotEmpty) return cat;
    final sr = (u['staffRole'] ?? u['staff_role'] ?? '').toString().toUpperCase();
    if (sr == 'LAUNDRY_STAFF' || sr == 'LAUNDRY') return 'LAUNDRY';
    if (sr == 'FLOOR_REP') return 'FLOOR_REP';
    if (sr == 'TECHNICAL_STAFF' || sr == 'TECH_STAFF') return 'TECHNICAL';
    if (sr == 'KITCHEN_STAFF') return 'KITCHEN';
    if (sr == 'DORM_OFFICER' || sr == 'DORM_ADMIN') return 'DORM_OFFICER';
    return 'UNKNOWN';
  }

  bool get _isSuperAdmin => _rawRoleCategory == 'SUPER_ADMIN';

  String get _roleCategory {
    if (_isSuperAdmin) return _superAdminModule ?? 'SUPER_ADMIN_SELECTOR';
    return _rawRoleCategory;
  }

  bool get _isReadOnlyLaundry => _roleCategory == 'DORM_OFFICER' && !_isSuperAdmin;

  String get _roleHeaderTitle {
    switch (_roleCategory) {
      case 'SUPER_ADMIN_SELECTOR': return 'PersonelPanel · Modül Seçimi';
      case 'DORM_OFFICER': return _isSuperAdmin ? 'Süper Admin · İdare' : 'PersonelPanel · İdare';
      case 'FLOOR_REP': return _isSuperAdmin ? 'Süper Admin · Kat Sorumlusu' : 'Kat Sorumlusu';
      case 'TECHNICAL': return _isSuperAdmin ? 'Süper Admin · Teknik Bakım' : 'Teknik Bakım';
      case 'KITCHEN': return _isSuperAdmin ? 'Süper Admin · Yemekhane' : 'Yemekhane';
      case 'LAUNDRY': return _isSuperAdmin ? 'Süper Admin · Çamaşırhane' : 'Çamaşırhane';
      default: return 'PersonelPanel';
    }
  }

  List<String> _tabsForRole() {
    switch (_roleCategory) {
      case 'LAUNDRY':
        return ['QR', 'TAKVIM', 'MAKINELER', 'PERIYOTLAR', 'UNUTULAN'];
      case 'FLOOR_REP':
        return ['KAT_KANALLARI', 'KARGO', 'ARIZA'];
      case 'TECHNICAL':
        return ['ARIZA'];
      case 'KITCHEN':
        return ['YEMEKHANE'];
      case 'DORM_OFFICER':
        return ['TAKVIM', 'MAKINELER', 'KARGO', 'UNUTULAN', 'ARIZA', 'YEMEKHANE', 'KAT_KANALLARI'];
      default:
        return [];
    }
  }

  void _selectSuperAdminModule(String? moduleKey) {
    final oldTab = _tab;
    final nextModule = moduleKey;
    final nextTabs = (() {
      switch (nextModule ?? 'SUPER_ADMIN_SELECTOR') {
        case 'LAUNDRY': return ['QR', 'TAKVIM', 'MAKINELER', 'PERIYOTLAR', 'UNUTULAN'];
        case 'FLOOR_REP': return ['KAT_KANALLARI', 'KARGO', 'ARIZA'];
        case 'TECHNICAL': return ['ARIZA'];
        case 'KITCHEN': return ['YEMEKHANE'];
        case 'DORM_OFFICER': return ['TAKVIM', 'MAKINELER', 'KARGO', 'UNUTULAN', 'ARIZA', 'YEMEKHANE', 'KAT_KANALLARI'];
        default: return <String>[];
      }
    })();
    final nextTab = TabController(length: nextTabs.isEmpty ? 1 : nextTabs.length, vsync: this);
    setState(() {
      _superAdminModule = nextModule;
      _tab = nextTab;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => oldTab.dispose());
    if (moduleKey == 'LAUNDRY' || moduleKey == 'DORM_OFFICER') {
      _load();
    }
  }

  Tab _buildTabItem(String key) {
    switch (key) {
      case 'QR': return const Tab(icon: Icon(Icons.qr_code_scanner, size: 18), text: 'QR Onay');
      case 'TAKVIM': return const Tab(icon: Icon(Icons.calendar_today_outlined, size: 18), text: 'Takvim');
      case 'MAKINELER': return const Tab(icon: Icon(Icons.local_laundry_service_outlined, size: 18), text: 'Makineler');
      case 'PERIYOTLAR': return const Tab(icon: Icon(Icons.schedule_outlined, size: 18), text: 'Periyotlar');
      case 'UNUTULAN': return const Tab(icon: Icon(Icons.checkroom_outlined, size: 18), text: 'Unutulan');
      case 'KARGO': return const Tab(icon: Icon(Icons.inventory_2_outlined, size: 18), text: 'Kargo');
      case 'ARIZA': return const Tab(icon: Icon(Icons.build_outlined, size: 18), text: 'Arızalar');
      case 'YEMEKHANE': return const Tab(icon: Icon(Icons.restaurant_outlined, size: 18), text: 'Yemekhane');
      case 'KAT_KANALLARI': return const Tab(icon: Icon(Icons.layers_outlined, size: 18), text: 'Kat Kanalları');
      default: return const Tab(text: 'Panel');
    }
  }

  @override
  void initState() {
    super.initState();
    final initTabs = _tabsForRole();
    _tab = TabController(length: initTabs.isEmpty ? 1 : initTabs.length, vsync: this);
    _load();
    _realtime = SalyaRealtimeClient(widget.api)..connect();
    _realtime!.events.listen((ev) {
      if (ev['type'] == 'laundry:state_changed' || (ev['type'] == 'V3_UPDATED' && ev['section'] == 'LAUNDRY') || ev['type'] == 'LAUNDRY_MACHINES_UPDATED') {
        if (mounted) _load(silent: true);
      }
    });
    SalyaPushService.syncToken(api: widget.api, appName: 'personelpanel');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showSalyaUpdateDialog(context, api: widget.api, currentVersion: kSalyaAppVersion, appKeyword: 'personelpanel', silentIfUpToDate: true);
    });
  }

  @override
  void dispose() {
    _realtime?.dispose();
    _tab.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!['LAUNDRY', 'DORM_OFFICER'].contains(_roleCategory)) {
      if (mounted && !silent) setState(() => _loading = false);
      return;
    }
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final res = await Future.wait([
        widget.api.get('/api/v1/laundry/staff/calendar'),
        widget.api.get('/api/v1/laundry/staff/machines'),
        widget.api.get('/api/v1/laundry/staff/periods', {'dayOfWeek': '$_selectedDay'}),
        widget.api.get('/api/v1/laundry/staff/lost-items'),
      ]);
      if (mounted) {
        setState(() {
          _bookings = (res[0]['bookings'] as List?) ?? [];
          _onDuty = (res[0]['staff']?['is_on_duty'] ?? res[0]['me']?['is_on_duty']) == 1;
          _machines = (res[1]['items'] as List?) ?? [];
          _periods = (res[2]['items'] as List?) ?? [];
          _lostItems = (res[3]['items'] as List?) ?? [];
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleShift() async {
    try {
      await widget.api.post('/api/v1/laundry/staff/shift', {'onDuty': !_onDuty});
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  String _nextMachineLabel(String kind) {
    int maxNo = 0;
    final numRe = RegExp(r'(\d+)\s*$');
    for (final raw in _machines) {
      final m = raw as Map<String, dynamic>;
      if ((m['kind']?.toString() ?? 'WASHER') != kind) continue;
      final mno = (m['machine_no'] as num?)?.toInt() ?? 0;
      if (mno > maxNo) maxNo = mno;
      final match = numRe.firstMatch(m['label']?.toString() ?? '');
      if (match != null) {
        final parsed = int.tryParse(match.group(1) ?? '') ?? 0;
        if (parsed > maxNo) maxNo = parsed;
      }
    }
    final nextNo = maxNo + 1;
    return kind == 'DRYER' ? 'Kurutma Makinesi $nextNo' : 'Çamaşır Makinesi $nextNo';
  }

  Future<void> _addOrEditMachineDialog({Map<String, dynamic>? existing}) async {
    String kind = existing?['kind']?.toString() ?? 'WASHER';
    bool customEdited = existing != null;
    final labelCtrl = TextEditingController(
      text: existing?['label']?.toString() ?? _nextMachineLabel(kind),
    );
    bool isOut = existing?['isOutOfOrder'] == true || existing?['is_out_of_order'] == 1;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text(existing == null ? 'Yeni Makine Ekle' : 'Makineyi Düzenle'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: kind,
                  decoration: const InputDecoration(labelText: 'Makine Türü'),
                  items: const [
                    DropdownMenuItem(value: 'WASHER', child: Text('Çamaşır Makinesi')),
                    DropdownMenuItem(value: 'DRYER', child: Text('Kurutma Makinesi')),
                  ],
                  onChanged: (v) {
                    setSt(() {
                      kind = v ?? 'WASHER';
                      if (existing == null && !customEdited) {
                        labelCtrl.text = _nextMachineLabel(kind);
                      }
                    });
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: labelCtrl,
                  onChanged: (_) => customEdited = true,
                  decoration: const InputDecoration(labelText: 'Makine Adı (Otomatik verilir, değiştirilebilir)'),
                ),
                if (existing == null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Bakımda / Arızalı Olarak Başlat'),
                    value: isOut,
                    onChanged: (v) => setSt(() => isOut = v),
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
                  if (existing == null) {
                    await widget.api.post('/api/v1/laundry/staff/machines', {
                      'kind': kind,
                      'label': labelCtrl.text.trim(),
                      'isOutOfOrder': isOut,
                    });
                  } else {
                    await widget.api.patch('/api/v1/laundry/staff/machines/${existing['id']}', {
                      'kind': kind,
                      'label': labelCtrl.text.trim(),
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

  Future<void> _toggleMachineStatus(Map<String, dynamic> m) async {
    final currentlyOut = m['isOutOfOrder'] == true || m['is_out_of_order'] == 1;
    final nextOut = !currentlyOut;
    try {
      await widget.api.patch('/api/v1/laundry/staff/machines/${m['id']}', {
        'isOutOfOrder': nextOut,
        'force': false,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(nextOut ? '${m['label']} bakıma alındı.' : '${m['label']} aktife alındı.')));
      }
      _load();
    } on SalyaApiException catch (e) {
      if (e.statusCode == 409 && mounted) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Aktif Randevu Uyarısı'),
            content: Text(e.message),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
              SalyaButton(label: 'Bakıma Al & Hakları İade Et', onPressed: () => Navigator.pop(ctx, true)),
            ],
          ),
        );
        if (ok == true) {
          final res = await widget.api.patch('/api/v1/laundry/staff/machines/${m['id']}', {
            'isOutOfOrder': nextOut,
            'force': true,
          });
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${m['label']} bakıma alındı (${res['refundedCount'] ?? 0} öğrencinin hakkı iade edildi).')));
          }
          _load();
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _deleteMachine(Map<String, dynamic> m) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Makineyi Çıkar'),
        content: Text('${m['label']} makinesini sistemden çıkarmak istediğinize emin misiniz?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          SalyaButton(label: 'Çıkar', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await widget.api.delete('/api/v1/laundry/staff/machines/${m['id']}');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${m['label']} listeden çıkarıldı.')));
      _load();
    } on SalyaApiException catch (e) {
      if (e.statusCode == 409 && mounted) {
        final forceOk = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Aktif Öğrenci Randevusu Var'),
            content: Text(e.message),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
              SalyaButton(label: 'Onayla & Hakları İade Et', onPressed: () => Navigator.pop(ctx, true)),
            ],
          ),
        );
        if (forceOk == true) {
          final res = await widget.api.delete('/api/v1/laundry/staff/machines/${m['id']}?force=true');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${m['label']} çıkarıldı (${res['refundedCount'] ?? 0} öğrencinin haftalık hakkı iade edildi).')));
          }
          _load();
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _addPeriodDialog() async {
    final labelCtrl = TextEditingController();
    final startCtrl = TextEditingController(text: '09:00');
    final endCtrl = TextEditingController(text: '10:00');
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Yeni Periyot Ekle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: labelCtrl, decoration: const InputDecoration(labelText: 'Periyot Adı')),
            const SizedBox(height: 8),
            TextField(controller: startCtrl, decoration: const InputDecoration(labelText: 'Başlangıç (HH:MM)')),
            const SizedBox(height: 8),
            TextField(controller: endCtrl, decoration: const InputDecoration(labelText: 'Bitiş (HH:MM)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          SalyaButton(
            label: 'Kaydet',
            onPressed: () async {
              try {
                await widget.api.post('/api/v1/laundry/staff/periods', {
                  'label': labelCtrl.text.trim(),
                  'startTime': startCtrl.text.trim(),
                  'endTime': endCtrl.text.trim(),
                  'dayOfWeek': _selectedDay,
                  'isActive': true,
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

  Future<void> _resetStudentQuota(String userId, String username) async {
    try {
      await widget.api.post('/api/v1/laundry/staff/quota-reset', {
        'userId': userId,
        'reason': 'Görevli mobil panelinden haftalık hak sıfırlandı',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('@$username için haftalık randevu hakkı sıfırlandı.')));
      }
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _addLostItemDialog() async {
    String? selectedMachineId = _machines.isNotEmpty ? _machines.first['id']?.toString() : null;
    final typeCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    File? pickedPhoto;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: const Text('Unutulan Eşya Bildir'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selectedMachineId,
                  decoration: const InputDecoration(labelText: 'Makine Seçin'),
                  items: _machines
                      .map((m) => DropdownMenuItem(value: '${m['id']}', child: Text('${m['label']}')))
                      .toList(),
                  onChanged: (v) => setSt(() => selectedMachineId = v),
                ),
                const SizedBox(height: 8),
                TextField(controller: typeCtrl, decoration: const InputDecoration(labelText: 'Eşya Türü (örn: Siyah Tişört)')),
                const SizedBox(height: 8),
                TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Açıklama')),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.camera_alt_outlined, size: 18),
                        label: Text(pickedPhoto == null ? 'Fotoğraf Çek' : 'Fotoğraf Değiştir'),
                        onPressed: () async {
                          final xf = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 80);
                          if (xf != null && ctx.mounted) setSt(() => pickedPhoto = File(xf.path));
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.photo_library_outlined),
                      tooltip: 'Galeriden Seç',
                      onPressed: () async {
                        final xf = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80);
                        if (xf != null && ctx.mounted) setSt(() => pickedPhoto = File(xf.path));
                      },
                    ),
                  ],
                ),
                if (pickedPhoto != null)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('Fotoğraf seçildi', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
            SalyaButton(
              label: 'Gönder',
              onPressed: () async {
                try {
                  final fields = {
                    if (selectedMachineId != null) 'machineId': selectedMachineId!,
                    'itemType': typeCtrl.text.trim(),
                    'description': descCtrl.text.trim(),
                    'targetMode': 'AUTO',
                  };
                  if (pickedPhoto != null) {
                    await widget.api.postMultipart('/api/v1/laundry/staff/lost-items', fields: fields, imageFiles: [pickedPhoto!], fileField: 'photo');
                  } else {
                    await widget.api.post('/api/v1/laundry/staff/lost-items', fields);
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

  Widget _buildSuperAdminSelector(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    const modules = [
      {'k': 'LAUNDRY', 't': 'Çamaşırhane Görevlisi', 's': 'QR onay, makineler, periyotlar, unutulan eşya ve randevu takvimi', 'i': Icons.local_laundry_service_outlined},
      {'k': 'FLOOR_REP', 't': 'Kat Sorumlusu', 's': 'Kat kanalları, öğrenci iletişimi ve kat arıza takibi', 'i': Icons.layers_outlined},
      {'k': 'TECHNICAL', 't': 'Teknik Bakım', 's': 'Yurt içi teknik arıza kayıtları, parça bekleme ve çözüm akışı', 'i': Icons.build_outlined},
      {'k': 'KITCHEN', 't': 'Yemekhane / Aşçıbaşı', 's': 'Günlük kahvaltı-akşam menüsü ve öğrenci yemek değerlendirmeleri', 'i': Icons.restaurant_outlined},
      {'k': 'DORM_OFFICER', 't': 'Yurt İdaresi Görünümü', 's': 'Çamaşırhane salt-okunur takip + arıza, yemekhane ve kat kanalları', 'i': Icons.admin_panel_settings_outlined},
    ];
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + bottomPad),
      children: [
        SalyaCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SalyaBadge('SÜPER ADMİN MODU', inverted: true),
              const SizedBox(height: 10),
              Text('Görev / Modül Seçin', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: cs.onSurface)),
              const SizedBox(height: 4),
              Text(
                'Yalnızca Süper Admin hesabına açık modül seçici. İstediğiniz personel arayüzüne tek dokunuşla geçebilirsiniz.',
                style: TextStyle(fontSize: 12.5, color: cs.onSurface.withValues(alpha: 0.72)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ...modules.map((m) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _selectSuperAdminModule(m['k'] as String),
                child: SalyaCard(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: cs.onSurface.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(m['i'] as IconData, color: cs.onSurface),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(m['t'] as String, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                            const SizedBox(height: 2),
                            Text(m['s'] as String, style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.68))),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: cs.onSurface.withValues(alpha: 0.55)),
                    ],
                  ),
                ),
              ),
            )),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    final tabs = _tabsForRole();

    if (_roleCategory == 'SUPER_ADMIN_SELECTOR') {
      return SalyaBackGuard(
        currentIndex: 0,
        onNavigateHome: (_) {},
        child: Scaffold(
          appBar: AppBar(
            title: Text(_roleHeaderTitle, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
            actions: [
              IconButton(icon: Icon(widget.themeMode == ThemeMode.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined), onPressed: () { SalyaHaptics.select(); widget.onToggleTheme(); }),
              IconButton(icon: const Icon(Icons.system_update_outlined), tooltip: 'Güncelleme Kontrol Et', onPressed: () { SalyaHaptics.tap(); showSalyaUpdateDialog(context, api: widget.api, currentVersion: kSalyaAppVersion, appKeyword: 'personelpanel'); }),
              IconButton(icon: const Icon(Icons.logout), onPressed: () { SalyaHaptics.confirm(); widget.onLogout(); }),
            ],
          ),
          body: SafeArea(top: false, bottom: true, child: _buildSuperAdminSelector(context)),
        ),
      );
    }

    if (tabs.isEmpty) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('PersonelPanel', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          actions: [IconButton(icon: const Icon(Icons.logout), onPressed: widget.onLogout)],
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SalyaEmptyState(
                  icon: Icons.lock_outline,
                  title: 'Tanımlı Görev Bulunamadı',
                  subtitle: 'Bu hesap için yetkilendirilmiş bir personel rolü atanmamış. Yurt İdaresi ile iletişime geçin.',
                ),
                const SizedBox(height: 16),
                SalyaButton(label: 'Çıkış Yap', icon: Icons.logout, onPressed: widget.onLogout),
              ],
            ),
          ),
        ),
      );
    }

    return SalyaBackGuard(
      currentIndex: (_isSuperAdmin && _superAdminModule != null) ? 1 : _tab.index,
      homeIndex: 0,
      onNavigateHome: (_) {
        if (_isSuperAdmin && _superAdminModule != null) {
          _selectSuperAdminModule(null);
        } else {
          _tab.animateTo(0);
        }
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text(_roleHeaderTitle, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900), overflow: TextOverflow.ellipsis),
        actions: [
          if (_isSuperAdmin)
            IconButton(
              icon: const Icon(Icons.grid_view_rounded),
              tooltip: 'Modül Değiştir',
              onPressed: () => _selectSuperAdminModule(null),
            ),
          IconButton(icon: Icon(widget.themeMode == ThemeMode.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined), onPressed: widget.onToggleTheme),
          IconButton(icon: const Icon(Icons.system_update_outlined), tooltip: 'Güncelleme Kontrol Et', onPressed: () => showSalyaUpdateDialog(context, api: widget.api, currentVersion: kSalyaAppVersion, appKeyword: 'personelpanel')),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
          IconButton(icon: const Icon(Icons.logout), onPressed: widget.onLogout),
        ],
        bottom: tabs.length > 1
            ? TabBar(
                controller: _tab,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: tabs.map(_buildTabItem).toList(),
              )
            : null,
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                controller: _tab,
                children: (() {
                  final map = <String, Widget>{
                    'QR': QrCheckinTab(api: widget.api, onConfirmed: () => _load(silent: true)),

                    'TAKVIM': ListView(
                    padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + bottomPad),
                    children: [
                      SalyaCard(
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Nöbet Durumu', style: TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text(_onDuty ? 'Aktif nöbettesin (öğrencilerde görünür)' : 'Nöbet dışısın'),
                          value: _onDuty,
                          onChanged: _isReadOnlyLaundry ? null : (_) => _toggleShift(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text('Bugünkü Randevular (${_bookings.length})', style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurface)),
                      const SizedBox(height: 6),
                      if (_bookings.isEmpty)
                        const SalyaEmptyState(icon: Icons.event_busy_outlined, title: 'Bugün randevu yok', subtitle: 'Öğrenciler randevu aldığında burada listelenir.')
                      else
                        ..._bookings.map((raw) {
                          final b = raw as Map<String, dynamic>;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: SalyaCard(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('${b['start_time']} · ${b['machine_label']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                        Text('Oda ${b['room_no'] ?? b['block_room'] ?? '-'} · @${b['username'] ?? ''}', style: const TextStyle(fontSize: 12)),
                                      ],
                                    ),
                                  ),
                                  SalyaBadge('${b['status']}'),
                                  if (b['user_id'] != null && !_isReadOnlyLaundry)
                                    IconButton(
                                      icon: const Icon(Icons.restart_alt, size: 20),
                                      tooltip: 'Haftalık Hakkı Sıfırla',
                                      onPressed: () => _resetStudentQuota('${b['user_id']}', '${b['username'] ?? ''}'),
                                    ),
                                ],
                              ),
                            ),
                          );
                        }),
                    ],
                  ),

                    'MAKINELER': ListView(
                    padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + bottomPad),
                    children: [
                      if (!_isReadOnlyLaundry) SalyaButton(label: '+ Yeni Makine Ekle', icon: Icons.add, onPressed: () => _addOrEditMachineDialog()),
                      const SizedBox(height: 10),
                      if (_machines.isEmpty)
                        const SalyaEmptyState(icon: Icons.local_laundry_service_outlined, title: 'Makine yok', subtitle: 'Çamaşır veya kurutma makinesi ekleyin.')
                      else
                        ..._machines.map((raw) {
                          final m = raw as Map<String, dynamic>;
                          final isOut = m['isOutOfOrder'] == true || m['is_out_of_order'] == 1;
                          final activeCount = (m['activeBookingsCount'] as num?)?.toInt() ?? 0;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: SalyaCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(m['kind'] == 'DRYER' ? Icons.air_outlined : Icons.local_laundry_service_outlined),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text('${m['label']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                            Text(
                                              '${m['kind'] == 'DRYER' ? 'Kurutma Makinesi' : 'Çamaşır Makinesi'}${activeCount > 0 ? ' · $activeCount aktif randevu' : ''}',
                                              style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65)),
                                            ),
                                          ],
                                        ),
                                      ),
                                      SalyaBadge(isOut ? 'BAKIMDA' : 'AKTİF', inverted: isOut),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  if (!_isReadOnlyLaundry) Wrap(
                                    spacing: 8,
                                    children: [
                                      OutlinedButton(
                                        onPressed: () => _toggleMachineStatus(m),
                                        child: Text(isOut ? 'Aktife Al' : 'Bakıma Al'),
                                      ),
                                      OutlinedButton(
                                        onPressed: () => _addOrEditMachineDialog(existing: m),
                                        child: const Text('Düzenle'),
                                      ),
                                      TextButton(
                                        onPressed: () => _deleteMachine(m),
                                        child: Text('Makineyi Çıkar', style: TextStyle(color: cs.error)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                    ],
                  ),

                    'PERIYOTLAR': ListView(
                    padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + bottomPad),
                    children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _days.map((d) {
                            final v = d['v'] as int;
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(d['l'] as String),
                                selected: _selectedDay == v,
                                showCheckmark: false,
                                onSelected: (_) {
                                  setState(() => _selectedDay = v);
                                  _load();
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: SalyaButton(label: '+ Periyot Ekle', onPressed: _addPeriodDialog)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SalyaButton(
                              label: 'Haftaya Kopyala',
                              outlined: true,
                              onPressed: () async {
                                await widget.api.post('/api/v1/laundry/staff/periods/copy-day', {
                                  'fromDayOfWeek': _selectedDay,
                                  'toDayOfWeeks': [0, 1, 2, 3, 4, 5, 6],
                                });
                                if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Tüm haftaya kopyalandı.')));
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ..._periods.map((raw) {
                        final p = raw as Map<String, dynamic>;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: SalyaCard(
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('${p['label']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                      Text('${p['start_time']} - ${p['end_time']}', style: const TextStyle(fontSize: 12)),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () async {
                                    await widget.api.delete('/api/v1/laundry/staff/periods/${p['id']}');
                                    _load();
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ),

                    'UNUTULAN': ListView(
                    padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + bottomPad),
                    children: [
                      if (!_isReadOnlyLaundry) SalyaButton(label: '+ Unutulan Eşya Bildir', icon: Icons.add, onPressed: _addLostItemDialog),
                      const SizedBox(height: 10),
                      ..._lostItems.map((raw) {
                        final it = raw as Map<String, dynamic>;
                        final isOpen = it['status'] == 'OPEN';
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: SalyaCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(child: Text('${it['machine_label']} · ${it['item_type']}', style: const TextStyle(fontWeight: FontWeight.w800))),
                                    SalyaBadge(isOpen ? 'AÇIK' : 'TESLİM', inverted: isOpen),
                                  ],
                                ),
                                if ((it['description'] as String?)?.isNotEmpty == true) Text('${it['description']}'),
                                if (isOpen && !_isReadOnlyLaundry) ...[
                                  const SizedBox(height: 8),
                                  SalyaButton(
                                    label: 'Teslim Edildi',
                                    outlined: true,
                                    onPressed: () async {
                                      await widget.api.patch('/api/v1/laundry/staff/lost-items/${it['id']}/deliver', {});
                                      _load();
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                    'ARIZA': PersonelTicketsTab(api: widget.api),
                    'KARGO': StaffCargoScreen(api: widget.api, embedded: true),
                    'YEMEKHANE': PersonelKitchenTab(api: widget.api),
                    'KAT_KANALLARI': FloorChannelsScreen(api: widget.api, embedded: true),
                  };
                  return _tabsForRole().map((k) => map[k] ?? const SizedBox.shrink()).toList();
                })(),
              ),
      ),
    ),
    );
  }
}
