import 'dart:async';
import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/analysis_version.dart';
import '../data/database.dart';
import 'permissions.dart';

/// Kinds of line in the diagnostics log.
abstract class DiagKind {
  static const appStart = 'app-start';
  static const serviceStart = 'service-start';
  static const serviceRestart = 'service-restart';
  static const serviceEnd = 'service-end';
  static const device = 'device';
  static const recStart = 'rec-start';
  static const recResume = 'rec-resume';
  static const recStop = 'rec-stop';
  static const recStatus = 'rec-status';
  static const request = 'request';
  static const gpsError = 'gps-error';
  static const gpsRestart = 'gps-restart';
  static const gap = 'gap';
  static const dbError = 'db-error';
  static const barometer = 'barometer';
  static const battery = 'battery';
  static const altitude = 'altitude';
  static const liftAlert = 'lift-alert';
  static const rawGps = 'raw-gps';
  static const error = 'error';
}

/// A small persistent log of what happened to recording, so a failure on the
/// mountain can be explained afterwards.
///
/// Both isolates (the UI and, on Android, the recording service) write to the
/// same SQLite table. Lines are written on events only, never per fix, and
/// nothing here may ever disturb recording: every failure is swallowed.
class Diagnostics {
  final AppDatabase db;

  /// `app` (the UI isolate) or `service` (the Android recording service).
  final String source;

  Diagnostics(this.db, {required this.source});

  final Map<String, _Throttle> _throttles = {};

  /// Write a line. With [atMostEvery], repeats of the same [kind] inside that
  /// time are only counted, and the count is added to the next line written.
  void log(String kind, String message, {Duration? atMostEvery}) {
    try {
      final now = DateTime.now();
      if (atMostEvery != null) {
        final th = _throttles.putIfAbsent(kind, _Throttle.new);
        final last = th.lastAt;
        if (last != null && now.difference(last) < atMostEvery && !now.isBefore(last)) {
          th.skipped++;
          return;
        }
        if (th.skipped > 0) message = '$message (${th.skipped} more like this not logged)';
        th
          ..lastAt = now
          ..skipped = 0;
      }
      if (message.length > 600) message = '${message.substring(0, 600)}…';
      unawaited(db.insertEvent(now.millisecondsSinceEpoch, source, kind, message).catchError((Object _) {}));
    } catch (_) {
      // Database closed or missing: there is nowhere to report that.
    }
  }

  /// Cut the log back to its size limit.
  Future<void> prune() async {
    try {
      await db.pruneEvents();
    } catch (_) {
      // The log is best effort: it never disturbs recording.
    }
  }

  /// Log the phone, OS, app version and the state of everything background
  /// recording depends on. Takes a moment (several platform calls); never throws.
  Future<void> logEnvironment() async {
    try {
      log(DiagKind.device, await DeviceFacts.describe());
    } catch (_) {
      // The log is best effort: it never disturbs recording.
    }
  }
}

class _Throttle {
  DateTime? lastAt;
  int skipped = 0;
}

/// Facts about the phone and the app, gathered through plugins. Every call is
/// guarded: a plugin that is missing or hangs yields "unknown", not an error.
abstract class DeviceFacts {
  static const _timeout = Duration(seconds: 4);

  static Future<String> device() async {
    try {
      final plugin = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final a = await plugin.androidInfo.timeout(_timeout);
        return '${a.manufacturer} ${a.model} · Android ${a.version.release} (API ${a.version.sdkInt}) · build ${a.display}';
      }
      if (Platform.isIOS) {
        final i = await plugin.iosInfo.timeout(_timeout);
        return '${i.utsname.machine} · ${i.systemName} ${i.systemVersion}';
      }
    } catch (_) {
      // No answer from the plugin: what the platform says of itself, below.
    }
    return 'unknown device (${Platform.operatingSystem} ${Platform.operatingSystemVersion})';
  }

  static Future<String> appVersion() async {
    try {
      final info = await PackageInfo.fromPlatform().timeout(_timeout);
      return '${info.version}+${info.buildNumber}';
    } catch (_) {
      return 'unknown';
    }
  }

  static Future<String> permissions() async {
    try {
      return describeReliability(await Permissions.check().timeout(_timeout));
    } catch (_) {
      return 'permissions unknown';
    }
  }

  /// One line with all of the above.
  static Future<String> describe() async {
    final parts = await Future.wait([device(), appVersion(), permissions()]);
    return '${parts[0]} · app ${parts[1]} · ${parts[2]}';
  }
}

String describeReliability(ReliabilityStatus s) {
  final location = !s.locationGranted
      ? 'NOT GRANTED'
      : s.locationAlways
          ? 'all the time'
          : 'while in use';
  return 'location service ${s.locationServiceOn ? 'on' : 'OFF'}, '
      'location permission $location${s.preciseLocation ? '' : ' (APPROXIMATE ONLY)'}, '
      'notifications ${s.notificationsGranted ? 'allowed' : 'BLOCKED'}, '
      'battery optimisation ${s.batteryUnrestricted ? 'off for this app' : 'ON (Android may stop recording)'}';
}

String _two(int v) => v.toString().padLeft(2, '0');

String _clock(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';

String _date(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

String _stamp(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${_date(d)} ${_clock(d)}';
}

/// "4 min 12 s", "1 h 03 min", "45 s".
String formatSpan(int ms) {
  if (ms < 0) ms = 0;
  final s = ms ~/ 1000;
  if (s < 60) return '$s s';
  if (s < 3600) return '${s ~/ 60} min ${_two(s % 60)} s';
  return '${s ~/ 3600} h ${_two((s % 3600) ~/ 60)} min';
}

/// The diagnostics file: a header, the recent recordings and the log, as
/// plain text that reads without the app. No positions, no group codes.
/// [rawGps] says whether this phone can keep raw GPS fixes at all (Android).
String formatDiagnosticsReport({
  required DateTime now,
  required List<String> header,
  required List<SessionSummary> sessions,
  required List<EventRow> events,
  bool rawGps = false,
}) {
  final b = StringBuffer()
    ..writeln('Fall Line: Ski Tracker diagnostics')
    ..writeln('Written ${_stamp(now.millisecondsSinceEpoch)} (phone time, UTC${_offset(now.timeZoneOffset)})');
  for (final line in header) {
    b.writeln(line);
  }
  b
    ..writeln()
    ..writeln('RECORDINGS (newest first)');
  if (sessions.isEmpty) b.writeln('  none');
  for (final s in sessions) {
    final end = s.endedAt;
    b.write('  #${s.id}  ${_stamp(s.startedAt)} to ${end == null ? 'STILL OPEN' : _stamp(end)}');
    b.write('  ${s.pointCount} points');
    final first = s.firstTime, last = s.lastTime;
    if (first != null && last != null) {
      b.write(', first ${_clock(DateTime.fromMillisecondsSinceEpoch(first))}'
          ', last ${_clock(DateTime.fromMillisecondsSinceEpoch(last))}');
    }
    if (s.pointCount > 0) {
      b.write(', ${(100 * s.withPressure / s.pointCount).round()} % with pressure'
          ' (altitude: ${s.withPressure > 0 ? 'barometer + GPS' : 'GPS only, no barometer readings'})');
    }
    final offset = s.altOffset;
    if (offset != null) b.write(', altitude correction ${offset.toStringAsFixed(1)} m');
    // Said even when none, where there could be some: none is the news then.
    if (rawGps || s.rawFixes > 0) b.write(', ${s.rawFixes} raw GPS fixes');
    b.writeln();
  }
  b
    ..writeln()
    ..writeln('LOG (oldest first; "app" is the screen side, "service" the background recorder)');
  if (events.isEmpty) b.writeln('  empty');
  String? day;
  for (final e in events) {
    final d = DateTime.fromMillisecondsSinceEpoch(e.t);
    final thisDay = _date(d);
    if (thisDay != day) {
      day = thisDay;
      b.writeln('  --- $thisDay ---');
    }
    b.writeln('  ${_clock(d)}  ${e.source.padRight(7)}  ${e.kind.padRight(15)}  ${e.message}');
  }
  return b.toString();
}

String _offset(Duration d) {
  final m = d.inMinutes.abs();
  return '${d.isNegative ? '-' : '+'}${_two(m ~/ 60)}:${_two(m % 60)}';
}

/// Build the full diagnostics text from the database and the phone's current
/// state. [extra] lines (settings, storage) go under the header.
Future<String> buildDiagnosticsReport(AppDatabase db, {List<String> extra = const []}) async {
  final facts = await Future.wait([DeviceFacts.device(), DeviceFacts.appVersion(), DeviceFacts.permissions()]);
  List<SessionSummary> sessions = const [];
  List<EventRow> events = const [];
  final problems = <String>[];
  try {
    sessions = await db.sessionSummaries();
  } catch (e) {
    problems.add('Could not read recordings: $e');
  }
  try {
    events = await db.events();
  } catch (e) {
    problems.add('Could not read the log: $e');
  }
  return formatDiagnosticsReport(
    now: DateTime.now(),
    header: [
      'App ${facts[1]} (database v${AppDatabase.schemaVersion}, analysis v$analysisVersion)',
      'Phone: ${facts[0]}',
      'Now: ${facts[2]}',
      ...extra,
      ...problems,
    ],
    sessions: sessions,
    events: events,
    rawGps: Platform.isAndroid,
  );
}
