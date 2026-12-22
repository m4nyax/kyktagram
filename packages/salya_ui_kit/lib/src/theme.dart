import 'package:flutter/material.dart';
import 'animations.dart';

/// Sayın Studio — Siyah, Beyaz ve Elektrik Volt Limon (#C8FF00) Dinamik Kontrastlı Tasarım Sistemi
class SalyaTheme {
  static const Color pureBlack = Color(0xFF000000);
  static const Color pureWhite = Color(0xFFFFFFFF);
  static const Color voltLime = Color(0xFFC8FF00);
  static const Color voltLimeSoft = Color(0x26C8FF00);
  static const Color lightLimeText = Color(0xFF4D7C0F);
  static const Color lightLimeDeep = Color(0xFF3F6212);
  static const Color lightLimeSoft = Color(0xFFECFCCB);
  static const Color darkSurface = Color(0xFF0E0E11);
  static const Color darkBorder = Color(0xFF26262B);
  static const Color darkMuted = Color(0xFFA8A8B0);
  static const Color lightSurface = Color(0xFFF6F6F8);
  static const Color lightBorder = Color(0xFFDCDCE0);
  static const Color lightMuted = Color(0xFF55555B);

  /// Okunabilir vurgu rengi: Koyu modda Elektrik Volt (#C8FF00), Açık modda WCAG-AA Koyu Limon (#4D7C0F)
  static Color accentText(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? voltLime : lightLimeText;
  }

  /// Yumuşak vurgu rozet zemini
  static Color accentSoft(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? voltLimeSoft : lightLimeSoft;
  }

  static ThemeData dark() {
    const cs = ColorScheme.dark(
      primary: voltLime,
      onPrimary: pureBlack,
      primaryContainer: voltLimeSoft,
      onPrimaryContainer: voltLime,
      secondary: voltLime,
      onSecondary: pureBlack,
      secondaryContainer: voltLimeSoft,
      onSecondaryContainer: voltLime,
      surface: darkSurface,
      onSurface: pureWhite,
      surfaceContainerHighest: Color(0xFF1A1A1F),
      onSurfaceVariant: darkMuted,
      outline: darkBorder,
      error: Color(0xFFFF6B6B),
      onError: pureBlack,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: cs,
      scaffoldBackgroundColor: pureBlack,
      textTheme: ThemeData.dark().textTheme.apply(
            bodyColor: pureWhite,
            displayColor: pureWhite,
          ),
      iconTheme: const IconThemeData(color: pureWhite),
      appBarTheme: const AppBarTheme(
        backgroundColor: pureBlack,
        foregroundColor: pureWhite,
        iconTheme: IconThemeData(color: pureWhite),
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: pureWhite,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
        ),
      ),
      cardTheme: CardThemeData(
        color: darkSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: darkBorder, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: darkSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: const TextStyle(color: pureWhite, fontSize: 18, fontWeight: FontWeight.w800),
        contentTextStyle: const TextStyle(color: pureWhite, fontSize: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: darkBorder),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: darkSurface,
        surfaceTintColor: Colors.transparent,
      ),
      listTileTheme: const ListTileThemeData(
        textColor: pureWhite,
        iconColor: pureWhite,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: darkSurface,
        hintStyle: const TextStyle(color: darkMuted, fontSize: 14),
        labelStyle: const TextStyle(color: darkMuted, fontSize: 14),
        floatingLabelStyle: const TextStyle(color: voltLime, fontWeight: FontWeight.w700),
        prefixIconColor: darkMuted,
        suffixIconColor: darkMuted,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: voltLime, width: 1.6),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: voltLime,
          foregroundColor: pureBlack,
          disabledBackgroundColor: const Color(0xFF2C2C30),
          disabledForegroundColor: darkMuted,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: voltLime,
          foregroundColor: pureBlack,
          disabledBackgroundColor: const Color(0xFF2C2C30),
          disabledForegroundColor: darkMuted,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: pureWhite,
          side: const BorderSide(color: darkBorder, width: 1.2),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: voltLime),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: voltLime,
        foregroundColor: pureBlack,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: voltLime,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return voltLime;
            return darkSurface;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return pureBlack;
            return pureWhite;
          }),
          side: const WidgetStatePropertyAll(BorderSide(color: darkBorder)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: darkSurface,
        selectedColor: voltLime,
        checkmarkColor: pureBlack,
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: WidgetStateColor.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return pureBlack;
            return pureWhite;
          }),
        ),
        secondaryLabelStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: pureBlack,
        ),
        side: const BorderSide(color: darkBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return pureBlack;
          return darkMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return voltLime;
          return const Color(0xFF26262B);
        }),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: pureBlack,
        indicatorColor: voltLimeSoft,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const IconThemeData(color: voltLime);
          }
          return const IconThemeData(color: darkMuted);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const TextStyle(color: voltLime, fontSize: 11.5, fontWeight: FontWeight.w800);
          }
          return const TextStyle(color: darkMuted, fontSize: 11.5, fontWeight: FontWeight.w500);
        }),
      ),
      tabBarTheme: const TabBarThemeData(
        indicatorColor: voltLime,
        labelColor: voltLime,
        unselectedLabelColor: darkMuted,
        labelStyle: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: voltLime,
        contentTextStyle: TextStyle(color: pureBlack, fontWeight: FontWeight.w700),
      ),
      dividerColor: darkBorder,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: SalyaPageTransitionsBuilder(),
          TargetPlatform.iOS: SalyaPageTransitionsBuilder(),
          TargetPlatform.linux: SalyaPageTransitionsBuilder(),
          TargetPlatform.macOS: SalyaPageTransitionsBuilder(),
          TargetPlatform.windows: SalyaPageTransitionsBuilder(),
        },
      ),
    );
  }

  static ThemeData light() {
    const cs = ColorScheme.light(
      primary: pureBlack,
      onPrimary: voltLime,
      primaryContainer: lightLimeSoft,
      onPrimaryContainer: lightLimeDeep,
      secondary: lightLimeText,
      onSecondary: pureWhite,
      secondaryContainer: lightLimeSoft,
      onSecondaryContainer: lightLimeDeep,
      surface: lightSurface,
      onSurface: pureBlack,
      surfaceContainerHighest: Color(0xFFEBEBEE),
      onSurfaceVariant: lightMuted,
      outline: lightBorder,
      error: Color(0xFFC62828),
      onError: pureWhite,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: cs,
      scaffoldBackgroundColor: pureWhite,
      textTheme: ThemeData.light().textTheme.apply(
            bodyColor: pureBlack,
            displayColor: pureBlack,
          ),
      iconTheme: const IconThemeData(color: pureBlack),
      appBarTheme: const AppBarTheme(
        backgroundColor: pureWhite,
        foregroundColor: pureBlack,
        iconTheme: IconThemeData(color: pureBlack),
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: pureBlack,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
        ),
      ),
      cardTheme: CardThemeData(
        color: lightSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: lightBorder, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: pureWhite,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: const TextStyle(color: pureBlack, fontSize: 18, fontWeight: FontWeight.w800),
        contentTextStyle: const TextStyle(color: pureBlack, fontSize: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: lightBorder),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: pureWhite,
        surfaceTintColor: Colors.transparent,
      ),
      listTileTheme: const ListTileThemeData(
        textColor: pureBlack,
        iconColor: pureBlack,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: lightSurface,
        hintStyle: const TextStyle(color: lightMuted, fontSize: 14),
        labelStyle: const TextStyle(color: lightMuted, fontSize: 14),
        floatingLabelStyle: const TextStyle(color: lightLimeDeep, fontWeight: FontWeight.w700),
        prefixIconColor: lightMuted,
        suffixIconColor: lightMuted,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: lightBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: lightBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: lightLimeText, width: 1.6),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: pureBlack,
          foregroundColor: voltLime,
          disabledBackgroundColor: const Color(0xFFD4D4D8),
          disabledForegroundColor: lightMuted,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: pureBlack,
          foregroundColor: voltLime,
          disabledBackgroundColor: const Color(0xFFD4D4D8),
          disabledForegroundColor: lightMuted,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: pureBlack,
          side: const BorderSide(color: lightBorder, width: 1.2),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: lightLimeDeep),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: pureBlack,
        foregroundColor: voltLime,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: lightLimeText,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return pureBlack;
            return lightSurface;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return voltLime;
            return pureBlack;
          }),
          side: const WidgetStatePropertyAll(BorderSide(color: lightBorder)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: lightSurface,
        selectedColor: pureBlack,
        checkmarkColor: voltLime,
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: WidgetStateColor.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return voltLime;
            return pureBlack;
          }),
        ),
        secondaryLabelStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: voltLime,
        ),
        side: const BorderSide(color: lightBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return voltLime;
          return lightMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return pureBlack;
          return const Color(0xFFD8D8DC);
        }),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: pureWhite,
        indicatorColor: lightLimeSoft,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const IconThemeData(color: lightLimeDeep);
          }
          return const IconThemeData(color: lightMuted);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const TextStyle(color: pureBlack, fontSize: 11.5, fontWeight: FontWeight.w800);
          }
          return const TextStyle(color: lightMuted, fontSize: 11.5, fontWeight: FontWeight.w500);
        }),
      ),
      tabBarTheme: const TabBarThemeData(
        indicatorColor: lightLimeText,
        labelColor: pureBlack,
        unselectedLabelColor: lightMuted,
        labelStyle: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: pureBlack,
        contentTextStyle: TextStyle(color: voltLime, fontWeight: FontWeight.w700),
      ),
      dividerColor: lightBorder,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: SalyaPageTransitionsBuilder(),
          TargetPlatform.iOS: SalyaPageTransitionsBuilder(),
          TargetPlatform.linux: SalyaPageTransitionsBuilder(),
          TargetPlatform.macOS: SalyaPageTransitionsBuilder(),
          TargetPlatform.windows: SalyaPageTransitionsBuilder(),
        },
      ),
    );
  }
}
