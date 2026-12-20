import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'screens/animated_splash_screen.dart';
import 'screens/auth_screen.dart';
import 'screens/feed_screen.dart';
import 'screens/listings_screen.dart';
import 'screens/gel_screen.dart';
import 'screens/menu_screen.dart';
import 'screens/studio_screen.dart';
import 'screens/profile_screen.dart';
import 'services/local_notif_service.dart';
import 'services/update_dialog.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = SalyaApiClient();
  final themeStr = await api.loadThemeMode();
  runApp(KyktagramApp(api: api, initialThemeMode: themeStr == 'light' ? ThemeMode.light : (themeStr == 'system' ? ThemeMode.system : ThemeMode.dark)));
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
  bool _splashDone = false;

  @override
  void initState() {
    super.initState();
    _themeMode = widget.initialThemeMode;
  }

  Future<void> _bootApp() async {
    await Future.wait([
      SalyaLocalNotifService.init(api: widget.api),
      widget.api.init(),
    ]);
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    setState(() => _themeMode = mode);
    await widget.api.saveThemeMode(mode == ThemeMode.light ? 'light' : (mode == ThemeMode.system ? 'system' : 'dark'));
  }

  @override
  Widget build(BuildContext context) {
    Widget homeWidget;
    if (!_splashDone) {
      homeWidget = AnimatedSplashScreen(
        onInit: _bootApp,
        onFinished: () {
          if (mounted) setState(() => _splashDone = true);
        },
      );
    } else if (widget.api.isAuthenticated) {
      homeWidget = MainShell(
        api: widget.api,
        themeMode: _themeMode,
        onThemeChanged: _setThemeMode,
        onLoggedOut: () => setState(() {}),
      );
    } else {
      homeWidget = AuthScreen(api: widget.api, onAuthenticated: () => setState(() {}));
    }

    return MaterialApp(
      title: 'KYKTagram',
      debugShowCheckedModeBanner: false,
      theme: SalyaTheme.light(),
      darkTheme: SalyaTheme.dark(),
      themeMode: _themeMode,
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        child: homeWidget,
      ),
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
  late SalyaRealtimeClient _realtime;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _realtime = SalyaRealtimeClient(widget.api)..connect();
    SalyaLocalNotifService.syncToken(widget.api);
    _wsSub = _realtime.events.listen(_onRealtimeEvent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      showSalyaUpdateDialog(
        context,
        api: widget.api,
        currentVersion: kSalyaAppVersion,
        appKeyword: 'kyktagram',
        silentIfUpToDate: true,
      );
    });
  }

  void _onRealtimeEvent(Map<String, dynamic> ev) {
    final type = ev['type'];
    if (type == 'NOTIFICATION_NEW') {
      final n = ev['notification'] as Map<String, dynamic>?;
      if (n != null) {
        SalyaLocalNotifService.show(
          title: (n['title'] as String?) ?? 'KYKTagram',
          body: (n['body'] as String?) ?? '',
          notificationId: (n['notification_id'] ?? n['id'])?.toString(),
        );
      }
    } else if (type == 'USER_BANNED') {
      widget.api.clearSession().then((_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Hesabınız yasaklandı: ${ev['reason'] ?? ''}')),
          );
          widget.onLoggedOut();
        }
      });
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _realtime.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      FeedScreen(
        api: widget.api,
        realtime: _realtime,
        onJumpTab: (i) {
          SalyaHaptics.select();
          setState(() => _index = i);
        },
      ),
      MenuScreen(api: widget.api, realtime: _realtime),
      ListingsScreen(api: widget.api, realtime: _realtime),
      GelScreen(api: widget.api, realtime: _realtime),
      StudioScreen(
        api: widget.api,
        themeMode: widget.themeMode,
        onThemeChanged: widget.onThemeChanged,
        onLoggedOut: widget.onLoggedOut,
      ),
      ProfileScreen(
        api: widget.api,
        realtime: _realtime,
        themeMode: widget.themeMode,
        onThemeChanged: widget.onThemeChanged,
        onLoggedOut: widget.onLoggedOut,
      ),
    ];

    return SalyaBackGuard(
      currentIndex: _index,
      onNavigateHome: (i) => setState(() => _index = i),
      child: Scaffold(
        body: IndexedStack(index: _index, children: pages),
        bottomNavigationBar: SafeArea(
          top: false,
          bottom: true,
          child: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (i) {
              SalyaHaptics.select();
              setState(() => _index = i);
            },
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Post'),
              NavigationDestination(icon: Icon(Icons.restaurant_menu_outlined), selectedIcon: Icon(Icons.restaurant_menu), label: 'Menü'),
              NavigationDestination(icon: Icon(Icons.storefront_outlined), selectedIcon: Icon(Icons.storefront), label: 'İlanlar'),
              NavigationDestination(icon: Icon(Icons.bolt_outlined), selectedIcon: Icon(Icons.bolt), label: 'Gel'),
              NavigationDestination(icon: Icon(Icons.auto_awesome_mosaic_outlined), selectedIcon: Icon(Icons.auto_awesome_mosaic), label: 'Stüdyo'),
              NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profil'),
            ],
          ),
        ),
      ),
    );
  }
}
