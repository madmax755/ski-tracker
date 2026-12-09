import '../core/track_point.dart';

/// What a recorder reports to the UI.
///
/// On Android the recorder runs in the recording service's isolate, and only
/// plain data crosses to the UI isolate: [toWire] on the way out, [fromWire]
/// on the way in. Nothing else looks inside the map.
sealed class RecorderEvent {
  const RecorderEvent();

  static const _type = 'e';

  Map<String, Object?> toWire();

  /// Null for what is not an event of the recorder.
  static RecorderEvent? fromWire(Object? data) {
    if (data is! Map) return null;
    return switch (data[_type]) {
      FixReceived._tag => FixReceived._fromWire(data),
      RecordingStarted._tag => RecordingStarted((data['session'] as num).toInt()),
      RecordingStopped._tag => const RecordingStopped(),
      RecorderProblem._tag => RecorderProblem(data['msg'] as String),
      ShareStatus._tag => ShareStatus._fromWire(data),
      _ => null,
    };
  }
}

/// A fix arrived.
final class FixReceived extends RecorderEvent {
  static const _tag = 'fix';

  final TrackPoint point;

  /// Whether it was good enough to keep.
  final bool stored;

  /// The number of points stored in the recording so far, so the receiver can
  /// tell when it has missed some and must read the database.
  final int count;

  const FixReceived(this.point, {required this.stored, required this.count});

  factory FixReceived._fromWire(Map<Object?, Object?> e) => FixReceived(
        TrackPoint(
          t: (e['t'] as num).toInt(),
          lat: (e['lat'] as num).toDouble(),
          lon: (e['lon'] as num).toDouble(),
          alt: (e['alt'] as num).toDouble(),
          speed: (e['spd'] as num).toDouble(),
          accuracy: (e['acc'] as num).toDouble(),
          heading: (e['hdg'] as num).toDouble(),
          pressure: (e['prs'] as num?)?.toDouble() ?? -1,
        ),
        stored: e['stored'] == true,
        count: (e['n'] as num).toInt(),
      );

  @override
  Map<String, Object?> toWire() => {
        RecorderEvent._type: _tag,
        'n': count,
        't': point.t,
        'lat': point.lat,
        'lon': point.lon,
        'alt': point.alt,
        'spd': point.speed,
        'acc': point.accuracy,
        'hdg': point.heading,
        'prs': point.pressure,
        'stored': stored,
      };
}

/// A recording is running, new or continued.
final class RecordingStarted extends RecorderEvent {
  static const _tag = 'started';

  final int sessionId;

  const RecordingStarted(this.sessionId);

  @override
  Map<String, Object?> toWire() => {RecorderEvent._type: _tag, 'session': sessionId};
}

/// The recording has ended.
final class RecordingStopped extends RecorderEvent {
  static const _tag = 'stopped';

  const RecordingStopped();

  @override
  Map<String, Object?> toWire() => {RecorderEvent._type: _tag};
}

/// Trouble with GPS, storage or starting, in words for the user. The next
/// fix clears it.
final class RecorderProblem extends RecorderEvent {
  static const _tag = 'problem';

  final String message;

  const RecorderProblem(this.message);

  @override
  Map<String, Object?> toWire() => {RecorderEvent._type: _tag, 'msg': message};
}

/// How sharing the position with the friend group is going.
final class ShareStatus extends RecorderEvent {
  static const _tag = 'share';

  /// Positions not yet sent.
  final int pending;

  /// The group no longer has this member.
  final bool memberGone;
  final DateTime? sharedAt;

  const ShareStatus({required this.pending, required this.memberGone, required this.sharedAt});

  factory ShareStatus._fromWire(Map<Object?, Object?> e) {
    final at = (e['sharedAt'] as num?)?.toInt();
    return ShareStatus(
      pending: (e['pending'] as num?)?.toInt() ?? 0,
      memberGone: e['memberGone'] == true,
      sharedAt: at == null ? null : DateTime.fromMillisecondsSinceEpoch(at),
    );
  }

  @override
  Map<String, Object?> toWire() => {
        RecorderEvent._type: _tag,
        'pending': pending,
        'memberGone': memberGone,
        'sharedAt': sharedAt?.millisecondsSinceEpoch,
      };
}

/// What the UI asks of the recording service.
enum RecorderCommand {
  /// End the recording for good.
  stop('stop'),
  reloadSettings('reload');

  final String wire;

  const RecorderCommand(this.wire);

  static RecorderCommand? fromWire(Object? data) {
    for (final c in values) {
      if (c.wire == data) return c;
    }
    return null;
  }
}
