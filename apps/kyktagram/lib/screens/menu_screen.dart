import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'profile_screen.dart';
import 'v26_screens.dart';
import 'v4_hub_screens.dart';

/// P1.4 + V2.1: KYK Günün Menüsü + Bugün/Yarın Geçişi + Kalori + Otomatik Çanakkale KYK Kaynağı + 1-5 Yıldız + Yorumlar
class MenuScreen extends StatefulWidget {
  final SalyaApiClient api;
  final SalyaRealtimeClient? realtime;

  const MenuScreen({super.key, required this.api, this.realtime});

  @override
  State<MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends State<MenuScreen> {
  Map<String, dynamic>? _menu;
  List<dynamic> _weekDays = [];
  String _day = 'today'; // today | tomorrow | week
  bool _loading = true;
  bool _isOfflineCache = false;
  final _commentCtrl = TextEditingController();
  int _selectedStars = 0;
  bool _sendingComment = false;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _load();
    _wsSub = widget.realtime?.events.listen((ev) {
      if (ev['type'] == 'MENU_UPDATED') _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    final path = _day == 'week' ? '/api/v1/menu/week' : '/api/v1/menu/today';
    final query = _day == 'tomorrow' ? {'day': 'tomorrow'} : null;

    // 0ms Offline-First: diskte önbellek varsa anında ekrana bas
    if (!silent) {
      final cached = await widget.api.readLocalCache(path, query);
      if (cached != null && mounted) {
        setState(() {
          if (_day == 'week') {
            _weekDays = (cached['days'] as List?) ?? [];
          } else {
            _menu = cached;
          }
          _isOfflineCache = true;
          _loading = false;
        });
      } else if (mounted) {
        setState(() => _loading = true);
      }
    }

    try {
      final res = await widget.api.getCached(path, query);
      if (mounted) {
        setState(() {
          if (_day == 'week') {
            _weekDays = (res['days'] as List?) ?? [];
          } else {
            _menu = res;
          }
          _isOfflineCache = res['_fromCache'] == true;
        });
      }
    } catch (e) {
      if (!silent && mounted && _menu == null && _weekDays.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }


  Future<void> _submitReview() async {
    final date = _menu?['menuDate'] as String?;
    final body = _commentCtrl.text.trim();
    if (date == null) return;
    if (_selectedStars < 1 || _selectedStars > 5) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Lütfen önce 1–5 arası yıldız seçin.')));
      return;
    }
    setState(() => _sendingComment = true);
    try {
      final res = await widget.api.post('/api/v1/menu/$date/review', {
        'rating': _selectedStars,
        'body': body,
      });
      if (mounted) {
        SalyaHaptics.confirm();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res['quarantined'] == true
                  ? 'Değerlendirmen incelemeye alındı.'
                  : 'Puanın ve yorumun kaydedildi! (Günde 1 kez düzenleyebilirsin)',
            ),
          ),
        );
      }
      _load(silent: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _sendingComment = false);
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _commentCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final avg = (_menu?['avgRating'] as num?)?.toDouble() ?? 0.0;
    final count = (_menu?['ratingCount'] as num?)?.toInt() ?? 0;
    final myRating = (_menu?['myRating'] as num?)?.toInt() ?? 0;
    final breakfast = (_menu?['breakfast'] as List?) ?? [];
    final dinner = (_menu?['dinner'] as List?) ?? [];
    final comments = (_menu?['comments'] as List?) ?? [];
    final bKcal = (_menu?['breakfastKcal'] as String?) ?? '';
    final dKcal = (_menu?['dinnerKcal'] as String?) ?? '';
    final source = (_menu?['source'] as String?) ?? '';

    final topInset = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final nowHour = DateTime.now().hour + DateTime.now().minute / 60.0;
    final highlightBreakfast = _day == 'today' && nowHour < 11.5;
    final highlightDinner = _day == 'today' && nowHour >= 11.5 && nowHour < 22.0;
    final isBreakfastServing = nowHour >= 6.5 && nowHour <= 11.0;
    final isDinnerServing = nowHour >= 16.0 && nowHour <= 21.5;
    final accent = SalyaTheme.accentText(context);

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: SalyaGlassAppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('KYK Günün Menüsü'),
            if (_isOfflineCache) ...[
              const SizedBox(width: 8),
              const SalyaBadge('Çevrimdışı', inverted: false),
            ],
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Favori Yemek Uyarısı',
            icon: const Icon(Icons.notifications_active_outlined),
            onPressed: () {
              SalyaHaptics.tap();
              showFavoriteMealsSheet(context, widget.api);
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        edgeOffset: topInset,
        onRefresh: () => _load(),
        child: _loading
            ? Padding(padding: EdgeInsets.only(top: topInset), child: const SalyaListSkeleton())
            : ListView(
                padding: EdgeInsets.fromLTRB(14, topInset + 14, 14, MediaQuery.viewPaddingOf(context).bottom + 104),
                children: [
                  // Bugün / Yarın geçişi
                  Row(
                    children: [
                      Expanded(
                        child: SalyaButton(
                          label: 'Bugün',
                          outlined: _day != 'today',
                          onPressed: () {
                            setState(() => _day = 'today');
                            _load();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SalyaButton(
                          label: 'Yarın',
                          outlined: _day != 'tomorrow',
                          onPressed: () {
                            setState(() => _day = 'tomorrow');
                            _load();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SalyaButton(
                          label: '7 Gün',
                          outlined: _day != 'week',
                          onPressed: () {
                            setState(() => _day = 'week');
                            _load();
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  if (_day != 'week') ...[MealAttendanceCard(api: widget.api, menuDate: _menu?['menuDate'] as String?), const SizedBox(height: 12)],
                  if (_day == 'week') ...[
                    if (_weekDays.isEmpty)
                      const SalyaEmptyState(icon: Icons.calendar_month_outlined, title: 'Haftalık menü yok', subtitle: 'Çanakkale KYK menüsü otomatik çekildiğinde burada 7 gün listelenir.')
                    else
                      ..._weekDays.map((raw) {
                        final d = raw as Map<String, dynamic>;
                        final bf = (d['breakfast'] as List?) ?? [];
                        final dn = (d['dinner'] as List?) ?? [];
                        final dAvg = (d['avgRating'] as num?)?.toDouble() ?? 0;
                        final dVotes = (d['ratingCount'] as num?)?.toInt() ?? 0;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: SalyaCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text((d['menuDate'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                                    const Spacer(),
                                    if (dVotes > 0) SalyaBadge('★ ${dAvg.toStringAsFixed(1)} ($dVotes)'),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text('Kahvaltı: ${bf.isEmpty ? 'Girilmedi' : bf.join(', ')}', style: const TextStyle(fontSize: 12)),
                                const SizedBox(height: 4),
                                Text('Akşam: ${dn.isEmpty ? 'Girilmedi' : dn.join(', ')}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                        );
                      }),
                  ] else ...[
                  // EN ÜSTTE: Günün Genel Ortalama Puanı ve Oylama Kartı
                  SalyaCard(
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((_menu?['dormName'] as String?) ?? 'Ahmet Bican Erkek KYK', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                                  Text('Tarih: ${_menu?['menuDate'] ?? ''}', style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.6))),
                                  if (source == 'AUTO_YURTMENU')
                                    const Padding(
                                      padding: EdgeInsets.only(top: 4),
                                      child: SalyaBadge('Çanakkale KYK Otomatik'),
                                    ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.star, size: 22),
                                    const SizedBox(width: 4),
                                    Text(
                                      count > 0 ? avg.toStringAsFixed(1) : '-',
                                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
                                    ),
                                    const Text(' / 5', style: TextStyle(fontSize: 12)),
                                  ],
                                ),
                                Text('$count öğrenci oyladı', style: TextStyle(fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6))),
                              ],
                            ),
                          ],
                        ),

                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: highlightBreakfast
                        ? BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: accent.withValues(alpha: 0.75), width: 1.5),
                            boxShadow: [
                              BoxShadow(color: accent.withValues(alpha: 0.14), blurRadius: 16, offset: const Offset(0, 4)),
                            ],
                          )
                        : null,
                    child: SalyaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text('SABAH KAHVALTISI', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.6)),
                              if (highlightBreakfast) ...[
                                const SizedBox(width: 8),
                                SalyaPulsingDot(color: accent, size: 6),
                                const SizedBox(width: 4),
                                Text(
                                  isBreakfastServing ? 'SERVİSTE' : 'SIRADAKİ',
                                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: accent),
                                ),
                              ],
                              const Spacer(),
                              if (bKcal.isNotEmpty) SalyaBadge(bKcal),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (breakfast.isEmpty)
                            const Text('Henüz girilmedi.')
                          else
                            ...breakfast.map((item) => Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 3),
                                  child: Text('• $item', style: const TextStyle(fontSize: 14)),
                                )),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    decoration: highlightDinner
                        ? BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: accent.withValues(alpha: 0.75), width: 1.5),
                            boxShadow: [
                              BoxShadow(color: accent.withValues(alpha: 0.14), blurRadius: 16, offset: const Offset(0, 4)),
                            ],
                          )
                        : null,
                    child: SalyaCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text('AKŞAM YEMEĞİ', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.6)),
                              if (highlightDinner) ...[
                                const SizedBox(width: 8),
                                SalyaPulsingDot(color: accent, size: 6),
                                const SizedBox(width: 4),
                                Text(
                                  isDinnerServing ? 'SERVİSTE' : 'SIRADAKİ',
                                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: accent),
                                ),
                              ],
                              const Spacer(),
                              if (dKcal.isNotEmpty) SalyaBadge(dKcal),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (dinner.isEmpty)
                            const Text('Henüz girilmedi.')
                          else
                            ...dinner.map((item) => Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 3),
                                  child: Text('• $item', style: const TextStyle(fontSize: 14)),
                                )),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SalyaCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.rate_review_outlined, size: 20),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text('Günün Menüsünü Değerlendir', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                            ),
                            SalyaBadge(myRating > 0 ? 'Güncellenebilir' : 'Günde 1 Hak'),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _selectedStars > 0
                              ? 'Seçili puanın: $_selectedStars / 5 yıldız'
                              : 'Yıldız seçip (zorunlu) tek yorumunu bırakabilirsin:',
                          style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.7)),
                        ),
                        const SizedBox(height: 8),
                        SalyaStarBar(
                          rating: _selectedStars,
                          onSelect: (stars) => setState(() => _selectedStars = stars),
                          size: 32,
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _commentCtrl,
                          maxLines: 2,
                          maxLength: 400,
                          decoration: const InputDecoration(
                            hintText: 'Bugünkü yemekler nasıldı? (isteğe bağlı, günde 1 yorum)',
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: SalyaButton(
                            label: myRating > 0 ? 'Değerlendirmemi Güncelle' : 'Puanla & Yorumu Gönder',
                            loading: _sendingComment,
                            onPressed: _submitReview,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('Öğrenci Değerlendirmeleri (${comments.length})', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 12),
                  if (comments.isEmpty)
                    Text('Henüz yorum yapılmadı.', style: TextStyle(color: cs.onSurface.withValues(alpha: 0.6)))
                  else
                    ...comments.map((raw) {
                      final c = raw as Map<String, dynamic>;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SalyaCard(
                          padding: const EdgeInsets.all(10),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ProfileScreen(
                                api: widget.api,
                                realtime: widget.realtime,
                                userIdOrUsername: (c['user_id'] as String?) ?? (c['username'] as String),
                              ),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SalyaAvatar(
                                imageUrl: widget.api.resolveMediaUrl(c['avatar_url'] as String?),
                                fallbackText: (c['username'] as String?) ?? '?',
                                radius: 16,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                        spacing: 6,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Text('@${c['username']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                                          if (((c['rating'] as num?)?.toInt() ?? 0) > 0)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                              decoration: BoxDecoration(
                                                color: cs.primary.withValues(alpha: 0.12),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                '★ ${c['rating']}/5',
                                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: cs.primary),
                                              ),
                                            ),
                                          if ((c['custom_badge'] as String?)?.isNotEmpty == true)
                                            SalyaBadge(c['custom_badge'] as String, inverted: true),
                                        ],
                                      ),
                                    const SizedBox(height: 2),
                                    Text((c['body'] as String?) ?? '', style: const TextStyle(fontSize: 13)),
                                  ],
                                ),
                              ),
                              if (c['user_id'] == widget.api.currentUser?['id'])
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 18),
                                  tooltip: 'Yorumu Sil',
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: const Text('Menü Yorumunu Sil'),
                                        content: const Text('Bu yorumu kalıcı olarak silmek istediğinize emin misiniz?'),
                                        actions: [
                                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
                                          SalyaButton(label: 'Sil', onPressed: () => Navigator.pop(ctx, true)),
                                        ],
                                      ),
                                    );
                                    if (ok != true) return;
                                    try {
                                      await widget.api.delete('/api/v1/menu/comments/${c['id']}');
                                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Yorum silindi.')));
                                      _load(silent: true);
                                    } catch (e) {
                                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                                    }
                                  },
                                ),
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
