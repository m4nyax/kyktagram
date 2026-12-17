import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'screens/auth_screen.dart';
import 'screens/feed_screen.dart';
import 'screens/listings_screen.dart';
import 'screens/gel_screen.dart';
import 'screens/menu_screen.dart';
import 'screens/studio_screen.dart';
import 'screens/profile_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = SalyaApiClient();
  await api.init();
  final themeStr = await api.loadThemeMode();
  runApp(KyktagramApp(api: api, initialThemeMode: themeStr == 'light' ? ThemeMode.light : ThemeMode.dark));
}

class KyktagramApp extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode initialThemeMode;

  const KyktagramApp({super.key, required this.api, required this.initialThemeMode});

  @override
  State<KyktagramApp> createState() => _KyktagramAppState();
}

class _KyktagramAppState extends State<KyktagramApp> {
  late ThemeMode _themeMode;

  @override
  void initState() {
    super.initState();
    _themeMode = widget.initialThemeMode;
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    setState(() => _themeMode = mode);
    await widget.api.saveThemeMode(mode == ThemeMode.light ? 'light' : 'dark');
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KYKTagram',
      debugShowCheckedModeBanner: false,
      theme: SalyaTheme.light(),
      darkTheme: SalyaTheme.dark(),
      themeMode: _themeMode,
      home: widget.api.accessToken != null
          ? MainShell(api: widget.api, themeMode: _themeMode, onThemeChanged: _setThemeMode, onLoggedOut: () => setState(() {}))
          : AuthScreen(api: widget.api, onAuthenticated: () => setState(() {})),
    );
  }
}

class MainShell extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode themeMode;
  final Future<void> Function(ThemeMode) onThemeChanged;
  final VoidCallback onLoggedOut;

  const MainShell({
    super.key,
    required this.api,
    required this.themeMode,
    required this.onThemeChanged,
    required this.onLoggedOut,
  });

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      FeedScreen(api: widget.api),
      MenuScreen(api: widget.api),
      ListingsScreen(api: widget.api),
      GelScreen(api: widget.api),
      StudioScreen(
        api: widget.api,
        themeMode: widget.themeMode,
        onThemeChanged: widget.onThemeChanged,
        onLoggedOut: widget.onLoggedOut,
      ),
      ProfileScreen(api: widget.api),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Post'),
          NavigationDestination(icon: Icon(Icons.restaurant_menu_outlined), selectedIcon: Icon(Icons.restaurant_menu), label: 'Menü'),
          NavigationDestination(icon: Icon(Icons.storefront_outlined), selectedIcon: Icon(Icons.storefront), label: 'İlan'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Gel'),
          NavigationDestination(icon: Icon(Icons.apps_outlined), selectedIcon: Icon(Icons.apps), label: 'Studio'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profil'),
        ],
      ),
    );
  }
}
