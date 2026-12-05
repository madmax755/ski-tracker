import 'package:material_ui/material_ui.dart';

import '../core/motion_classifier.dart';

/// High-contrast dark palette: readable in sunlight through goggles.
class AppColors {
  static const background = Color(0xFF000000);
  static const surface = Color(0xFF14181D);
  static const surfaceHigh = Color(0xFF1F262E);
  static const text = Color(0xFFFFFFFF);
  static const textDim = Color(0xFFA9B4C0);
  static const accent = Color(0xFF35C2FF);
  static const start = Color(0xFF1FD15A);
  static const stop = Color(0xFFFF453A);
  static const skiing = Color(0xFF35C2FF);
  static const lift = Color(0xFFFFC53D);
  static const idle = Color(0xFFA9B4C0);
  static const warning = Color(0xFFFFB020);
  static const liftLine = Color(0xFF8E99A6);

  /// Hairline panel border: a faint cool edge on near-black surfaces.
  static const hairline = Color(0xFF2A3440);

  /// Lighter edge used as a soft inner highlight on instrument panels.
  static const highlight = Color(0x33FFFFFF);
}

/// Built-in monospace family (Droid Sans Mono on Android, Menlo on iOS) for
/// small instrument read-outs. No bundled font file needed.
const String monoFamily = 'monospace';
const List<String> monoFallback = ['Menlo', 'Courier'];

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.accent,
    brightness: Brightness.dark,
  ).copyWith(
    surface: AppColors.background,
    onSurface: AppColors.text,
    primary: AppColors.accent,
    onPrimary: Colors.black,
    surfaceContainer: AppColors.surface,
    surfaceContainerHigh: AppColors.surfaceHigh,
    surfaceContainerHighest: AppColors.surfaceHigh,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.text),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.surface,
      indicatorColor: AppColors.accent.withValues(alpha: 0.25),
      height: 68,
      labelTextStyle: WidgetStateProperty.all(
        const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text),
      ),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.surfaceHigh, thickness: 1),
    listTileTheme: const ListTileThemeData(iconColor: AppColors.textDim),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AppColors.surfaceHigh,
      contentTextStyle: TextStyle(color: AppColors.text, fontSize: 16),
      behavior: SnackBarBehavior.floating,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
      filled: true,
      fillColor: AppColors.surface,
    ),
  );
}

Color activityColor(Activity a) => switch (a) {
      Activity.skiing => AppColors.skiing,
      Activity.lift => AppColors.lift,
      Activity.idle => AppColors.idle,
    };

String activityLabel(Activity a) => switch (a) {
      Activity.skiing => 'SKIING',
      Activity.lift => 'ON A LIFT',
      Activity.idle => 'IDLE',
    };

IconData activityIcon(Activity a) => switch (a) {
      Activity.skiing => Icons.downhill_skiing,
      Activity.lift => Icons.cable,
      Activity.idle => Icons.pause_circle_outline,
    };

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

Color difficultyColor(String? d) => switch (d) {
      'novice' => const Color(0xFF2FE07A),
      'easy' => const Color(0xFF3B8CFF),
      'intermediate' => const Color(0xFFFF453A),
      'advanced' => const Color(0xFFE8E8E8),
      'expert' || 'freeride' || 'extreme' => const Color(0xFFFFB020),
      _ => AppColors.textDim,
    };

/// French piste colour name for an OSM difficulty.
String difficultyName(String? d) => switch (d) {
      'novice' => 'Green',
      'easy' => 'Blue',
      'intermediate' => 'Red',
      'advanced' => 'Black',
      'expert' || 'freeride' || 'extreme' => 'Expert',
      _ => '',
    };
