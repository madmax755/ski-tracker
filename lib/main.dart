import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:material_ui/material_ui.dart';

import 'services/app.dart';
import 'ui/friends_screen.dart';
import 'ui/history_screen.dart';
import 'ui/map_screen.dart';
import 'ui/settings_screen.dart';
import 'ui/theme.dart';
import 'ui/track_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Channel on which the Android recording service reports to the UI.
  FlutterForegroundTask.initCommunicationPort();
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
  runApp(const SkiTrackerApp());
}

class SkiTrackerApp extends StatefulWidget {
  const SkiTrackerApp({super.key});

  @override
  State<SkiTrackerApp> createState() => _SkiTrackerAppState();
}

class _SkiTrackerAppState extends State<SkiTrackerApp> {
  late Future<App> _init = App.create();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ski Tracker',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: FutureBuilder<App>(
        future: _init,
        builder: (context, snap) {
          if (snap.hasError) {
            return Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, size: 56, color: AppColors.stop),
                      const SizedBox(height: 12),
                      Text('Could not start:\n${snap.error}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
                      const SizedBox(height: 16),
                      FilledButton(onPressed: () => setState(() => _init = App.create()), child: const Text('Try again')),
                    ],
                  ),
                ),
              ),
            );
          }
          if (!snap.hasData) {
            return const Scaffold(body: Center(child: CircularProgressIndicator()));
          }
          return const HomeShell();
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

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  static const _mapTab = 1;
  static const _historyTab = 2;
  static const _friendsTab = 3;

  int _index = 0;
  bool _foreground = true;
  bool _friendsVisible = false;
  final _focusMember = ValueNotifier<String?>(null);
  final _historyReload = ValueNotifier<int>(0);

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
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // Hidden or screen off: stop classifying and redrawing, just collect.
    if (state == AppLifecycleState.resumed) {
      App.instance.tracking.setUiVisible(true);
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      App.instance.tracking.setUiVisible(false);
    }
    _updateVisibility();
  }

  /// Friends are polled while the map or friends tab is actually on screen.
  void _updateVisibility() {
    final visible = _foreground && (_index == _mapTab || _index == _friendsTab);
    if (visible != _friendsVisible) {
      _friendsVisible = visible;
      App.instance.friends.setVisible(visible);
    }
  }

  void _select(int i) {
    setState(() => _index = i);
    if (i == _historyTab) _historyReload.value++;
    _updateVisibility();
  }

  @override
  Widget build(BuildContext context) {
    final tracking = App.instance.tracking;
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
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          const TrackScreen(),
          MapScreen(focusMember: _focusMember),
          HistoryScreen(reload: _historyReload),
          FriendsScreen(onShowOnMap: (id) {
            _select(_mapTab);
            // Let the map tab become visible before moving its camera.
            WidgetsBinding.instance.addPostFrameCallback((_) => _focusMember.value = id);
          }),
          const SettingsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.radio_button_checked), label: 'Track'),
          NavigationDestination(icon: Icon(Icons.map_outlined), selectedIcon: Icon(Icons.map), label: 'Map'),
          NavigationDestination(icon: Icon(Icons.calendar_month_outlined), label: 'History'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Friends'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Settings'),
        ],
      ),
    );
  }
}
