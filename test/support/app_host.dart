import 'package:flutter/widgets.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/ui/app_scope.dart';

App? _app;

/// The app the test runs with: the one last made with [useApp].
App get testApp => _app!;

/// Make [app] the one widgets pumped with [inApp] find.
App useApp(App app) => _app = app;

/// [child] with the test's app above it, as the real app has it above the
/// navigator. Without one (a widget that needs none), [child] as it is.
Widget inApp(Widget child) => switch (_app) {
      final app? => AppScope(app: app, child: child),
      null => child,
    };
