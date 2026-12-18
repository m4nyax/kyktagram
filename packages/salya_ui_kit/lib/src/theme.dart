import 'package:flutter/material.dart';

/// Salyasümükoğulları Studio — Yalnızca Siyah ve Beyaz (Açık/Koyu) Dinamik Kontrastlı Tasarım Sistemi
class SalyaTheme {
  static const Color pureBlack = Color(0xFF000000);
  static const Color pureWhite = Color(0xFFFFFFFF);
  static const Color darkSurface = Color(0xFF111111);
  static const Color darkBorder = Color(0xFF2B2B2B);
  static const Color darkMuted = Color(0xFFA8A8A8);
  static const Color lightSurface = Color(0xFFF5F5F5);
  static const Color lightBorder = Color(0xFFDCDCDC);
  static const Color lightMuted = Color(0xFF555555);

  static ThemeData dark() {
    const cs = ColorScheme.dark(
      primary: pureWhite,
      onPrimary: pureBlack,
      secondary: Color(0xFFE0E0E0),
      onSecondary: pureBlack,
      surface: darkSurface,
      onSurface: pureWhite,
      surfaceContainerHighest: Color(0xFF1B1B1B),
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
        floatingLabelStyle: const TextStyle(color: pureWhite, fontWeight: FontWeight.w700),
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
          borderSide: const BorderSide(color: pureWhite, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: pureWhite,
          foregroundColor: pureBlack,
          disabledBackgroundColor: const Color(0xFF333333),
          disabledForegroundColor: darkMuted,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: pureWhite,
          foregroundColor: pureBlack,
          disabledBackgroundColor: const Color(0xFF333333),
          disabledForegroundColor: darkMuted,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: pureWhite,
          side: const BorderSide(color: pureWhite),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: pureWhite),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return pureWhite;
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
        selectedColor: pureWhite,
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
          if (states.contains(WidgetState.selected)) return pureWhite;
          return const Color(0xFF262626);
        }),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: pureBlack,
        indicatorColor: Color(0xFF222222),
      ),
      tabBarTheme: const TabBarThemeData(
        indicatorColor: pureWhite,
        labelColor: pureWhite,
        unselectedLabelColor: darkMuted,
        labelStyle: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: pureWhite,
        contentTextStyle: TextStyle(color: pureBlack, fontWeight: FontWeight.w600),
      ),
      dividerColor: darkBorder,
    );
  }

  static ThemeData light() {
    const cs = ColorScheme.light(
      primary: pureBlack,
      onPrimary: pureWhite,
      secondary: Color(0xFF262626),
      onSecondary: pureWhite,
      surface: lightSurface,
      onSurface: pureBlack,
      surfaceContainerHighest: Color(0xFFEBEBEB),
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
        floatingLabelStyle: const TextStyle(color: pureBlack, fontWeight: FontWeight.w700),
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
          borderSide: const BorderSide(color: pureBlack, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: pureBlack,
          foregroundColor: pureWhite,
          disabledBackgroundColor: const Color(0xFFD0D0D0),
          disabledForegroundColor: lightMuted,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: pureBlack,
          foregroundColor: pureWhite,
          disabledBackgroundColor: const Color(0xFFD0D0D0),
          disabledForegroundColor: lightMuted,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: pureBlack,
          side: const BorderSide(color: pureBlack),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: pureBlack),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return pureBlack;
            return lightSurface;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return pureWhite;
            return pureBlack;
          }),
          side: const WidgetStatePropertyAll(BorderSide(color: lightBorder)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: lightSurface,
        selectedColor: pureBlack,
        checkmarkColor: pureWhite,
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: WidgetStateColor.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return pureWhite;
            return pureBlack;
          }),
        ),
        secondaryLabelStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: pureWhite,
        ),
        side: const BorderSide(color: lightBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return pureWhite;
          return lightMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return pureBlack;
          return const Color(0xFFD8D8D8);
        }),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: pureWhite,
        indicatorColor: Color(0xFFEAEAEA),
      ),
      tabBarTheme: const TabBarThemeData(
        indicatorColor: pureBlack,
        labelColor: pureBlack,
        unselectedLabelColor: lightMuted,
        labelStyle: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: pureBlack,
        contentTextStyle: TextStyle(color: pureWhite, fontWeight: FontWeight.w600),
      ),
      dividerColor: lightBorder,
    );
  }
}
