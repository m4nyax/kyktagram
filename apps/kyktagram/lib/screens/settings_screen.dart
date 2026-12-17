import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'extras_screens.dart';

class SettingsScreen extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode themeMode;
  final Future<void> Function(ThemeMode) onThemeChanged;
  final VoidCallback onLoggedOut;

  const SettingsScreen({
    super.key,
    required this.api,
    required this.themeMode,
    required this.onThemeChanged,
    required this.onLoggedOut,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _bioCtrl = TextEditingController();
  bool _notifLikes = true;
  bool _notifComments = true;
  bool _notifDm = true;

  @override
  void initState() {
    super.initState();
    _loadMe();
  }

  Future<void> _loadMe() async {
    try {
      final me = await widget.api.get('/api/v1/users/me');
      _bioCtrl.text = (me['bio'] as String?) ?? '';
      final prefs = (me['notif_prefs'] as Map?) ?? {};
      setState(() {
        _notifLikes = prefs['likes'] != false;
        _notifComments = prefs['comments'] != false;
        _notifDm = prefs['dm'] != false;
      });
    } catch (_) {}
  }

  Future<void> _saveBioAndNotifs() async {
    try {
      await widget.api.patch('/api/v1/users/me/settings', {
        'bio': _bioCtrl.text.trim(),
        'notifPrefs': {'likes': _notifLikes, 'comments': _notifComments, 'dm': _notifDm},
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ayarlar kaydedildi.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.themeMode == ThemeMode.dark;
    return Scaffold(
      appBar: AppBar(title: const Text('Ayarlar')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Tema Ayarları (Siyah & Beyaz)', style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                SegmentedButton<ThemeMode>(
                  segments: const [
                    ButtonSegment(value: ThemeMode.light, label: Text('Açık Tema'), icon: Icon(Icons.light_mode_outlined)),
                    ButtonSegment(value: ThemeMode.dark, label: Text('Koyu Tema'), icon: Icon(Icons.dark_mode_outlined)),
                  ],
                  selected: {isDark ? ThemeMode.dark : ThemeMode.light},
                  onSelectionChanged: (set) => widget.onThemeChanged(set.first),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SalyaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Hesap Ayarları', style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                TextField(
                  controller: _bioCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Profil Biyografisi (Link ve telefon numarası yasaktır)',
                  ),
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Beğeni bildirimleri'),
                  value: _notifLikes,
                  onChanged: (v) => setState(() => _notifLikes = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Yorum bildirimleri'),
                  value: _notifComments,
                  onChanged: (v) => setState(() => _notifComments = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('DM mesaj bildirimleri'),
                  value: _notifDm,
                  onChanged: (v) => setState(() => _notifDm = v),
                ),
                const SizedBox(height: 8),
                SizedBox(width: double.infinity, child: SalyaButton(label: 'Kaydet', onPressed: _saveBioAndNotifs)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SalyaCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.bookmark_outline),
                  title: const Text('Kaydedilenler'),
                  subtitle: const Text('Postlar ve İlanlar ayrı sekmelerde'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SavedItemsScreen(api: widget.api))),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.block),
                  title: const Text('Engellenenler'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BlockedUsersScreen(api: widget.api))),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.logout),
                  title: const Text('Çıkış Yap'),
                  onTap: () async {
                    try {
                      await widget.api.post('/api/v1/auth/logout');
                    } catch (_) {}
                    await widget.api.clearSession();
                    if (mounted) Navigator.pop(context);
                    widget.onLoggedOut();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
