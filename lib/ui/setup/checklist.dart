/// The background-recording checklist as data: which checks apply to this
/// phone, the state of each, and the summary shown on the checklist itself,
/// in Settings and (through [ChecklistSummary]) wherever else it is wanted.
/// No widgets here.
library;

import '../../core/device_guidance.dart';
import '../../data/settings.dart';
import '../../services/permissions.dart';

/// Where a check stands.
enum CheckState {
  /// Set as it should be.
  done,

  /// Recording will not survive the day (or not work at all) until fixed.
  needsAction,

  /// Not required, but it makes recording more robust.
  recommended,

  /// A setting the app cannot read: only the user can say whether it is done.
  cantTell,
}

/// One line of the checklist.
class CheckItem {
  /// Stable id ("location-on", or a guidance step's id).
  final String id;
  final CheckState state;

  /// The goal when [state] is done ("Location is on"), otherwise what to do.
  final String title;

  /// What it protects against, in one line.
  final String protects;

  /// What to do, or where to find the setting by hand.
  final String? detail;

  /// Where else to look when the menus differ on this version of the system.
  final String? note;

  /// Menu path for settings that are changed by hand; empty otherwise.
  final List<String> path;

  /// Label of the one button that fixes it; null when there is none.
  final String? fixLabel;
  final FixAction? fix;

  /// A by-hand step: the app cannot check it, the user ticks it off.
  final bool manual;

  /// Makes recording more robust but is not needed for it: never counted as
  /// something to fix, whatever its state.
  final bool optional;

  const CheckItem({
    required this.id,
    required this.state,
    required this.title,
    required this.protects,
    this.detail,
    this.note,
    this.path = const [],
    this.fixLabel,
    this.fix,
    this.manual = false,
    this.optional = false,
  });
}

/// How many things are left to do.
class ChecklistSummary {
  /// Checks the app can verify that need fixing.
  final int toFix;

  /// By-hand phone settings not ticked off yet.
  final int toCheck;

  const ChecklistSummary({required this.toFix, required this.toCheck});

  /// Nothing known to be wrong.
  bool get ready => toFix == 0;

  /// Nothing left at all, by-hand steps included.
  bool get complete => toFix == 0 && toCheck == 0;

  /// Everything outstanding, whoever has to check it.
  int get outstanding => toFix + toCheck;

  /// Short status for a row: "Ready", "2 things to fix", "1 setting to
  /// check".
  String get label {
    if (toFix > 0) return toFix == 1 ? '1 thing to fix' : '$toFix things to fix';
    if (toCheck > 0) return toCheck == 1 ? '1 setting to check' : '$toCheck settings to check';
    return 'Ready';
  }

  /// The verdict in a word or three, for the pill on the Track screen and on
  /// the checklist: the same word in both places.
  String get verdict {
    if (toFix > 0) return 'NOT READY YET';
    if (toCheck > 0) return 'NEARLY READY';
    return 'READY';
  }

  /// What is left by hand, as a line: "2 phone settings to check by hand".
  String get toCheckLine =>
      toCheck == 1 ? '1 phone setting to check by hand' : '$toCheck phone settings to check by hand';

  /// The headline at the top of the checklist and of the Track screen: the
  /// short [label] ("1 setting to check"); the sentence under it says "by hand".
  String get headline {
    if (outstanding > 0) return label;
    return 'Ready to record all day';
  }

  /// The sentence under the headline.
  String get detail {
    if (toFix > 0) {
      return toFix == 1
          ? 'Until it is fixed, the recording may stop when the phone is in your pocket.'
          : 'Until they are fixed, the recording may stop when the phone is in your pocket.';
    }
    if (toCheck > 0) {
      return 'Everything the app can check is set. What is left is in the phone\'s own settings, '
          'where the app cannot look: tick each one off below when it is done.';
    }
    return 'Press START, put the phone away, and the whole day is recorded.';
  }

  /// The summary for [status] on [device]. [confirmed] are the by-hand steps
  /// already ticked off (`AppSettings.setupConfirmed`).
  factory ChecklistSummary.of(ReliabilityStatus status, DeviceIdentity device, {Set<String> confirmed = const {}}) =>
      RecordingChecklist.build(status: status, device: device, confirmed: confirmed).summary;

  /// Ask the phone and summarise. Never throws.
  static Future<ChecklistSummary> load(AppSettings settings) async {
    final status = await Permissions.check();
    final device = await Permissions.device();
    return ChecklistSummary.of(status, device, confirmed: settings.setupConfirmed);
  }
}

/// The whole checklist for one phone in one state.
class RecordingChecklist {
  /// What the app can verify, most important first.
  final List<CheckItem> checks;

  /// Phone settings the app cannot read, from the maker's guidance.
  final List<CheckItem> manual;

  /// The maker's guidance the [manual] steps come from.
  final DeviceGuidance guidance;

  const RecordingChecklist({required this.checks, required this.manual, required this.guidance});

  ChecklistSummary get summary => ChecklistSummary(
        toFix: checks.where((c) => c.state == CheckState.needsAction && !c.optional).length,
        toCheck: manual.where((c) => c.state == CheckState.cantTell).length,
      );

  factory RecordingChecklist.build({
    required ReliabilityStatus status,
    required DeviceIdentity device,
    Set<String> confirmed = const {},
  }) {
    final s = status;
    // Anything that is not Android is treated as an iPhone: those are the two
    // platforms the app ships on.
    final android = device.android;
    final guidance = guidanceFor(ios: !android, manufacturer: device.manufacturer, brand: device.brand);
    final checks = <CheckItem>[
      s.locationServiceOn
          ? const CheckItem(
              id: 'location-on',
              state: CheckState.done,
              title: 'Location is on',
              protects: 'GPS is what the day is recorded with.',
            )
          : CheckItem(
              id: 'location-on',
              state: CheckState.needsAction,
              title: 'Turn location on',
              protects: 'Location is switched off on this phone. Nothing can be recorded without GPS.',
              fixLabel: android ? 'Open location settings' : 'Open settings',
              fix: FixAction.openLocationSettings,
            ),
      if (!s.locationGranted)
        CheckItem(
          id: 'location-permission',
          state: CheckState.needsAction,
          title: 'Allow location',
          protects: 'The app needs your position to measure runs, lifts and speed. It is only read while you record.',
          detail: android
              ? 'Choose "While using the app" and keep "Precise" selected.'
              : 'Choose "Allow While Using App" and keep "Precise" on.',
          fixLabel: 'Allow location',
          fix: FixAction.requestLocation,
        )
      else if (!s.preciseLocation)
        CheckItem(
          id: 'location-permission',
          state: CheckState.needsAction,
          title: 'Switch precise location on',
          protects: 'Approximate location can be a kilometre out: runs, lifts and speeds would all be wrong.',
          note: android
              ? 'If no prompt appears, the app\'s settings page opens: Permissions › Location › "Use precise location".'
              : 'In the page that opens: Location › "Precise Location".',
          fixLabel: 'Use precise location',
          fix: FixAction.requestPreciseLocation,
        )
      else
        const CheckItem(
          id: 'location-permission',
          state: CheckState.done,
          title: 'Precise location allowed',
          protects: 'Runs, lifts and speed are measured from your exact position.',
        ),
      if (android)
        s.notificationsGranted
            ? const CheckItem(
                id: 'notifications',
                state: CheckState.done,
                title: 'Recording notification allowed',
                protects: 'While recording, a notification shows the day so far and a Stop button.',
              )
            : const CheckItem(
                id: 'notifications',
                state: CheckState.needsAction,
                title: 'Allow the recording notification',
                protects: 'The notification shows that the day is still being recorded, and has the Stop button. '
                    'Without it, a recording that has stopped looks just like one that is running.',
                fixLabel: 'Allow notifications',
                fix: FixAction.requestNotifications,
              ),
      if (android)
        s.batteryUnrestricted
            ? const CheckItem(
                id: 'battery',
                state: CheckState.done,
                title: 'Battery optimisation is off for this app',
                protects: 'Android will not put the recorder to sleep when the screen is off.',
              )
            : CheckItem(
                id: 'battery',
                state: CheckState.needsAction,
                title: 'Turn off battery optimisation',
                protects: 'Battery optimisation lets Android put an app to sleep once the screen has been off '
                    'for a while. In your pocket, that ends the recording.',
                note: guidance.batteryByHand == null ? null : 'If no prompt appears: ${guidance.batteryByHand}',
                fixLabel: 'Turn off for $guidanceAppName',
                fix: FixAction.requestBatteryExemption,
              ),
      if (s.locationAlways)
        const CheckItem(
          id: 'location-always',
          state: CheckState.done,
          title: 'Location allowed all the time',
          protects: 'If the phone interrupts the recorder, it can start again by itself.',
          optional: true,
        )
      else
        CheckItem(
          id: 'location-always',
          state: CheckState.recommended,
          title: 'Allow location all the time',
          protects: android
              ? 'If Android stops the recorder in your pocket, this lets it start again by itself '
                  'instead of waiting until you open the app.'
              : 'Not needed to record. If iOS later asks whether to keep using your location in the background, '
                  'choose "Always Allow".',
          note: android ? 'In the page that opens: Permissions › Location › "Allow all the time".' : null,
          fixLabel: android ? 'Allow all the time' : 'Open settings',
          fix: FixAction.requestAlwaysLocation,
          optional: true,
        ),
    ];
    final manual = [
      for (final step in guidance.steps)
        CheckItem(
          id: step.id,
          state: confirmed.contains(step.id) ? CheckState.done : CheckState.cantTell,
          title: step.title,
          protects: step.why,
          detail: step.how,
          note: step.note,
          path: step.path,
          fixLabel: step.viaAppPage ? 'Open app settings' : null,
          fix: step.viaAppPage ? FixAction.openAppSettings : null,
          manual: true,
        ),
    ];
    return RecordingChecklist(checks: checks, manual: manual, guidance: guidance);
  }
}
