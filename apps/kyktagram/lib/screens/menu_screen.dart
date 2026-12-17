import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

class MenuScreen extends StatefulWidget {
  final SalyaApiClient api;
  const MenuScreen({super.key, required this.api});

  @override
  State<MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends State<MenuScreen> {
  Map<String, dynamic>? _menu;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.get('/api/v1/menu/today');
      setState(() => _menu = res);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _mealCard(String title, IconData icon, List<dynamic> items) {
    return SalyaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 22),
              const SizedBox(width: 8),
              Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ],
          ),
          const Divider(height: 20),
          if (items.isEmpty)
            const Text('Henüz menü girilmedi.', style: TextStyle(color: Colors.grey))
          else
            ...items.map((item) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      const Text('•  ', style: TextStyle(fontWeight: FontWeight.w900)),
                      Expanded(child: Text(item.toString(), style: const TextStyle(fontSize: 15))),
                    ],
                  ),
                )),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final breakfast = (_menu?['breakfast'] as List?) ?? [];
    final dinner = (_menu?['dinner'] as List?) ?? [];
    return Scaffold(
      appBar: AppBar(title: const Text('KYK Günün Menüsü')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text((_menu?['dormName'] as String?) ?? 'Ahmet Bican Erkek KYK',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      SalyaBadge((_menu?['menuDate'] as String?) ?? 'Bugün'),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _mealCard('Kahvaltı', Icons.free_breakfast_outlined, breakfast),
                  const SizedBox(height: 12),
                  _mealCard('Akşam Yemeği', Icons.dinner_dining_outlined, dinner),
                  if ((_menu?['note'] as String?)?.isNotEmpty == true) ...[
                    const SizedBox(height: 12),
                    SalyaCard(
                      child: Text(_menu!['note'] as String, style: const TextStyle(fontSize: 13, color: Colors.grey)),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}
