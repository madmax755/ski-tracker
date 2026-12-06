/// The design system in one import. Screens normally get it through
/// `theme.dart` (tokens, activity helpers, the Material theme) and
/// `widgets.dart` (components), which between them re-export everything here.
///
/// Where things are:
///  * tokens.dart     AppColors, Space, Radii, Sizes, Motion, Glow, AppType, ReadoutScale
///  * activity.dart   activityColor / activityLabel / activityText / activityIcon
///  * panel.dart      GlassPanel, SurfaceCard, Hairline
///  * stat.dart       StatTile, InlineStat, StatGrid, StatStrip, SplitBar
///  * badge.dart      Pill, ActivityBadge, StatusDot, IconDisc
///  * buttons.dart    PrimaryButton, SecondaryButton, HoldButton
///  * controls.dart   SquareIconButton, ChoicePill, SegmentedControl, ProgressBar, Avatar
///  * rows.dart       SectionHeader, ListRow, RowGroup
///  * feedback.dart   InlineBanner, EmptyState
///  * sheet.dart      showAppSheet, SheetScaffold
///  * motion.dart     SwapFade, EaseSize, PulseRing
///  * fit.dart        ShrinkToFit
///  * animated_number.dart  AnimatedNumber
///  * haptics.dart    Haptics
///  * nav_bar.dart    AppNavBar, NavItem
library;

export 'activity.dart';
export 'animated_number.dart';
export 'badge.dart';
export 'buttons.dart';
export 'controls.dart';
export 'feedback.dart';
export 'fit.dart';
export 'haptics.dart';
export 'motion.dart';
export 'nav_bar.dart';
export 'panel.dart';
export 'rows.dart';
export 'sheet.dart';
export 'stat.dart';
export 'tokens.dart';
