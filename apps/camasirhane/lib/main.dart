import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'services/update_dialog.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SalyaPushService.init(appName: 'camasirhane');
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
      title: 'KYK Çamaşır Görevlisi',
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

  Future<void> _login() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.post('/api/v1/laundry/staff/login', {
        'username': _userCtrl.text.trim(),
        'password': _passCtrl.text,
      });
      final token = (res['accessToken'] ?? res['token']) as String?;
      final staff = (res['staff'] as Map<String, dynamic>?) ?? {'username': _userCtrl.text.trim(), 'role': 'LAUNDRY_STAFF'};
      if (token == null || token.isEmpty) throw Exception('Giriş anahtarı alınamadı.');
      await widget.api.saveSession(token, staff);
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
                Icon(Icons.local_laundry_service_outlined, size: 56, color: cs.onSurface),
                const SizedBox(height: 12),
                Text('KYK Çamaşır Görevlisi', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: cs.onSurface)),
                const SizedBox(height: 4),
                Text('Salyasümükoğulları Studio · Görevli Paneli', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65))),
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

class _StaffHomeScreenState extends State<StaffHomeScreen> with SingleTickerProviderStateMixin {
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

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    _load();
    _realtime = SalyaRealtimeClient(widget.api)..connect();
    _realtime!.events.listen((ev) {
      if (ev['type'] == 'V3_UPDATED' && ev['section'] == 'LAUNDRY' && mounted) _load();
    });
    SalyaPushService.syncToken(api: widget.api, appName: 'camasirhane');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showSalyaUpdateDialog(context, api: widget.api, currentVersion: kSalyaAppVersion, appKeyword: 'camasirhane', silentIfUpToDate: true);
    });
  }

  @override
  void dispose() {
    _realtime?.dispose();
    _tab.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await Future.wait([
        widget.api.get('/api/v1/laundry/staff/calendar'),
        widget.api.get('/api/v1/laundry/staff/periods', {'dayOfWeek': '$_selectedDay'}),
        widget.api.get('/api/v1/laundry/staff/lost-items'),
      ]);
      if (mounted) {
        setState(() {
          _bookings = (res[0]['bookings'] as List?) ?? [];
          _machines = (res[0]['machines'] as List?) ?? [];
          _onDuty = res[0]['me']?['is_on_duty'] == 1;
          _periods = (res[1]['items'] as List?) ?? [];
          _lostItems = (res[2]['items'] as List?) ?? [];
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
    final machCtrl = TextEditingController();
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
                TextField(controller: machCtrl, decoration: const InputDecoration(labelText: 'Makine (örn: Yıkama 2)')),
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
                          if (xf != null) setSt(() => pickedPhoto = File(xf.path));
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.photo_library_outlined),
                      tooltip: 'Galeriden Seç',
                      onPressed: () async {
                        final xf = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80);
                        if (xf != null) setSt(() => pickedPhoto = File(xf.path));
                      },
                    ),
                  ],
                ),
                if (pickedPhoto != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('Fotoğraf seçildi', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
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
                    'machineLabel': machCtrl.text.trim(),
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Çamaşırhane Görevlisi'),
        actions: [
          IconButton(icon: Icon(widget.themeMode == ThemeMode.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined), onPressed: widget.onToggleTheme),
          IconButton(icon: const Icon(Icons.system_update_outlined), tooltip: 'Güncelleme Kontrol Et', onPressed: () => showSalyaUpdateDialog(context, api: widget.api, currentVersion: kSalyaAppVersion, appKeyword: 'camasirhane')),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
          IconButton(icon: const Icon(Icons.logout), onPressed: widget.onLogout),
        ],
        bottom: TabBar(
          controller: _tab,
          tabs: const [
            Tab(icon: Icon(Icons.calendar_today_outlined, size: 18), text: 'Takvim'),
            Tab(icon: Icon(Icons.schedule_outlined, size: 18), text: 'Periyotlar'),
            Tab(icon: Icon(Icons.checkroom_outlined, size: 18), text: 'Unutulan'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tab,
              children: [
                // Takvim & Nöbet
                ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    SalyaCard(
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Nöbet Durumu', style: TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text(_onDuty ? 'Aktif nöbettesin (öğrencilerde görünür)' : 'Nöbet dışısın'),
                        value: _onDuty,
                        onChanged: (_) => _toggleShift(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text('Makineler (${_machines.length})', style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurface)),
                    const SizedBox(height: 6),
                    ..._machines.map((raw) {
                      final m = raw as Map<String, dynamic>;
                      final isFault = m['status'] == 'OUT_OF_ORDER';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SalyaCard(
                          child: Row(
                            children: [
                              const Icon(Icons.local_laundry_service_outlined),
                              const SizedBox(width: 10),
                              Expanded(child: Text('${m['label']} (${m['kind'] == 'DRYER' ? 'Kurutma' : 'Yıkama'})', style: const TextStyle(fontWeight: FontWeight.w700))),
                              SalyaBadge(isFault ? 'ARIZALI' : 'AKTİF', inverted: isFault),
                            ],
                          ),
                        ),
                      );
                    }),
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
                                      Text('Oda ${b['room_no'] ?? '-'} · @${b['username'] ?? ''}', style: const TextStyle(fontSize: 12)),
                                    ],
                                  ),
                                ),
                                SalyaBadge('${b['status']}'),
                                if (b['user_id'] != null)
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

                // Haftalık Periyotlar
                ListView(
                  padding: const EdgeInsets.all(12),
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
                                'sourceDay': _selectedDay,
                                'targetDays': [0, 1, 2, 3, 4, 5, 6],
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

                // Unutulan Eşyalar
                ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    SalyaButton(label: '+ Unutulan Eşya Bildir', icon: Icons.add, onPressed: _addLostItemDialog),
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
                              if (isOpen) ...[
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
              ],
            ),
    );
  }
}
