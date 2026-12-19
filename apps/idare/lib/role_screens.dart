import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

/// 1. Yemekhane / Aşçıbaşı Sıkı Salt-Okunur Ekranı
/// KESİN KURAL: Menü ekleme, düzenleme veya silme butonu KESİNLİKLE yoktur.
class KitchenReadOnlyScreen extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode? themeMode;
  final VoidCallback? onToggleTheme;
  final VoidCallback? onLogout;

  const KitchenReadOnlyScreen({
    super.key,
    required this.api,
    this.themeMode,
    this.onToggleTheme,
    this.onLogout,
  });

  @override
  State<KitchenReadOnlyScreen> createState() => _KitchenReadOnlyScreenState();
}

class _KitchenReadOnlyScreenState extends State<KitchenReadOnlyScreen> {
  Map<String, dynamic>? _data;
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
      final res = await widget.api.get('/api/v1/idare/kitchen/overview');
      if (mounted) setState(() => _data = res);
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
    final todaySum = (_data?['todaySummary'] as Map<String, dynamic>?) ?? {};
    final weekSum = (_data?['weekSummary'] as Map<String, dynamic>?) ?? {};
    final menus = (_data?['menus'] as List?) ?? [];
    final comments = (_data?['comments'] as List?) ?? [];

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Yemekhane · Salt-Okunur'),
          actions: [
            IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
            if (widget.onToggleTheme != null)
              IconButton(
                icon: Icon(widget.themeMode == ThemeMode.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
                onPressed: widget.onToggleTheme,
              ),
            if (widget.onLogout != null)
              IconButton(icon: const Icon(Icons.logout), onPressed: widget.onLogout),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Günlük & Haftalık Menü'),
              Tab(text: 'Yıldız & Yorumlar'),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          bottom: true,
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: SalyaErrorBanner(message: _error!, onRetry: _load),
                    )
                  : TabBarView(
                      children: [
                        // Sekme 1: Menü İnceleme (Salt-Okunur)
                        RefreshIndicator(
                          onRefresh: _load,
                          child: ListView(
                            padding: EdgeInsets.fromLTRB(14, 14, 14, 24 + bottomPad),
                            children: [
                              SalyaCard(
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Bugün Ortalama', style: TextStyle(fontSize: 12)),
                                          Text(
                                            '★ ${todaySum['avgStars'] ?? 0} (${todaySum['votes'] ?? 0} oy)',
                                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Son 7 Gün Ortalama', style: TextStyle(fontSize: 12)),
                                          Text(
                                            '★ ${weekSum['avgStars'] ?? 0} (${weekSum['votes'] ?? 0} oy)',
                                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                              const SalyaBadge('SALT-OKUNUR YETKİ · MENÜ DEĞİŞTİRİLEMEZ'),
                              const SizedBox(height: 12),
                              if (menus.isEmpty)
                                const SalyaEmptyState(
                                  icon: Icons.restaurant_menu_outlined,
                                  title: 'Menü Kaydı Yok',
                                  subtitle: 'Henüz günlük veya haftalık menü girilmemiş.',
                                ),
                              ...menus.map((raw) {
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
                                            Text('${m['menuDate']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                                            const Spacer(),
                                            if (m['menuDate'] == _data?['today']) const SalyaBadge('BUGÜN', inverted: true),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Text('Kahvaltı ${m['breakfastKcal'] != '' ? '(${m['breakfastKcal']})' : ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                                        const SizedBox(height: 4),
                                        Text(bf.isEmpty ? 'Belirtilmedi' : bf.join(' · '), style: TextStyle(fontSize: 13, color: cs.onSurface.withValues(alpha: 0.8))),
                                        const SizedBox(height: 8),
                                        Text('Akşam Yemeği ${m['dinnerKcal'] != '' ? '(${m['dinnerKcal']})' : ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                                        const SizedBox(height: 4),
                                        Text(dn.isEmpty ? 'Belirtilmedi' : dn.join(' · '), style: TextStyle(fontSize: 13, color: cs.onSurface.withValues(alpha: 0.8))),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                        // Sekme 2: Öğrenci Yorumları & Puanlar
                        RefreshIndicator(
                          onRefresh: _load,
                          child: ListView(
                            padding: EdgeInsets.fromLTRB(14, 14, 14, 24 + bottomPad),
                            children: [
                              if (comments.isEmpty)
                                const SalyaEmptyState(
                                  icon: Icons.rate_review_outlined,
                                  title: 'Henüz Yemek Yorumu Yok',
                                  subtitle: 'Öğrenciler menüye yorum yazdığında burada anlık görünür.',
                                ),
                              ...comments.map((raw) {
                                final c = raw as Map<String, dynamic>;
                                final stars = c['user_stars'];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: SalyaCard(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '${c['display_name'] ?? c['username'] ?? 'Öğrenci'} · ${c['menu_date']}',
                                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                                              ),
                                            ),
                                            if (stars != null) SalyaBadge('★ $stars'),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text('${c['body'] ?? ''}', style: const TextStyle(fontSize: 13)),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      ],
                    ),
        ),
      ),
    );
  }
}

/// 2. Teknik Bakım Ekibi & Kat/Blok Sorumlusu Arıza Kuyruğu Ekranı
class TechnicalMaintenanceScreen extends StatefulWidget {
  final SalyaApiClient api;
  final String roleTitle;
  final bool isFloorRep;
  final ThemeMode? themeMode;
  final VoidCallback? onToggleTheme;
  final VoidCallback? onLogout;

  const TechnicalMaintenanceScreen({
    super.key,
    required this.api,
    required this.roleTitle,
    this.isFloorRep = false,
    this.themeMode,
    this.onToggleTheme,
    this.onLogout,
  });

  @override
  State<TechnicalMaintenanceScreen> createState() => _TechnicalMaintenanceScreenState();
}

class _TechnicalMaintenanceScreenState extends State<TechnicalMaintenanceScreen> {
  List<dynamic> _tickets = [];
  List<dynamic> _assignments = [];
  String _statusFilter = '';
  bool _loading = true;
  String? _error;

  static const _statusOptions = [
    ('', 'Tümü'),
    ('NEW', 'Yeni'),
    ('REVIEWING', 'İnceleniyor'),
    ('IN_PROGRESS', 'İşlemde'),
    ('WAITING_PARTS', 'Parça Bekliyor'),
    ('RESOLVED', 'Çözüldü'),
  ];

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
      final q = _statusFilter.isNotEmpty ? {'status': _statusFilter} : null;
      final res = await widget.api.get('/api/v1/idare/tickets', q);
      List<dynamic> assigns = [];
      if (widget.isFloorRep) {
        try {
          final me = await widget.api.get('/api/v1/idare/me');
          assigns = (me['user']?['assignments'] as List?) ?? [];
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _tickets = (res['items'] as List?) ?? [];
          _assignments = assigns;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _updateTicket(Map<String, dynamic> ticket) async {
    String selectedStatus = (ticket['status'] as String?) ?? 'NEW';
    if (selectedStatus == 'OPEN') selectedStatus = 'NEW';
    final noteCtrl = TextEditingController(text: (ticket['admin_note'] as String?) ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Arıza Güncelle · Oda ${ticket['room_no']}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${ticket['category']}: ${ticket['title']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: ['NEW', 'REVIEWING', 'IN_PROGRESS', 'WAITING_PARTS', 'RESOLVED', 'REJECTED'].contains(selectedStatus)
                      ? selectedStatus
                      : 'NEW',
                  decoration: const InputDecoration(labelText: 'Durum Akışı'),
                  items: const [
                    DropdownMenuItem(value: 'NEW', child: Text('Yeni')),
                    DropdownMenuItem(value: 'REVIEWING', child: Text('İnceleniyor')),
                    DropdownMenuItem(value: 'IN_PROGRESS', child: Text('İşlemde')),
                    DropdownMenuItem(value: 'WAITING_PARTS', child: Text('Parça Bekliyor')),
                    DropdownMenuItem(value: 'RESOLVED', child: Text('Çözüldü')),
                    DropdownMenuItem(value: 'REJECTED', child: Text('Reddedildi')),
                  ],
                  onChanged: (v) => setD(() => selectedStatus = v ?? 'NEW'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Teknisyen / Sorumlu Notu'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Kaydet & Bildir')),
          ],
        ),
      ),
    );
    final note = noteCtrl.text.trim();
    noteCtrl.dispose();
    if (ok == true) {
      await widget.api.patch('/api/v1/idare/tickets/${ticket['id']}', {
        'status': selectedStatus,
        'adminNote': note,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Durum güncellendi, öğrenci ve idareye bildirildi.')));
        _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.roleTitle),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
          if (widget.onToggleTheme != null)
            IconButton(
              icon: Icon(widget.themeMode == ThemeMode.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
              onPressed: widget.onToggleTheme,
            ),
          if (widget.onLogout != null)
            IconButton(icon: const Icon(Icons.logout), onPressed: widget.onLogout),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        child: Column(
          children: [
            if (widget.isFloorRep)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                child: SalyaCard(
                  padding: const EdgeInsets.all(10),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      const SalyaBadge('SORUMLU BÖLGEM', inverted: true),
                      if (_assignments.isEmpty)
                        const SalyaBadge('Henüz kat/blok ataması yapılmadı')
                      else
                        ..._assignments.map((a) {
                          final fl = ((a['floors'] as List?) ?? []).map((f) => '$f. Kat').join(', ');
                          final bl = ((a['blocks'] as List?) ?? []).join('+');
                          return SalyaBadge('${fl.isEmpty ? 'Tüm Katlar' : fl} · ${bl.isEmpty ? 'Tüm Bloklar' : '$bl Blok'}');
                        }),
                    ],
                  ),
                ),
              ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: _statusOptions.map((opt) {
                  final active = _statusFilter == opt.$1;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(opt.$2),
                      selected: active,
                      onSelected: (_) {
                        setState(() => _statusFilter = opt.$1);
                        _load();
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Padding(
                          padding: const EdgeInsets.all(16),
                          child: SalyaErrorBanner(message: _error!, onRetry: _load),
                        )
                      : _tickets.isEmpty
                          ? const SalyaEmptyState(
                              icon: Icons.build_circle_outlined,
                              title: 'Arıza Kaydı Yok',
                              subtitle: 'Bu filtrede bekleyen teknik bakım kaydı bulunmuyor.',
                            )
                          : RefreshIndicator(
                              onRefresh: _load,
                              child: ListView.separated(
                                padding: EdgeInsets.fromLTRB(14, 6, 14, 24 + bottomPad),
                                itemCount: _tickets.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 10),
                                itemBuilder: (_, i) {
                                  final t = _tickets[i] as Map<String, dynamic>;
                                  final photoUrl = widget.api.resolveMediaUrl(t['photo_url'] as String?);
                                  final loc = [
                                    if ((t['block_code'] ?? '').toString().isNotEmpty) '${t['block_code']} Blok',
                                    if (t['floor_number'] != null) '${t['floor_number']}. Kat',
                                    'Oda ${t['room_no'] ?? '-'}',
                                  ].join(' · ');
                                  return SalyaCard(
                                    onTap: () => _updateTicket(t),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(loc, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                                            ),
                                            SalyaBadge('${t['statusLabel'] ?? t['status']}', inverted: t['status'] == 'NEW' || t['status'] == 'OPEN'),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text('${t['category']} · ${t['title']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                        const SizedBox(height: 4),
                                        Text('${t['description'] ?? ''}', style: TextStyle(fontSize: 13, color: cs.onSurface.withValues(alpha: 0.8))),
                                        if (photoUrl.isNotEmpty) ...[
                                          const SizedBox(height: 8),
                                          SalyaNetworkImage(
                                            url: photoUrl,
                                            height: 150,
                                            width: double.infinity,
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                        ],
                                        if ((t['admin_note'] ?? '').toString().isNotEmpty) ...[
                                          const SizedBox(height: 6),
                                          Text('Not: ${t['admin_note']}', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.7))),
                                        ],
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 3. Dinamik Bina / Kat / Blok & Görevli Atama Ayarları (İdare + PanelTagram)
class BuildingAndStaffSettingsScreen extends StatefulWidget {
  final SalyaApiClient api;
  const BuildingAndStaffSettingsScreen({super.key, required this.api});

  @override
  State<BuildingAndStaffSettingsScreen> createState() => _BuildingAndStaffSettingsScreenState();
}

class _BuildingAndStaffSettingsScreenState extends State<BuildingAndStaffSettingsScreen> {
  List<dynamic> _blocks = [];
  List<dynamic> _floors = [];
  List<dynamic> _assignments = [];
  List<dynamic> _staff = [];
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
      final res = await widget.api.get('/api/v1/idare/building/config');
      if (mounted) {
        setState(() {
          _blocks = (res['blocks'] as List?) ?? [];
          _floors = (res['floors'] as List?) ?? [];
          _assignments = (res['assignments'] as List?) ?? [];
          _staff = (res['staff'] as List?) ?? [];
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addBlockDialog() async {
    final codeCtrl = TextEditingController();
    final labelCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Yeni Blok Ekle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'Blok Kodu (örn: E)')),
            const SizedBox(height: 8),
            TextField(controller: labelCtrl, decoration: const InputDecoration(labelText: 'Blok Adı (örn: E Blok)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ekle')),
        ],
      ),
    );
    final code = codeCtrl.text.trim().toUpperCase();
    final label = labelCtrl.text.trim();
    codeCtrl.dispose();
    labelCtrl.dispose();
    if (ok == true && code.isNotEmpty) {
      await widget.api.post('/api/v1/idare/building/blocks', {'code': code, 'label': label.isEmpty ? '$code Blok' : label});
      _load();
    }
  }

  Future<void> _addFloorDialog() async {
    final numCtrl = TextEditingController();
    final labelCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Yeni Kat Ekle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: numCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Kat Numarası (örn: 4)')),
            const SizedBox(height: 8),
            TextField(controller: labelCtrl, decoration: const InputDecoration(labelText: 'Kat Adı (örn: 4. Kat)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ekle')),
        ],
      ),
    );
    final fn = int.tryParse(numCtrl.text.trim());
    final label = labelCtrl.text.trim();
    numCtrl.dispose();
    labelCtrl.dispose();
    if (ok == true && fn != null) {
      await widget.api.post('/api/v1/idare/building/floors', {'floorNumber': fn, 'label': label.isEmpty ? '$fn. Kat' : label});
      _load();
    }
  }

  Future<void> _addStaffDialog() async {
    final uCtrl = TextEditingController();
    final nCtrl = TextEditingController();
    final pCtrl = TextEditingController();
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
                TextField(controller: uCtrl, decoration: const InputDecoration(labelText: 'Kullanıcı Adı')),
                const SizedBox(height: 8),
                TextField(controller: nCtrl, decoration: const InputDecoration(labelText: 'Ad Soyad')),
                const SizedBox(height: 8),
                TextField(controller: pCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Şifre (min 6 karakter)')),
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
    final u = uCtrl.text.trim();
    final n = nCtrl.text.trim();
    final p = pCtrl.text;
    uCtrl.dispose();
    nCtrl.dispose();
    pCtrl.dispose();
    if (ok == true && u.isNotEmpty && n.isNotEmpty && p.length >= 6) {
      await widget.api.post('/api/v1/idare/staff-accounts', {
        'username': u,
        'displayName': n,
        'password': p,
        'staffRole': role,
      });
      _load();
    }
  }

  Future<void> _addAssignmentDialog() async {
    if (_staff.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Önce bir Kat/Blok Sorumlusu hesabı oluşturun.')));
      return;
    }
    String selectedUserId = (_staff.first as Map<String, dynamic>)['id'] as String;
    final selectedFloors = <int>{};
    final selectedBlocks = <String>{};
    final labelCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Dinamik Kat & Blok Ataması'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  value: selectedUserId,
                  decoration: const InputDecoration(labelText: 'Görevli Hesabı'),
                  items: _staff.map((raw) {
                    final s = raw as Map<String, dynamic>;
                    return DropdownMenuItem(value: s['id'] as String, child: Text('${s['display_name']} (@${s['username']})'));
                  }).toList(),
                  onChanged: (v) => setD(() => selectedUserId = v ?? selectedUserId),
                ),
                const SizedBox(height: 10),
                const Text('Sorumlu Katlar:', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                Wrap(
                  spacing: 6,
                  children: _floors.map((raw) {
                    final f = raw as Map<String, dynamic>;
                    final fn = (f['floor_number'] as num).toInt();
                    return FilterChip(
                      label: Text('${f['label']}'),
                      selected: selectedFloors.contains(fn),
                      onSelected: (v) => setD(() => v ? selectedFloors.add(fn) : selectedFloors.remove(fn)),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                const Text('Sorumlu Bloklar:', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                Wrap(
                  spacing: 6,
                  children: _blocks.map((raw) {
                    final b = raw as Map<String, dynamic>;
                    final code = '${b['code']}';
                    return FilterChip(
                      label: Text('${b['label']}'),
                      selected: selectedBlocks.contains(code),
                      onSelected: (v) => setD(() => v ? selectedBlocks.add(code) : selectedBlocks.remove(code)),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                TextField(controller: labelCtrl, decoration: const InputDecoration(labelText: 'Açıklama (örn: 1. Kat A+B)')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ata')),
          ],
        ),
      ),
    );
    final lbl = labelCtrl.text.trim();
    labelCtrl.dispose();
    if (ok == true) {
      await widget.api.post('/api/v1/idare/building/assignments', {
        'userId': selectedUserId,
        'floors': selectedFloors.toList()..sort(),
        'blocks': selectedBlocks.toList()..sort(),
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
            : _error != null
                ? Padding(padding: const EdgeInsets.all(16), child: SalyaErrorBanner(message: _error!, onRetry: _load))
                : ListView(
                    padding: EdgeInsets.fromLTRB(14, 14, 14, 24 + bottomPad),
                    children: [
                      // Bloklar
                      SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(child: Text('Bloklar (Dinamik)', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
                                TextButton.icon(onPressed: _addBlockDialog, icon: const Icon(Icons.add, size: 18), label: const Text('Blok Ekle')),
                              ],
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: _blocks.map((raw) {
                                final b = raw as Map<String, dynamic>;
                                return InputChip(
                                  label: Text('${b['label']} (${b['code']})'),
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
                      // Katlar
                      SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(child: Text('Katlar (Dinamik)', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
                                TextButton.icon(onPressed: _addFloorDialog, icon: const Icon(Icons.add, size: 18), label: const Text('Kat Ekle')),
                              ],
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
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
                      // Görevli Hesapları
                      SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(child: Text('Personel & Görevli Hesapları', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
                                TextButton.icon(onPressed: _addStaffDialog, icon: const Icon(Icons.person_add_alt, size: 18), label: const Text('Personel Ekle')),
                              ],
                            ),
                            ..._staff.map((raw) {
                              final s = raw as Map<String, dynamic>;
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text('${s['display_name']} (@${s['username']})', style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: Text('Rol: ${s['effectiveRole'] ?? s['staff_role']}'),
                              );
                            }),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      // Dinamik Kat/Blok Eşleşmeleri
                      SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(child: Text('Kat & Blok Sorumlu Atamaları', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
                                TextButton.icon(onPressed: _addAssignmentDialog, icon: const Icon(Icons.add_link, size: 18), label: const Text('Yeni Atama')),
                              ],
                            ),
                            if (_assignments.isEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 8),
                                child: Text('Henüz atama yok. Varsayılan öneri: Her katta 2 sorumlu (A+B ve C+D).', style: TextStyle(fontSize: 12)),
                              ),
                            ..._assignments.map((raw) {
                              final a = raw as Map<String, dynamic>;
                              final fl = ((a['floors'] as List?) ?? []).map((x) => '$x. Kat').join(', ');
                              final bl = ((a['blocks'] as List?) ?? []).join('+');
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text('${a['displayName']} (@${a['username']})', style: const TextStyle(fontWeight: FontWeight.w800)),
                                subtitle: Text('${fl.isEmpty ? 'Tüm Katlar' : fl} · ${bl.isEmpty ? 'Tüm Bloklar' : '$bl Blok'}${a['label'] != '' ? ' — ${a['label']}' : ''}'),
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
