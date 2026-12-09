import 'dart:async';

import '../core/friends/api.dart';
import '../core/friends/friend_sync.dart';
import '../core/friends/models.dart';
import '../core/lift_lines.dart';
import '../core/lift_speeds.dart';
import '../core/motion_classifier.dart';
import '../core/pistes.dart';
import '../core/ski_route.dart';

/// Learns how fast each lift runs from the rides recorded on this phone,
/// and, in a friends group, sends them to the server and takes what
/// everyone's rides say. What is sent is a lift (its map id) and a speed:
/// no time, no position, and the server keeps it per lift, not per person.
class LiftSpeedLearner {
  LiftSpeedBook book;
  final Future<void> Function(String json) save;
  final DateTime Function() clock;
  LiftSpeedLearner({String? stored, required this.save, this.clock = DateTime.now}) : book = LiftSpeedBook.decode(stored) {
    learnedLiftSpeeds = book.speeds;
  }

  /// How often the server is asked what has changed.
  static const Duration fetchEvery = Duration(hours: 6);

  Future<void> _set(LiftSpeedBook next) async {
    book = next;
    learnedLiftSpeeds = next.speeds;
    await save(next.encode());
  }

  /// Measure the lift rides of [sessions] not measured before (a recording
  /// has just stopped). Returns how many rides were learned from.
  Future<int> learn(List<TrackAnalysis> sessions, PisteIndex? index) async {
    if (index == null) return 0;
    LiftLines? lines;
    final rides = <LiftRideSpeed>[];
    var newest = book.learnedTo;
    for (final a in sessions) {
      for (final s in a.lifts) {
        if (s.startTime <= book.learnedTo) continue;
        lines ??= LiftLines(index.ways);
        try {
          rides.addAll(measureLiftRide(lines, a.points, a.altitude, s.startIndex, s.endIndex));
        } catch (_) {
          // A ride that cannot be measured teaches nothing; the others still count.
        }
        if (s.startTime > newest) newest = s.startTime;
      }
    }
    if (newest == book.learnedTo) return 0;
    await _set(book.withRides(rides, newest));
    return rides.length;
  }

  bool _busy = false;

  /// Send what waits and fetch what changed, when [engine] is in a group on
  /// a server that keeps lift speeds. Quiet about every failure: it is tried
  /// again the next time.
  Future<void> sync(FriendSyncEngine engine) async {
    final c = engine.credentials;
    final api = engine.api;
    if (c == null || api is! LiftSpeedApi || !engine.supports(ServerFeature.liftSpeeds)) return;
    await syncWith(api as LiftSpeedApi, c);
  }

  Future<void> syncWith(LiftSpeedApi lifts, GroupCredentials c) async {
    if (_busy) return;
    final now = clock().millisecondsSinceEpoch;
    final due = now - book.fetchedAt >= fetchEvery.inMilliseconds || now < book.fetchedAt;
    if (book.pending.isEmpty && !due) return;
    _busy = true;
    try {
      if (book.pending.isNotEmpty) {
        final sent = book.pending;
        for (int i = 0; i < sent.length; i += 50) {
          await lifts.postLiftSpeeds(c, sent.sublist(i, i + 50 > sent.length ? sent.length : i + 50));
        }
        await _set(book.copy(pending: [
          for (final r in book.pending)
            if (!sent.contains(r)) r,
        ]));
      }
      final got = await lifts.getLiftSpeeds(c, since: book.since);
      await _set(book.copy(shared: {...book.shared, ...got.lifts}, since: got.serverTime, fetchedAt: now));
    } catch (_) {
      // Not asked again at once: the next fetch is due after a while.
      if (due) {
        try {
          await _set(book.copy(fetchedAt: now - fetchEvery.inMilliseconds + const Duration(minutes: 15).inMilliseconds));
        } catch (_) {
          // Not stored: asked again next time, no harm.
        }
      }
    } finally {
      _busy = false;
    }
  }
}
