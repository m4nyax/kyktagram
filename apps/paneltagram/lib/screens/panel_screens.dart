import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

class ModerationTab extends StatefulWidget {
  final SalyaApiClient api;
  const ModerationTab({super.key, required this.api});

  @override
  State<ModerationTab> createState() => _ModerationTabState();
}

class _ModerationTabState extends State<ModerationTab> {
  List<dynamic> _queue = [];
  List<dynamic> _reports = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final q = await widget.api.get('/api/v1/admin/moderation', {'status': 'PENDING'});
      final r = await widget.api.get('/api/v1/admin/reports');
      setState(() {
        _queue = (q['items'] as List?) ?? [];
        _reports = (r['items'] as List?) ?? [];
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _decide(String id, String action) async {
    await widget.api.post('/api/v1/admin/moderation/$id/decide', {'action': action});
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Moderasyon & Şikayetler')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Text('BEKLEYEN KARANTİNA (${_queue.length})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  if (_queue.isEmpty)
                    const SalyaCard(child: Text('Bekleyen karantina içeriği yok.'))
                  else
                    ..._queue.map((raw) {
                      final q = raw as Map<String, dynamic>;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: SalyaCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  SalyaBadge('${q['entity_type']} • Risk ${q['risk_score']}'),
                                  Text('@${q['username']} (Uyarı: ${q['warning_count']})', style: const TextStyle(fontSize: 12)),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text('Neden: ${q['reason']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 4),
                              Text(q['snapshot'].toString(), style: const TextStyle(fontSize: 12, color: Colors.grey)),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  SalyaButton(label: 'Onayla', onPressed: () => _decide(q['id'] as String, 'APPROVE')),
                                  SalyaButton(label: 'Sil', outlined: true, onPressed: () => _decide(q['id'] as String, 'REJECT')),
                                  SalyaButton(label: 'Sil + Uyar', outlined: true, onPressed: () => _decide(q['id'] as String, 'REJECT_AND_WARN')),
                                  SalyaButton(label: 'Sil + Banla', outlined: true, onPressed: () => _decide(q['id'] as String, 'REJECT_AND_BAN')),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  const SizedBox(height: 16),
                  Text('AÇIK ŞİKAYETLER (${_reports.length})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  if (_reports.isEmpty)
                    const SalyaCard(child: Text('Açık şikayet yok.'))
                  else
                    ..._reports.map((r) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: SalyaCard(
                            child: Text('${r['entity_type']} • @${r['reporter_username']}: ${r['reason']}'),
                          ),
                        )),
                ],
              ),
      ),
    );
  }
}

class UsersTab extends StatefulWidget {
  final SalyaApiClient api;
  const UsersTab({super.key, required this.api});

  @override
  State<UsersTab> createState() => _UsersTabState();
}

class _UsersTabState extends State<UsersTab> {
  List<dynamic> _users = [];
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await widget.api.get('/api/v1/admin/users', {'q': _searchCtrl.text.trim()});
    setState(() => _users = (res['items'] as List?) ?? []);
  }

  Future<void> _issueTempCode(String userId) async {
    final res = await widget.api.post('/api/v1/admin/users/$userId/temp-login-code');
    final code = res['tempLoginCode'] as String;
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('15 dk geçici giriş kodu panoya kopyalandı: $code')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Kullanıcılar & Ban')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _searchCtrl,
              decoration: const InputDecoration(hintText: 'Kullanıcı adı, e-posta veya telefon ara...', prefixIcon: Icon(Icons.search)),
              onSubmitted: (_) => _load(),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: _users.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final u = _users[i] as Map<String, dynamic>;
                  final banned = u['status'] == 'BANNED';
                  return SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('@${u['username']} (${u['display_name']})', style: const TextStyle(fontWeight: FontWeight.w800)),
                            SalyaBadge(u['status'] as String),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text('E-posta (Gizli): ${u['email']}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                        Text('Telefon (Gizli): ${u['phone_e164']}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            SalyaButton(label: 'Geçici Giriş Kodu', outlined: true, onPressed: () => _issueTempCode(u['id'] as String)),
                            if (u['role'] != 'SUPER_ADMIN')
                              SalyaButton(
                                label: banned ? 'Banı Kaldır' : 'Banla',
                                outlined: !banned,
                                onPressed: () async {
                                  if (banned) {
                                    await widget.api.post('/api/v1/admin/users/${u['id']}/unban');
                                  } else {
                                    await widget.api.post('/api/v1/admin/users/${u['id']}/ban', {
                                      'reason': 'PanelTagram yönetici kararı',
                                      'blockReRegister': true,
                                    });
                                  }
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
          ),
        ],
      ),
    );
  }
}

class ContentTab extends StatefulWidget {
  final SalyaApiClient api;
  const ContentTab({super.key, required this.api});

  @override
  State<ContentTab> createState() => _ContentTabState();
}

class _ContentTabState extends State<ContentTab> {
  final _dateCtrl = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
  final _breakfastCtrl = TextEditingController(text: 'Haşlanmış Yumurta\nBeyaz Peynir\nZeytin\nÇay');
  final _dinnerCtrl = TextEditingController(text: 'Mercimek Çorbası\nTavuk Sote\nPirinç Pilavı\nAyran');
  final _noteCtrl = TextEditingController(text: 'Ahmet Bican Erkek KYK — Afiyet olsun!');

  Future<void> _saveMenu() async {
    await widget.api.put('/api/v1/admin/menu/${_dateCtrl.text.trim()}', {
      'breakfast': _breakfastCtrl.text.split('\n').where((e) => e.trim().isNotEmpty).toList(),
      'dinner': _dinnerCtrl.text.split('\n').where((e) => e.trim().isNotEmpty).toList(),
      'note': _noteCtrl.text.trim(),
    });
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('KYK Günün Menüsü güncellendi!')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('KYK Menü & Studio Editörü')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Günlük / İleri Tarihli KYK Menüsü', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                TextField(controller: _dateCtrl, decoration: const InputDecoration(labelText: 'Tarih (YYYY-AA-GG)')),
                const SizedBox(height: 10),
                TextField(controller: _breakfastCtrl, maxLines: 4, decoration: const InputDecoration(labelText: 'Kahvaltı (Her satıra 1 yemek)')),
                const SizedBox(height: 10),
                TextField(controller: _dinnerCtrl, maxLines: 4, decoration: const InputDecoration(labelText: 'Akşam Yemeği (Her satıra 1 yemek)')),
                const SizedBox(height: 10),
                TextField(controller: _noteCtrl, decoration: const InputDecoration(labelText: 'Not')),
                const SizedBox(height: 12),
                SalyaButton(label: 'Menüyü Yayınla', onPressed: _saveMenu),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class BroadcastTab extends StatefulWidget {
  final SalyaApiClient api;
  const BroadcastTab({super.key, required this.api});

  @override
  State<BroadcastTab> createState() => _BroadcastTabState();
}

class _BroadcastTabState extends State<BroadcastTab> {
  final _titleCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  bool _loading = false;

  Future<void> _send() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.post('/api/v1/admin/notifications/broadcast', {
        'targetType': 'ALL',
        'title': _titleCtrl.text.trim(),
        'body': _bodyCtrl.text.trim(),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${res['deliveredCount']} kullanıcıya bildirim gönderildi.')));
        _titleCtrl.clear();
        _bodyCtrl.clear();
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('FCM Anlık Bildirim')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(controller: _titleCtrl, decoration: const InputDecoration(labelText: 'Bildirim Başlığı')),
            const SizedBox(height: 12),
            TextField(controller: _bodyCtrl, maxLines: 4, decoration: const InputDecoration(labelText: 'Bildirim Mesajı')),
            const SizedBox(height: 16),
            SalyaButton(label: 'Tüm Öğrencilere Gönder (FCM)', loading: _loading, onPressed: _send),
          ],
        ),
      ),
    );
  }
}

class ServerHealthTab extends StatefulWidget {
  final SalyaApiClient api;
  final VoidCallback onToggleTheme;
  final VoidCallback onLoggedOut;

  const ServerHealthTab({super.key, required this.api, required this.onToggleTheme, required this.onLoggedOut});

  @override
  State<ServerHealthTab> createState() => _ServerHealthTabState();
}

class _ServerHealthTabState extends State<ServerHealthTab> {
  Map<String, dynamic>? _h;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/admin/server/health');
      setState(() => _h = res);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mem = (_h?['memory'] as Map?) ?? {};
    final st = (_h?['storage'] as Map?) ?? {};
    final bat = (_h?['battery'] as Map?) ?? {};
    final stats = (_h?['stats'] as Map?) ?? {};
    final settings = (_h?['settings'] as Map?) ?? {};
    final maint = settings['maintenance_mode'] == 'true';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sunucu Sağlık & Kontrol'),
        actions: [
          IconButton(icon: const Icon(Icons.contrast), tooltip: 'Açık/Koyu Tema', onPressed: widget.onToggleTheme),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () async {
              await widget.api.clearSession();
              widget.onLoggedOut();
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('ESKİ TELEFON SUNUCU METRİKLERİ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 10),
                        Text('Uptime: ${_h?['uptimeSeconds'] ?? 0} sn • CPU (1dk): ${_h?['cpuLoad1m'] ?? 0}'),
                        Text('RAM: Node ${mem['processRssMb'] ?? 0} MB / Sistem ${mem['systemUsedMb'] ?? 0}/${mem['systemTotalMb'] ?? 0} MB'),
                        Text('Disk (45 GB Bütçe): ${st['usedMb'] ?? 0} MB (%${st['usedPercent'] ?? 0} • ${st['level'] ?? 'OK'})'),
                        Text('Pil / Isı: ${bat['available'] == true ? '%${bat['percentage']} • ${bat['temperatureC']}°C (${bat['status']})' : 'Termux:API algılanmadı'}'),
                        Text('Kullanıcılar: ${stats['totalUsers'] ?? 0} • Aktif Oturum: ${stats['activeSessions'] ?? 0} • İstek: ${stats['totalRequestsSinceBoot'] ?? 0}'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  SalyaCard(
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Bakım Modu'),
                      subtitle: const Text('Açıkken öğrenciler geçici bakım ekranı görür'),
                      value: maint,
                      onChanged: (v) async {
                        await widget.api.patch('/api/v1/admin/server/settings', {'maintenance_mode': v.toString()});
                        _load();
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      SalyaButton(
                        label: 'SQLite Yedek Al',
                        onPressed: () async {
                          final r = await widget.api.post('/api/v1/admin/server/backup');
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Yedek alındı: ${r['backupFile']}')));
                          _load();
                        },
                      ),
                      SalyaButton(
                        label: 'TTL Temizlik Çalıştır',
                        outlined: true,
                        onPressed: () async {
                          await widget.api.post('/api/v1/admin/server/cleanup');
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Süresi dolan hikayeler/etkinlikler temizlendi.')));
                          _load();
                        },
                      ),
                      SalyaButton(
                        label: 'Servisi Yeniden Başlat',
                        outlined: true,
                        onPressed: () async {
                          await widget.api.post('/api/v1/admin/server/restart');
                        },
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}
