import 'package:flutter/material.dart';

/// Brand artwork. The mark is the logo without the wordmark, on a
/// transparent background so it works on light and dark surfaces.
abstract final class AppBrand {
  static const markAsset = 'assets/brand/civiltrust_mark.png';
}

/// Design tokens for CivilTrust. Colors are chosen for WCAG AA contrast on
/// light and dark surfaces; status tones are kept distinct so a legal notice,
/// simulated data and an error never share the same visual treatment.
abstract final class AppColors {
  static const primary = Color(0xff1e3a8a); // navy — trust, legal
  static const primaryContainer = Color(0xffdbe4ff);
  static const accent = Color(0xff0d9488); // teal — continuity with v1 brand
  static const accentContainer = Color(0xffccfbf1);
  static const background = Color(0xfff8fafc);
  static const surface = Colors.white;
  static const border = Color(0xffd8dee8);
  static const ink = Color(0xff0f172a);
  static const inkMuted = Color(0xff475569);
}

abstract final class AppDarkColors {
  static const primary = Color(0xff93c5fd);
  static const primaryContainer = Color(0xff1e3a8a);
  static const accent = Color(0xff2dd4bf);
  static const accentContainer = Color(0xff134e4a);
  static const background = Color(0xff0b1220);
  static const surface = Color(0xff111827);
  static const paper = Color(0xff182132);
  static const border = Color(0xff273449);
  static const ink = Color(0xfff1f5f9);
  static const inkMuted = Color(0xff94a3b8);
}

/// Semantic tone for banners, chips and notices.
enum AppTone {
  info(
    Color(0xff0369a1),
    Color(0xfff0f9ff),
    Color(0xffbae6fd),
    Color(0xff38bdf8),
    Color(0xff0c2438),
    Color(0xff075985),
    Icons.info_outline,
  ),
  success(
    Color(0xff15803d),
    Color(0xfff0fdf4),
    Color(0xffbbf7d0),
    Color(0xff4ade80),
    Color(0xff0d2b1b),
    Color(0xff166534),
    Icons.check_circle_outline,
  ),
  warning(
    Color(0xffb45309),
    Color(0xfffffbeb),
    Color(0xfffcd34d),
    Color(0xfffbbf24),
    Color(0xff2b1f09),
    Color(0xff92400e),
    Icons.warning_amber_rounded,
  ),
  danger(
    Color(0xffb91c1c),
    Color(0xfffef2f2),
    Color(0xfffecaca),
    Color(0xfff87171),
    Color(0xff2f1116),
    Color(0xff991b1b),
    Icons.error_outline,
  ),

  /// Only for simulated/demo data, never for real warnings.
  mock(
    Color(0xff6d28d9),
    Color(0xfff5f3ff),
    Color(0xffddd6fe),
    Color(0xffa78bfa),
    Color(0xff1f1638),
    Color(0xff5b21b6),
    Icons.science_outlined,
  );

  const AppTone(
    this.foreground,
    this.background,
    this.border,
    this.darkForeground,
    this.darkBackground,
    this.darkBorder,
    this.icon,
  );
  final Color foreground;
  final Color background;
  final Color border;
  final Color darkForeground;
  final Color darkBackground;
  final Color darkBorder;
  final IconData icon;

  Color fg(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? darkForeground
          : foreground;

  Color bg(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? darkBackground
          : background;

  Color bd(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? darkBorder : border;
}

abstract final class AppBreakpoints {
  /// Below this width the app uses a bottom navigation bar.
  static const rail = 840.0;

  /// From this width the rail shows labels next to icons.
  static const extendedRail = 1200.0;
}

/// Spacing scale (4dp grid) used across pages and components.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
}

/// Border radius tokens.
abstract final class AppRadius {
  static const double sm = 8;
  static const double md = 10;
  static const double lg = 12;
  static const double pill = 999;

  static BorderRadius get small => BorderRadius.circular(sm);
  static BorderRadius get medium => BorderRadius.circular(md);
  static BorderRadius get large => BorderRadius.circular(lg);
}

/// Shared page layout metrics so every screen uses consistent outer margins
/// and max content width without nested double-padding.
abstract final class AppLayout {
  static const double maxContentWidth = 640;
  static const EdgeInsets pagePadding = EdgeInsets.symmetric(
    horizontal: AppSpacing.lg,
    vertical: AppSpacing.md,
  );
  static const EdgeInsets cardPadding = EdgeInsets.all(AppSpacing.lg);
  static const EdgeInsets compactPadding = EdgeInsets.all(AppSpacing.md);
}

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.primary,
    primary: AppColors.primary,
    onPrimary: Colors.white,
    primaryContainer: AppColors.primaryContainer,
    secondary: AppColors.accent,
    onSecondary: Colors.white,
    secondaryContainer: AppColors.accentContainer,
    surface: AppColors.surface,
    onSurface: AppColors.ink,
    onSurfaceVariant: AppColors.inkMuted,
    error: AppTone.danger.foreground,
    outline: AppColors.border,
  );
  return _themeFromScheme(
    scheme: scheme,
    background: AppColors.background,
    surface: AppColors.surface,
    borderColor: AppColors.border,
    ink: AppColors.ink,
    inkMuted: AppColors.inkMuted,
    navSelected: AppColors.primary,
    navIndicator: AppColors.primaryContainer,
  );
}

ThemeData buildDarkAppTheme() {
  final scheme = ColorScheme.fromSeed(
    brightness: Brightness.dark,
    seedColor: AppColors.primary,
    primary: AppDarkColors.primary,
    onPrimary: AppDarkColors.background,
    primaryContainer: AppDarkColors.primaryContainer,
    onPrimaryContainer: AppDarkColors.ink,
    secondary: AppDarkColors.accent,
    onSecondary: AppDarkColors.background,
    secondaryContainer: AppDarkColors.accentContainer,
    onSecondaryContainer: AppDarkColors.ink,
    surface: AppDarkColors.surface,
    onSurface: AppDarkColors.ink,
    onSurfaceVariant: AppDarkColors.inkMuted,
    error: AppTone.danger.darkForeground,
    outline: AppDarkColors.border,
  );
  return _themeFromScheme(
    scheme: scheme,
    background: AppDarkColors.background,
    surface: AppDarkColors.surface,
    borderColor: AppDarkColors.border,
    ink: AppDarkColors.ink,
    inkMuted: AppDarkColors.inkMuted,
    navSelected: AppDarkColors.primary,
    navIndicator: AppDarkColors.primaryContainer,
  );
}

ThemeData _themeFromScheme({
  required ColorScheme scheme,
  required Color background,
  required Color surface,
  required Color borderColor,
  required Color ink,
  required Color inkMuted,
  required Color navSelected,
  required Color navIndicator,
}) {
  final radius = AppRadius.medium;
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: color, width: width),
      );
  final text = TextTheme(
    headlineMedium: TextStyle(
      fontSize: 21,
      height: 1.25,
      fontWeight: FontWeight.w800,
      color: ink,
    ),
    titleLarge: const TextStyle(
      fontSize: 17,
      height: 1.3,
      fontWeight: FontWeight.w700,
    ),
    titleMedium: const TextStyle(
      fontSize: 15,
      height: 1.35,
      fontWeight: FontWeight.w700,
    ),
    bodyLarge: const TextStyle(fontSize: 14.5, height: 1.4),
    bodyMedium: const TextStyle(fontSize: 13.5, height: 1.4),
    bodySmall: const TextStyle(fontSize: 12, height: 1.35),
    labelLarge: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    textTheme: text,
    appBarTheme: AppBarTheme(
      backgroundColor: surface,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 1,
      toolbarHeight: 56,
      shape: Border(bottom: BorderSide(color: borderColor)),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: surface,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.large,
        side: BorderSide(color: borderColor),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      isDense: true,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: border(borderColor),
      enabledBorder: border(borderColor),
      focusedBorder: border(navSelected, 1.75),
      errorBorder: border(scheme.error),
      focusedErrorBorder: border(scheme.error, 1.75),
      helperMaxLines: 3,
      errorMaxLines: 3,
      labelStyle: TextStyle(color: inkMuted, fontSize: 13),
      helperStyle: TextStyle(color: inkMuted, fontSize: 12),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: radius),
        side: BorderSide(color: borderColor),
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 40),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        textStyle: text.labelLarge,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: navIndicator,
      height: 60,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11.5,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? navSelected : inkMuted,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      indicatorColor: navIndicator,
      selectedIconTheme: IconThemeData(color: navSelected),
      selectedLabelTextStyle: TextStyle(
        color: navSelected,
        fontWeight: FontWeight.w700,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
    ),
    dividerTheme: DividerThemeData(color: borderColor),
  );
}
