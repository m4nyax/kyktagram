import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'package:url_launcher/url_launcher.dart';

class StudioScreen extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode themeMode;
  final Future<void> Function(ThemeMode) onThemeChanged;
  final VoidCallback onLoggedOut;

  const StudioScreen({
    super.key,
    required this.api,
    required this.themeMode,
    required this.onThemeChanged,
    required this.onLoggedOut,
  });

  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends State<StudioScreen> {
  static const _fallbackProducts = [
    {
      'slug': 'odakcpt',
      'name': 'Odak-CPT',
      'tagline': 'Dikkat, Zamanlama & Dürtüsellik Ölçümü',
      'description': 'Görsel ve işitsel çeldiricilerle sürekli performans (CPT) odak testi, 20 hedef uyaran şekli, renk körü dostu mod, detaylı PDF raporlama ve %100 cihaz içi KVKK uyumlu çalışma.',
      'asset': 'assets/logos/odakcpt.jpg',
    },
    {
      'slug': 'vara',
      'name': 'Vara',
      'tagline': 'Kişisel Kütüphane, Okuma & Vara AI',
      'description': 'Kitap, manga ve çizgi roman kütüphanesi; barkod/ISBN & OCR alıntı tarama, 12 stüdyo ortam sesi, PDF okuyucu ve çevrimdışı Vara AI.',
      'asset': 'assets/logos/vara.jpg',
    },
    {
      'slug': 'salyaspotlog',
      'name': 'SalyaSpotLog',
      'tagline': 'Müzik & Dinleme Günlüğü',
      'description': 'Dinleme geçmişinizi ve müzik alışkanlıklarınızı takip edin; favori parçalarınızı ve istatistiklerinizi düzenli biçimde görüntüleyin.',
      'asset': 'assets/logos/salyaspotlog.jpg',
    },
    {
      'slug': 'salyakasa',
      'name': 'SalyaKasa',
      'tagline': 'Gelir, Gider & Bütçe Takibi',
      'description': 'Çoklu hesap yönetimi, kategori harcama limitleri, tekrarlayan faturalar, hedef takibi ve canlı grafiklerle gizli finans yöneticisi.',
      'asset': 'assets/logos/salyakasa.jpg',
    },
    {
      'slug': 'salyadpi',
      'name': 'SalyaDpi',
      'tagline': 'Yerel VPN, DoH & Reklam Engelleyici',
      'description': 'Yerel VPN tüneli, şifreli DNS (DoH), DPI yönetimi ve kategorili reklam/izleyici engelleyici ile hızlı ve güvenli internet.',
      'asset': 'assets/logos/salyadpi.jpg',
    },
    {
      'slug': 'salyabelge',
      'name': 'SalyaBelge',
      'tagline': 'Kişisel Belge Kasası & Dosya Yöneticisi',
      'description': 'Önemli kimlik, yurt, okul ve kişisel belgelerinizi kategorize ederek tamamen cihazınızda düzenli ve güvende tutun.',
      'asset': 'assets/logos/salyabelge.jpg',
    },
  ];

  List<Map<String, dynamic>> _products = List<Map<String, dynamic>>.from(_fallbackProducts);

  @override
  void initState() {
    super.initState();
    _loadDynamicProducts();
  }

  Future<void> _loadDynamicProducts() async {
    try {
      final res = await widget.api.get('/api/v1/studio/products');
      final list = (res['products'] as List?) ?? [];
      if (list.isNotEmpty && mounted) {
        setState(() {
          _products = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        });
      }
    } catch (_) {}
  }

  String? _localAssetForSlug(String slug) {
    switch (slug) {
      case 'vara':
        return 'assets/logos/vara.jpg';
      case 'salyaspotlog':
        return 'assets/logos/salyaspotlog.jpg';
      case 'salyakasa':
        return 'assets/logos/salyakasa.jpg';
      case 'salyadpi':
        return 'assets/logos/salyadpi.jpg';
      case 'salyabelge':
        return 'assets/logos/salyabelge.jpg';
      case 'odakcpt':
        return 'assets/logos/odakcpt.jpg';
      default:
        return null;
    }
  }

  Future<void> _mailStudio() async {
    final uri = Uri(
      scheme: 'mailto',
      path: 'sayinenes66123@gmail.com',
      query: 'subject=KYKTagram%20Geri%20Bildirim',
    );
    try {
      await launchUrl(uri);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Salyasümükoğulları Studio'),
      ),
      body: RefreshIndicator(
        onRefresh: _loadDynamicProducts,
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            SalyaCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.asset('assets/logos/studio_logo.jpg', width: 76, height: 76, fit: BoxFit.cover),
                  ),
                  const SizedBox(height: 12),
                  const Text('Salyasümükoğulları Studio',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 4),
                  const Text('sayinenes66123@gmail.com', style: TextStyle(fontSize: 13, color: Colors.grey)),
                  const SizedBox(height: 6),
                  const Text.rich(
                    TextSpan(
                      style: TextStyle(fontSize: 14, letterSpacing: 0.2),
                      children: [
                        TextSpan(text: 'Muhammed Enes ', style: TextStyle(fontWeight: FontWeight.w500)),
                        TextSpan(text: 'SAYIN', style: TextStyle(fontWeight: FontWeight.w900)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  SalyaButton(
                    label: 'Stüdyoya E-posta / Bildirim Gönder',
                    icon: Icons.mail_outline,
                    outlined: true,
                    onPressed: _mailStudio,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            const Text('ÜRÜNLERİMİZ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
            const SizedBox(height: 10),
            ..._products.map((p) {
              final slug = (p['slug'] as String?) ?? '';
              final localAsset = _localAssetForSlug(slug);
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SalyaCard(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: localAsset != null
                            ? Image.asset(localAsset, width: 60, height: 60, fit: BoxFit.cover)
                            : () {
                                final netUrl = widget.api.resolveMediaUrl(p['icon_url'] as String?);
                                if (netUrl.isEmpty) {
                                  return const SizedBox(width: 60, height: 60, child: Icon(Icons.apps_outlined));
                                }
                                return Image.network(
                                  netUrl,
                                  width: 60,
                                  height: 60,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const SizedBox(width: 60, height: 60, child: Icon(Icons.apps_outlined)),
                                );
                              }(),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${p['name'] ?? ''}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                            if ((p['tagline'] as String?)?.isNotEmpty == true)
                              Text('${p['tagline']}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                            const SizedBox(height: 6),
                            Text('${p['description'] ?? ''}', style: const TextStyle(fontSize: 13)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
