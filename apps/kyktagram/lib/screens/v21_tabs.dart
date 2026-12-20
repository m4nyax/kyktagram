import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'profile_screen.dart';

/// V2.1.2: Çamaşırhane Sıra & Makine Sayacı Sekmesi
class LaundryTab extends StatelessWidget {
  final SalyaApiClient api;
  final List<dynamic> machines;
  final VoidCallback onRefresh;

  const LaundryTab({super.key, required this.api, required this.machines, required this.onRefresh});

  Future<void> _startDialog(BuildContext context, Map<String, dynamic> m) async {
    int mins = (m['kind'] == 'DRYER') ? 60 : 45;
    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${m['label']} — Süre Başlat', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [30, 45, 60, 90, 120].map((v) {
                  return ChoiceChip(
                    label: Text('$v dk'),
                    selected: mins == v,
                    onSelected: (_) => setSt(() => mins = v),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              SalyaButton(
                label: '$mins Dakika Sayacı Başlat',
                onPressed: () async {
                  try {
                    await api.post('/api/v1/v3/laundry/${m['id']}/start', {'durationMin': mins});
                    if (ctx.mounted) Navigator.pop(ctx);
                    onRefresh();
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
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (machines.isEmpty) {
      return const SalyaEmptyState(icon: Icons.local_laundry_service_outlined, title: 'Makine listesi yok', subtitle: 'Çamaşırhane durumu yükleniyor.');
    }
    return RefreshIndicator(
      onRefresh: () async => onRefresh(),
      child: GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.25,
        ),
        itemCount: machines.length,
        itemBuilder: (ctx, i) {
          final m = machines[i] as Map<String, dynamic>;
          final status = (m['status'] as String?) ?? 'FREE';
          final isMine = m['isMine'] == true;
          final rem = (m['remainingMin'] as num?)?.toInt() ?? 0;

          return SalyaCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(m['kind'] == 'DRYER' ? Icons.dry_cleaning : Icons.local_laundry_service, size: 18),
                    const SizedBox(width: 6),
                    Expanded(child: Text((m['label'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13))),
                  ],
                ),
                const SizedBox(height: 6),
                SalyaBadge(
                  status == 'FREE'
                      ? 'BOŞ'
                      : status == 'DONE'
                          ? 'BİTTİ!'
                          : '$rem dk kaldı',
                  inverted: status != 'FREE',
                ),
                if (status != 'FREE' && m['owner_username'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('@${m['owner_username']}', style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6))),
                  ),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  child: status == 'FREE'
                      ? SalyaButton(label: 'Başlat', outlined: true, onPressed: () => _startDialog(ctx, m))
                      : (isMine || status == 'DONE')
                          ? SalyaButton(
                              label: 'Boşalt',
                              outlined: true,
                              onPressed: () async {
                                await api.post('/api/v1/v3/laundry/${m['id']}/release');
                                onRefresh();
                              },
                            )
                          : const Text('Kullanımda', textAlign: TextAlign.center, style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// V2.1.1: Ortak Sipariş / Sepet Birleştirme Sekmesi
class GroupOrdersTab extends StatelessWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;
  final List<dynamic> orders;
  final VoidCallback onRefresh;

  const GroupOrdersTab({super.key, required this.api, this.realtime, required this.orders, required this.onRefresh});

  Future<void> _createOrderSheet(BuildContext context) async {
    String platform = 'Yemeksepeti';
    String block = 'A Blok';
    int mins = 25;
    final restCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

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
              const Text('Ortak Sipariş / Ortak Taksi Aç', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ('Ortak Taksi', 'KYK → Biga Merkez', 'Taksi bölüşelim (kişi başı uygun)'),
                    ('Ortak Taksi', 'Biga Merkez → KYK', 'Merkezden yurda ortak taksi'),
                    ('Ortak Taksi', 'KYK → Biga Otogar', 'Otogar yönüne ortak taksi'),
                    ('Yemeksepeti', 'Gece Siparişi', 'Sepet alt limiti için ortak arıyorum'),
                  ].map((preset) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      label: Text(preset.$2, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                      onPressed: () {
                        SalyaHaptics.select();
                        setSt(() {
                          platform = preset.$1;
                          restCtrl.text = preset.$2;
                          noteCtrl.text = preset.$3;
                          mins = preset.$1 == 'Ortak Taksi' ? 15 : 25;
                        });
                      },
                    ),
                  )).toList(),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: platform,
                      items: const ['Ortak Taksi', 'Yemeksepeti', 'Getir', 'Trendyol Yemek', 'Migros', 'Diğer']
                          .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                          .toList(),
                      onChanged: (v) {
                        SalyaHaptics.select();
                        setSt(() => platform = v ?? platform);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: block,
                      items: const ['A Blok', 'B Blok', 'Ana Kapı']
                          .map((b) => DropdownMenuItem(value: b, child: Text(b)))
                          .toList(),
                      onChanged: (v) {
                        SalyaHaptics.select();
                        setSt(() => block = v ?? block);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(controller: restCtrl, decoration: const InputDecoration(labelText: 'Güzergah / Restoran / Market')),
              const SizedBox(height: 8),
              TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Not (ör. 2 kişi arıyoruz / 120 TL sepet eksiği)')),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [15, 25, 45, 60].map((v) => ChoiceChip(label: Text('$v dk'), selected: mins == v, onSelected: (_) { SalyaHaptics.select(); setSt(() => mins = v); })).toList(),
              ),
              const SizedBox(height: 12),
              SalyaButton(
                label: 'Paylaşımı Başlat',
                onPressed: () async {
                  try {
                    await api.post('/api/v1/v3/group-orders', {
                      'platform': platform,
                      'restaurant': restCtrl.text.trim(),
                      'blockName': block,
                      'minNote': noteCtrl.text.trim(),
                      'durationMin': mins,
                    });
                    SalyaHaptics.confirm();
                    if (ctx.mounted) Navigator.pop(ctx);
                    onRefresh();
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
  Widget build(BuildContext context) {
    final myId = api.currentUser?['id'];
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: () async => onRefresh(),
          child: orders.isEmpty
              ? const SalyaEmptyState(icon: Icons.delivery_dining_outlined, title: 'Aktif ortak sipariş yok', subtitle: 'Minimum sepeti doldurmak için + butonundan sepet aç.')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 80),
                  itemCount: orders.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (ctx, i) {
                    final o = orders[i] as Map<String, dynamic>;
                    final isMine = o['user_id'] == myId;
                    final joined = o['joined_by_me'] == true;
                    return SalyaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              SalyaBadge((o['platform'] as String?) ?? ''),
                              const SizedBox(width: 6),
                              SalyaBadge((o['block_name'] as String?) ?? '', inverted: true),
                              const Spacer(),
                              Text('${o['member_count'] ?? 0} katılan', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text((o['restaurant'] as String?) ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          if ((o['min_note'] as String?)?.isNotEmpty == true) Text(o['min_note'] as String),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              GestureDetector(
                                onTap: () => Navigator.push(
                                  ctx,
                                  MaterialPageRoute(builder: (_) => ProfileScreen(api: api, realtime: realtime, userIdOrUsername: (o['user_id'] ?? o['username'])?.toString())),
                                ),
                                child: Text('@${o['username']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              ),
                              const Spacer(),
                              if (isMine)
                                SalyaButton(
                                  label: 'Kapat',
                                  outlined: true,
                                  onPressed: () async {
                                    await api.post('/api/v1/v3/group-orders/${o['id']}/close');
                                    onRefresh();
                                  },
                                )
                              else
                                SalyaButton(
                                  label: joined ? 'Katıldın (Çık)' : 'Sepete Katıl',
                                  outlined: joined,
                                  onPressed: () async {
                                    await api.post('/api/v1/v3/group-orders/${o['id']}/join');
                                    onRefresh();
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
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.small(heroTag: 'ord_fab', onPressed: () => _createOrderSheet(context), child: const Icon(Icons.add)),
        ),
      ],
    );
  }
}

/// V2.1.3: Panel Onaylı Anonim İtiraf / Öneri Panosu Sekmesi
class ConfessionsTab extends StatelessWidget {
  final SalyaApiClient api;
  final List<dynamic> confessions;
  final VoidCallback onRefresh;

  const ConfessionsTab({super.key, required this.api, required this.confessions, required this.onRefresh});

  Future<void> _createConfessionSheet(BuildContext context) async {
    String cat = 'İtiraf';
    final bodyCtrl = TextEditingController();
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
              const Text('Anonim İtiraf / Yurt Önerisi', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              const Text('Öğrencilere tamamen anonim görünür. Küfürsüz olması için Panel onayından sonra yayınlanır.', style: TextStyle(fontSize: 11)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: cat,
                items: const ['İtiraf', 'Yemekhane', 'Yurt Önerisi', 'Mizah']
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setSt(() => cat = v ?? cat),
              ),
              const SizedBox(height: 8),
              TextField(controller: bodyCtrl, maxLines: 4, decoration: const InputDecoration(labelText: 'Mesajın')),
              const SizedBox(height: 12),
              SalyaButton(
                label: 'Onaya Gönder',
                onPressed: () async {
                  try {
                    await api.post('/api/v1/v3/confessions', {'category': cat, 'body': bodyCtrl.text.trim()});
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gönderildi! Panel onayından sonra anonim yayınlanacak.')));
                    }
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
  Widget build(BuildContext context) {
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: () async => onRefresh(),
          child: confessions.isEmpty
              ? const SalyaEmptyState(icon: Icons.masks_outlined, title: 'Henüz onaylı itiraf/öneri yok', subtitle: 'İlk anonim paylaşımı yapmak için + butonuna bas.')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 80),
                  itemCount: confessions.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final c = confessions[i] as Map<String, dynamic>;
                    final liked = c['liked_by_me'] == true;
                    return SalyaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              SalyaBadge('Anonim #${c['anon_number']}', inverted: true),
                              const SizedBox(width: 6),
                              SalyaBadge((c['category'] as String?) ?? 'İtiraf'),
                              const Spacer(),
                              InkWell(
                                onTap: () async {
                                  await api.post('/api/v1/v3/confessions/${c['id']}/like');
                                  onRefresh();
                                },
                                child: Row(
                                  children: [
                                    Icon(liked ? Icons.favorite : Icons.favorite_border, size: 18),
                                    const SizedBox(width: 4),
                                    Text('${c['likes_count'] ?? 0}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text((c['body'] as String?) ?? '', style: const TextStyle(fontSize: 14)),
                        ],
                      ),
                    );
                  },
                ),
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.small(heroTag: 'cnf_fab', onPressed: () => _createConfessionSheet(context), child: const Icon(Icons.add)),
        ),
      ],
    );
  }
}

/// V2.1.4: Aynı Bölüm / Ders Çalışma Eşleşmesi Sekmesi
class StudyMatchesTab extends StatelessWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;
  final List<dynamic> matches;
  final VoidCallback onRefresh;

  const StudyMatchesTab({super.key, required this.api, this.realtime, required this.matches, required this.onRefresh});

  Future<void> _createStudySheet(BuildContext context) async {
    final deptCtrl = TextEditingController();
    final courseCtrl = TextEditingController();
    final locCtrl = TextEditingController(text: 'Etüt Salonu');
    final timeCtrl = TextEditingController(text: '20:00 - 23:00');
    final noteCtrl = TextEditingController();

    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Ders Çalışma Arkadaşı Bul', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            TextField(controller: deptCtrl, decoration: const InputDecoration(labelText: 'Bölüm (ör. Bilgisayar Müh. / İktisat)')),
            const SizedBox(height: 8),
            TextField(controller: courseCtrl, decoration: const InputDecoration(labelText: 'Ders Adı (ör. Matematik 1 / Algoritma)')),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: TextField(controller: locCtrl, decoration: const InputDecoration(labelText: 'Yer'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: timeCtrl, decoration: const InputDecoration(labelText: 'Saat'))),
              ],
            ),
            const SizedBox(height: 8),
            TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Not (ör. Vize çıkmış sorular çözüyoruz)')),
            const SizedBox(height: 12),
            SalyaButton(
              label: 'Eşleşme İlanı Aç',
              onPressed: () async {
                try {
                  await api.post('/api/v1/v3/study-matches', {
                    'department': deptCtrl.text.trim(),
                    'courseName': courseCtrl.text.trim(),
                    'locationText': locCtrl.text.trim(),
                    'timeWindow': timeCtrl.text.trim(),
                    'note': noteCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  onRefresh();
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

  @override
  Widget build(BuildContext context) {
    final myId = api.currentUser?['id'];
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: () async => onRefresh(),
          child: matches.isEmpty
              ? const SalyaEmptyState(icon: Icons.school_outlined, title: 'Aktif ders eşleşmesi yok', subtitle: 'Etütte birlikte çalışacak arkadaş bulmak için + butonuna bas.')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 80),
                  itemCount: matches.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (ctx, i) {
                    final m = matches[i] as Map<String, dynamic>;
                    final isMine = m['user_id'] == myId;
                    final joined = m['joined_by_me'] == true;
                    return SalyaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              SalyaBadge((m['department'] as String?) ?? ''),
                              const SizedBox(width: 6),
                              SalyaBadge((m['time_window'] as String?) ?? '', inverted: true),
                              const Spacer(),
                              Text('${m['member_count'] ?? 0} kişi', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text((m['course_name'] as String?) ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          Text('Yer: ${m['location_text'] ?? ''}', style: const TextStyle(fontSize: 12)),
                          if ((m['note'] as String?)?.isNotEmpty == true) Padding(padding: const EdgeInsets.only(top: 4), child: Text(m['note'] as String)),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              GestureDetector(
                                onTap: () => Navigator.push(
                                  ctx,
                                  MaterialPageRoute(builder: (_) => ProfileScreen(api: api, realtime: realtime, userIdOrUsername: (m['user_id'] ?? m['username'])?.toString())),
                                ),
                                child: Text('@${m['username']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              ),
                              const Spacer(),
                              if (isMine)
                                SalyaButton(
                                  label: 'Kapat',
                                  outlined: true,
                                  onPressed: () async {
                                    await api.post('/api/v1/v3/study-matches/${m['id']}/close');
                                    onRefresh();
                                  },
                                )
                              else
                                SalyaButton(
                                  label: joined ? 'Katıldın (Çık)' : 'Beraber Çalış',
                                  outlined: joined,
                                  onPressed: () async {
                                    await api.post('/api/v1/v3/study-matches/${m['id']}/join');
                                    onRefresh();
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
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.small(heroTag: 'std_fab', onPressed: () => _createStudySheet(context), child: const Icon(Icons.add)),
        ),
      ],
    );
  }
}
