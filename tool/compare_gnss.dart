// Read a "GPS comparison" export and say how the two sources differed, and
// what the recorder's choice of altitude makes of them.
//
//   dart run tool/compare_gnss.dart <gnss-fixes-YYYY-MM-DD.csv> [options]
//
// See `--help`. Pure Dart: runs without a device or the Flutter engine.
import 'dart:io';
import 'dart:math' as math;

import 'package:skitracker/core/altitude_choice.dart';
import 'package:skitracker/core/gnss_fix.dart';
import 'package:skitracker/core/gpx.dart';
import 'package:skitracker/core/track_point.dart';

const _usage = '''
Usage: dart run tool/compare_gnss.dart <gnss-fixes.csv> [options]

The csv is the one inside the zip of "Export GPS comparison" (a day's menu).
Prints how often each source delivered, how their altitudes agree, and what
the recorder's choice between them would have kept.

  --gpx <file>     Write the recording as that choice would have stored it,
                   to classify with tool/analyze_gpx.dart.
  --offset <m>     Altitude correction subtracted for the GPX (default 0: the
                   README.txt of the export gives the one the recording used).
  --receiver-only  For the GPX, every receiver fix instead of the fused ones.

Exit code: 0 fine, 2 cannot read the file.''';

class _Row {
  final GnssFix fix;
  final int session;
  _Row(this.fix, this.session);
}

double? _num(String s) => s.isEmpty ? null : double.tryParse(s);

List<_Row> _read(String path) {
  final lines = File(path).readAsLinesSync();
  if (lines.isEmpty) throw const FormatException('empty file');
  final head = lines.first.split(',');
  int col(String name) {
    final i = head.indexOf(name);
    if (i < 0) throw FormatException('no column $name');
    return i;
  }

  final source = col('source'), session = col('session'), t = col('t_ms'), received = col('received_ms');
  final lat = col('lat'), lon = col('lon'), alt = col('alt_ellipsoid_m'), msl = col('alt_msl_m');
  final hAcc = col('h_acc_m'), vAcc = col('v_acc_m'), speed = col('speed_mps'), speedAcc = col('speed_acc_mps');
  final bearing = col('bearing_deg'), sats = col('satellites');
  final rows = <_Row>[];
  for (final line in lines.skip(1)) {
    if (line.isEmpty) continue;
    final f = line.split(',');
    if (f.length < head.length) continue;
    final time = _num(f[t]), la = _num(f[lat]), lo = _num(f[lon]);
    if (time == null || la == null || lo == null) continue;
    rows.add(
      _Row(
        GnssFix(
          source: f[source],
          t: time.round(),
          receivedAt: (_num(f[received]) ?? time).round(),
          lat: la,
          lon: lo,
          alt: _num(f[alt]),
          mslAlt: _num(f[msl]),
          accuracy: _num(f[hAcc]),
          verticalAccuracy: _num(f[vAcc]),
          speed: _num(f[speed]),
          speedAccuracy: _num(f[speedAcc]),
          bearing: _num(f[bearing]),
          satellites: _num(f[sats])?.round(),
        ),
        int.tryParse(f[session]) ?? 0,
      ),
    );
  }
  return rows;
}

String _clock(int t) => DateTime.fromMillisecondsSinceEpoch(t, isUtc: true).toIso8601String().substring(11, 19);

void _describe(String name, List<GnssFix> fixes) {
  if (fixes.isEmpty) {
    stdout.writeln('$name: no fixes');
    return;
  }
  final byTime = [...fixes]..sort((a, b) => a.t.compareTo(b.t));
  int gaps = 0, longest = 0, moving = 0, same = 0, steps = 0;
  double top = 0;
  for (int i = 1; i < byTime.length; i++) {
    final a = byTime[i - 1], b = byTime[i];
    final dt = b.t - a.t;
    if (dt > 10000) gaps++;
    if (dt > longest) longest = dt;
    final altA = a.alt, altB = b.alt;
    if ((a.speed ?? 0) > 3 && (b.speed ?? 0) > 3 && altA != null && altB != null) {
      moving++;
      if (altA == altB) same++;
      if (dt < 3000 && (altA - altB).abs() > 25) steps++;
    }
  }
  for (final f in byTime) {
    top = math.max(top, f.speed ?? 0);
  }
  final hours = (byTime.last.t - byTime.first.t) / 3600000;
  stdout.writeln(
    '$name: ${fixes.length} fixes over ${hours.toStringAsFixed(1)} h, '
    '$gaps pauses over 10 s (longest ${(longest / 1000).round()} s), top speed ${(top * 3.6).toStringAsFixed(1)} km/h',
  );
  stdout.writeln(
    '  altitude while moving: the very same as the fix before in '
    '${moving == 0 ? 0 : (100 * same / moving).round()} % of $moving, $steps steps of over 25 m within 3 s',
  );
}

void main(List<String> args) {
  String? csv, gpxOut;
  double offset = 0;
  bool receiverOnly = false;
  for (int i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--help' || a == '-h') {
      stdout.writeln(_usage);
      return;
    } else if (a == '--gpx' && i + 1 < args.length) {
      gpxOut = args[++i];
    } else if (a == '--offset' && i + 1 < args.length) {
      offset = double.tryParse(args[++i]) ?? 0;
    } else if (a == '--receiver-only') {
      receiverOnly = true;
    } else {
      csv = a;
    }
  }
  if (csv == null) {
    stderr.writeln(_usage);
    exitCode = 2;
    return;
  }
  final List<_Row> rows;
  try {
    rows = _read(csv);
  } catch (e) {
    stderr.writeln('Cannot read $csv: $e');
    exitCode = 2;
    return;
  }
  // As they reached the recorder.
  rows.sort((a, b) => a.fix.receivedAt.compareTo(b.fix.receivedAt));
  final receiver = [
    for (final r in rows)
      if (r.fix.source == GnssSource.gps) r.fix,
  ];
  final fused = [
    for (final r in rows)
      if (r.fix.source == GnssSource.fused) r.fix,
  ];
  _describe('GPS receiver', receiver);
  _describe('Fused', fused);

  // The recording again, fix by fix, with the recorder's choice of altitude.
  final choice = AltitudeChoice();
  final kept = <TrackPoint>[];
  GnssFix? latest;
  int compared = 0, equal = 0, over10 = 0, over50 = 0, lastT = 0;
  double worst = 0;
  String? givenUpAt;
  for (final r in rows) {
    final f = r.fix;
    if (f.source == GnssSource.gps) {
      choice.receiver(f);
      latest = f;
      if (receiverOnly && (f.accuracy ?? 0) <= 40 && f.alt != null && f.t > lastT) {
        lastT = f.t;
        kept.add(
          TrackPoint(
            t: f.t,
            lat: f.lat,
            lon: f.lon,
            alt: f.alt! - offset,
            speed: f.speed ?? -1,
            accuracy: f.accuracy ?? -1,
            heading: f.bearing ?? -1,
          ),
        );
      }
      continue;
    }
    final fusedAlt = f.alt ?? 0;
    final now = latest;
    final nowAlt = now?.alt;
    if (f.alt != null && now != null && nowAlt != null && f.receivedAt - now.receivedAt <= 1500) {
      compared++;
      final d = (fusedAlt - nowAlt).abs();
      if (d < 0.01) equal++;
      if (d > 10) over10++;
      if (d > 50) over50++;
      worst = math.max(worst, d);
    }
    final alt = choice.pick(fusedAlt, receivedAt: f.receivedAt);
    if (choice.takeNews()) givenUpAt = _clock(f.t);
    if (receiverOnly) continue;
    // What the recorder stores: accurate fixes, in order.
    if ((f.accuracy ?? 0) > 40 || f.t <= lastT) continue;
    lastT = f.t;
    kept.add(
      TrackPoint(
        t: f.t,
        lat: f.lat,
        lon: f.lon,
        alt: alt - offset,
        speed: f.speed ?? -1,
        accuracy: f.accuracy ?? -1,
        heading: f.bearing ?? -1,
      ),
    );
  }
  if (compared > 0) {
    String pct(int n) => '${(100 * n / compared).round()} %';
    stdout.writeln(
      'Fused altitude beside the receiver\'s of the same moment ($compared fixes): '
      'equal in ${pct(equal)}, over 10 m apart in ${pct(over10)}, over 50 m in ${pct(over50)}, '
      'at worst ${worst.round()} m',
    );
  }
  stdout.writeln(
    givenUpAt == null
        ? 'The recorder keeps the fused altitude: caught stuck ${choice.proofs} times.'
        : 'The recorder gives the fused altitude up at $givenUpAt UTC: '
              '${choice.fromReceiver} altitudes from the receiver, ${choice.fromFused} from the fused provider.',
  );
  if (gpxOut != null) {
    File(gpxOut).writeAsStringSync(buildGpx([GpxTrack(receiverOnly ? 'GPS receiver' : 'As recorded', kept)]));
    stdout.writeln('${kept.length} fixes written to $gpxOut');
  }
}
