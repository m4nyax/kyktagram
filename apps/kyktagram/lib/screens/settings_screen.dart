import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import '../services/update_dialog.dart';
import 'legal_screen.dart';
import 'v26_screens.dart';

/// P1.8 + P1.6: Sunucuya tam bağlı Bildirim Ayarları, Tema, Biyografi ve GitHub OTA Güncelleme ekranı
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
  final _nameCtrl = TextEditingController();
  final _bioCtrl = TextEditingController();
  final _roomCodeCtrl = TextEditingController();
  String _bedNo = '1';
  Map<String, bool> _notifPrefs = {
    'dm': true,
    'comments': true,
    'likes': true,
    'listings': true,
    'gel': true,
    'menu': true,
    'announcements': true,
    'laundry': true,
    'shuttle': true,
  };
  bool _loading = true;
  bool _saving = false;

  late ThemeMode _selectedTheme;

  @override
  void initState() {
    super.initState();
    _selectedTheme = widget.themeMode;
    _loadMe();
  }

  Future<void> _loadMe() async {
    try {
      final me = await widget.api.get('/api/v1/users/me');
      if (!mounted) return;
      _nameCtrl.text = (me['display_name'] as String?) ?? '';
      _bioCtrl.text = (me['bio'] as String?) ?? '';
      final rc = ((me['room_code'] as String?) ?? '').trim();
      final bn = ((me['bed_no'] as String?) ?? '').trim();
      if (rc.isNotEmpty) {
        _roomCodeCtrl.text = rc;
        _bedNo = ['1', '2', '3', '4'].contains(bn) ? bn : '1';
      } else {
        final rawBr = ((me['block_room'] as String?) ?? '').trim();
        final m = RegExp(r'^(.+?)\s+([1-4])$').firstMatch(rawBr);
        if (m != null) {
          _roomCodeCtrl.text = m.group(1)!.trim();
          _bedNo = m.group(2)!;
        } else {
          _roomCodeCtrl.text = rawBr;
        }
      }
      final rawPrefs = me['notif_prefs'];
      if (rawPrefs is Map) {
        final next = Map<String, bool>.from(_notifPrefs);
        rawPrefs.forEach((k, v) {
          if (v is bool) next[k.toString()] = v;
        });
        _notifPrefs = next;
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveSettings() async {
    final cleanRoom = _roomCodeCtrl.text.trim().toUpperCase();
    if (cleanRoom.isEmpty || !['1', '2', '3', '4'].contains(_bedNo)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Oda numarası (örn: A-415) ve yatak numarası (1-4) zorunludur.')),
      );
      return;
    }
    final combinedRoom = '$cleanRoom $_bedNo';
    setState(() => _saving = true);
    try {
      await widget.api.patch('/api/v1/users/me/settings', {
        'displayName': _nameCtrl.text.trim(),
        'bio': _bioCtrl.text.trim(),
        'roomCode': cleanRoom,
        'bedNo': _bedNo,
        'blockRoom': combinedRoom,
        'notifPrefs': _notifPrefs,
      });
      await widget.api.updateCachedUser({
        'display_name': _nameCtrl.text.trim(),
        'bio': _bioCtrl.text.trim(),
        'room_code': cleanRoom,
        'bed_no': _bedNo,
        'block_room': combinedRoom,
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ayarlar sunucuya kaydedildi.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _togglePref(String key, bool val) async {
    setState(() => _notifPrefs[key] = val);
    try {
      await widget.api.patch('/api/v1/users/me/settings', {'notifPrefs': _notifPrefs});
    } catch (_) {}
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _bioCtrl.dispose();
    _roomCodeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final labels = {
      'dm': 'Özel Mesajlar (DM)',
      'comments': 'Post Yorumları',
      'likes': 'Beğeniler',
      'listings': 'İlan Onay / Ret & Talepler',
      'gel': 'Gel Etkinlik İstekleri',
      'menu': 'Günün Menüsü Güncellemeleri',
      'announcements': 'Yurt Duyuruları & Toplu Bildirim',
      'laundry': 'Çamaşırhane (QR, 10/5 Dk & Yedek)',
      'shuttle': 'Otobüs / Ring Hatırlatıcıları',
    };

    return Scaffold(
      appBar: AppBar(title: const Text('Ayarlar')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.fromLTRB(14, 14, 14, 24 + MediaQuery.viewPaddingOf(context).bottom),
              children: [
                SalyaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Profil Bilgileri', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 10),
                      TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Ad Soyad')),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: _roomCodeCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration: const InputDecoration(labelText: 'Oda No * (örn: A-415)'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 1,
                            child: DropdownButtonFormField<String>(
                              initialValue: _bedNo,
                              decoration: const InputDecoration(labelText: 'Yatak No *'),
                              items: const [
                                DropdownMenuItem(value: '1', child: Text('1')),
                                DropdownMenuItem(value: '2', child: Text('2')),
                                DropdownMenuItem(value: '3', child: Text('3')),
                                DropdownMenuItem(value: '4', child: Text('4')),
                              ],
                              onChanged: (v) => setState(() => _bedNo = v ?? '1'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Oda değişikliğinde dilediğin zaman güncelleyebilirsin; haftalık kullanım haklarını etkilemez.',
                        style: TextStyle(fontSize: 11),
                      ),
                      const SizedBox(height: 8),
                      TextField(controller: _bioCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Biyografi')),
                      const SizedBox(height: 10),
                      SalyaButton(label: 'Profili Kaydet', loading: _saving, onPressed: _saveSettings),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SalyaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Görünüm & Tema', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      const Text('Salyasümükoğulları Studio Siyah/Beyaz Monokrom', style: TextStyle(fontSize: 12)),
                      const SizedBox(height: 10),
                      SegmentedButton<ThemeMode>(
                        segments: const [
                          ButtonSegment(value: ThemeMode.system, label: Text('Sistem'), icon: Icon(Icons.brightness_auto_outlined, size: 16)),
                          ButtonSegment(value: ThemeMode.light, label: Text('Açık'), icon: Icon(Icons.light_mode_outlined, size: 16)),
                          ButtonSegment(value: ThemeMode.dark, label: Text('Koyu'), icon: Icon(Icons.dark_mode_outlined, size: 16)),
                        ],
                        selected: {_selectedTheme},
                        onSelectionChanged: (sel) {
                          final next = sel.first;
                          setState(() => _selectedTheme = next);
                          widget.onThemeChanged(next);
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SalyaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Bildirim Ayarları (Sunucuya Bağlı)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      ...labels.entries.map((e) => SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(e.value, style: const TextStyle(fontSize: 14)),
                            value: _notifPrefs[e.key] ?? true,
                            onChanged: (v) => _togglePref(e.key, v),
                          )),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SalyaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Uygulama Güncelleme (GitHub OTA)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      const Text('Sürüm: v$kSalyaAppVersion · Repo: m4nyax/kyktagram', style: TextStyle(fontSize: 12)),
                      const SizedBox(height: 10),
                      SalyaButton(
                        label: 'Güncellemeleri Kontrol Et',
                        outlined: true,
                        icon: Icons.system_update,
                        onPressed: () => showSalyaUpdateDialog(
                          context,
                          api: widget.api,
                          currentVersion: kSalyaAppVersion,
                          appKeyword: 'kyktagram',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SalyaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Ulaşım, Gizlilik ve Hesap', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.directions_bus_outlined),
                        title: const Text('Dolmuş / Kampüs Ring Saatleri'),
                        subtitle: const Text('Canlı geri sayımlı sefer listesi'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => ShuttleScheduleScreen(api: widget.api)),
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.policy_outlined),
                        title: const Text('Gizlilik, KVKK ve Koşullar'),
                        subtitle: const Text('Bağımsız öğrenci uygulaması bilgilendirmesi'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => LegalDocumentsScreen(api: widget.api)),
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.delete_forever_outlined, color: Colors.redAccent),
                        title: const Text('Hesabımı Kalıcı Sil', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w700)),
                        subtitle: const Text('Tüm verilerin ve paylaşımların geri dönüşsüz silinir'),
                        onTap: () async {
                          final deleted = await showDeleteAccountDialog(context, widget.api);
                          if (deleted && context.mounted) {
                            Navigator.of(context).popUntil((r) => r.isFirst);
                            widget.onLoggedOut();
                          }
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SalyaButton(
                  label: 'Çıkış Yap',
                  outlined: true,
                  icon: Icons.logout,
                  onPressed: () async {
                    try {
                      await widget.api.post('/api/v1/auth/logout');
                    } catch (_) {}
                    await widget.api.clearSession();
                    if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
                    widget.onLoggedOut();
                  },
                ),
              ],
            ),
    );
  }
}
