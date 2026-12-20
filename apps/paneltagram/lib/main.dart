import 'dart:async';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'screens/panel_screens.dart';
import 'screens/panel_super_admin.dart';
import 'services/local_notif_service.dart';
import 'services/update_dialog.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PanelLocalNotifService.init();
  final api = SalyaApiClient();
  await api.init();
  final themeStr = await api.loadThemeMode();
  runApp(PanelTagramApp(api: api, initialThemeMode: themeStr == 'light' ? ThemeMode.light : ThemeMode.dark));
}

class PanelTagramApp extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode initialThemeMode;

  const PanelTagramApp({super.key, required this.api, required this.initialThemeMode});

  @override
  State<PanelTagramApp> createState() => _PanelTagramAppState();
}

class _PanelTagramAppState extends State<PanelTagramApp> {
  late ThemeMode _themeMode;

  @override
  void initState() {
    super.initState();
    _themeMode = widget.initialThemeMode;
  }

  Future<void> _setTheme(ThemeMode m) async {
    setState(() => _themeMode = m);
    await widget.api.saveThemeMode(m == ThemeMode.light ? 'light' : 'dark');
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PanelTagram',
      debugShowCheckedModeBanner: false,
      theme: SalyaTheme.light(),
      darkTheme: SalyaTheme.dark(),
      themeMode: _themeMode,
      home: widget.api.isAuthenticated
          ? PanelShell(
              api: widget.api,
              themeMode: _themeMode,
              onThemeChanged: _setTheme,
              onLoggedOut: () => setState(() {}),
            )
          : PanelLoginScreen(api: widget.api, onLoggedIn: () => setState(() {})),
    );
  }
}

class PanelShell extends StatefulWidget {
  final SalyaApiClient api;
  final ThemeMode themeMode;
  final Future<void> Function(ThemeMode) onThemeChanged;
  final VoidCallback onLoggedOut;

  const PanelShell({
    super.key,
    required this.api,
    required this.themeMode,
    required this.onThemeChanged,
    required this.onLoggedOut,
  });

  @override
  State<PanelShell> createState() => _PanelShellState();
}

class _PanelShellState extends State<PanelShell> {
  int _idx = 0;
  late SalyaRealtimeClient _realtime;
  StreamSubscription? _wsSub;

  @override
  void initState() {
    super.initState();
    _realtime = SalyaRealtimeClient(widget.api)..connect();
    PanelLocalNotifService.syncToken(widget.api);
    _wsSub = _realtime.events.listen((ev) {
      final t = ev['type'];
      if (t == 'NOTIFICATION_NEW') {
        final n = ev['notification'] as Map<String, dynamic>?;
        if (n != null) {
          PanelLocalNotifService.show(
            title: (n['title'] as String?) ?? 'PanelTagram',
            body: (n['body'] as String?) ?? '',
            notificationId: (n['notification_id'] ?? n['id'])?.toString(),
          );
        }
      } else if (t == 'ADMIN_ALERT_NEW') {
        final a = ev['alert'] as Map<String, dynamic>?;
        if (a != null) {
          PanelLocalNotifService.show(
            title: (a['title'] as String?) ?? 'PanelTagram Uyarı',
            body: (a['body'] as String?) ?? '',
            notificationId: (a['notification_id'] ?? a['id'])?.toString(),
          );
        }
      } else if (t == 'ADMIN_REPORT_NEW') {
        PanelLocalNotifService.show(title: 'Yeni Şikayet', body: 'KYKTagram üzerinden yeni bir şikayet düştü.');
      } else if (t == 'ADMIN_LISTING_PENDING') {
        PanelLocalNotifService.show(
          title: 'Onay Bekleyen İlan',
          body: '${ev['title'] ?? 'Yeni ilan'} onay bekliyor.',
        );
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        showSalyaUpdateDialog(context, api: widget.api, currentVersion: kSalyaAppVersion, appKeyword: 'paneltagram', silentIfUpToDate: true);
      }
    });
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
      PanelModerationTab(api: widget.api, realtime: _realtime),
      PanelContentControlTab(api: widget.api, realtime: _realtime),
      PanelUsersTab(api: widget.api),
      PanelCampusTab(api: widget.api),
      PanelServerTab(
        api: widget.api,
        themeMode: widget.themeMode,
        onThemeChanged: widget.onThemeChanged,
        onLoggedOut: widget.onLoggedOut,
      ),
    ];

    return SalyaBackGuard(
      currentIndex: _idx,
      onNavigateHome: (i) => setState(() => _idx = i),
      child: Scaffold(
        body: IndexedStack(index: _idx, children: pages),
        bottomNavigationBar: SafeArea(
          top: false,
          bottom: true,
          child: NavigationBar(
            selectedIndex: _idx,
            onDestinationSelected: (i) {
              SalyaHaptics.select();
              setState(() => _idx = i);
            },
            destinations: const [
              NavigationDestination(icon: Icon(Icons.shield_outlined), selectedIcon: Icon(Icons.shield), label: 'Moderasyon'),
              NavigationDestination(icon: Icon(Icons.dashboard_customize_outlined), selectedIcon: Icon(Icons.dashboard_customize), label: 'İçerik & Gel'),
              NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'Üyeler'),
              NavigationDestination(icon: Icon(Icons.campaign_outlined), selectedIcon: Icon(Icons.campaign), label: 'Yurt & Menü'),
              NavigationDestination(icon: Icon(Icons.dns_outlined), selectedIcon: Icon(Icons.dns), label: 'Sunucu'),
            ],
          ),
        ),
      ),
    );
  }
}
