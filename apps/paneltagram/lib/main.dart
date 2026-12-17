import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'screens/panel_screens.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = SalyaApiClient();
  await api.init();
  final themeStr = await api.loadThemeMode();
  runApp(PaneltagramApp(api: api, initialThemeMode: themeStr == 'light' ? ThemeMode.light : ThemeMode.dark));
}

class PaneltagramApp extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode initialThemeMode;
  const PaneltagramApp({super.key, required this.api, required this.initialThemeMode});

  @override
  State<PaneltagramApp> createState() => _PaneltagramAppState();
}

class _PaneltagramAppState extends State<PaneltagramApp> {
  late ThemeMode _themeMode;

  @override
  void initState() {
    super.initState();
    _themeMode = widget.initialThemeMode;
  }

  Future<void> _toggleTheme() async {
    final next = _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    setState(() => _themeMode = next);
    await widget.api.saveThemeMode(next == ThemeMode.light ? 'light' : 'dark');
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PanelTagram',
      debugShowCheckedModeBanner: false,
      theme: SalyaTheme.light(),
      darkTheme: SalyaTheme.dark(),
      themeMode: _themeMode,
      home: widget.api.accessToken != null
          ? PanelShell(api: widget.api, onToggleTheme: _toggleTheme, onLoggedOut: () => setState(() {}))
          : AdminLoginScreen(api: widget.api, onLoggedIn: () => setState(() {})),
    );
  }
}

class AdminLoginScreen extends StatefulWidget {
  final SalyaApiClient api;
  final VoidCallback onLoggedIn;
  const AdminLoginScreen({super.key, required this.api, required this.onLoggedIn});

  @override
  State<AdminLoginScreen> createState() => _AdminLoginScreenState();
}

class _AdminLoginScreenState extends State<AdminLoginScreen> {
  final _serverCtrl = TextEditingController();
  final _idCtrl = TextEditingController(text: 'salyayonetici');
  final _passCtrl = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _serverCtrl.text = widget.api.baseUrl;
  }

  Future<void> _login() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.api.setBaseUrl(_serverCtrl.text);
      final res = await widget.api.post('/api/v1/auth/login', {
        'identifier': _idCtrl.text.trim(),
        'password': _passCtrl.text,
        'deviceId': 'paneltagram_admin',
      });
      final user = res['user'] as Map<String, dynamic>;
      if (!['MODERATOR', 'SUPER_ADMIN'].contains(user['role'])) {
        throw Exception('Bu hesap PanelTagram yönetici yetkisine sahip değil.');
      }
      await widget.api.saveSession(res['accessToken'] as String, user);
      widget.onLoggedIn();
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 24),
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Image.asset('assets/logos/studio_logo.jpg', width: 76, height: 76, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(height: 14),
              const Text('PanelTagram', textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
              const Text('KYKTagram Yönetim & Sunucu Kontrolü', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
              const SizedBox(height: 26),
              TextField(controller: _serverCtrl, decoration: const InputDecoration(labelText: 'Sunucu Adresi (Cloudflare Tunnel URL)')),
              const SizedBox(height: 12),
              TextField(controller: _idCtrl, decoration: const InputDecoration(labelText: 'Yönetici Kullanıcı Adı / E-posta')),
              const SizedBox(height: 12),
              TextField(controller: _passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Yönetici Şifresi')),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              ],
              const SizedBox(height: 18),
              SalyaButton(label: 'Panele Gir', loading: _loading, onPressed: _login),
            ],
          ),
        ),
      ),
    );
  }
}

class PanelShell extends StatefulWidget {
  final SalyaApiClient api;
  final VoidCallback onToggleTheme;
  final VoidCallback onLoggedOut;

  const PanelShell({super.key, required this.api, required this.onToggleTheme, required this.onLoggedOut});

  @override
  State<PanelShell> createState() => _PanelShellState();
}

class _PanelShellState extends State<PanelShell> {
  int _idx = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      ModerationTab(api: widget.api),
      UsersTab(api: widget.api),
      ContentTab(api: widget.api),
      BroadcastTab(api: widget.api),
      ServerHealthTab(api: widget.api, onToggleTheme: widget.onToggleTheme, onLoggedOut: widget.onLoggedOut),
    ];

    return Scaffold(
      body: IndexedStack(index: _idx, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _idx,
        onDestinationSelected: (i) => setState(() => _idx = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.shield_outlined), selectedIcon: Icon(Icons.shield), label: 'Moderasyon'),
          NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'Kullanıcı'),
          NavigationDestination(icon: Icon(Icons.edit_note_outlined), selectedIcon: Icon(Icons.edit_note), label: 'Menü/Studio'),
          NavigationDestination(icon: Icon(Icons.campaign_outlined), selectedIcon: Icon(Icons.campaign), label: 'FCM'),
          NavigationDestination(icon: Icon(Icons.memory_outlined), selectedIcon: Icon(Icons.memory), label: 'Sunucu'),
        ],
      ),
    );
  }
}
