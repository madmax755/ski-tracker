/// The app's theme and domain colour helpers. Also the entry point for the
/// design tokens ([AppColors], [Space], [Radii], [AppType], [Motion] …) and
/// the activity helpers, re-exported from `design/`. Components come from
/// `widgets.dart`.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/map_way.dart';
import 'design/tokens.dart';

export 'design/activity.dart';
export 'design/tokens.dart';

/// System bars for the whole app: transparent status bar with light icons,
/// navigation area in the colour of the bottom bar.
const SystemUiOverlayStyle appOverlayStyle = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: AppColors.surfaceLow,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarContrastEnforced: false,
);

/// Material theme in the instrument look, so stock widgets (dialogs, list
/// tiles, switches, text fields, menus) match the design-system components.
ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.accent,
    brightness: Brightness.dark,
  ).copyWith(
    surface: AppColors.background,
    onSurface: AppColors.text,
    onSurfaceVariant: AppColors.textDim,
    primary: AppColors.accent,
    onPrimary: AppColors.onBright,
    secondary: AppColors.accent,
    onSecondary: AppColors.onBright,
    error: AppColors.stop,
    onError: AppColors.text,
    outline: AppColors.hairline,
    outlineVariant: AppColors.hairline,
    surfaceContainerLow: AppColors.surfaceLow,
    surfaceContainer: AppColors.surface,
    surfaceContainerHigh: AppColors.surfaceHigh,
    surfaceContainerHighest: AppColors.surfaceHigh,
    surfaceTint: Colors.transparent,
  );
  const buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(Radii.md)));
  const buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 12);
  // Component themes replace text styles wholesale: start from the platform's
  // own typography so the font family is kept.
  final base = ThemeData(useMaterial3: true, brightness: Brightness.dark, colorScheme: scheme).textTheme.bodyMedium!;
  TextStyle type(TextStyle style) => base.merge(style);
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    splashColor: AppColors.accent.withValues(alpha: 0.10),
    highlightColor: AppColors.accent.withValues(alpha: 0.06),
    focusColor: AppColors.accent.withValues(alpha: 0.16),
    hoverColor: AppColors.accent.withValues(alpha: 0.06),
    iconTheme: const IconThemeData(color: AppColors.text),
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: appOverlayStyle,
      titleTextStyle: type(const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.text)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.surfaceLow,
      indicatorColor: AppColors.accent.withValues(alpha: 0.25),
      height: 68,
      labelTextStyle: WidgetStateProperty.all(
        type(const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text)),
      ),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.hairline, thickness: 1, space: 1),
    listTileTheme: ListTileThemeData(
      iconColor: AppColors.textDim,
      titleTextStyle: type(const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.text)),
      subtitleTextStyle: type(const TextStyle(fontSize: 14, height: 1.3, color: AppColors.textDim)),
      minVerticalPadding: 10,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onBright,
        minimumSize: const Size(64, Sizes.tap),
        padding: buttonPadding,
        shape: buttonShape,
        textStyle: type(AppType.button.copyWith(fontSize: 16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.text,
        minimumSize: const Size(64, Sizes.tap),
        padding: buttonPadding,
        shape: buttonShape,
        side: const BorderSide(color: AppColors.hairline, width: 1.2),
        textStyle: type(AppType.button.copyWith(fontSize: 16)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.accent,
        minimumSize: const Size(64, Sizes.tap),
        shape: buttonShape,
        textStyle: type(AppType.button.copyWith(fontSize: 16)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: AppColors.text, minimumSize: const Size(Sizes.tap, Sizes.tap)),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: AppColors.surfaceHigh,
      foregroundColor: AppColors.text,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(18)),
        side: BorderSide(color: AppColors.hairline),
      ),
    ),
    // A light knob on the cyan track (a black one read as a hole), a dim one
    // when off; disabled, both fade.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) {
        final on = s.contains(WidgetState.selected);
        if (s.contains(WidgetState.disabled)) return on ? AppColors.textDim : AppColors.textFaint;
        return on ? AppColors.text : AppColors.textDim;
      }),
      trackColor: WidgetStateProperty.resolveWith((s) {
        final on = s.contains(WidgetState.selected);
        if (s.contains(WidgetState.disabled)) return on ? AppColors.accent.withValues(alpha: 0.35) : AppColors.surface;
        return on ? AppColors.accent : AppColors.surfaceHigh;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.selected)) return Colors.transparent;
        return s.contains(WidgetState.disabled) ? AppColors.hairline : AppColors.textFaint;
      }),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.accent,
      linearTrackColor: AppColors.surfaceHigh,
      circularTrackColor: Colors.transparent,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(Radii.xl)),
        side: BorderSide(color: AppColors.hairline, width: 1.5),
      ),
      titleTextStyle: type(AppType.title),
      contentTextStyle: type(const TextStyle(fontSize: 16, height: 1.35, color: AppColors.textDim)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: AppColors.scrim,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(Radii.md)),
        side: BorderSide(color: AppColors.hairline),
      ),
      textStyle: type(const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.text)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.surface,
      side: const BorderSide(color: AppColors.hairline),
      labelStyle: type(const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.surfaceHigh,
      contentTextStyle: type(const TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w600)),
      behavior: SnackBarBehavior.floating,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(Radii.md)),
        side: BorderSide(color: AppColors.hairline),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: AppColors.background,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(Radii.md)),
        borderSide: BorderSide(color: AppColors.hairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(Radii.md)),
        borderSide: BorderSide(color: AppColors.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(Radii.md)),
        borderSide: BorderSide(color: AppColors.accent, width: 2),
      ),
    ),
  );
}

/// Top of the speed colour scale, m/s (80 km/h).
const double speedScaleMax = 80 / 3.6;

const _speedStops = <Color>[
  Color(0xFF3B6CFF), // slow: blue
  Color(0xFF22C7E8),
  Color(0xFF2FE07A),
  Color(0xFFFFE03D),
  Color(0xFFFF8A1F),
  Color(0xFFFF2D2D), // fast: red
];

/// Colour for a speed (m/s) on the map's speed scale.
Color speedColor(double metresPerSecond) {
  final f = (metresPerSecond / speedScaleMax).clamp(0.0, 1.0) * (_speedStops.length - 1);
  final i = f.floor().clamp(0, _speedStops.length - 2);
  return Color.lerp(_speedStops[i], _speedStops[i + 1], f - i)!;
}

List<Color> get speedGradientColors => _speedStops;

Color difficultyColor(Difficulty? d) => switch (d) {
      Difficulty.novice => const Color(0xFF2FE07A),
      Difficulty.easy => const Color(0xFF3B8CFF),
      Difficulty.intermediate => const Color(0xFFFF453A),
      Difficulty.advanced => const Color(0xFFE8E8E8),
      Difficulty.expert || Difficulty.freeride || Difficulty.extreme => const Color(0xFFFFB020),
      null => AppColors.textDim,
    };

/// Piste difficulty dot in the European colour, the same wherever a piste is
/// named. A black piste is a dark core with a light rim: a white dot reads
/// as no colour, a plain black one vanishes on the dark panels.
class DifficultyDot extends StatelessWidget {
  final Difficulty? difficulty;
  final double size;

  /// Quieter, for someone not sharing live.
  final bool dim;
  const DifficultyDot(this.difficulty, {super.key, this.size = 12, this.dim = false});

  @override
  Widget build(BuildContext context) {
    final black = difficulty == Difficulty.advanced;
    final c = black ? Colors.black : difficultyColor(difficulty);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: dim ? c.withValues(alpha: 0.6) : c,
        shape: BoxShape.circle,
        border: black ? Border.all(color: const Color(0xFFE8E8E8), width: size >= 12 ? 1.5 : 1.2) : null,
      ),
    );
  }
}

/// The piste colour's name as the French resorts have it; '' when the
/// difficulty is not known.
String difficultyName(Difficulty? d) => switch (d) {
      Difficulty.novice => 'Green',
      Difficulty.easy => 'Blue',
      Difficulty.intermediate => 'Red',
      Difficulty.advanced => 'Black',
      Difficulty.expert || Difficulty.freeride || Difficulty.extreme => 'Expert',
      null => '',
    };
