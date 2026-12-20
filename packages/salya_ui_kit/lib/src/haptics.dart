import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Sayın Studio — Standartlaştırılmış Dokunsal Geri Bildirim (Haptic) Yardımcısı
class SalyaHaptics {
  static Future<void> tap() => HapticFeedback.lightImpact();
  static Future<void> select() => HapticFeedback.selectionClick();
  static Future<void> confirm() => HapticFeedback.mediumImpact();
  static Future<void> heavy() => HapticFeedback.heavyImpact();
  static Future<void> alert() => HapticFeedback.vibrate();
}

/// Akıllı Android Geri Tuşu Koruması (PopScope)
/// - Ana sekme dışındaki sekmelerde geri tuşu önce ana sekmeye (homeIndex) döner.
/// - Ana sekmedeyken ilk geri basışında 2 sn içinde tekrar basılmasını ister; uygulamayı aniden kapatmaz.
class SalyaBackGuard extends StatefulWidget {
  final int currentIndex;
  final int homeIndex;
  final ValueChanged<int> onNavigateHome;
  final Widget child;
  final String exitHint;

  const SalyaBackGuard({
    super.key,
    required this.currentIndex,
    this.homeIndex = 0,
    required this.onNavigateHome,
    required this.child,
    this.exitHint = 'Çıkmak için tekrar geri basın',
  });

  @override
  State<SalyaBackGuard> createState() => _SalyaBackGuardState();
}

class _SalyaBackGuardState extends State<SalyaBackGuard> {
  DateTime? _lastBackAt;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (widget.currentIndex != widget.homeIndex) {
          SalyaHaptics.select();
          widget.onNavigateHome(widget.homeIndex);
          return;
        }
        final now = DateTime.now();
        if (_lastBackAt == null || now.difference(_lastBackAt!) > const Duration(seconds: 2)) {
          _lastBackAt = now;
          SalyaHaptics.tap();
          final messenger = ScaffoldMessenger.maybeOf(context);
          messenger?.hideCurrentSnackBar();
          messenger?.showSnackBar(
            SnackBar(
              content: Text(widget.exitHint),
              duration: const Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
          return;
        }
        SalyaHaptics.confirm();
        SystemNavigator.pop();
      },
      child: widget.child,
    );
  }
}
