import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

/// V2.5.0: PanelTagram Çamaşırhane Görevli + Periyot Yönetimi + Unutulan Eşya + Oda Arıza + İdareye Talepler
class PanelLaundryMgmtScreen extends StatefulWidget {
  final SalyaApiClient api;

  const PanelLaundryMgmtScreen({super.key, required this.api});

  @override
  State<PanelLaundryMgmtScreen> createState() => _PanelLaundryMgmtScreenState();
}

class _PanelLaundryMgmtScreenState extends State<PanelLaundryMgmtScreen> with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  bool _loading = true;

  List<dynamic> _staff = [];
  Map<String, dynamic> _cfg = {};
  Map<String, dynamic> _report = {};
  List<dynamic> _periods = [];
  int _selectedDayOfWeek = -1; // -1: Varsayılan, 1..6: Pzt..Cmt, 0: Paz
  static const List<Map<String, dynamic>> _dayOptions = [
    {'v': -1, 'label': 'Varsayılan'},
    {'v': 1, 'label': 'Pzt'},
    {'v': 2, 'label': 'Sal'},
    {'v': 3, 'label': 'Çar'},
    {'v': 4, 'label': 'Per'},
    {'v': 5, 'label': 'Cum'},
    {'v': 6, 'label': 'Cmt'},
    {'v': 0, 'label': 'Paz'},
  ];
  List<dynamic> _lostItems = [];
  List<dynamic> _machines = [];
  Map<String, dynamic> _lastUsersByMachine = {};
  List<dynamic> _tickets = [];
  List<dynamic> _feedback = [];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 5, vsync: this);
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await Future.wait([
        widget.api.get('/api/v1/admin/laundry/staff'),
        widget.api.get('/api/v1/admin/laundry/report'),
        widget.api.get('/api/v1/laundry/staff/periods', {'dayOfWeek': '$_selectedDayOfWeek'}),
        widget.api.get('/api/v1/laundry/staff/lost-items'),
        widget.api.get('/api/v1/admin/tickets'),
        widget.api.get('/api/v1/admin/management/feedback'),
      ]);
      if (mounted) {
        setState(() {
          _staff = (res[0]['items'] as List?) ?? [];
          _cfg = (res[0]['config'] as Map<String, dynamic>?) ?? {};
          _report = res[1];
          _periods = (res[2]['items'] as List?) ?? [];
          _lostItems = (res[3]['items'] as List?) ?? [];
          _machines = (res[3]['machines'] as List?) ?? [];
          _lastUsersByMachine = (res[3]['lastUsersByMachine'] as Map<String, dynamic>?) ?? {};
          _tickets = (res[4]['items'] as List?) ?? [];
          _feedback = (res[5]['items'] as List?) ?? [];
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addStaffDialog() async {
    final uCtrl = TextEditingController();
    final nCtrl = TextEditingController();
    final pCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Yeni Çamaşırhane Görevlisi'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: uCtrl, decoration: const InputDecoration(labelText: 'Kullanıcı Adı (örn: ahmet_c)')),
            const SizedBox(height: 8),
            TextField(controller: nCtrl, decoration: const InputDecoration(labelText: 'Ad Soyad (Öğrencide Görünür)')),
            const SizedBox(height: 8),
            TextField(controller: pCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Şifre (min 6 karakter)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          SalyaButton(
            label: 'Ekle',
            onPressed: () async {
              try {
                await widget.api.post('/api/v1/admin/laundry/staff', {
                  'username': uCtrl.text.trim(),
                  'displayName': nCtrl.text.trim(),
                  'password': pCtrl.text,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _editLaundrySettingsDialog() async {
    final openCtrl = TextEditingController(text: '${_cfg['openHour'] ?? '08:00'}');
    final closeCtrl = TextEditingController(text: '${_cfg['closeHour'] ?? '22:00'}');
    final washCtrl = TextEditingController(text: '${_cfg['washMin'] ?? 60}');
    final dryCtrl = TextEditingController(text: '${_cfg['dryMin'] ?? 45}');
    final quotaCtrl = TextEditingController(text: '${_cfg['weeklyQuota'] ?? 2}');
    bool isClosed = _cfg['isClosed'] == true;
    final reasonCtrl = TextEditingController(text: '${_cfg['closedReason'] ?? ''}');

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: const Text('Çamaşırhane Takvim Ayarları'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: openCtrl, decoration: const InputDecoration(labelText: 'Açılış Saati (örn: 08:00)')),
                const SizedBox(height: 8),
                TextField(controller: closeCtrl, decoration: const InputDecoration(labelText: 'Kapanış Saati (örn: 22:00)')),
                const SizedBox(height: 8),
                TextField(controller: washCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Yıkama Süresi (dk)')),
                const SizedBox(height: 8),
                TextField(controller: dryCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Kurutma Süresi (dk)')),
                const SizedBox(height: 8),
                TextField(controller: quotaCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Haftalık Öğrenci Limiti')),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Çamaşırhane Kapalı Modu'),
                  value: isClosed,
                  onChanged: (v) => setSt(() => isClosed = v),
                ),
                if (isClosed) TextField(controller: reasonCtrl, decoration: const InputDecoration(labelText: 'Kapanış Nedeni (örn: Su kesintisi)')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
            SalyaButton(
              label: 'Kaydet',
              onPressed: () async {
                try {
                  await widget.api.patch('/api/v1/admin/laundry/settings', {
                    'laundry_open_hour': openCtrl.text.trim(),
                    'laundry_close_hour': closeCtrl.text.trim(),
                    'laundry_wash_min': washCtrl.text.trim(),
                    'laundry_dry_min': dryCtrl.text.trim(),
                    'laundry_weekly_quota': quotaCtrl.text.trim(),
                    'laundry_is_closed': isClosed ? 'true' : 'false',
                    'laundry_closed_reason': reasonCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                } catch (e) {
                  if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _periodDialog({Map<String, dynamic>? existing}) async {
    final labelCtrl = TextEditingController(text: (existing?['label'] as String?) ?? '');
    final startCtrl = TextEditingController(text: (existing?['start_time'] as String?) ?? '08:00');
    final endCtrl = TextEditingController(text: (existing?['end_time'] as String?) ?? '09:00');
    final sortCtrl = TextEditingController(text: existing != null ? '${existing['sort_order'] ?? 1}' : '${_periods.length + 1}');
    bool isActive = existing == null ? true : existing['is_active'] == 1;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text(existing == null ? 'Yeni Çamaşır Periyodu' : 'Periyodu Düzenle'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: labelCtrl, decoration: const InputDecoration(labelText: 'Periyot Adı (örn: Sabah 1. Seans)')),
                const SizedBox(height: 8),
                TextField(controller: startCtrl, decoration: const InputDecoration(labelText: 'Başlangıç Saati (HH:MM)')),
                const SizedBox(height: 8),
                TextField(controller: endCtrl, decoration: const InputDecoration(labelText: 'Bitiş Saati (HH:MM)')),
                const SizedBox(height: 8),
                TextField(controller: sortCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Sıra No')),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Aktif (Öğrencilere Görünür)'),
                  value: isActive,
                  onChanged: (v) => setSt(() => isActive = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
            SalyaButton(
              label: existing == null ? 'Ekle' : 'Kaydet',
              onPressed: () async {
                try {
                  final body = {
                    'label': labelCtrl.text.trim(),
                    'startTime': startCtrl.text.trim(),
                    'endTime': endCtrl.text.trim(),
                    'isActive': isActive,
                    'sortOrder': int.tryParse(sortCtrl.text.trim()) ?? 1,
                    'dayOfWeek': existing != null ? (existing['day_of_week'] ?? _selectedDayOfWeek) : _selectedDayOfWeek,
                  };
                  if (existing == null) {
                    await widget.api.post('/api/v1/laundry/staff/periods', body);
                  } else {
                    await widget.api.patch('/api/v1/laundry/staff/periods/${existing['id']}', body);
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                } catch (e) {
                  if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _lostItemDialog() async {
    String? selectedMachineId = _machines.isNotEmpty ? _machines.first['id'] as String? : null;
    final manualMachineCtrl = TextEditingController();
    final itemTypeCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String targetMode = 'AUTO';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          final lastU = selectedMachineId != null ? _lastUsersByMachine[selectedMachineId] as Map<String, dynamic>? : null;
          return AlertDialog(
            title: const Text('Unutulan Eşya Bildirimi'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_machines.isNotEmpty)
                    DropdownButtonFormField<String>(
                      value: selectedMachineId,
                      decoration: const InputDecoration(labelText: 'Makine Seçin'),
                      items: [
                        const DropdownMenuItem<String>(value: null, child: Text('Manuel Giriş')),
                        ..._machines.map((m) => DropdownMenuItem<String>(
                              value: m['id'] as String?,
                              child: Text('${m['label']}'),
                            )),
                      ],
                      onChanged: (v) => setSt(() => selectedMachineId = v),
                    ),
                  if (lastU != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Son kullanan: ${lastU['display_name']} (@${lastU['username']})',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextField(
                    controller: manualMachineCtrl,
                    decoration: const InputDecoration(labelText: 'Veya Manuel Makine Adı (opsiyonel)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: itemTypeCtrl,
                    decoration: const InputDecoration(labelText: 'Eşya / Kıyafet Türü (örn: Siyah kapüşonlu)'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Kısa Açıklama (renk, ayırt edici detay)'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: targetMode,
                    decoration: const InputDecoration(labelText: 'Bildirim Hedefi'),
                    items: const [
                      DropdownMenuItem(value: 'AUTO', child: Text('Otomatik (Son kullanan / Yoksa Herkes)')),
                      DropdownMenuItem(value: 'USER', child: Text('Sadece Son Kullanan Öğrenciye')),
                      DropdownMenuItem(value: 'ALL', child: Text('Tüm Öğrencilere Duyuru')),
                    ],
                    onChanged: (v) => setSt(() => targetMode = v ?? 'AUTO'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
              SalyaButton(
                label: 'Bildirimi Gönder',
                onPressed: () async {
                  try {
                    final r = await widget.api.post('/api/v1/laundry/staff/lost-items', {
                      'machineId': selectedMachineId ?? '',
                      'machineLabel': manualMachineCtrl.text.trim(),
                      'itemType': itemTypeCtrl.text.trim(),
                      'description': descCtrl.text.trim(),
                      'targetMode': targetMode,
                    });
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Unutulan eşya bildirimi gönderildi (${r['notifiedCount'] ?? 1} kişi).')),
                      );
                    }
                    _load();
                  } catch (e) {
                    if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _updateTicket(String id, String status) async {
    final noteCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Arıza Durumu: $status'),
        content: TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Teknik Not (öğrenciye bildirim gider)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          SalyaButton(
            label: 'Güncelle',
            onPressed: () async {
              try {
                await widget.api.patch('/api/v1/admin/tickets/$id', {'status': status, 'adminNote': noteCtrl.text.trim()});
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _replyFeedback(String id) async {
    final ctrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('İdare Resmi Yanıtı'),
        content: TextField(controller: ctrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Yanıtınız')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
          SalyaButton(
            label: 'Gönder',
            onPressed: () async {
              try {
                await widget.api.patch('/api/v1/admin/management/feedback/$id', {'status': 'REPLIED', 'adminReply': ctrl.text.trim()});
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
              }
            },
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final openLostCount = _lostItems.where((e) => e['status'] == 'OPEN').length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Çamaşırhane & Yurt İdaresi'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
        bottom: TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          tabs: [
            Tab(text: 'Çamaşır (${_staff.length})'),
            Tab(text: 'Periyotlar (${_periods.length})'),
            Tab(text: 'Unutulan ($openLostCount)'),
            Tab(text: 'Arızalar (${_tickets.length})'),
            Tab(text: 'Talepler (${_feedback.length})'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabCtrl,
              children: [
                // 1. Çamaşırhane Görevli & Ayarlar
                ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    SalyaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Bugünkü Çamaşırhane Raporu', style: TextStyle(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          Text('Toplam: ${_report['todayTotal'] ?? 0} · Tamamlanan: ${_report['todayCompleted'] ?? 0} · Gelmedi: ${_report['todayNoShow'] ?? 0}'),
                          Text('Saatler: ${_cfg['openHour'] ?? '08:00'} - ${_cfg['closeHour'] ?? '22:00'} · Yıkama ${_cfg['washMin'] ?? 60} dk · Kurutma ${_cfg['dryMin'] ?? 45} dk', style: const TextStyle(fontSize: 12)),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(child: SalyaButton(label: 'Ayarları Düzenle', onPressed: _editLaundrySettingsDialog)),
                              const SizedBox(width: 8),
                              Expanded(child: SalyaButton(label: '+ Görevli Ekle', outlined: true, onPressed: _addStaffDialog)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    SalyaCard(
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PanelBuildingSettingsScreen(api: widget.api))),
                      child: const Row(
                        children: [
                          Icon(Icons.apartment_outlined),
                          SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Bina / Kat / Blok & Görevli Atama Ayarları', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                                Text('Dinamik blok/kat yönetimi, Kat Sorumlusu, Teknik Bakım ve Aşçıbaşı atamaları', style: TextStyle(fontSize: 12)),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('Çamaşırhane Görevli Hesapları (/camasirhane-ekrani)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                    const SizedBox(height: 6),
                    ..._staff.map((raw) {
                      final s = raw as Map<String, dynamic>;
                      final isActive = s['is_active'] == 1 || s['is_active'] == true;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SalyaCard(
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('${s['display_name']} (@${s['username']})', style: const TextStyle(fontWeight: FontWeight.w800)),
                                    Text(
                                      '${isActive ? 'Aktif' : 'Pasif'} · ${s['is_on_duty'] == 1 ? 'Nöbette' : 'Nöbet dışı'}',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: isActive,
                                onChanged: (v) async {
                                  try {
                                    await widget.api.patch('/api/v1/admin/laundry/staff/${s['id']}', {
                                      'isActive': v,
                                      'is_active': v,
                                    });
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text(v ? 'Görevli aktif yapıldı.' : 'Görevli pasife alındı.')),
                                      );
                                    }
                                    _load();
                                  } catch (e) {
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Durum değiştirilemedi: $e')),
                                      );
                                    }
                                  }
                                },
                              ),
                              IconButton(
                                tooltip: 'Şifre Sıfırla',
                                icon: const Icon(Icons.lock_reset_outlined),
                                onPressed: () async {
                                  final pwdCtrl = TextEditingController();
                                  final ok = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                      title: Text('Şifre Sıfırla (@${s['username']})'),
                                      content: TextField(controller: pwdCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Yeni Şifre (min 6 karakter)')),
                                      actions: [
                                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
                                        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Kaydet')),
                                      ],
                                    ),
                                  );
                                  final newPwd = pwdCtrl.text.trim();
                                  pwdCtrl.dispose();
                                  if (ok == true && newPwd.length >= 6) {
                                    await widget.api.patch('/api/v1/admin/laundry/staff/${s['id']}', {'password': newPwd});
                                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Görevli şifresi güncellendi.')));
                                  }
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                onPressed: () async {
                                  await widget.api.delete('/api/v1/admin/laundry/staff/${s['id']}');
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

                // 2. V2.5 Çamaşır Saatleri & Periyot Yönetimi
                ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _dayOptions.map((d) {
                          final val = d['v'] as int;
                          final sel = _selectedDayOfWeek == val;
                          final cs = Theme.of(context).colorScheme;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(
                                d['label'] as String,
                                style: TextStyle(
                                  color: sel ? cs.surface : cs.onSurface,
                                  fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                                ),
                              ),
                              selected: sel,
                              showCheckmark: false,
                              selectedColor: cs.onSurface,
                              backgroundColor: cs.surface,
                              side: BorderSide(color: cs.onSurface.withValues(alpha: sel ? 1.0 : 0.25)),
                              onSelected: (_) {
                                setState(() => _selectedDayOfWeek = val);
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
                        Expanded(
                          child: SalyaButton(
                            label: '+ Yeni Periyot Ekle',
                            icon: Icons.add_alarm,
                            onPressed: () => _periodDialog(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SalyaButton(
                            label: 'Tüm Haftaya Kopyala',
                            outlined: true,
                            icon: Icons.copy_all_outlined,
                            onPressed: _periods.isEmpty
                                ? null
                                : () async {
                                    try {
                                      await widget.api.post('/api/v1/laundry/staff/periods/copy-day', {
                                        'fromDayOfWeek': _selectedDayOfWeek,
                                        'toDayOfWeeks': [0, 1, 2, 3, 4, 5, 6],
                                      });
                                      if (mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(content: Text('Bu günün saatleri tüm haftaya kopyalandı.')),
                                        );
                                      }
                                    } catch (e) {
                                      if (mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                      }
                                    }
                                  },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (_periods.isEmpty)
                      const SalyaEmptyState(icon: Icons.schedule_outlined, title: 'Periyot yok', subtitle: 'Yukarıdan yeni çamaşır periyodu ekleyin.')
                    else
                      ..._periods.map((raw) {
                        final p = raw as Map<String, dynamic>;
                        final active = p['is_active'] == 1;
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
                                      const SizedBox(height: 2),
                                      Wrap(
                                        spacing: 6,
                                        children: [
                                          SalyaBadge('${p['start_time']} - ${p['end_time']}', inverted: active),
                                          SalyaBadge(active ? 'Aktif' : 'Pasif'),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 20),
                                  tooltip: 'Düzenle',
                                  onPressed: () => _periodDialog(existing: p),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 20),
                                  tooltip: 'Sil',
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

                // 3. V2.5 Çamaşırhanede Unutulan Eşyalar
                ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    SalyaButton(
                      label: '+ Unutulan Eşya Bildir',
                      icon: Icons.checkroom_outlined,
                      onPressed: _lostItemDialog,
                    ),
                    const SizedBox(height: 10),
                    if (_lostItems.isEmpty)
                      const SalyaEmptyState(icon: Icons.inventory_2_outlined, title: 'Kayıt yok', subtitle: 'Unutulan eşya bildirimi bulunmuyor.')
                    else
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
                                    Expanded(
                                      child: Text('${it['machine_label']} · ${it['item_type']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                    ),
                                    SalyaBadge(isOpen ? 'BEKLİYOR' : 'TESLİM', inverted: isOpen),
                                  ],
                                ),
                                if ((it['description'] as String?)?.isNotEmpty == true) ...[
                                  const SizedBox(height: 4),
                                  Text('${it['description']}', style: const TextStyle(fontSize: 12)),
                                ],
                                const SizedBox(height: 4),
                                Text(
                                  it['target_mode'] == 'USER'
                                      ? 'Hedef: Özel (@${it['target_username'] ?? 'öğrenci'})'
                                      : 'Hedef: Tüm Öğrenciler',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                if (isOpen) ...[
                                  const SizedBox(height: 8),
                                  SalyaButton(
                                    label: 'Teslim Edildi Olarak Kapat',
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

                // 4. Oda Arızaları
                ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _tickets.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final t = _tickets[i] as Map<String, dynamic>;
                    return SalyaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text('Oda ${t['room_no']} · ${t['title']}', style: const TextStyle(fontWeight: FontWeight.w800))),
                              SalyaBadge('${t['status']}', inverted: true),
                            ],
                          ),
                          Text('@${t['username']} · ${t['category']}', style: const TextStyle(fontSize: 12)),
                          const SizedBox(height: 4),
                          Text('${t['description'] ?? ''}'),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            children: [
                              SalyaButton(label: 'İncelemede', outlined: true, onPressed: () => _updateTicket(t['id'] as String, 'IN_PROGRESS')),
                              SalyaButton(label: 'Çözüldü', onPressed: () => _updateTicket(t['id'] as String, 'RESOLVED')),
                              SalyaButton(label: 'Reddet', outlined: true, onPressed: () => _updateTicket(t['id'] as String, 'REJECTED')),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),

                // 5. İdareye Talepler
                ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _feedback.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final f = _feedback[i] as Map<String, dynamic>;
                    return SalyaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text('${f['subject']}', style: const TextStyle(fontWeight: FontWeight.w800))),
                              SalyaBadge('${f['status']}'),
                            ],
                          ),
                          Text('@${f['username']} · ${f['category']}', style: const TextStyle(fontSize: 12)),
                          const SizedBox(height: 4),
                          Text('${f['body'] ?? ''}'),
                          if ((f['admin_reply'] as String?)?.isNotEmpty == true) ...[
                            const SizedBox(height: 4),
                            Text('Yanıt: ${f['admin_reply']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                          ],
                          const SizedBox(height: 8),
                          SalyaButton(label: 'Yanıtla', onPressed: () => _replyFeedback(f['id'] as String)),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
    );
  }
}


/// PanelTagram — Dinamik Bina / Kat / Blok & Görevli Atama Ayarları
class PanelBuildingSettingsScreen extends StatefulWidget {
  final SalyaApiClient api;
  const PanelBuildingSettingsScreen({super.key, required this.api});

  @override
  State<PanelBuildingSettingsScreen> createState() => _PanelBuildingSettingsScreenState();
}

class _PanelBuildingSettingsScreenState extends State<PanelBuildingSettingsScreen> {
  List<dynamic> _blocks = [];
  List<dynamic> _floors = [];
  List<dynamic> _assignments = [];
  List<dynamic> _staff = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/admin/building/config');
      if (mounted) {
        setState(() {
          _blocks = (res['blocks'] as List?) ?? [];
          _floors = (res['floors'] as List?) ?? [];
          _assignments = (res['assignments'] as List?) ?? [];
          _staff = (res['staff'] as List?) ?? [];
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addBlock() async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Blok Ekle'),
        content: TextField(controller: c, decoration: const InputDecoration(labelText: 'Blok Kodu (örn: E)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ekle')),
        ],
      ),
    );
    final code = c.text.trim().toUpperCase();
    c.dispose();
    if (ok == true && code.isNotEmpty) {
      await widget.api.post('/api/v1/idare/building/blocks', {'code': code, 'label': '$code Blok'});
      _load();
    }
  }

  Future<void> _addFloor() async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kat Ekle'),
        content: TextField(controller: c, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Kat Numarası (örn: 4)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ekle')),
        ],
      ),
    );
    final fn = int.tryParse(c.text.trim());
    c.dispose();
    if (ok == true && fn != null) {
      await widget.api.post('/api/v1/idare/building/floors', {'floorNumber': fn, 'label': '$fn. Kat'});
      _load();
    }
  }

  Future<void> _addStaff() async {
    final u = TextEditingController();
    final n = TextEditingController();
    final p = TextEditingController();
    String role = 'FLOOR_REP';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Yeni Personel Hesabı'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: u, decoration: const InputDecoration(labelText: 'Kullanıcı Adı')),
                const SizedBox(height: 8),
                TextField(controller: n, decoration: const InputDecoration(labelText: 'Ad Soyad')),
                const SizedBox(height: 8),
                TextField(controller: p, obscureText: true, decoration: const InputDecoration(labelText: 'Şifre (min 6 karakter)')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: role,
                  decoration: const InputDecoration(labelText: 'Görev Rolü'),
                  items: const [
                    DropdownMenuItem(value: 'FLOOR_REP', child: Text('Kat & Blok Sorumlusu')),
                    DropdownMenuItem(value: 'technical_staff', child: Text('Teknik Bakım Ekibi')),
                    DropdownMenuItem(value: 'kitchen_staff', child: Text('Yemekhane / Aşçıbaşı (Salt-Okunur)')),
                    DropdownMenuItem(value: 'DORM_OFFICER', child: Text('Yurt İdaresi Memuru')),
                  ],
                  onChanged: (v) => setD(() => role = v ?? 'FLOOR_REP'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Oluştur')),
          ],
        ),
      ),
    );
    final userVal = u.text.trim();
    final nameVal = n.text.trim();
    final passVal = p.text;
    u.dispose();
    n.dispose();
    p.dispose();
    if (ok == true && userVal.isNotEmpty && nameVal.isNotEmpty && passVal.length >= 6) {
      await widget.api.post('/api/v1/idare/staff-accounts', {
        'username': userVal,
        'displayName': nameVal,
        'password': passVal,
        'staffRole': role,
      });
      _load();
    }
  }

  Future<void> _addAssignment() async {
    if (_staff.isEmpty) return;
    String uid = (_staff.first as Map<String, dynamic>)['id'] as String;
    final selFloors = <int>{};
    final selBlocks = <String>{};
    final lblCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Kat & Blok Sorumlusu Ata'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  value: uid,
                  decoration: const InputDecoration(labelText: 'Görevli'),
                  items: _staff.map((raw) {
                    final s = raw as Map<String, dynamic>;
                    return DropdownMenuItem(value: s['id'] as String, child: Text('${s['display_name']} (@${s['username']})'));
                  }).toList(),
                  onChanged: (v) => setD(() => uid = v ?? uid),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: _floors.map((raw) {
                    final f = raw as Map<String, dynamic>;
                    final fn = (f['floor_number'] as num).toInt();
                    return FilterChip(
                      label: Text('${f['label']}'),
                      selected: selFloors.contains(fn),
                      onSelected: (v) => setD(() => v ? selFloors.add(fn) : selFloors.remove(fn)),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: _blocks.map((raw) {
                    final b = raw as Map<String, dynamic>;
                    final code = '${b['code']}';
                    return FilterChip(
                      label: Text('${b['label']}'),
                      selected: selBlocks.contains(code),
                      onSelected: (v) => setD(() => v ? selBlocks.add(code) : selBlocks.remove(code)),
                    );
                  }).toList(),
                ),
                TextField(controller: lblCtrl, decoration: const InputDecoration(labelText: 'Grup Etiketi (örn: 0. Kat A+B)')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Kaydet')),
          ],
        ),
      ),
    );
    final lbl = lblCtrl.text.trim();
    lblCtrl.dispose();
    if (ok == true) {
      await widget.api.post('/api/v1/idare/building/assignments', {
        'userId': uid,
        'floors': selFloors.toList()..sort(),
        'blocks': selBlocks.toList()..sort(),
        'label': lbl,
      });
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bina / Kat / Blok & Görevliler'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: EdgeInsets.fromLTRB(14, 14, 14, 24 + bottomPad),
                children: [
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          const Expanded(child: Text('Bloklar', style: TextStyle(fontWeight: FontWeight.w900))),
                          TextButton(onPressed: _addBlock, child: const Text('+ Blok')),
                        ]),
                        Wrap(
                          spacing: 6,
                          children: _blocks.map((raw) {
                            final b = raw as Map<String, dynamic>;
                            return InputChip(
                              label: Text('${b['label']}'),
                              onDeleted: () async {
                                await widget.api.delete('/api/v1/idare/building/blocks/${b['id']}');
                                _load();
                              },
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          const Expanded(child: Text('Katlar', style: TextStyle(fontWeight: FontWeight.w900))),
                          TextButton(onPressed: _addFloor, child: const Text('+ Kat')),
                        ]),
                        Wrap(
                          spacing: 6,
                          children: _floors.map((raw) {
                            final f = raw as Map<String, dynamic>;
                            return InputChip(
                              label: Text('${f['label']}'),
                              onDeleted: () async {
                                await widget.api.delete('/api/v1/idare/building/floors/${f['id']}');
                                _load();
                              },
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          const Expanded(child: Text('Personel Hesapları', style: TextStyle(fontWeight: FontWeight.w900))),
                          TextButton(onPressed: _addStaff, child: const Text('+ Personel')),
                        ]),
                        ..._staff.map((raw) {
                          final s = raw as Map<String, dynamic>;
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text('${s['display_name']} (@${s['username']})'),
                            subtitle: Text('${s['effectiveRole'] ?? s['staff_role']}'),
                          );
                        }),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          const Expanded(child: Text('Dinamik Kat/Blok Atamaları', style: TextStyle(fontWeight: FontWeight.w900))),
                          TextButton(onPressed: _addAssignment, child: const Text('+ Ata')),
                        ]),
                        ..._assignments.map((raw) {
                          final a = raw as Map<String, dynamic>;
                          final fl = ((a['floors'] as List?) ?? []).map((x) => '$x. Kat').join(', ');
                          final bl = ((a['blocks'] as List?) ?? []).join('+');
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text('${a['displayName']} (@${a['username']})'),
                            subtitle: Text('${fl.isEmpty ? 'Tüm Katlar' : fl} · ${bl.isEmpty ? 'Tüm Bloklar' : '$bl Blok'}'),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                              onPressed: () async {
                                await widget.api.delete('/api/v1/idare/building/assignments/${a['id']}');
                                _load();
                              },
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
