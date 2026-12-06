import 'format.dart';
import 'gpx_import.dart';
import 'lift_lines.dart';
import 'lift_oracle.dart';
import 'motion_classifier.dart';
import 'pistes.dart';
import 'track_point.dart';

/// What the classifier makes of one imported file: the per-segment table and
/// day totals printed by `tool/analyze_gpx.dart` and by the corpus test.
class TrackReport {
  final GpxImport source;

  /// One analysis per recording (see [GpxImport.recordings]).
  final List<TrackAnalysis> analyses;
  final DayStats stats;

  /// Fixes the classifier's cleaning threw out (accuracy, order, teleports,
  /// no elevation).
  final int rejected;

  /// Median time between consecutive fixes, seconds.
  final double medianIntervalS;

  /// Share of fixes that carry a receiver speed / an accuracy.
  final double withSpeed;
  final double withAccuracy;

  /// Local time = UTC + this, for the times shown and for expectations.
  final Duration utcOffset;

  /// Present when lift lines from the map were supplied.
  final List<LiftComparison>? oracle;

  const TrackReport({
    required this.source,
    required this.analyses,
    required this.stats,
    required this.rejected,
    required this.medianIntervalS,
    required this.withSpeed,
    required this.withAccuracy,
    required this.utcOffset,
    this.oracle,
  });

  /// Every segment of the day in time order.
  List<Segment> get segments => [for (final a in analyses) ...a.segments];
  List<Segment> get runs => [for (final s in segments) if (s.type == SegmentType.run) s];
  List<Segment> get lifts => [for (final s in segments) if (s.type == SegmentType.lift) s];

  /// Classify [gpx]. With [map] the lifts are found with the help of the
  /// mapped lift lines (as the app does once it has the map of the area), the
  /// runs and lifts are named, and the lifts are checked against the lines.
  /// [liftLines] false keeps the lines out of the classification itself, to
  /// see what the classifier does on a day without a map.
  factory TrackReport.of(
    GpxImport gpx, {
    MotionClassifier classifier = const MotionClassifier(),
    List<MapWay>? map,
    bool liftLines = true,
    Duration utcOffset = Duration.zero,
  }) {
    final recordings = gpx.recordings;
    final lines = map == null || !liftLines ? null : LiftLines(map);
    final analyses = [for (final r in recordings) classifier.analyze(r, lines: lines)];
    final index = map == null ? null : PisteIndex(map);
    List<LiftComparison>? oracle;
    if (map != null) {
      oracle = [];
      for (final a in analyses) {
        index!.label(a);
        oracle.add(compareLifts(a, findLiftRides(a.points, map, altitude: a.altitude)));
      }
    }
    final gaps = <int>[];
    int raw = 0, speed = 0, accuracy = 0;
    for (final r in recordings) {
      raw += r.length;
      for (int i = 0; i < r.length; i++) {
        if (r[i].speed >= 0) speed++;
        if (r[i].accuracy >= 0) accuracy++;
        if (i > 0) gaps.add(r[i].t - r[i - 1].t);
      }
    }
    gaps.sort();
    final used = analyses.fold(0, (n, a) => n + a.points.length);
    return TrackReport(
      source: gpx,
      analyses: analyses,
      stats: DayStats.combine(analyses.map((a) => a.stats)),
      rejected: raw - used,
      medianIntervalS: gaps.isEmpty ? 0 : gaps[gaps.length ~/ 2] / 1000.0,
      withSpeed: raw == 0 ? 0 : speed / raw,
      withAccuracy: raw == 0 ? 0 : accuracy / raw,
      utcOffset: utcOffset,
      oracle: oracle,
    );
  }

  DateTime _local(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(utcOffset);

  String get _zone => 'UTC${formatUtcOffset(utcOffset)}';

  String clock(int ms) {
    final d = _local(ms);
    return '${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';
  }

  /// One line of day totals.
  String get totalsLine {
    final s = stats;
    return 'runs ${s.runCount} · lifts ${s.liftCount} · vertical ${formatMetres(s.verticalDescentM)} m · '
        'top ${formatKmh(s.topSpeed)} km/h · ski ${formatDuration(s.skiMs)} · lift ${formatDuration(s.liftMs)} · '
        'idle ${formatDuration(s.idleMs)} · distance ${formatKm(s.skiDistanceM)} km · '
        'max alt ${formatMetres(s.maxAltitudeM)} m';
  }

  /// The table: what was read, day totals, then one row per segment.
  String format({String? title}) {
    final g = source;
    final b = StringBuffer();
    b.writeln('${title == null ? '' : '$title  '}${g.creator.isEmpty ? 'unknown creator' : g.creator}  GPX ${g.version}'
        '${g.truncated ? '  ** FILE IS CUT OFF **' : ''}');
    b.writeln('${g.pointsInFile} fixes: ${stats.pointCount} used, ${g.droppedNoTime} without time, '
        '${g.droppedBadPosition} bad position, $rejected rejected by cleaning'
        '${g.missingElevation > 0 ? ' (${g.missingElevation} without elevation)' : ''}; '
        'every ${medianIntervalS.toStringAsFixed(1)} s; '
        'speed ${_share(withSpeed, 'from receiver', 'from positions')}, accuracy ${_share(withAccuracy, 'known', 'unknown')}');
    if (stats.isEmpty) {
      b.writeln('nothing to classify');
      return b.toString();
    }
    final d = _local(stats.firstTime);
    b.writeln('${d.year}-${_two(d.month)}-${_two(d.day)} ${clock(stats.firstTime).substring(0, 5)}'
        ' to ${clock(stats.lastTime).substring(0, 5)} ($_zone)');
    b.writeln(totalsLine);
    b.writeln();
    b.writeln('  #  start     type  duration   moving  vert m  dist km  max km/h  name');
    int n = 0;
    for (final s in segments) {
      n++;
      final String vert, dist, top, moving;
      switch (s.type) {
        case SegmentType.run:
          vert = '-${s.verticalDropM.round()}';
          dist = (s.distanceM / 1000).toStringAsFixed(2);
          top = formatKmh(s.maxSpeed);
          moving = _span(s.movingMs);
        case SegmentType.lift:
          vert = '${s.verticalGainM >= 0 ? '+' : ''}${s.verticalGainM.round()}';
          dist = (s.distanceM / 1000).toStringAsFixed(2);
          top = formatKmh(s.maxSpeed);
          moving = '';
        case SegmentType.idle:
          vert = dist = top = moving = '';
      }
      b.writeln('${n.toString().padLeft(3)}  ${clock(s.startTime)}  ${s.type.name.padRight(4)}  '
              '${_span(s.durationMs).padLeft(8)}  ${moving.padLeft(7)}  ${vert.padLeft(6)}  ${dist.padLeft(7)}  '
              '${top.padLeft(8)}  ${s.name ?? ''}'
          .trimRight());
    }
    final checks = oracle;
    if (checks != null) {
      b.writeln();
      b.write(_formatOracle(checks));
    }
    return b.toString();
  }

  String _formatOracle(List<LiftComparison> checks) {
    final b = StringBuffer();
    final all = [for (final c in checks) ...c.checks];
    final unconfirmed = [for (final c in checks) ...c.unconfirmed];
    int count(LiftVerdict v) => all.where((c) => c.verdict == v).length;
    b.writeln('lift lines on the map: ${all.length} rides; ${count(LiftVerdict.matched)} detected, '
        '${count(LiftVerdict.missed)} missed, ${count(LiftVerdict.partial)} partly, ${count(LiftVerdict.split)} split, '
        '${count(LiftVerdict.merged)} merged; '
        '${unconfirmed.length} detected lifts with no lift line under them');
    for (final c in all) {
      if (c.verdict == LiftVerdict.matched) continue;
      final r = c.ride;
      b.writeln('  ${c.verdict.name.toUpperCase().padRight(7)}  ${clock(r.startTime)}-${clock(r.endTime)}  ${r.label}'
          '  +${r.gainM.round()} m over ${r.alongM.round()} m'
          '${c.detected.isEmpty ? '' : '  (detected: ${c.detected.map((s) => '${clock(s.startTime)}-${clock(s.endTime)}').join(', ')})'}');
    }
    for (final s in unconfirmed) {
      b.writeln('  NO LINE  ${clock(s.startTime)}-${clock(s.endTime)}  +${s.verticalGainM.round()} m in ${_span(s.durationMs)}');
    }
    return b.toString();
  }

  Map<String, dynamic> toJson() => {
        'creator': source.creator,
        'gpxVersion': source.version,
        'truncated': source.truncated,
        'utcOffset': formatUtcOffset(utcOffset),
        'fixes': {
          'inFile': source.pointsInFile,
          'used': stats.pointCount,
          'withoutTime': source.droppedNoTime,
          'badPosition': source.droppedBadPosition,
          'withoutElevation': source.missingElevation,
          'rejectedByCleaning': rejected,
          'medianIntervalS': medianIntervalS,
          'withSpeed': withSpeed,
          'withAccuracy': withAccuracy,
        },
        'stats': stats.toJson(),
        'segments': [
          for (final s in segments)
            {
              'type': s.type.name,
              'start': _local(s.startTime).toIso8601String().replaceFirst('Z', formatUtcOffset(utcOffset)),
              'startTime': s.startTime,
              'endTime': s.endTime,
              'durationMs': s.durationMs,
              'movingMs': s.movingMs,
              'verticalDropM': s.verticalDropM,
              'verticalGainM': s.verticalGainM,
              'distanceM': s.distanceM,
              'maxSpeed': s.maxSpeed,
              if (s.name != null) 'name': s.name,
              if (s.difficulty != null) 'difficulty': s.difficulty,
            },
        ],
        if (oracle != null)
          'mapLifts': [
            for (final c in oracle!)
              for (final x in c.checks)
                {
                  'name': x.ride.label,
                  'startTime': x.ride.startTime,
                  'endTime': x.ride.endTime,
                  'gainM': x.ride.gainM,
                  'verdict': x.verdict.name,
                },
          ],
        if (oracle != null)
          'liftsWithoutLine': [
            for (final c in oracle!)
              for (final s in c.unconfirmed) {'startTime': s.startTime, 'endTime': s.endTime, 'gainM': s.verticalGainM},
          ],
      };
}

String _two(int v) => v.toString().padLeft(2, '0');

String _share(double f, String yes, String no) =>
    f >= 0.995 ? yes : (f <= 0.005 ? no : '$yes for ${(f * 100).round()} %');

/// 754000 ms as "12:34", 3 h 5 min as "3:05:00".
String _span(int ms) {
  final s = (ms / 1000).round();
  final h = s ~/ 3600, m = (s ~/ 60) % 60;
  return h > 0 ? '$h:${_two(m)}:${_two(s % 60)}' : '$m:${_two(s % 60)}';
}

/// "+01:00", "-03:30".
String formatUtcOffset(Duration d) {
  final m = d.inMinutes.abs();
  return '${d.isNegative ? '-' : '+'}${_two(m ~/ 60)}:${_two(m % 60)}';
}

/// Parse "+01:00", "+1", "-0330", "Z"; null when it is none of those.
Duration? parseUtcOffset(String s) {
  s = s.trim();
  if (s == 'Z' || s == 'z' || s == '0') return Duration.zero;
  final m = RegExp(r'^([+-])(\d{1,2})(?::?(\d{2}))?$').firstMatch(s);
  if (m == null) return null;
  final minutes = int.parse(m[2]!) * 60 + int.parse(m[3] ?? '0');
  return Duration(minutes: m[1] == '-' ? -minutes : minutes);
}

/// Ground truth for one recorded day, as written by a human in
/// `<name>.expect.json` (see test/corpus/README.md). Everything is optional.
class TrackExpectations {
  final int? runs;
  final int? lifts;
  final double? verticalM;
  final double? topSpeedKmh;

  /// "I never went faster than this": catches absurd top speeds without
  /// needing to know the real one.
  final double? maxTopSpeedKmh;

  /// Lifts (runs) in the order taken. Each entry may give a `name` and/or
  /// `at`, a local time "HH:MM" at which the rider was on it.
  final List<({String? name, int? atMinute})> liftList;
  final List<({String? name, int? atMinute})> runList;

  /// Every lift ride proven by the map must be detected as exactly one lift.
  final bool liftsMatchMap;
  final Duration? utcOffset;

  final int runsTolerance;
  final int liftsTolerance;
  final double verticalPct;
  final double topSpeedToleranceKmh;
  final int minutesTolerance;

  /// Known not to pass yet: mismatches are reported but do not fail the test.
  final bool pending;
  final String? notes;

  const TrackExpectations({
    this.runs,
    this.lifts,
    this.verticalM,
    this.topSpeedKmh,
    this.maxTopSpeedKmh,
    this.liftList = const [],
    this.runList = const [],
    this.liftsMatchMap = false,
    this.utcOffset,
    this.runsTolerance = 0,
    this.liftsTolerance = 0,
    this.verticalPct = 10,
    this.topSpeedToleranceKmh = 8,
    this.minutesTolerance = 3,
    this.pending = false,
    this.notes,
  });

  static const _keys = {
    'runs', 'lifts', 'verticalM', 'topSpeedKmh', 'maxTopSpeedKmh', 'liftList', 'runList', 'liftsMatchMap', //
    'utcOffset', 'tolerance', 'pending', 'notes',
  };
  static const _toleranceKeys = {'runs', 'lifts', 'verticalPct', 'topSpeedKmh', 'minutes'};

  /// Throws a [FormatException] naming the problem: a typo in a key must not
  /// silently turn a check off.
  factory TrackExpectations.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('expectations must be a JSON object');
    for (final k in json.keys) {
      if (!_keys.contains(k)) throw FormatException('unknown key "$k" (known: ${_keys.join(', ')})');
    }
    final tol = json['tolerance'] ?? const {};
    if (tol is! Map) throw const FormatException('"tolerance" must be an object');
    for (final k in tol.keys) {
      if (!_toleranceKeys.contains(k)) {
        throw FormatException('unknown tolerance "$k" (known: ${_toleranceKeys.join(', ')})');
      }
    }
    T? get<T>(Map m, String k) {
      final v = m[k];
      if (v == null) return null;
      if (v is T) return v;
      throw FormatException('"$k" must be a $T, got ${v.runtimeType}');
    }

    List<({String? name, int? atMinute})> list(String key) {
      final out = <({String? name, int? atMinute})>[];
      for (final e in get<List>(json, key) ?? const []) {
        if (e is String) {
          out.add((name: e, atMinute: null));
          continue;
        }
        if (e is! Map) throw FormatException('"$key" entries must be a name or {"name": ..., "at": "HH:MM"}');
        for (final k in e.keys) {
          if (k != 'name' && k != 'at') throw FormatException('unknown key "$k" in "$key"');
        }
        final at = get<String>(e, 'at');
        int? minute;
        if (at != null) {
          final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(at.trim());
          if (m == null) throw FormatException('"at" must be HH:MM, got "$at"');
          minute = int.parse(m[1]!) * 60 + int.parse(m[2]!);
        }
        out.add((name: get<String>(e, 'name'), atMinute: minute));
      }
      return out;
    }

    Duration? offset;
    final offsetText = get<String>(json, 'utcOffset');
    if (offsetText != null) {
      offset = parseUtcOffset(offsetText);
      if (offset == null) throw FormatException('"utcOffset" must look like "+01:00", got "$offsetText"');
    }
    return TrackExpectations(
      runs: get<int>(json, 'runs'),
      lifts: get<int>(json, 'lifts'),
      verticalM: get<num>(json, 'verticalM')?.toDouble(),
      topSpeedKmh: get<num>(json, 'topSpeedKmh')?.toDouble(),
      maxTopSpeedKmh: get<num>(json, 'maxTopSpeedKmh')?.toDouble(),
      liftList: list('liftList'),
      runList: list('runList'),
      liftsMatchMap: get<bool>(json, 'liftsMatchMap') ?? false,
      utcOffset: offset,
      runsTolerance: get<int>(tol, 'runs') ?? 0,
      liftsTolerance: get<int>(tol, 'lifts') ?? 0,
      verticalPct: get<num>(tol, 'verticalPct')?.toDouble() ?? 10,
      topSpeedToleranceKmh: get<num>(tol, 'topSpeedKmh')?.toDouble() ?? 8,
      minutesTolerance: get<int>(tol, 'minutes') ?? 3,
      pending: get<bool>(json, 'pending') ?? false,
      notes: get<String>(json, 'notes'),
    );
  }

  /// Everything in [report] that contradicts these expectations, one line
  /// each; empty when the day reads as the human said. [report] should have
  /// been built with [utcOffset] so that "at" times are local.
  List<String> check(TrackReport report) {
    final problems = <String>[];
    final s = report.stats;
    void count(String what, int? want, int got, int tolerance) {
      if (want != null && (got - want).abs() > tolerance) {
        problems.add('$what: expected $want${tolerance > 0 ? ' ±$tolerance' : ''}, got $got');
      }
    }

    count('runs', runs, s.runCount, runsTolerance);
    count('lifts', lifts, s.liftCount, liftsTolerance);
    final v = verticalM;
    if (v != null && (s.verticalDescentM - v).abs() > v * verticalPct / 100) {
      problems.add('vertical: expected ${v.round()} m ±${verticalPct.round()} %, got ${s.verticalDescentM.round()} m');
    }
    final topKmh = msToKmh(s.topSpeed);
    final top = topSpeedKmh;
    if (top != null && (topKmh - top).abs() > topSpeedToleranceKmh) {
      problems.add('top speed: expected ${top.round()} ±${topSpeedToleranceKmh.round()} km/h, '
          'got ${topKmh.toStringAsFixed(1)} km/h');
    }
    final cap = maxTopSpeedKmh;
    if (cap != null && topKmh > cap) {
      problems.add('top speed: ${topKmh.toStringAsFixed(1)} km/h is above the stated maximum of ${cap.round()} km/h');
    }
    _checkList('lift', liftList, report.lifts, report, problems);
    _checkList('run', runList, report.runs, report, problems);
    if (liftsMatchMap) {
      final oracle = report.oracle;
      if (oracle == null) {
        problems.add('liftsMatchMap: no map data for this file (add <name>.map.json)');
      } else {
        for (final c in oracle) {
          for (final x in c.checks) {
            if (x.verdict != LiftVerdict.matched) {
              problems.add('map lift ${x.ride.label} at ${report.clock(x.ride.startTime)}: ${x.verdict.name}');
            }
          }
        }
      }
    }
    return problems;
  }

  /// Entries must match distinct segments in order. An entry with a time
  /// must fall inside a segment (± the tolerance); a name is compared when
  /// the segment has one from the map.
  void _checkList(String what, List<({String? name, int? atMinute})> want, List<Segment> got, TrackReport report,
      List<String> problems) {
    if (want.isEmpty) return;
    final timed = want.every((e) => e.atMinute != null);
    if (!timed && want.length != got.length) {
      // Without a time for every entry the list can only be lined up by position.
      problems.add('${what}List: ${want.length} listed, ${got.length} detected');
      return;
    }
    final offsetMs = report.utcOffset.inMilliseconds;
    final tolMs = minutesTolerance * 60000;
    int next = 0;
    for (int i = 0; i < want.length; i++) {
      final e = want[i];
      final label = '$what ${i + 1}${e.name == null ? '' : ' (${e.name})'}';
      Segment? seg;
      final at = e.atMinute;
      if (!timed) {
        seg = got[i];
        if (at != null && !_covers(seg, at, offsetMs, tolMs)) {
          problems.add('$label: listed at ${_hm(at)}, but $what ${i + 1} detected is '
              '${report.clock(seg.startTime)}-${report.clock(seg.endTime)}');
        }
      } else {
        for (int k = next; k < got.length; k++) {
          if (_covers(got[k], at!, offsetMs, tolMs)) {
            seg = got[k];
            next = k + 1;
            break;
          }
        }
        if (seg == null) {
          problems.add('$label: no $what detected at ${_hm(at!)}');
          continue;
        }
      }
      final name = e.name, found = seg.name;
      if (name != null && found != null && !_sameName(found, name)) {
        problems.add('$label: detected as "$found"');
      }
    }
  }

  static bool _covers(Segment s, int minuteOfDay, int offsetMs, int tolMs) {
    // Compare within the segment's own local day.
    final startLocal = s.startTime + offsetMs;
    final dayStart = startLocal - startLocal % 86400000;
    final t = dayStart + minuteOfDay * 60000;
    return t + 60000 >= startLocal - tolMs && t <= s.endTime + offsetMs + tolMs;
  }

  static String _hm(int minute) => '${_two(minute ~/ 60)}:${_two(minute % 60)}';

  static bool _sameName(String detected, String wanted) {
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9à-ÿ]+'), ' ').trim();
    final a = norm(detected), b = norm(wanted);
    return a.contains(b) || b.contains(a);
  }
}

/// Fixes of every recording of [gpx] in one list (for callers that only need
/// the extent of the day, e.g. to fetch map data).
List<TrackPoint> allPoints(GpxImport gpx) => [for (final t in gpx.tracks) ...t.points];
