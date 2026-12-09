import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../../data/settings.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';

/// Largest correction that can be typed in, in metres either way. The geoid
/// is never further than about 110 m from the ellipsoid.
const double maxAltitudeOverrideM = 200;

bool get _android => defaultTargetPlatform == TargetPlatform.android;

/// "Automatic" / "Fixed · 51 m" for a row's read-out.
String altitudeModeLabel(AppSettings s) {
  return s.geoidOffsetIsManual ? 'Fixed · ${s.geoidOffsetM.toStringAsFixed(0)} m' : 'Automatic';
}

/// One line on how altitude is being corrected right now.
String altitudeSummary(AppSettings s) {
  if (s.geoidOffsetIsManual) return '${s.geoidOffsetM.toStringAsFixed(0)} m is subtracted from every GPS height';
  return _android ? 'Above sea level, worked out for where you are' : 'Above sea level, as the phone reports it';
}

/// Ask for a fixed altitude correction and store it. An empty answer goes
/// back to automatic. Returns whether anything was stored.
Future<bool> editAltitudeOverride(BuildContext context) async {
  final app = AppScope.of(context);
  final s = app.settings;
  final v = await promptText(context,
      title: 'Metres to subtract',
      initial: s.geoidOffsetIsManual ? s.geoidOffsetM.toStringAsFixed(0) : '',
      hint: 'Empty = automatic',
      maxLength: 5);
  if (v == null) return false;
  final d = double.tryParse(v.replaceAll(',', '.'));
  if (v.isEmpty) {
    await s.setGeoidOffset(null);
  } else if (d != null && d.abs() <= maxAltitudeOverrideM) {
    await s.setGeoidOffset(d);
  } else {
    if (context.mounted) {
      showSnack(context, 'Enter a number between -${maxAltitudeOverrideM.round()} and ${maxAltitudeOverrideM.round()}.');
    }
    return false;
  }
  if (context.mounted) _noteNextRecording(context);
  return true;
}

/// Back to the automatic correction.
Future<void> resetAltitudeOverride(BuildContext context) async {
  await AppScope.of(context).settings.setGeoidOffset(null);
  if (context.mounted) _noteNextRecording(context);
}

/// The recorder keeps one correction per recording.
void _noteNextRecording(BuildContext context) {
  if (AppScope.of(context).tracking.isRecording) showSnack(context, 'Used from your next recording on.');
}

/// What altitude correction is, in a sheet, with the way to the override.
Future<void> showAltitudeSheet(BuildContext context, {required VoidCallback onOpenAdvanced}) {
  final s = AppScope.of(context).settings;
  final manual = s.geoidOffsetIsManual;
  return showAppSheet<void>(
    context,
    title: 'Altitude',
    subtitle: altitudeModeLabel(s),
    builder: (sheet) {
      final base = DefaultTextStyle.of(sheet).style.merge(AppType.body).copyWith(color: AppColors.textDim);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            manual
                ? 'You set a fixed correction: ${s.geoidOffsetM.toStringAsFixed(0)} m is subtracted from every '
                    'height the GPS reports.'
                : _android
                    ? 'GPS measures height above a smooth model of the Earth, not above the sea. In the Alps the '
                        'two differ by about 50 m. The app works out the difference for where each recording '
                        'starts, so the heights you see match the piste map.'
                    : 'This phone already reports height above sea level, so nothing needs correcting.',
            style: base,
          ),
          const SizedBox(height: Space.md),
          Text(
            'Vertical metres skied are not affected either way: they are differences between heights.',
            style: base,
          ),
        ],
      );
    },
    actions: [
      if (manual)
        PrimaryButton(
          label: 'Back to automatic',
          onPressed: () async {
            Navigator.pop(context);
            await resetAltitudeOverride(context);
          },
        ),
      SecondaryButton(
        label: 'Set a fixed value in Advanced',
        onPressed: () {
          Navigator.pop(context);
          onOpenAdvanced();
        },
      ),
    ],
  );
}
