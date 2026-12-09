import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:material_ui/material_ui.dart';

import 'services/app.dart';
import 'services/location_sources.dart';
import 'ui/app_scope.dart';
import 'ui/setup/location_disclosure.dart';
import 'ui/friends_screen.dart';
import 'ui/history_screen.dart';
import 'ui/live_strip.dart';
import 'ui/map/directions.dart';
import 'ui/map_screen.dart';
import 'ui/onboarding/onboarding_gate.dart';
import 'ui/settings_screen.dart';
import 'ui/theme.dart';
import 'ui/track_screen.dart';
import 'ui/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Channel on which the Android recording service reports to the UI.
  FlutterForegroundTask.initCommunicationPort();
  SystemChrome.setSystemUIOverlayStyle(appOverlayStyle);
  runApp(const SkiTrackerApp());
}

class SkiTrackerApp extends StatefulWidget {
  const SkiTrackerApp({super.key});

  @override
  State<SkiTrackerApp> createState() => _SkiTrackerAppState();
}

class _SkiTrackerAppState extends State<SkiTrackerApp> {
  late Future<App> _init = App.create();
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    installLocationDisclosure(_navigator);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Fall Line: Ski Tracker',
      navigatorKey: _navigator,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      // Above the navigator, so every screen and sheet finds the app.
      builder: (context, child) => FutureBuilder<App>(
        future: _init,
        builder: (context, snap) => switch (snap.data) {
          final app? => AppScope(app: app, child: child!),
          null => child!,
        },
      ),
      home: FutureBuilder<App>(
        future: _init,
        builder: (context, snap) {
          if (snap.hasError) {
            return Scaffold(
              body: SafeArea(
                child: EmptyState(
                  icon: Icons.error_outline,
                  color: AppColors.stop,
                  title: 'Could not start',
                  message: '${snap.error}',
                  actionLabel: 'Try again',
                  actionIcon: Icons.refresh,
                  onAction: () => setState(() => _init = App.create()),
                ),
              ),
            );
          }
          if (!snap.hasData) {
            return const Scaffold(body: Center(child: CircularProgressIndicator()));
          }
          // A brand-new install sees the introduction first; everyone else
          // goes straight to the shell.
          return const OnboardingGate(child: HomeShell());
        },
      ),
    );
  }
}

/// Bottom-tab shell. Tabs stay alive so the map keeps its position.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver, AppState<HomeShell> {
  static const _trackTab = 0;
  static const _mapTab = 1;
  static const _historyTab = 2;
  static const _friendsTab = 3;

  int _index = 0;
  bool _foreground = true;
  bool _friendsVisible = false;
  final _focusMember = ValueNotifier<String?>(null);
  final _historyReload = ValueNotifier<int>(0);

  /// Directions, above the tabs: asked for on one, shown on the map, and
  /// followed whichever is in front. With a recorder to hand (not in widget
  /// tests), they find the position by themselves when nothing records.
  late final DirectionsController _directions =
      DirectionsController(app, positions: app.tracking.link == null ? null : foregroundLocationSource);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusMember.dispose();
    _historyReload.dispose();
    _directions.dispose();
    super.dispose();
  }

  /// A way asked for elsewhere: shown on the map.
  void _showDirections() => _select(_mapTab);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // Hidden or screen off: stop classifying and redrawing, just collect.
    if (state == AppLifecycleState.resumed) {
      app.tracking.setUiVisible(true);
      // Signed in to an account: a backup, at most every few minutes.
      unawaited(app.account.appResumed());
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      app.tracking.setUiVisible(false);
    }
    _updateVisibility();
  }

  /// Friends are polled while the map or friends tab is actually on screen.
  void _updateVisibility() {
    final visible = _foreground && (_index == _mapTab || _index == _friendsTab);
    if (visible != _friendsVisible) {
      _friendsVisible = visible;
      app.friends.setVisible(visible);
    }
  }

  void _select(int i) {
    setState(() => _index = i);
    if (i == _historyTab) _historyReload.value++;
    _updateVisibility();
  }

  @override
  Widget build(BuildContext context) {
    final tracking = app.tracking;
    return ListenableBuilder(
      listenable: tracking,
      builder: (context, child) => PopScope(
        // Back on the first screen would close the activity. The recording
        // would carry on in its service, but that is not what Back should
        // silently do mid-day: while recording, Back does nothing.
        canPop: !tracking.isRecording,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(const SnackBar(
                content: Text('Still recording. Use the Home button to leave the app; press STOP to end the day.'),
              ));
          }
        },
        child: child!,
      ),
      child: _shell(),
    );
  }

  Widget _shell() {
    final tracking = app.tracking;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: appOverlayStyle,
      child: Scaffold(
        body: _TabFade(
          index: _index,
          child: IndexedStack(
            index: _index,
            children: [
              TrackScreen(directions: _directions, onOpenMap: _showDirections),
              MapScreen(focusMember: _focusMember, directions: _directions),
              HistoryScreen(reload: _historyReload),
              FriendsScreen(
                onShowOnMap: (id) {
                  _select(_mapTab);
                  // Let the map tab become visible before moving its camera.
                  WidgetsBinding.instance.addPostFrameCallback((_) => _focusMember.value = id);
                },
                onShowMeetupOnMap: () {
                  _select(_mapTab);
                  WidgetsBinding.instance.addPostFrameCallback((_) => _focusMember.value = MapScreen.meetupFocus);
                },
                directions: _directions,
                onDirections: _showDirections,
              ),
              SettingsScreen(onOpenFriends: () => _select(_friendsTab)),
            ],
          ),
        ),
        bottomNavigationBar: ListenableBuilder(
          listenable: tracking,
          builder: (context, _) {
            final recording = tracking.isRecording;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Away from Track the recording stays in sight, one tap away.
                EaseSize(
                  alignment: Alignment.topCenter,
                  child: recording && _index != _trackTab
                      ? LiveStrip(onTap: () => _select(_trackTab))
                      : const SizedBox(width: double.infinity),
                ),
                AppNavBar(
                  index: _index,
                  onSelect: _select,
                  items: [
                    NavItem(icon: Icons.radio_button_checked, label: 'Track', dot: recording ? AppColors.stop : null),
                    const NavItem(icon: Icons.map_outlined, selectedIcon: Icons.map, label: 'Map'),
                    const NavItem(icon: Icons.calendar_month_outlined, selectedIcon: Icons.calendar_month, label: 'History'),
                    const NavItem(icon: Icons.groups_outlined, selectedIcon: Icons.groups, label: 'Friends'),
                    const NavItem(icon: Icons.settings_outlined, selectedIcon: Icons.settings, label: 'Settings'),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Fades the newly selected tab in with a slight rise. The tabs themselves
/// stay in their IndexedStack, alive; only the switch is animated.
class _TabFade extends StatefulWidget {
  final int index;
  final Widget child;
  const _TabFade({required this.index, required this.child});

  @override
  State<_TabFade> createState() => _TabFadeState();
}

class _TabFadeState extends State<_TabFade> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Motion.base, value: 1);
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Motion.standard);

  @override
  void didUpdateWidget(_TabFade old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index && !Motion.reduced(context)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The tree keeps one shape whether or not the fade is running, so the
    // tabs below are never re-created. At rest neither wrapper costs a layer:
    // full opacity and a zero offset both paint straight through.
    return FadeTransition(
      opacity: _t,
      child: AnimatedBuilder(
        animation: _t,
        builder: (context, child) => Transform.translate(offset: Offset(0, 10 * (1 - _t.value)), child: child),
        child: widget.child,
      ),
    );
  }
}
