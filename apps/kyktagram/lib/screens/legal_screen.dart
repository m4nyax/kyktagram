import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';

class LegalDocumentsScreen extends StatefulWidget {
  final SalyaApiClient api;
  final String? initialDocId;

  const LegalDocumentsScreen({super.key, required this.api, this.initialDocId});

  @override
  State<LegalDocumentsScreen> createState() => _LegalDocumentsScreenState();
}

class _LegalDocumentsScreenState extends State<LegalDocumentsScreen> {
  bool _loading = true;
  String _disclaimer =
      'KYKTagram bağımsız bir öğrenci topluluk uygulamasıdır; Gençlik ve Spor Bakanlığı (GSB), Kredi ve Yurtlar Kurumu (KYK) veya herhangi bir resmi kurumun uygulaması değildir.';
  List<Map<String, String>> _docs = const [
    {
      'id': 'kvkk',
      'title': 'KVKK Aydınlatma Metni (6698)',
      'body':
          'Salyasümükoğulları Studio tarafından Ahmet Bican Erkek KYK öğrencileri için bağımsız geliştirilen bu uygulamada telefon ve e-posta adresin diğer öğrencilere gösterilmez. Verilerini dilediğin an Ayarlar > Hesabımı Kalıcı Sil bölümünden silebilirsin. İletişim: sayinenes66123@gmail.com',
    },
    {
      'id': 'privacy',
      'title': 'Gizlilik Politikası ve İzinler',
      'body':
          'Bildirim izni (Android 13+) çamaşırhane sırası, unutulan eşya, duyuru ve favori yemek uyarıları içindir. Kamera ve galeri izni yalnızca fotoğraf yüklediğin an kullanılır. Veriler reklam amacıyla satılmaz veya üçüncü taraflarla paylaşılmaz.',
    },
    {
      'id': 'terms',
      'title': 'Kullanım Koşulları ve Topluluk Kuralları',
      'body':
          'Paylaştığın tüm gönderi, yorum, ilan ve fotoğraflardan sen sorumlusun (5651 sayılı Kanun). Küfür, hakaret, +18 içerik, yasa dışı ürün, reklam, spam ve başkasına ait kişisel verilerin izinsiz paylaşımı yasaktır.',
    },
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await widget.api.get('/api/v1/legal/documents');
      final raw = res['documents'];
      if (raw is List && raw.isNotEmpty) {
        final parsed = raw
            .whereType<Map>()
            .map((e) => {
                  'id': '${e['id'] ?? ''}',
                  'title': '${e['title'] ?? ''}',
                  'body': '${e['body'] ?? ''}',
                })
            .toList();
        if (mounted) {
          setState(() {
            _disclaimer = '${res['disclaimer'] ?? _disclaimer}';
            _docs = parsed;
            _loading = false;
          });
          return;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Gizlilik, KVKK ve Koşullar')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    border: Border.all(color: cs.onSurface.withValues(alpha: 0.25)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.info_outline, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _disclaimer,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                for (final d in _docs) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      border: Border.all(color: cs.onSurface.withValues(alpha: 0.18)),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: ExpansionTile(
                      initiallyExpanded: widget.initialDocId == null || widget.initialDocId == d['id'],
                      title: Text(
                        d['title'] ?? '',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            d['body'] ?? '',
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.5,
                              color: cs.onSurface.withValues(alpha: 0.88),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

Future<bool> showDeleteAccountDialog(BuildContext context, SalyaApiClient api) async {
  final ctrl = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Hesabımı Kalıcı Sil'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Hesabın, profil fotoğrafın ve paylaştığın tüm gönderi/yorum/ilanlar kalıcı olarak silinir. Bu işlem geri alınamaz.\n\nOnaylamak için aşağıya SIL yaz:',
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            decoration: const InputDecoration(
              hintText: 'SIL',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Kalıcı Sil'),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  final text = ctrl.text.trim().toUpperCase();
  if (text != 'SIL' && text != 'SİL') {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Silmek için onay kutusuna SIL yazmalısın.')),
      );
    }
    return false;
  }
  try {
    await api.delete('/api/v1/account/me', {'confirm': 'SIL'});
    await api.clearSession();
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
    return false;
  }
}
