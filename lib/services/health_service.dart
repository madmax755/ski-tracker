import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:health/health.dart';
import 'package:path/path.dart' as p;

import '../core/format.dart';
import '../core/heart_rate.dart';
import '../core/motion_classifier.dart';

/// A recording to hand to the phone's health store as one skiing workout.
class SkiWorkout {
  /// Stable for the recording, so writing it again replaces it.
  final String id;
  final int startMs, endMs;
  final double distanceM;
  const SkiWorkout({required this.id, required this.startMs, required this.endMs, required this.distanceM});
}

/// The recordings of a day as workouts: one each, from first fix to last.
List<SkiWorkout> workoutsOf(Iterable<TrackAnalysis> sessions) => [
      for (final s in sessions)
        if (s.points.length >= 2)
          SkiWorkout(
            id: 'ski-${s.points.first.t}',
            startMs: s.points.first.t,
            endMs: s.points.last.t,
            distanceM: s.stats.skiDistanceM,
          ),
    ];

/// What the phone's health store can do for us. The real one is
/// [PluginHealthBackend]; tests bring their own.
abstract class HealthBackend {
  /// Health Connect (Android) or Apple Health (iOS) is there to be asked.
  Future<bool> available();

  /// Ask for heart rate (read) and workouts (write). True if heart rate, at
  /// least, may now be asked for.
  Future<bool> requestAccess();

  Future<List<(int t, num bpm)>> heartRate(DateTime from, DateTime to);

  Future<bool> writeWorkout(SkiWorkout w);
}

/// No health store at all (tests, desktop).
class NoHealthBackend implements HealthBackend {
  const NoHealthBackend();
  @override
  Future<bool> available() async => false;
  @override
  Future<bool> requestAccess() async => false;
  @override
  Future<List<(int t, num bpm)>> heartRate(DateTime from, DateTime to) async => const [];
  @override
  Future<bool> writeWorkout(SkiWorkout w) async => false;
}

class PluginHealthBackend implements HealthBackend {
  final Health _health = Health();
  Future<void>? _configured;

  Future<void> _ready() => _configured ??= _health.configure();

  @override
  Future<bool> available() async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    await _ready();
    return _health.isHealthConnectAvailable();
  }

  @override
  Future<bool> requestAccess() async {
    await _ready();
    // Reading and writing are asked for separately: refusing to let us write
    // workouts must not cost the heart rate.
    final read = await _health.requestAuthorization([HealthDataType.HEART_RATE]);
    try {
      await _health.requestAuthorization([HealthDataType.WORKOUT], permissions: [HealthDataAccess.WRITE]);
    } catch (_) {
      // Heart rate alone is fine.
    }
    return read;
  }

  @override
  Future<List<(int t, num bpm)>> heartRate(DateTime from, DateTime to) async {
    await _ready();
    final points = await _health.getHealthDataFromTypes(types: [HealthDataType.HEART_RATE], startTime: from, endTime: to);
    return [
      for (final d in points)
        if (d.value case NumericHealthValue(:final numericValue)) (d.dateFrom.millisecondsSinceEpoch, numericValue),
    ];
  }

  @override
  Future<bool> writeWorkout(SkiWorkout w) async {
    await _ready();
    return _health.writeWorkoutData(
      activityType: HealthWorkoutActivityType.DOWNHILL_SKIING,
      start: DateTime.fromMillisecondsSinceEpoch(w.startMs),
      end: DateTime.fromMillisecondsSinceEpoch(w.endMs),
      totalDistance: w.distanceM.round(),
      title: 'Skiing',
      clientRecordId: w.id,
      clientRecordVersion: w.endMs.toDouble(),
    );
  }
}

/// Heart rate in from the phone's health store (Health Connect, which a
/// Fitbit or other watch app fills, or Apple Health), and ski days out to it
/// as workouts. Off until switched on in Settings; nothing leaves the phone.
///
/// Heart rate is not live: it is there once the watch's own app has synced,
/// so a day is asked for again while it is recent.
class HealthService extends ChangeNotifier {
  final Directory dir;
  final HealthBackend backend;
  final DateTime Function() _now;

  HealthService(this.dir, {HealthBackend? backend, DateTime Function()? now, this._enabled = false})
      : backend = backend ?? PluginHealthBackend(),
        _now = now ?? DateTime.now;

  bool _enabled;
  bool get enabled => _enabled;
  set enabled(bool v) {
    if (v == _enabled) return;
    _enabled = v;
    notifyListeners();
  }

  /// A day finished this long ago is not asked for again: the watch has synced.
  static const settledAfter = Duration(days: 2);

  /// While a day is fresh, not more often than this.
  static const minRefetch = Duration(minutes: 5);

  final Map<int, HeartSeries> _days = {};
  final Map<int, DateTime> _fetchedAt = {};
  final Set<int> _loading = {};
  Map<String, int>? _written;

  /// Why the last attempt did not work, in words for the settings screen.
  String? problem;

  Directory get _heartDir => Directory(p.join(dir.path, 'heart'));
  File _dayFile(int day) => File(p.join(_heartDir.path, '$day.json'));
  File get _writtenFile => File(p.join(dir.path, 'health_workouts.json'));

  /// Ask the user for access. True when heart rate can be read.
  Future<bool> connect() async {
    try {
      if (!await backend.available()) {
        problem = Platform.isAndroid
            ? 'Health Connect is not available on this phone. Install or update it from the Play Store.'
            : 'Health data is not available on this device.';
        notifyListeners();
        return false;
      }
      final ok = await backend.requestAccess();
      // iOS never says no here when the user declines; a refusal means this
      // copy of the app was signed without Health access (a sideloaded build).
      problem = ok
          ? null
          : Platform.isIOS
              ? 'Apple Health is not available in this copy of the app. A sideloaded build is signed without Health access; a TestFlight or App Store build has it.'
              : 'Access was not given. You can allow it in the health app\'s settings.';
      notifyListeners();
      return ok;
    } catch (e) {
      problem = 'Could not reach the health data on this phone.';
      notifyListeners();
      return false;
    }
  }

  /// What is known of the heart rate on [day] (yyyymmdd) right now; asks the
  /// health store in the background when that is due. Listen for the answer.
  HeartSeries dayOf(int day) {
    if (!_enabled) return HeartSeries.empty;
    final have = _days[day];
    if (_due(day)) unawaited(_load(day));
    return have ?? HeartSeries.empty;
  }

  /// The heart rate at [timeMs], if that day is loaded.
  int? at(int timeMs) => dayOf(_dayOf(timeMs)).at(timeMs);

  ({int avg, int max, int samples})? between(int fromMs, int toMs) =>
      dayOf(_dayOf(fromMs)).between(fromMs, toMs);

  static int _dayOf(int ms) => dayKey(DateTime.fromMillisecondsSinceEpoch(ms));

  bool _due(int day) {
    if (_loading.contains(day)) return false;
    final last = _fetchedAt[day];
    if (last == null) return true;
    final end = dayFromKey(day).add(const Duration(days: 1));
    if (last.isAfter(end.add(settledAfter))) return false;
    return _now().difference(last) >= minRefetch;
  }

  Future<void> _load(int day) async {
    _loading.add(day);
    try {
      final start = dayFromKey(day), end = start.add(const Duration(days: 1));
      if (!_days.containsKey(day)) {
        // What we kept from last time shows first.
        try {
          final f = _dayFile(day);
          if (f.existsSync()) {
            final j = jsonDecode(await f.readAsString());
            if (j is Map) {
              _days[day] = HeartSeries.fromJson(j['series']);
              final at = j['fetchedAt'];
              if (at is num) _fetchedAt[day] = DateTime.fromMillisecondsSinceEpoch(at.toInt());
              notifyListeners();
              if (!_dueAfterCache(day, end)) return;
            }
          }
        } catch (_) {
          // A damaged file: ask again.
        }
      }
      final now = _now();
      final List<(int, num)> samples;
      try {
        samples = await backend.heartRate(start, end.isAfter(now) ? now : end);
      } catch (_) {
        // No access (or none yet): keep what we have, try again later.
        _fetchedAt[day] = now;
        return;
      }
      final series = HeartSeries.of(samples);
      _fetchedAt[day] = now;
      // A later answer with less in it (access taken away) does not wipe a day.
      if (series.length >= (_days[day]?.length ?? 0)) {
        _days[day] = series;
        notifyListeners();
        try {
          _heartDir.createSync(recursive: true);
          await _dayFile(day)
              .writeAsString(jsonEncode({'fetchedAt': now.millisecondsSinceEpoch, 'series': series.toJson()}));
        } catch (_) {
          // In memory for now.
        }
      }
    } finally {
      _loading.remove(day);
    }
  }

  bool _dueAfterCache(int day, DateTime end) {
    final last = _fetchedAt[day];
    if (last == null) return true;
    if (last.isAfter(end.add(settledAfter))) return false;
    return _now().difference(last) >= minRefetch;
  }

  /// Hand finished recordings to the health store, each once (again only if
  /// it has grown since). Returns how many were written.
  Future<int> writeWorkouts(Iterable<SkiWorkout> workouts) async {
    if (!_enabled) return 0;
    final written = _written ??= await _readWritten();
    int count = 0;
    for (final w in workouts) {
      if (w.endMs - w.startMs < 5 * 60 * 1000) continue; // a test start, not a ski day
      if ((written[w.id] ?? 0) >= w.endMs) continue;
      // Apple Health cannot replace a workout: there, only ever once.
      if (Platform.isIOS && written.containsKey(w.id)) continue;
      try {
        if (!await backend.writeWorkout(w)) continue;
      } catch (_) {
        continue;
      }
      written[w.id] = w.endMs;
      count++;
    }
    if (count > 0) {
      try {
        await _writtenFile.writeAsString(jsonEncode(written));
      } catch (_) {
        // Written again next time; Health Connect replaces by id.
      }
    }
    return count;
  }

  Future<Map<String, int>> _readWritten() async {
    try {
      if (_writtenFile.existsSync()) {
        final j = jsonDecode(await _writtenFile.readAsString());
        if (j is Map) return {for (final e in j.entries) if (e.value is num) '${e.key}': (e.value as num).toInt()};
      }
    } catch (_) {
      // Start again.
    }
    return {};
  }
}
