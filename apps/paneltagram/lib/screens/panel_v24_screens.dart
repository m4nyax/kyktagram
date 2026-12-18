import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

/// V2.4.0: PanelTagram Çamaşırhane Görevli/Ayar + Oda Arıza + İdareye Talepler Kontrol Ekranı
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
  List<dynamic> _tickets = [];
  List<dynamic> _feedback = [];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 3, vsync: this);
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await Future.wait([
        widget.api.get('/api/v1/admin/laundry/staff'),
        widget.api.get('/api/v1/admin/laundry/report'),
        widget.api.get('/api/v1/admin/tickets'),
        widget.api.get('/api/v1/admin/management/feedback'),
      ]);
      if (mounted) {
        setState(() {
          _staff = (res[0]['items'] as List?) ?? [];
          _cfg = (res[0]['config'] as Map<String, dynamic>?) ?? {};
          _report = res[1];
          _tickets = (res[2]['items'] as List?) ?? [];
          _feedback = (res[3]['items'] as List?) ?? [];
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Çamaşırhane & Yurt İdaresi'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
        bottom: TabBar(
          controller: _tabCtrl,
          tabs: [
            Tab(text: 'Çamaşır (${_staff.length})'),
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
                    const Text('Çamaşırhane Görevli Hesapları (/camasirhane-ekrani)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                    const SizedBox(height: 6),
                    ..._staff.map((raw) {
                      final s = raw as Map<String, dynamic>;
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
                                    Text(s['is_on_duty'] == 1 ? 'Nöbette (Öğrencide görünüyor)' : 'Nöbet dışı', style: const TextStyle(fontSize: 12)),
                                  ],
                                ),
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

                // 2. Oda Arızaları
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

                // 3. İdareye Talepler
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
