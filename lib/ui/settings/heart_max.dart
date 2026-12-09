import 'package:material_ui/material_ui.dart';

import '../../data/settings.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';

/// Highest and lowest maximum heart rate that can be typed in.
const int minHeartMax = 120, maxHeartMax = 230;

/// Youngest and oldest age the maximum can be estimated from.
const int minHeartAge = 10, maxHeartAge = 90;

/// "186 bpm" / "185 bpm, estimated from age 35" / null when unset.
String? heartMaxLabel(AppSettings s) {
  final max = s.heartMax;
  if (max == null) return null;
  return s.heartMaxEstimated ? '$max bpm, estimated from age ${s.heartAge}' : '$max bpm';
}

/// One line for the settings row.
String heartMaxSummary(AppSettings s) =>
    heartMaxLabel(s) ?? 'Not set. With it, each day shows how long you spent in each heart-rate zone.';

Future<int?> _askNumber(
  BuildContext context, {
  required String title,
  String? initial,
  required int lo,
  required int hi,
}) async {
  final v = await promptText(context, title: title, initial: initial, maxLength: 3, keyboardType: TextInputType.number);
  if (v == null || v.isEmpty) return null;
  final n = int.tryParse(v);
  if (n == null || n < lo || n > hi) {
    if (context.mounted) showSnack(context, 'Enter a number from $lo to $hi.');
    return null;
  }
  return n;
}

/// Ask for the maximum heart rate itself. It wins over an age.
Future<void> editHeartMax(BuildContext context) async {
  final s = AppScope.of(context).settings;
  final n = await _askNumber(
    context,
    title: 'Maximum heart rate',
    initial: s.heartMaxBpm?.toString(),
    lo: minHeartMax,
    hi: maxHeartMax,
  );
  if (n != null) await s.setHeartMaxBpm(n);
}

/// Ask for an age and estimate the maximum from it (220 − age). A typed-in
/// maximum is dropped: the skier chose the estimate.
Future<void> editHeartAge(BuildContext context) async {
  final s = AppScope.of(context).settings;
  final n = await _askNumber(
    context,
    title: 'Your age',
    initial: s.heartAge?.toString(),
    lo: minHeartAge,
    hi: maxHeartAge,
  );
  if (n == null) return;
  await s.setHeartAge(n);
  await s.setHeartMaxBpm(null);
}

/// What the maximum heart rate is for, and the two ways to give it.
Future<void> showHeartMaxSheet(BuildContext context) {
  final s = AppScope.of(context).settings;
  final set = s.heartMax != null;
  return showAppSheet<void>(
    context,
    title: 'Maximum heart rate',
    subtitle: heartMaxLabel(s) ?? 'Not set',
    builder: (sheet) {
      final base = DefaultTextStyle.of(sheet).style.merge(AppType.body).copyWith(color: AppColors.textDim);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Splits each day\'s heart rate into five zones, from Easy (half your maximum) to Max (over 90%), '
            'so you can see how hard you worked and when.',
            style: base,
          ),
          const SizedBox(height: Space.md),
          Text(
            'If you know your maximum, from a test or a hard effort your watch saw, enter it. Otherwise it can be '
            'estimated as 220 minus your age, which is often 10 beats out either way.',
            style: base,
          ),
        ],
      );
    },
    actions: [
      PrimaryButton(
        label: 'Enter my maximum',
        onPressed: () async {
          Navigator.pop(context);
          await editHeartMax(context);
        },
      ),
      SecondaryButton(
        label: 'Estimate from my age',
        onPressed: () async {
          Navigator.pop(context);
          await editHeartAge(context);
        },
      ),
      if (set)
        SecondaryButton(
          label: 'Clear maximum heart rate',
          onPressed: () async {
            Navigator.pop(context);
            await s.setHeartMaxBpm(null);
            await s.setHeartAge(null);
          },
        ),
    ],
  );
}
