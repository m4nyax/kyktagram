import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import '../services/smart_reminders_service.dart';
import 'laundry_qr_card.dart';

/// V2.4.0: Kapsamlı Çamaşırhane Randevu Takvimi (Görevli adı, saatlik slotlar, zincirli kurutma, yedek sırası)
class LaundryCalendarTab extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const LaundryCalendarTab({super.key, required this.api, this.realtime});

  @override
  State<LaundryCalendarTab> createState() => _LaundryCalendarTabState();
}

class _LaundryCalendarTabState extends State<LaundryCalendarTab> {
  StreamSubscription? _wsSub;
  int _dayOffset = 0;
  int _qrTick = 0;
  bool _loading = true;
  Map<String, dynamic> _config = {};
  Map<String, dynamic>? _onDutyStaff;
  Map<String, dynamic>? _weeklyQuota;
  List<dynamic> _slots = [];
  List<dynamic> _myBookings = [];
  List<dynamic> _lostItems = [];

  String _dateKeyForOffset(int offset) {
    final tr = DateTime.now().toUtc().add(const Duration(hours: 3)).add(Duration(days: offset));
    final y = tr.year.toString().padLeft(4, '0');
    final m = tr.month.toString().padLeft(2, '0');
    final d = tr.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _dayChipLabel(int offset) {
    if (offset == 0) return 'Bugün';
    if (offset == 1) return 'Yarın';
    final tr = DateTime.now().toUtc().add(const Duration(hours: 3)).add(Duration(days: offset));
    const wdNames = {1: 'Pzt', 2: 'Sal', 3: 'Çar', 4: 'Per', 5: 'Cum', 6: 'Cmt', 7: 'Paz'};
    final d = tr.day.toString().padLeft(2, '0');
    final m = tr.month.toString().padLeft(2, '0');
    return '${wdNames[tr.weekday] ?? ''} $d.$m';
  }

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'laundry:state_changed' ||
          ev['type'] == 'LAUNDRY_MACHINES_UPDATED' ||
          (ev['type'] == 'V3_UPDATED' && ev['section'] == 'LAUNDRY')) {
        _load(silent: true);
      }
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/laundry/schedule', {'date': _dateKeyForOffset(_dayOffset)});
      if (mounted) {
        setState(() {
          _config = (res['config'] as Map<String, dynamic>?) ?? {};
          _onDutyStaff = res['onDutyStaff'] as Map<String, dynamic>?;
          _weeklyQuota = res['weeklyQuotaStatus'] as Map<String, dynamic>?;
          _slots = (res['slots'] as List?) ?? [];
          _myBookings = (res['myBookings'] as List?) ?? [];
          _lostItems = (res['lostItems'] as List?) ?? [];
          _qrTick++;
        });
      }
    } catch (e) {
      if (!silent && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openBookSheet(Map<String, dynamic> slot) async {
    final freeW = (slot['freeWashers'] as num?)?.toInt() ?? 0;
    final freeD = (slot['freeDryers'] as num?)?.toInt() ?? 0;
    final nextFreeD = (slot['nextSlotFreeDryers'] as num?)?.toInt() ?? 0;
    final nextTotalD = (slot['nextSlotTotalDryers'] as num?)?.toInt() ?? ((slot['totalDryers'] as num?)?.toInt() ?? 0);
    final nextStart = slot['nextSlotStartTime'] as String?;
    final nextAvailDry = slot['nextAvailableDryTime'] as String?;

    String kind = freeW > 0 ? 'WASH' : 'DRY';
    bool chainDry = freeW > 0 && nextFreeD > 0;

    final rawSaved = ((widget.api.currentUser?['block_room'] as String?) ?? '').trim();
    String initRoom = ((widget.api.currentUser?['room_code'] as String?) ?? '').trim();
    String initBed = ((widget.api.currentUser?['bed_no'] as String?) ?? '').trim();
    if (initRoom.isEmpty && rawSaved.isNotEmpty) {
      final m = RegExp(r'^(.+?)\s+([1-4])$').firstMatch(rawSaved);
      if (m != null) {
        initRoom = m.group(1)!.trim();
        initBed = m.group(2)!;
      } else {
        initRoom = rawSaved;
      }
    }
    final roomCtrl = TextEditingController(text: initRoom);
    String bedNo = ['1', '2', '3', '4'].contains(initBed) ? initBed : '1';
    bool saving = false;

    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => SafeArea(
          top: false,
          bottom: true,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.viewPaddingOf(ctx).bottom + 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Randevu Al · ${_dayChipLabel(_dayOffset)} ${slot['startTime']} - ${slot['endTime']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(
                  'Yıkama ${_config['washMin'] ?? 60} dk · Kurutma ${_config['dryMin'] ?? 45} dk · Haftalık limit ${_config['weeklyQuota'] ?? 1}',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'WASH', label: Text('Yıkama ($freeW boş)'), enabled: freeW > 0),
                    ButtonSegment(value: 'DRY', label: Text('Kurutma ($freeD boş)'), enabled: freeD > 0),
                  ],
                  selected: {kind},
                  onSelectionChanged: (s) => setSt(() => kind = s.first),
                ),
                if (kind == 'WASH') ...[
                  const SizedBox(height: 8),
                  if (nextStart != null && nextFreeD > 0)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Hemen ardından Kurutma ayır ($nextStart)', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                      subtitle: Text('$nextStart saatinde $nextFreeD/$nextTotalD kurutma makinesi boş.', style: const TextStyle(fontSize: 11)),
                      value: chainDry,
                      onChanged: (v) => setSt(() => chainDry = v),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        nextStart == null
                            ? 'Bu son seans olduğu için ardından kurutma ayıramazsın; sadece Yıkama alabilirsin.'
                            : '$nextStart kurutma makineleri dolu. Sadece Yıkama alabilir${nextAvailDry != null ? ' veya $nextAvailDry saatine ayrıca kurutma seçebilirsin' : ' veya kurutma yedek sırasına girebilirsin'}.',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: roomCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(labelText: 'Oda No * (örn: A-415)'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 1,
                      child: DropdownButtonFormField<String>(
                        initialValue: bedNo,
                        decoration: const InputDecoration(labelText: 'Yatak No *'),
                        items: const [
                          DropdownMenuItem(value: '1', child: Text('1')),
                          DropdownMenuItem(value: '2', child: Text('2')),
                          DropdownMenuItem(value: '3', child: Text('3')),
                          DropdownMenuItem(value: '4', child: Text('4')),
                        ],
                        onChanged: (v) => setSt(() => bedNo = v ?? '1'),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 14),
              SalyaButton(
                label: 'Randevuyu Onayla',
                loading: saving,
                onPressed: () async {
                  setSt(() => saving = true);
                  try {
                    final cleanRoom = roomCtrl.text.trim().toUpperCase();
                    if (cleanRoom.isEmpty) {
                      setSt(() => saving = false);
                      if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Lütfen oda numaranı gir (örn: A-415).')));
                      return;
                    }
                    final combinedRoom = '$cleanRoom $bedNo';
                    if (rawSaved != combinedRoom) {
                      try {
                        await widget.api.patch('/api/v1/users/me/settings', {'roomCode': cleanRoom, 'bedNo': bedNo, 'blockRoom': combinedRoom});
                        await widget.api.updateCachedUser({'room_code': cleanRoom, 'bed_no': bedNo, 'block_room': combinedRoom});
                      } catch (_) {}
                    }
                    final fp = await LaundryDeviceFp.getOrCreate();
                    final res = await widget.api.post('/api/v1/laundry/bookings', {
                      'deviceFingerprint': fp,
                      'bookingDate': _dateKeyForOffset(_dayOffset),
                      'startTime': slot['startTime'],
                      'kind': kind,
                      'chainDry': kind == 'WASH' && chainDry && nextFreeD > 0,
                      'roomNo': combinedRoom,
                    });
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      final extra = res['dryBooking'] != null ? ' + Kurutma (${res['dryBooking']['startTime']})' : '';
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Randevu onaylandı: ${res['machineLabel']} (${res['startTime']})$extra')),
                      );
                    }
                    _load(silent: true);
                  } catch (e) {
                    setSt(() => saving = false);
                    if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                  }
                },
              ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _joinWaitlist(String startTime) async {
    try {
      await widget.api.post('/api/v1/laundry/waitlist', {
        'bookingDate': _dateKeyForOffset(_dayOffset),
        'startTime': startTime,
        'kind': 'WASH',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$startTime için yedek sırasına eklendin. Yer açılınca bildirim gelecek!')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _cancelBooking(String id) async {
    try {
      await widget.api.delete('/api/v1/laundry/bookings/$id');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Randevun iptal edildi.')));
      _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  String _statusTr(String? s) {
    switch (s) {
      case 'BOOKED':
        return 'Randevu Alındı';
      case 'WASHING':
        return 'Yıkamada';
      case 'WASH_DONE':
        return 'Yıkama Bitti';
      case 'DRYING':
        return 'Kurutmada';
      case 'DONE':
        return 'Kurutma Bitti';
      case 'COMPLETED':
        return 'Teslim Edildi';
      case 'NO_SHOW':
        return 'Gelmedi';
      default:
        return s ?? '';
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isClosed = _config['isClosed'] == true;
    return RefreshIndicator(
      onRefresh: () => _load(),
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + MediaQuery.viewPaddingOf(context).bottom),
              children: [
                LaundryStudentQrBanner(
                  key: ValueKey(_qrTick),
                  api: widget.api,
                  onChanged: () => _load(silent: true),
                ),
                SalyaCard(
                  child: Row(
                    children: [
                      const Icon(Icons.badge_outlined, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Nöbetçi Çamaşırhane Görevlisi', style: TextStyle(fontSize: 11)),
                            Text(
                              _onDutyStaff != null ? (_onDutyStaff!['displayName'] as String? ?? 'Görevli') : 'Şu an aktif nöbetçi seçilmedi',
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                            ),
                          ],
                        ),
                      ),
                      SalyaBadge('${_config['openHour'] ?? '08:00'}-${_config['closeHour'] ?? '22:00'}'),
                    ],
                  ),
                ),
                if (isClosed) ...[
                  const SizedBox(height: 8),
                  SalyaCard(
                    child: Text(
                      'Çamaşırhane şu an kapalı: ${_config['closedReason'] ?? 'Bakım / Kesinti'}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
                if (_lostItems.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('Çamaşırhanede Unutulan Eşyalar', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                  const SizedBox(height: 6),
                  ..._lostItems.map((raw) {
                    final it = raw as Map<String, dynamic>;
                    final pUrl = widget.api.resolveMediaUrl(it['photo_url'] as String?);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SalyaCard(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (pUrl.isNotEmpty) ...[
                              GestureDetector(
                                onTap: () => SalyaPhotoLightbox.open(context, imageUrls: [pUrl], caption: '${it['machine_label']} · ${it['item_type']}'),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.network(pUrl, width: 52, height: 52, fit: BoxFit.cover),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ] else
                              const Padding(
                                padding: EdgeInsets.only(right: 10, top: 2),
                                child: Icon(Icons.checkroom_outlined, size: 22),
                              ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${it['machine_label'] ?? ''} · ${it['item_type'] ?? ''}',
                                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                                        ),
                                      ),
                                      SalyaBadge(it['target_mode'] == 'USER' ? 'Sana Özel' : 'Duyuru', inverted: true),
                                    ],
                                  ),
                                  if ((it['description'] as String?)?.isNotEmpty == true) ...[
                                    const SizedBox(height: 3),
                                    Text(it['description'] as String, style: const TextStyle(fontSize: 12)),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
                if (_weeklyQuota != null) ...[
                  const SizedBox(height: 12),
                  Builder(builder: (context) {
                    final cs = Theme.of(context).colorScheme;
                    final qs = _weeklyQuota!;
                    final canBook = qs['canBook'] != false;
                    final msg = (qs['message'] ?? '').toString();
                    return Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: canBook ? cs.surface : cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: canBook ? cs.outline : cs.primary,
                          width: canBook ? 1 : 1.5,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            canBook ? Icons.verified_outlined : Icons.event_busy_outlined,
                            size: 18,
                            color: cs.onSurface,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              msg,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: canBook ? FontWeight.w500 : FontWeight.w700,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
                if (_myBookings.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  const Text('Aktif Randevularım', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                  const SizedBox(height: 6),
                  ..._myBookings.map((raw) {
                    final b = raw as Map<String, dynamic>;
                    final canCancel = b['status'] == 'BOOKED';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SalyaCard(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${b['booking_date']} · ${b['start_time']} - ${b['end_time']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                  Text('${b['machine_label']} · ${b['kind'] == 'DRY' ? 'Kurutma' : 'Yıkama'}', style: const TextStyle(fontSize: 12)),
                                  const SizedBox(height: 4),
                                  SalyaBadge(_statusTr(b['status'] as String?), inverted: true),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Bitime 5 dk kala yerel alarm kur',
                              icon: const Icon(Icons.timer_outlined, size: 20),
                              onPressed: () async {
                                await SmartRemindersService.scheduleLaundryCountdown(
                                  durationMinutes: 55,
                                  machineLabel: '${b['machine_label'] ?? 'Makine'}',
                                );
                                SalyaHaptics.confirm();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('${b['machine_label'] ?? 'Makine'} için bitime 5 dk kala hatırlatıcı kuruldu!')),
                                  );
                                }
                              },
                            ),
                            if (canCancel)
                              TextButton(
                                onPressed: () {
                                  SalyaHaptics.tap();
                                  _cancelBooking(b['id'] as String);
                                },
                                child: const Text('İptal Et'),
                              ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
                const SizedBox(height: 12),
                Builder(
                  builder: (ctx) {
                    final cs = Theme.of(ctx).colorScheme;
                    Widget dayChip(String text, int offset) {
                      final sel = _dayOffset == offset;
                      return ChoiceChip(
                        label: Text(
                          text,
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
                          setState(() => _dayOffset = offset);
                          _load();
                        },
                      );
                    }
                    return Row(
                      children: [
                        dayChip(_dayChipLabel(0), 0),
                        const SizedBox(width: 8),
                        dayChip(_dayChipLabel(1), 1),
                        const SizedBox(width: 8),
                        dayChip(_dayChipLabel(2), 2),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),
                ..._slots.map((raw) {
                  final sl = raw as Map<String, dynamic>;
                  final freeW = (sl['freeWashers'] as num?)?.toInt() ?? 0;
                  final totalW = (sl['totalWashers'] as num?)?.toInt() ?? 0;
                  final freeD = (sl['freeDryers'] as num?)?.toInt() ?? 0;
                  final totalD = (sl['totalDryers'] as num?)?.toInt() ?? 0;
                  final hasMine = sl['myBookingId'] != null;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SalyaCard(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 68,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${sl['startTime']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                                Text('${sl['endTime']}', style: const TextStyle(fontSize: 11)),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    SalyaBadge('Yıkama: $freeW/$totalW boş', inverted: freeW > 0),
                                    SalyaBadge('Kurutma: $freeD/$totalD boş', inverted: freeD > 0),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (hasMine)
                            const SalyaBadge('Senin Sıran', inverted: true)
                          else if (freeW > 0 || freeD > 0)
                            SalyaButton(label: (_weeklyQuota?['canBook'] == false) ? 'Haftalık Hak Doldu' : 'Randevu Al', onPressed: (isClosed || _weeklyQuota?['canBook'] == false) ? null : () => _openBookSheet(sl))
                          else
                            SalyaButton(label: 'Yedek Sıra', outlined: true, onPressed: () => _joinWaitlist(sl['startTime'] as String)),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
    );
  }
}

/// V2.4.0: Oda Arıza Bildirimi & İdareye Gizli Talep / Öneri Kutusu Sekmesi
class DormManagementStudentTab extends StatefulWidget {
  final SalyaApiClient api;

  const DormManagementStudentTab({super.key, required this.api});

  @override
  State<DormManagementStudentTab> createState() => _DormManagementStudentTabState();
}

class _DormManagementStudentTabState extends State<DormManagementStudentTab> {
  bool _loading = true;
  List<dynamic> _tickets = [];
  List<dynamic> _feedback = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await Future.wait([
        widget.api.get('/api/v1/tickets'),
        widget.api.get('/api/v1/management/feedback'),
      ]);
      if (mounted) {
        setState(() {
          _tickets = (res[0]['items'] as List?) ?? [];
          _feedback = (res[1]['items'] as List?) ?? [];
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openTicketSheet() async {
    final roomCtrl = TextEditingController(text: (widget.api.currentUser?['block_room'] as String?) ?? '');
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String category = 'Elektrik / Priz';
    File? photo;
    bool sending = false;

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
              const Text('Oda Arıza / Teknik Talep Bildir', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: TextField(controller: roomCtrl, decoration: const InputDecoration(labelText: 'Oda No (örn: A-204)'))),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: category,
                      items: const ['Elektrik / Priz', 'Su / Tesisat', 'İnternet / Wi-Fi', 'Isıtma / Petek', 'Mobilya / Dolap', 'Diğer']
                          .map((c) => DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(fontSize: 13))))
                          .toList(),
                      onChanged: (v) => setSt(() => category = v ?? category),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Kısa Başlık (örn: Lavabo damlatıyor)')),
              const SizedBox(height: 8),
              TextField(controller: descCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Detaylı Açıklama')),
              const SizedBox(height: 10),
              Row(
                children: [
                  SalyaButton(
                    label: photo == null ? 'Fotoğraf (Opsiyonel)' : '1 Foto Seçildi',
                    outlined: true,
                    onPressed: () async {
                      final edited = await SalyaPhotoPicker.pickAndEdit(
                        ctx,
                        mode: SalyaCropMode.post,
                        title: 'Arıza / Destek Fotoğrafı',
                      );
                      if (edited != null) setSt(() => photo = edited);
                    },
                  ),
                  const Spacer(),
                  SalyaButton(
                    label: 'Bildir',
                    loading: sending,
                    onPressed: () async {
                      setSt(() => sending = true);
                      try {
                        await widget.api.postMultipart(
                          '/api/v1/tickets',
                          fields: {
                            'roomNo': roomCtrl.text.trim(),
                            'category': category,
                            'title': titleCtrl.text.trim(),
                            'description': descCtrl.text.trim(),
                          },
                          imageFiles: photo != null ? [photo!] : [],
                          fileField: 'photo',
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Arıza kaydın yurt idaresine iletildi.')));
                        _load();
                      } catch (e) {
                        setSt(() => sending = false);
                        if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openFeedbackSheet() async {
    final subjCtrl = TextEditingController();
    final bodyCtrl = TextEditingController();
    String category = 'Genel';
    bool sending = false;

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
              const Text('Yurt İdaresine Gizli Talep / Öneri', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              const Text('Diğer öğrenciler görmez, yalnızca yurt idaresine iletilir.', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: category,
                items: const ['Genel', 'Yemekhane', 'Etüt Salonu', 'Temizlik', 'Güvenlik', 'Öneri']
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setSt(() => category = v ?? category),
              ),
              const SizedBox(height: 8),
              TextField(controller: subjCtrl, decoration: const InputDecoration(labelText: 'Konu')),
              const SizedBox(height: 8),
              TextField(controller: bodyCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Mesajın')),
              const SizedBox(height: 12),
              SalyaButton(
                label: 'İdareye Gönder',
                loading: sending,
                onPressed: () async {
                  setSt(() => sending = true);
                  try {
                    await widget.api.post('/api/v1/management/feedback', {
                      'category': category,
                      'subject': subjCtrl.text.trim(),
                      'body': bodyCtrl.text.trim(),
                    });
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Talebin yurt idaresine iletildi.')));
                    _load();
                  } catch (e) {
                    setSt(() => sending = false);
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

  String _ticketTr(String? s) {
    switch (s) {
      case 'OPEN':
        return 'Açık';
      case 'IN_PROGRESS':
        return 'İncelemede';
      case 'RESOLVED':
        return 'Çözüldü';
      case 'REJECTED':
        return 'Reddedildi';
      default:
        return s ?? '';
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Row(
                  children: [
                    Expanded(child: SalyaButton(label: '+ Arıza Bildir', onPressed: _openTicketSheet)),
                    const SizedBox(width: 8),
                    Expanded(child: SalyaButton(label: '+ İdareye Yaz', outlined: true, onPressed: _openFeedbackSheet)),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('Oda Arıza Taleplerim', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 6),
                if (_tickets.isEmpty)
                  const SalyaCard(child: Text('Henüz oluşturduğun bir arıza talebi yok.', style: TextStyle(fontSize: 13)))
                else
                  ..._tickets.map((raw) {
                    final t = raw as Map<String, dynamic>;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(child: Text('Oda ${t['room_no']} · ${t['title']}', style: const TextStyle(fontWeight: FontWeight.w800))),
                                SalyaBadge(_ticketTr(t['status'] as String?), inverted: true),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text((t['description'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
                            if ((t['admin_note'] as String?)?.isNotEmpty == true) ...[
                              const SizedBox(height: 6),
                              Text('Teknik Not: ${t['admin_note']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ],
                          ],
                        ),
                      ),
                    );
                  }),
                const SizedBox(height: 14),
                const Text('İdareye Gönderdiğim Talepler', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 6),
                if (_feedback.isEmpty)
                  const SalyaCard(child: Text('Henüz yurt idaresine gönderdiğin bir talep yok.', style: TextStyle(fontSize: 13)))
                else
                  ..._feedback.map((raw) {
                    final f = raw as Map<String, dynamic>;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SalyaCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(child: Text((f['subject'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w800))),
                                SalyaBadge((f['status'] as String?) ?? 'NEW'),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text((f['body'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
                            if ((f['admin_reply'] as String?)?.isNotEmpty == true) ...[
                              const SizedBox(height: 6),
                              Text('İdare Yanıtı: ${f['admin_reply']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ],
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
    );
  }
}
