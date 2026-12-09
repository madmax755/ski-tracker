import 'package:flutter/widgets.dart';

import '../services/app.dart';

/// Hands the [App] (settings, database, the services) to every widget below.
///
/// It sits above the navigator, so sheets and pushed screens find it too.
/// The app never changes while it runs: looking it up subscribes to nothing.
class AppScope extends InheritedWidget {
  final App app;
  const AppScope({super.key, required this.app, required super.child});

  static App of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope above this widget');
    return scope!.app;
  }

  @override
  bool updateShouldNotify(AppScope old) => !identical(app, old.app);
}

/// The [App] for a [State], found once: it can then be used where the
/// context no longer can, after an await or in dispose.
mixin AppState<T extends StatefulWidget> on State<T> {
  late final App app;

  @override
  void initState() {
    super.initState();
    app = AppScope.of(context);
  }
}
