/// Design tokens: every colour, distance, radius, text style and timing the
/// UI uses. Screens compose these (and the components next to this file) and
/// do not invent their own values.
///
/// The look is a dark instrument: near-black ground, glass panels with a
/// hairline edge and a soft top highlight, big tabular read-outs, monospace
/// labels. It is read in sunlight through goggles and operated with gloves, so
/// contrast stays high, nothing is smaller than 12 px and anything tappable is
/// at least [Sizes.tap] tall ([Sizes.glove] for actions used on the mountain).
library;

import 'package:material_ui/material_ui.dart';

/// Colour roles. Use the role, not the hue: `AppColors.skiing`, not "blue".
abstract final class AppColors {
  // Ground and surfaces, darkest to lightest.
  /// Screen background.
  static const background = Color(0xFF000000);

  /// Bars that sit on the background (bottom navigation, docks).
  static const surfaceLow = Color(0xFF0B0E12);

  /// Cards, tiles, and the bottom of a glass panel's gradient.
  static const surface = Color(0xFF14181D);

  /// Raised surfaces and the top of a glass panel's gradient.
  static const surfaceHigh = Color(0xFF1F262E);

  /// Hairline panel border and rules: a faint cool edge on near-black.
  static const hairline = Color(0xFF2A3440);

  /// Soft inner highlight along the top edge of a glass panel.
  static const highlight = Color(0x33FFFFFF);

  /// Dimming layer behind sheets and dialogs.
  static const scrim = Color(0xB3000000);

  // Text.
  /// Primary text and read-outs.
  static const text = Color(0xFFFFFFFF);

  /// Secondary text, labels and units.
  static const textDim = Color(0xFFA9B4C0);

  /// Placeholders and disabled text. Not for anything that must be read.
  static const textFaint = Color(0xFF6B7682);

  // Brand and actions.
  /// Interactive accent: links, selection, focus, primary buttons.
  static const accent = Color(0xFF35C2FF);

  /// Text and icons on top of [accent], [start] and [warning] fills.
  static const onBright = Color(0xFF000000);

  /// Go / success / everything is set.
  static const start = Color(0xFF1FD15A);

  /// Stop / destructive / error / recording indicator.
  static const stop = Color(0xFFFF453A);

  /// Needs attention but still working.
  static const warning = Color(0xFFFFB020);

  // Activity states (also used on the map and for friends).
  static const skiing = Color(0xFF35C2FF);
  static const lift = Color(0xFFFFC53D);
  static const idle = Color(0xFFA9B4C0);

  /// Stopped time by kind, three shades of the one grey so they read as
  /// parts of it: queueing for a lift, pausing on a run, and breaks.
  static const queue = Color(0xFFDDE3EA);
  static const pause = Color(0xFF98A4B1);
  static const breakTime = Color(0xFF56616E);

  /// Lift lines on the map.
  static const liftLine = Color(0xFF8E99A6);

  /// Directions: the route on a dark map, and every directions accent on
  /// the dark panels (whatever the map style). Black reads on it.
  static const route = Color(0xFFB58CFF);

  /// Translucent fill for a tinted panel, pill or banner in [color].
  static Color tintFill(Color color) => color.withValues(alpha: 0.14);

  /// Border for a tinted panel, pill or banner in [color].
  static Color tintEdge(Color color) => color.withValues(alpha: 0.75);
}

/// Icons that mean one thing everywhere.
abstract final class AppIcons {
  /// A lift (a cabin on its cable): Track, Day, map cards and legend,
  /// friends. Not Icons.cable, which is a power lead.
  static const lift = Icons.tram;
}

/// Spacing scale (dp). Gaps between and inside components come from here.
abstract final class Space {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  /// Left/right margin of a screen's content.
  static const double gutter = 14;

  /// Standard list padding for a scrolling screen.
  static const EdgeInsets screen = EdgeInsets.fromLTRB(gutter, sm, gutter, xl);
}

/// Corner radii.
abstract final class Radii {
  /// Small controls, inline chips inside cards.
  static const double sm = 10;

  /// Buttons, banners, rows.
  static const double md = 14;

  /// Cards and stat tiles.
  static const double lg = 16;

  /// Glass panels and sheets.
  static const double xl = 22;

  /// Fully rounded (pills).
  static const double pill = 999;
}

/// Sizes that matter for touch.
abstract final class Sizes {
  /// Minimum height of anything tappable.
  static const double tap = 48;

  /// Height of rows and buttons used on the mountain (gloves).
  static const double glove = 64;

  /// The one main action of a screen (START).
  static const double hero = 88;

  static const double iconSm = 16;
  static const double icon = 22;
  static const double iconLg = 28;

  /// Read-outs and labels never grow beyond this text scale: they are already
  /// large, and their boxes have fixed heights. Body text scales freely.
  static const double maxReadoutScale = 1.3;
}

/// Durations and curves. Read durations through [Motion.of] so the system
/// "remove animations" setting is respected.
abstract final class Motion {
  /// Press feedback, small colour changes.
  static const Duration fast = Duration(milliseconds: 120);

  /// Default for state changes: tints, switches, sizes.
  static const Duration base = Duration(milliseconds: 240);

  /// Panels entering or leaving, tab changes.
  static const Duration slow = Duration(milliseconds: 420);

  /// Numbers easing to a new value.
  static const Duration number = Duration(milliseconds: 600);

  /// One breath of a pulsing indicator.
  static const Duration pulse = Duration(milliseconds: 1400);

  /// How long a press-and-hold action must be held.
  static const Duration hold = Duration(milliseconds: 1100);

  static const Curve standard = Curves.easeOutCubic;
  static const Curve emphasized = Curves.easeInOutCubic;

  /// True when the user asked the system to remove animations.
  static bool reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [duration], or zero when animations are disabled.
  static Duration of(BuildContext context, [Duration duration = base]) =>
      reduced(context) ? Duration.zero : duration;
}

/// Glow: the instrument's version of elevation. A coloured halo says "live".
abstract final class Glow {
  /// No glow (use as the resting state so shadows can animate in).
  static const List<BoxShadow> none = [];

  /// Halo around a live panel.
  static List<BoxShadow> soft(Color color) =>
      [BoxShadow(color: color.withValues(alpha: 0.22), blurRadius: 28, spreadRadius: 1)];

  /// Halo around the main action.
  static List<BoxShadow> strong(Color color) =>
      [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 24, spreadRadius: 2)];

  /// Lift for content floating over a map.
  static const List<BoxShadow> overlay = [BoxShadow(color: Color(0x99000000), blurRadius: 12, offset: Offset(0, 2))];
}

/// Built-in monospace family (Droid Sans Mono on Android, Menlo on iOS) for
/// labels, units and small read-outs. No bundled font file needed.
const String monoFamily = 'monospace';
const List<String> monoFallback = ['Menlo', 'Courier'];

/// Type scale. Three voices:
///  * read-outs: the numbers, heavy sans with tabular figures so digits do not
///    jiggle as they change;
///  * mono: units, small read-outs and instrument labels;
///  * text: titles, body and captions.
///
/// Colours are baked in for the common case; `copyWith(color: …)` to tint.
abstract final class AppType {
  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  // ---- read-outs --------------------------------------------------------
  /// The one number of a screen (live speed).
  static const TextStyle readoutHero = TextStyle(
      fontSize: 112, height: 1.08, fontWeight: FontWeight.w800, letterSpacing: -3, color: AppColors.text, fontFeatures: tabular);

  /// Hero stat tile.
  static const TextStyle readoutXl = TextStyle(
      fontSize: 52, height: 1.1, fontWeight: FontWeight.w800, letterSpacing: -1, color: AppColors.text, fontFeatures: tabular);

  /// Standard stat tile.
  static const TextStyle readoutLg = TextStyle(
      fontSize: 38, height: 1.1, fontWeight: FontWeight.w800, letterSpacing: -0.5, color: AppColors.text, fontFeatures: tabular);

  /// Compact stat tile and stat strips.
  static const TextStyle readoutMd = TextStyle(
      fontSize: 28, height: 1.1, fontWeight: FontWeight.w800, letterSpacing: -0.3, color: AppColors.text, fontFeatures: tabular);

  /// Numbers inside rows and cards.
  static const TextStyle readoutSm = TextStyle(
      fontSize: 20, height: 1.15, fontWeight: FontWeight.w800, color: AppColors.text, fontFeatures: tabular);

  // ---- mono -------------------------------------------------------------
  /// Unit next to a big read-out ("km/h").
  static const TextStyle unit = TextStyle(
      fontSize: 16, fontWeight: FontWeight.w600, fontFamily: monoFamily, fontFamilyFallback: monoFallback, color: AppColors.textDim);

  /// Small read-out line ("GPS ±6 m").
  static const TextStyle mono = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      fontFamily: monoFamily,
      fontFamilyFallback: monoFallback,
      fontFeatures: tabular,
      color: AppColors.textDim);

  /// Tiny spaced-out instrument label ("REC", "SPEED"). Write it in capitals.
  static const TextStyle monoLabel = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 2,
      fontFamily: monoFamily,
      fontFamilyFallback: monoFallback,
      fontFeatures: tabular,
      color: AppColors.textDim);

  // ---- text -------------------------------------------------------------
  /// Screen and panel headlines.
  static const TextStyle title = TextStyle(fontSize: 24, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.text);

  /// Card and row titles.
  static const TextStyle heading = TextStyle(fontSize: 18, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.text);

  /// Running text.
  static const TextStyle body = TextStyle(fontSize: 16, height: 1.35, fontWeight: FontWeight.w500, color: AppColors.text);

  /// Supporting text under a title.
  static const TextStyle caption = TextStyle(fontSize: 14, height: 1.35, fontWeight: FontWeight.w500, color: AppColors.textDim);

  /// Label above a value ("TOP SPEED"). Write it in capitals.
  static const TextStyle label =
      TextStyle(fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: AppColors.textDim);

  /// Section header ("TODAY"). Write it in capitals.
  static const TextStyle overline =
      TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 2.4, color: AppColors.text);

  // ---- buttons ----------------------------------------------------------
  static const TextStyle button = TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: 0.4);
  static const TextStyle buttonGlove = TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 1.5);
  static const TextStyle buttonHero = TextStyle(fontSize: 38, fontWeight: FontWeight.w900, letterSpacing: 4);
}

/// Caps text scaling for read-outs and fixed-height instrument parts at
/// [Sizes.maxReadoutScale]. Wrap tiles, badges and strips in it, not body text.
class ReadoutScale extends StatelessWidget {
  final Widget child;
  const ReadoutScale({super.key, required this.child});

  /// The capped scale factor in effect for read-outs under [context]. Use it
  /// to grow a fixed height along with the text inside it.
  static double of(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return scale.clamp(1.0, Sizes.maxReadoutScale);
  }

  @override
  Widget build(BuildContext context) =>
      MediaQuery.withClampedTextScaling(maxScaleFactor: Sizes.maxReadoutScale, child: child);
}
