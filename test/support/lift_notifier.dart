// The phone's notifications for the "nearly at the top" lift warnings,
// without the plugin: says what it is told to about the permission, and
// keeps what it was asked to show.
import 'package:skitracker/core/lift_alert.dart';
import 'package:skitracker/services/lift_alert_notifier.dart';

typedef ShownLiftAlert = ({LiftAlert alert, String title, String? body, bool chime});

class FakeLiftNotifier extends LiftAlertNotifier {
  /// Whether the phone lets the app notify.
  bool permitted;
  FakeLiftNotifier({this.permitted = true});

  final List<ShownLiftAlert> shown = [];

  /// How often the permission was asked for.
  int asked = 0;

  @override
  Future<bool> allowed() async => permitted;

  @override
  Future<bool> ask() async {
    asked++;
    return permitted;
  }

  @override
  Future<void> show(LiftAlert alert, {required String title, String? body, required bool chime}) async =>
      shown.add((alert: alert, title: title, body: body, chime: chime));

  @override
  Future<void> clear() async {}
}
