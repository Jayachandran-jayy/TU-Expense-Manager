/// The app's look, in one place so both targets wear it.
///
/// Calm and low-contrast: a cool off-white page, cards only a step lighter,
/// no shadows, and colour kept for money and identity. Buttons are pills:
/// accent for the main action, soft grey for the rest.
library;

import 'package:flutter/material.dart';

/// The default seed every accent colour in the app is derived from.
const Color kSeedColor = Color(0xFF456BD6);

/// The bundled typeface (assets/fonts, SIL OFL).
const String kFontFamily = 'Outfit';

/// Neutral surfaces and text for one brightness. Kept apart from the accent
/// so changing the accent never moves the page, card or text colours.
class _Neutrals {
  const _Neutrals({
    required this.page,
    required this.card,
    required this.container,
    required this.containerHigh,
    required this.containerHighest,
    required this.text,
    required this.muted,
    required this.outline,
    required this.divider,
    required this.action,
    required this.onAction,
  });

  final Color page;
  final Color card;
  final Color container;
  final Color containerHigh;
  final Color containerHighest;
  final Color text;

  /// Secondary text. Darker than the reference's grey so it still reads at
  /// 4.5:1 on the page and on cards.
  final Color muted;

  /// Field and control outlines: 3:1 against the page, as a boundary needs.
  final Color outline;
  final Color divider;

  /// The dark-slate primary action.
  final Color action;
  final Color onAction;
}

const _Neutrals _light = _Neutrals(
  page: Color(0xFFF0F3F8),
  card: Color(0xFFF6F8FD),
  container: Color(0xFFEAEDF3),
  containerHigh: Color(0xFFE2E5EC),
  containerHighest: Color(0xFFD7DAE3),
  text: Color(0xFF363639),
  muted: Color(0xFF6B6B73),
  outline: Color(0xFF878F9A),
  divider: Color(0xFFD5DBE0),
  action: Color(0xFF3C4351),
  onAction: Color(0xFFFFFFFF),
);

const _Neutrals _dark = _Neutrals(
  page: Color(0xFF131416),
  card: Color(0xFF222427),
  container: Color(0xFF1B1D20),
  containerHigh: Color(0xFF2A2D31),
  containerHighest: Color(0xFF33363B),
  text: Color(0xFFD8D9DF),
  muted: Color(0xFF9A9CA3),
  outline: Color(0xFF6E727B),
  divider: Color(0xFF2E3136),
  action: Color(0xFF454B58),
  onAction: Color(0xFFFFFFFF),
);

/// Pure black with obsidian cards, for OLED screens.
const _Neutrals _oled = _Neutrals(
  page: Color(0xFF000000),
  card: Color(0xFF121418),
  container: Color(0xFF121418),
  containerHigh: Color(0xFF1A1D24),
  containerHighest: Color(0xFF222630),
  text: Color(0xFFD8D9DF),
  muted: Color(0xFF9A9CA3),
  outline: Color(0xFF5F6470),
  divider: Color(0xFF222630),
  action: Color(0xFF3A404C),
  onAction: Color(0xFFFFFFFF),
);

/// Corner radii, shared so cards, fields and sheets agree.
abstract final class AppRadius {
  static const double tile = 14;
  static const double field = 20;
  static const double card = 24;
  static const double sheet = 32;
}

/// The app's extra colours for [theme], with a fallback for a theme that was
/// not built by [appTheme] (tests, and hosts that bring their own).
AppColors appColors(ThemeData theme) =>
    theme.extension<AppColors>() ??
    (theme.brightness == Brightness.dark ? _darkColors : _lightColors);

/// The red that money going out is drawn in.
Color expenseColor(ThemeData theme) => appColors(theme).expense;

const AppColors _lightColors = AppColors(
  expense: Color(0xFFC9443A),
  heroStart: Color(0xFF6B748B),
  heroEnd: Color(0xFF4E566B),
);

const AppColors _darkColors = AppColors(
  expense: Color(0xFFF2786F),
  heroStart: Color(0xFF3A3F4C),
  heroEnd: Color(0xFF262A32),
);

/// The colours [ColorScheme] has no role for.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.expense,
    required this.heroStart,
    required this.heroEnd,
  });

  final Color expense;

  /// The slate gradient behind the dashboard's headline card.
  final Color heroStart;
  final Color heroEnd;

  @override
  AppColors copyWith({Color? expense, Color? heroStart, Color? heroEnd}) =>
      AppColors(
        expense: expense ?? this.expense,
        heroStart: heroStart ?? this.heroStart,
        heroEnd: heroEnd ?? this.heroEnd,
      );

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    return AppColors(
      expense: Color.lerp(expense, other.expense, t)!,
      heroStart: Color.lerp(heroStart, other.heroStart, t)!,
      heroEnd: Color.lerp(heroEnd, other.heroEnd, t)!,
    );
  }
}

/// The theme for [brightness].
///
/// Supports custom [seedColor] and [isOled] (pitch black scaffold and dark
/// obsidian container surfaces for true black OLED displays).
ThemeData appTheme(
  Brightness brightness, {
  Color seedColor = kSeedColor,
  bool isOled = false,
}) {
  final bool dark = brightness == Brightness.dark;
  final _Neutrals n = dark ? (isOled ? _oled : _dark) : _light;

  final ColorScheme scheme =
      ColorScheme.fromSeed(
        seedColor: seedColor,
        brightness: brightness,
        // Keeps the accent the colour that was picked instead of a tonal cousin.
        dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
      ).copyWith(
        surface: n.page,
        onSurface: n.text,
        onSurfaceVariant: n.muted,
        surfaceDim: n.page,
        surfaceBright: n.containerHigh,
        surfaceContainerLowest: n.page,
        surfaceContainerLow: n.card,
        surfaceContainer: n.container,
        surfaceContainerHigh: n.containerHigh,
        surfaceContainerHighest: n.containerHighest,
        outline: n.outline,
        outlineVariant: n.divider,
        secondaryContainer: n.containerHighest,
    onSecondaryContainer: n.text,
    inverseSurface: n.action,
        onInverseSurface: n.onAction,
        surfaceTint: Colors.transparent,
      );

  final TextTheme text = _textTheme(
    ThemeData(brightness: brightness, fontFamily: kFontFamily).textTheme,
    n,
  );

  const StadiumBorder pill = StadiumBorder();
  // Compact pills: 44 tall, with the default padded tap target keeping the
  // touch area at 48.
  const Size buttonSize = Size(56, 44);
  const EdgeInsets buttonPadding = EdgeInsets.symmetric(horizontal: 18);
  final TextStyle buttonText = text.labelLarge!.copyWith(
    fontSize: 15,
    fontWeight: FontWeight.w600,
  );

  OutlineInputBorder fieldBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.field),
        borderSide: BorderSide(color: color, width: width),
      );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: kFontFamily,
    textTheme: text,
    scaffoldBackgroundColor: n.page,
    canvasColor: n.page,
    cardColor: n.card,
    // Small icons everywhere; line weight comes from the outline glyphs.
    iconTheme: IconThemeData(size: 22, color: n.text),
    dividerColor: n.divider,
    splashFactory: InkSparkle.splashFactory,
    extensions: <ThemeExtension<dynamic>>[dark ? _darkColors : _lightColors],
    appBarTheme: AppBarTheme(
      backgroundColor: n.page,
      foregroundColor: n.text,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      centerTitle: false,
      toolbarHeight: 72,
      titleSpacing: 16,
      // 24, not the reference's 28, so a pushed screen's title fits beside
      // its back button and action.
      titleTextStyle: text.headlineSmall?.copyWith(fontSize: 24),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: isOled && dark ? n.page : n.card,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
      iconTheme: WidgetStateProperty.resolveWith((Set<WidgetState> states) {
        return IconThemeData(
          size: 26,
          color: states.contains(WidgetState.selected) ? n.text : n.muted,
        );
      }),
    ),
    cardTheme: CardThemeData(
      color: n.card,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      // Colours stay the scheme's: accent for filled, soft grey for tonal.
      style: FilledButton.styleFrom(
        minimumSize: buttonSize,
        shape: pill,
        textStyle: buttonText,
        padding: buttonPadding,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 0,
        minimumSize: buttonSize,
        padding: buttonPadding,
        shape: pill,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: n.text,
        side: BorderSide(color: n.outline),
        minimumSize: buttonSize,
        padding: buttonPadding,
        shape: pill,
        textStyle: buttonText.copyWith(fontWeight: FontWeight.w500),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: dark ? scheme.primaryFixedDim : scheme.primary,
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        shape: pill,
        textStyle: buttonText,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: n.text,
        minimumSize: const Size(48, 48),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: n.action,
      foregroundColor: n.onAction,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      shape: pill,
      extendedTextStyle: buttonText,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: false,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      labelStyle: text.bodyLarge?.copyWith(color: n.muted),
      floatingLabelStyle: text.bodyLarge?.copyWith(color: n.muted),
      hintStyle: text.titleMedium?.copyWith(color: n.muted),
      border: fieldBorder(n.outline),
      enabledBorder: fieldBorder(n.outline),
      focusedBorder: fieldBorder(scheme.primary, 2),
      errorBorder: fieldBorder(scheme.error),
      focusedErrorBorder: fieldBorder(scheme.error, 2),
      disabledBorder: fieldBorder(n.divider),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: n.containerHigh,
      selectedColor: scheme.primary,
      secondarySelectedColor: scheme.primary,
      checkmarkColor: scheme.onPrimary,
      labelStyle: text.labelLarge?.copyWith(color: n.text),
      secondaryLabelStyle: text.labelLarge?.copyWith(color: scheme.onPrimary),
      side: BorderSide.none,
      shape: pill,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: n.containerHighest,
        foregroundColor: n.muted,
        selectedBackgroundColor: n.card,
        selectedForegroundColor: n.text,
        side: BorderSide.none,
        shape: pill,
        textStyle: buttonText,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: n.page,
      modalBackgroundColor: n.page,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: n.containerHighest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheet),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: n.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      titleTextStyle: text.titleLarge,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: n.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.tile + 2),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll<Color>(n.card),
        surfaceTintColor: const WidgetStatePropertyAll<Color>(
          Colors.transparent,
        ),
        shape: WidgetStatePropertyAll<OutlinedBorder>(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.tile + 2),
          ),
        ),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: n.muted,
      leadingAndTrailingTextStyle: text.bodyMedium,
      minVerticalPadding: 12,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      titleTextStyle: text.titleMedium,
      subtitleTextStyle: text.bodyMedium?.copyWith(color: n.muted),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: n.action,
      contentTextStyle: text.bodyMedium?.copyWith(color: n.onAction),
      actionTextColor: scheme.primaryFixedDim,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.tile + 2),
      ),
    ),
    dividerTheme: DividerThemeData(color: n.divider, thickness: 1, space: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: n.containerHighest,
      circularTrackColor: Colors.transparent,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: n.action,
        borderRadius: BorderRadius.circular(10),
      ),
      textStyle: text.bodySmall?.copyWith(color: n.onAction),
    ),
  );
}

/// Large, bold titles and calm body text, all in [kFontFamily].
TextTheme _textTheme(TextTheme base, _Neutrals n) {
  TextStyle? tone(TextStyle? s, FontWeight w, {double? size, Color? color}) =>
      s?.copyWith(
        fontFamily: kFontFamily,
        fontWeight: w,
        fontSize: size,
        color: color ?? n.text,
        letterSpacing: 0,
      );

  return base.copyWith(
    displaySmall: tone(base.displaySmall, FontWeight.w700),
    headlineLarge: tone(base.headlineLarge, FontWeight.w700),
    headlineMedium: tone(base.headlineMedium, FontWeight.w700),
    headlineSmall: tone(base.headlineSmall, FontWeight.w700, size: 28),
    titleLarge: tone(base.titleLarge, FontWeight.w700, size: 22),
    titleMedium: tone(base.titleMedium, FontWeight.w600, size: 17),
    titleSmall: tone(base.titleSmall, FontWeight.w600),
    bodyLarge: tone(base.bodyLarge, FontWeight.w400),
    bodyMedium: tone(base.bodyMedium, FontWeight.w400, size: 15),
    bodySmall: tone(base.bodySmall, FontWeight.w400, size: 13, color: n.muted),
    labelLarge: tone(base.labelLarge, FontWeight.w600),
    labelMedium: tone(base.labelMedium, FontWeight.w500, color: n.muted),
    labelSmall: tone(base.labelSmall, FontWeight.w500),
  );
}
