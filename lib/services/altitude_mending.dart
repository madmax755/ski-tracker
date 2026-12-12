import '../core/altitude_choice.dart';
import '../core/gnss_fix.dart';
import '../data/database.dart';
import '../data/settings.dart';
import 'diagnostics.dart';

/// Gives days recorded with a stuck fused altitude the satellite receiver's.
///
/// Android recordings used to be made of the fused provider's fixes, whose
/// altitude on some phones sticks on an old value and jumps. For a while
/// the receiver's own fixes were kept beside each recording (`gnss_fixes`).
/// Where they are, the recording is gone through again as it arrived: a fix
/// whose fused altitude was stuck ([AltitudeChoice]) takes the receiver's of
/// that moment. A recording whose fused altitude behaved is left as it is,
/// and so is one without receiver fixes: there is nothing to mend it from.
///
/// Done once per install, before anything reads the days. A mended day is
/// backed up to the account again: its backup is told from the phone's day
/// by times and point count, which mending leaves alone. Returns how many
/// points changed.
Future<int> mendStuckAltitudes(AppDatabase db, AppSettings settings, {Diagnostics? diagnostics}) async {
  if (settings.altitudesMended) return 0;
  int changed = 0;
  final days = <int>{};
  for (final sid in await db.sessionsWithReceiverFixes()) {
    final stored = await db.altitudesOfSession(sid);
    if (stored.isEmpty) continue;
    final mended =
        mendedAltitudes(await db.gnssFixesForSession(sid), stored, correction: await db.altOffsetOfSession(sid));
    if (mended.isEmpty) continue;
    final n = await db.setAltitudes(sid, mended);
    changed += n;
    days.addAll(await db.daysOfSession(sid));
    diagnostics?.log(DiagKind.altitude,
        'Recording #$sid: fused altitude was stuck, $n of ${stored.length} points given the GPS receiver\'s');
  }
  final sync = settings.accountSync;
  if (sync.uploaded.keys.any(days.contains)) {
    await settings.setAccountSync(
        sync.copyWith(uploaded: {...sync.uploaded}..removeWhere((day, _) => days.contains(day))));
  }
  await settings.setAltitudesMended();
  return changed;
}

/// The points of one recording that should have another altitude: by their
/// time, the altitude to store. [fixes] are both sources as they arrived;
/// [stored] the altitude each point has now, by its time.
///
/// A stored altitude is the platform's less the recording's [correction],
/// and so is the receiver's stored. A point that already has it (recorded
/// by a build that chose while recording) is not among those returned.
/// Without a correction written down, the point is moved by what the two
/// altitudes differ.
Map<int, double> mendedAltitudes(List<GnssFix> fixes, Map<int, double> stored, {double? correction}) {
  final choice = AltitudeChoice();
  final out = <int, double>{};
  for (final f in fixes) {
    if (f.source == GnssSource.gps) {
      choice.receiver(f);
      continue;
    }
    final fused = f.alt;
    if (fused == null) continue;
    final chosen = choice.pick(fused, receivedAt: f.receivedAt);
    final now = stored[f.t];
    if (now == null || chosen == fused) continue;
    final wanted = correction != null ? chosen - correction : now + (chosen - fused);
    if ((wanted - now).abs() > 0.05) out[f.t] = wanted;
  }
  return out;
}
