import 'package:flutter/material.dart';

/// Brand artwork. The mark is the logo without the wordmark, on a
/// transparent background so it works on light and dark surfaces.
abstract final class AppBrand {
  static const markAsset = 'assets/brand/civiltrust_mark.png';
}

/// Z1 design tokens (Figma "CivilTrust · App UI v2 (Z1)", page 01).
///
/// Neutral ink-on-white surfaces, one neon "signal" colour reserved for the
/// single main action and positive progress, magenta "alert" for things that
/// need the user (or that were tampered with). Text colours are tuned for
/// WCAG AA on both white and their tinted backgrounds.
abstract final class AppColors {
  static const ink = Color(0xff121212);
  static const body = Color(0xff4d4d4d);
  static const inkMuted = Color(0xff6b6b6b);
  static const navInactive = Color(0xff767676);
  static const line = Color(0xffe6e6e6);
  static const divider = Color(0xfff0f0f0);
  static const fill = Color(0xfff5f5f5);
  static const surface = Colors.white;
  static const background = Colors.white;

  /// Main call-to-action background; text on it is [ink].
  static const signal = Color(0xff00df00);
  static const signalText = Color(0xff007a00);
  static const signalTint = Color(0xffe8fbe8);

  static const alert = Color(0xffff00f0);
  static const alertText = Color(0xffb000a8);
  static const alertTint = Color(0xffffe8fd);

  static const warnText = Color(0xff8a5a00);
  static const warnTint = Color(0xfffff4dc);

  static const brand = Color(0xff1e3a8a);
  static const brandTint = Color(0xffe8edf8);

  // Legacy names kept so feature code keeps compiling.
  static const primary = ink;
  static const primaryContainer = fill;
  static const accent = signalText;
  static const accentContainer = signalTint;
  static const border = line;
}

abstract final class AppDarkColors {
  static const ink = Color(0xfff2f2f2);
  static const body = Color(0xffc8c8c8);
  static const inkMuted = Color(0xffa3a3a3);
  static const line = Color(0xff2e2e2e);
  static const divider = Color(0xff222222);
  static const fill = Color(0xff1f1f1f);
  static const background = Color(0xff0e0e0e);
  static const surface = Color(0xff161616);
  static const paper = Color(0xff1c1c1c);
  static const signal = AppColors.signal;
  static const signalText = Color(0xff4cf04c);
  static const alertText = Color(0xffff70f5);

  static const primary = ink;
  static const primaryContainer = fill;
  static const accent = signalText;
  static const accentContainer = Color(0xff0f2a0f);
  static const border = line;
}

/// Semantic tone for banners, chips and notices. Z1 notices are tinted
/// blocks without outlines, so [border] equals [background].
enum AppTone {
  info(
    AppColors.brand,
    AppColors.brandTint,
    AppColors.brandTint,
    Color(0xff9db4f0),
    Color(0xff151c2e),
    Color(0xff151c2e),
    Icons.info_outline,
  ),
  success(
    AppColors.signalText,
    AppColors.signalTint,
    AppColors.signalTint,
    AppDarkColors.signalText,
    Color(0xff0f2a0f),
    Color(0xff0f2a0f),
    Icons.check_circle_outline,
  ),
  warning(
    AppColors.warnText,
    AppColors.warnTint,
    AppColors.warnTint,
    Color(0xfffbc85a),
    Color(0xff2b2109),
    Color(0xff2b2109),
    Icons.warning_amber_rounded,
  ),
  danger(
    AppColors.alertText,
    AppColors.alertTint,
    AppColors.alertTint,
    AppDarkColors.alertText,
    Color(0xff2e0f2c),
    Color(0xff2e0f2c),
    Icons.error_outline,
  ),

  /// Only for simulated/demo data, never for real warnings.
  mock(
    Color(0xff5b21b6),
    Color(0xfff1ecfd),
    Color(0xfff1ecfd),
    Color(0xffb9a2f7),
    Color(0xff1f1638),
    Color(0xff1f1638),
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

/// Theme-aware Z1 colours for widgets that need more than [ColorScheme].
class AppPalette {
  const AppPalette._(this.dark);
  final bool dark;

  static AppPalette of(BuildContext context) =>
      AppPalette._(Theme.of(context).brightness == Brightness.dark);

  Color get ink => dark ? AppDarkColors.ink : AppColors.ink;
  Color get body => dark ? AppDarkColors.body : AppColors.body;
  Color get muted => dark ? AppDarkColors.inkMuted : AppColors.inkMuted;
  Color get line => dark ? AppDarkColors.line : AppColors.line;
  Color get divider => dark ? AppDarkColors.divider : AppColors.divider;
  Color get fill => dark ? AppDarkColors.fill : AppColors.fill;
  Color get surface => dark ? AppDarkColors.surface : AppColors.surface;
  Color get signal => AppColors.signal;
  Color get signalText => dark ? AppDarkColors.signalText : AppColors.signalText;
  Color get signalTint =>
      dark ? AppDarkColors.accentContainer : AppColors.signalTint;
  Color get alertText => dark ? AppDarkColors.alertText : AppColors.alertText;

  /// Background of the dark "needs you" card; stays dark in both modes.
  Color get inkCard => dark ? const Color(0xff222222) : AppColors.ink;
}

/// Bundled typefaces (assets/fonts, SIL OFL 1.1).
abstract final class AppFonts {
  static const sans = 'BeVietnamPro';

  /// Amounts and contract codes, as in the Figma "Amount" style.
  static const mono = 'JetBrainsMono';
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
  static const double xxl = 32;
}

/// Z1 radius tokens: 10 small controls, 12 inputs/tiles/notices,
/// 16 cards, 24 sheets, pill for the main button and chips.
abstract final class AppRadius {
  static const double sm = 8;
  static const double md = 10;
  static const double lg = 12;
  static const double xl = 16;
  static const double sheet = 24;
  static const double pill = 999;

  static BorderRadius get small => BorderRadius.circular(sm);
  static BorderRadius get medium => BorderRadius.circular(md);
  static BorderRadius get large => BorderRadius.circular(lg);
  static BorderRadius get card => BorderRadius.circular(xl);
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

  /// Main call-to-action height (one per screen).
  static const double ctaHeight = 52;
}

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.ink,
    primary: AppColors.ink,
    onPrimary: Colors.white,
    primaryContainer: AppColors.fill,
    onPrimaryContainer: AppColors.ink,
    secondary: AppColors.signal,
    onSecondary: AppColors.ink,
    secondaryContainer: AppColors.signalTint,
    onSecondaryContainer: AppColors.signalText,
    tertiary: AppColors.brand,
    surface: AppColors.surface,
    onSurface: AppColors.ink,
    onSurfaceVariant: AppColors.inkMuted,
    surfaceContainerHighest: AppColors.fill,
    surfaceContainerHigh: AppColors.fill,
    surfaceContainer: AppColors.fill,
    surfaceContainerLow: AppColors.surface,
    error: AppColors.alertText,
    outline: AppColors.line,
    outlineVariant: AppColors.divider,
  );
  return _themeFromScheme(
    scheme: scheme,
    background: AppColors.background,
    surface: AppColors.surface,
    fill: AppColors.fill,
    borderColor: AppColors.line,
    divider: AppColors.divider,
    ink: AppColors.ink,
    inkMuted: AppColors.inkMuted,
    navInactive: AppColors.navInactive,
  );
}

ThemeData buildDarkAppTheme() {
  final scheme = ColorScheme.fromSeed(
    brightness: Brightness.dark,
    seedColor: AppColors.ink,
    primary: AppDarkColors.ink,
    onPrimary: AppDarkColors.background,
    primaryContainer: AppDarkColors.fill,
    onPrimaryContainer: AppDarkColors.ink,
    secondary: AppColors.signal,
    onSecondary: AppColors.ink,
    secondaryContainer: AppDarkColors.accentContainer,
    onSecondaryContainer: AppDarkColors.signalText,
    tertiary: const Color(0xff9db4f0),
    surface: AppDarkColors.surface,
    onSurface: AppDarkColors.ink,
    onSurfaceVariant: AppDarkColors.inkMuted,
    surfaceContainerHighest: AppDarkColors.fill,
    surfaceContainerHigh: AppDarkColors.fill,
    surfaceContainer: AppDarkColors.fill,
    surfaceContainerLow: AppDarkColors.surface,
    error: AppDarkColors.alertText,
    outline: AppDarkColors.line,
    outlineVariant: AppDarkColors.divider,
  );
  return _themeFromScheme(
    scheme: scheme,
    background: AppDarkColors.background,
    surface: AppDarkColors.surface,
    fill: AppDarkColors.fill,
    borderColor: AppDarkColors.line,
    divider: AppDarkColors.divider,
    ink: AppDarkColors.ink,
    inkMuted: AppDarkColors.inkMuted,
    navInactive: AppDarkColors.inkMuted,
  );
}

ThemeData _themeFromScheme({
  required ColorScheme scheme,
  required Color background,
  required Color surface,
  required Color fill,
  required Color borderColor,
  required Color divider,
  required Color ink,
  required Color inkMuted,
  required Color navInactive,
}) {
  const tight = -0.03; // Z1 tracking: −3% (looser than Zora for diacritics).
  InputBorder border(Color color, [double width = 1]) => LabelAboveBorder(
    borderRadius: AppRadius.large,
    borderSide: BorderSide(color: color, width: width),
  );
  final text = TextTheme(
    displaySmall: TextStyle(
      fontSize: 30,
      height: 1.2,
      fontWeight: FontWeight.w700,
      letterSpacing: 30 * tight,
      color: ink,
    ),
    headlineMedium: TextStyle(
      fontSize: 24,
      height: 1.25,
      fontWeight: FontWeight.w700,
      letterSpacing: 24 * tight,
      color: ink,
    ),
    headlineSmall: TextStyle(
      fontSize: 20,
      height: 1.3,
      fontWeight: FontWeight.w700,
      letterSpacing: 20 * tight,
      color: ink,
    ),
    titleLarge: const TextStyle(
      fontSize: 17,
      height: 1.3,
      fontWeight: FontWeight.w700,
      letterSpacing: 17 * tight,
    ),
    titleMedium: const TextStyle(
      fontSize: 15,
      height: 1.35,
      fontWeight: FontWeight.w600,
    ),
    titleSmall: const TextStyle(
      fontSize: 13,
      height: 1.35,
      fontWeight: FontWeight.w600,
    ),
    bodyLarge: const TextStyle(fontSize: 15, height: 1.45),
    bodyMedium: const TextStyle(fontSize: 14, height: 1.45),
    bodySmall: const TextStyle(fontSize: 13, height: 1.4),
    labelLarge: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    labelMedium: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    labelSmall: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
  );
  const pill = StadiumBorder();
  return ThemeData(
    useMaterial3: true,
    fontFamily: AppFonts.sans,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    canvasColor: background,
    textTheme: text,
    dividerColor: divider,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 56,
      centerTitle: false,
      titleTextStyle: text.titleMedium?.copyWith(color: ink),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: surface,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.card,
        side: BorderSide(color: borderColor),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: false,
      isDense: false,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.fromLTRB(
        14,
        13 + LabelAboveBorder.band,
        14,
        13,
      ),
      border: border(borderColor),
      enabledBorder: border(borderColor),
      focusedBorder: border(ink, 1.5),
      errorBorder: border(scheme.error),
      focusedErrorBorder: border(scheme.error, 1.5),
      helperMaxLines: 3,
      errorMaxLines: 3,
      labelStyle: TextStyle(
        color: ink,
        // Floating labels render at 75%; 17.33 × 0.75 ≈ 13 (Figma).
        fontSize: 17.33,
        fontWeight: FontWeight.w600,
      ),
      floatingLabelStyle: TextStyle(
        color: ink,
        // Floating labels render at 75%; 17.33 × 0.75 ≈ 13 (Figma).
        fontSize: 17.33,
        fontWeight: FontWeight.w600,
      ),
      hintStyle: TextStyle(color: inkMuted, fontSize: 15),
      helperStyle: TextStyle(color: inkMuted, fontSize: 12),
    ),
    // Main action: neon pill, ink label. One per screen.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.signal,
        foregroundColor: AppColors.ink,
        disabledBackgroundColor: fill,
        disabledForegroundColor: inkMuted,
        minimumSize: const Size(0, AppLayout.ctaHeight),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: pill,
        textStyle: text.labelLarge?.copyWith(fontSize: 16),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        shape: pill,
        side: BorderSide(color: borderColor),
        textStyle: text.labelLarge,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        elevation: 0,
        backgroundColor: ink,
        foregroundColor: background,
        minimumSize: const Size(0, 48),
        shape: pill,
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: ink,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: AppRadius.medium),
        textStyle: text.labelLarge,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: ink),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      side: BorderSide(color: navInactive, width: 1.5),
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? ink : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll(background),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? ink : navInactive,
      ),
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? AppColors.signal : fill,
      ),
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? AppColors.ink : navInactive,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: fill,
      side: BorderSide.none,
      shape: pill,
      labelStyle: text.labelMedium?.copyWith(color: ink),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: ink,
      textColor: ink,
      minTileHeight: 56,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: AppColors.signal,
      linearTrackColor: borderColor,
      circularTrackColor: borderColor,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: borderColor,
      dragHandleSize: const Size(36, 4),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titleTextStyle: text.headlineSmall,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.card,
        side: BorderSide(color: borderColor),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: Colors.transparent,
      height: 64,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 24,
          color: states.contains(WidgetState.selected) ? ink : navInactive,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? ink : navInactive,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: background,
      indicatorColor: fill,
      selectedIconTheme: IconThemeData(color: ink),
      unselectedIconTheme: IconThemeData(color: navInactive),
      selectedLabelTextStyle: TextStyle(
        color: ink,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelTextStyle: TextStyle(color: navInactive),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.ink,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: AppRadius.large),
    ),
    dividerTheme: DividerThemeData(color: divider, space: 1),
  );
}


/// Figma input: the label sits *above* a r12 box instead of in a notch.
/// Keeps `labelText` (and Material's label semantics) but draws the outline
/// [band] px lower, so the floating label reads as a caption over the field.
class LabelAboveBorder extends OutlineInputBorder {
  const LabelAboveBorder({
    super.borderSide = const BorderSide(),
    super.borderRadius = const BorderRadius.all(Radius.circular(12)),
  }) : super(gapPadding: 0);

  /// Height reserved above the box for the label.
  ///
  /// No band is reserved below the box: Material lays helper/error text out
  /// right after the whole decorator, so a bottom band pushed every
  /// description ~18px away from its own field. The theme compensates with a
  /// smaller bottom content padding, keeping the input text centred in the
  /// visible box (top padding = 13 + band, bottom padding = 13).
  static const double band = 18;

  @override
  LabelAboveBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) => LabelAboveBorder(
    borderSide: borderSide ?? this.borderSide,
    borderRadius: borderRadius ?? this.borderRadius,
  );

  @override
  LabelAboveBorder scale(double t) => LabelAboveBorder(
    borderSide: borderSide.scale(t),
    borderRadius: borderRadius * t,
  );

  Rect _box(Rect rect) => Rect.fromLTRB(
    rect.left,
    rect.top + band,
    rect.right,
    rect.bottom,
  );

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      super.getInnerPath(_box(rect), textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      super.getOuterPath(_box(rect), textDirection: textDirection);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    if (borderSide.style == BorderStyle.none) return;
    final outer = borderRadius.toRRect(_box(rect));
    canvas.drawRRect(
      outer.deflate(borderSide.strokeInset),
      borderSide.toPaint(),
    );
  }
}
