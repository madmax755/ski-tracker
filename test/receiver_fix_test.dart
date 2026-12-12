// The satellite receiver's fixes on their way to the recorder (Android).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/gnss_fix.dart';
import 'package:skitracker/services/recorder.dart';

void main() {
  group('a fix from the platform', () {
    test('carries everything the receiver reported', () {
      final f = GnssFix.fromPlatform({
        't': 1796900000123,
        'clockT': 1796899999718,
        'elapsedMs': 86400123,
        'lat': 45.3212345,
        'lon': 6.5398765,
        'provider': 'gps',
        'alt': 2412.337890625,
        'acc': 3.7899999618530273,
        'vAcc': 5.5,
        'speed': 12.25,
        'speedAcc': 0.4000000059604645,
        'bearing': 181.5,
        'bearingAcc': 2.5,
        'mslAlt': 2361.1,
        'mslAcc': 5.6,
        'sats': 23,
        'cn0Mean': 31,
        'cn0Max': 44,
      }, receivedAt: 1796900000200)!;
      expect([f.source, f.t, f.clockTime, f.receivedAt, f.elapsedMs, f.lat, f.lon, f.provider], //
          ['gps', 1796900000123, 1796899999718, 1796900000200, 86400123, 45.3212345, 6.5398765, 'gps']);
      expect([f.alt, f.accuracy, f.verticalAccuracy, f.speed, f.speedAccuracy, f.bearing, f.bearingAccuracy], //
          [2412.337890625, 3.7899999618530273, 5.5, 12.25, 0.4000000059604645, 181.5, 2.5]);
      expect([f.mslAlt, f.mslAccuracy, f.satellites, f.cn0Mean, f.cn0Max], [2361.1, 5.6, 23, 31, 44]);
    });

    test('what the receiver did not report is unknown, not 0', () {
      final f = GnssFix.fromPlatform({'t': 5, 'lat': 45.0, 'lon': 6.0, 'provider': 'gps', 'alt': double.nan}, receivedAt: 9)!;
      expect([
        f.alt, f.accuracy, f.verticalAccuracy, f.speed, f.speedAccuracy, f.bearing, f.bearingAccuracy, //
        f.mslAlt, f.mslAccuracy, f.satellites, f.cn0Mean, f.cn0Max, f.elapsedMs, f.clockTime,
      ], List<Object?>.filled(14, null));
      // A real zero stays a zero.
      final still = GnssFix.fromPlatform({'t': 5, 'lat': 45.0, 'lon': 6.0, 'speed': 0.0, 'alt': 0.0, 'sats': 0}, receivedAt: 9)!;
      expect([still.speed, still.alt, still.satellites, still.provider], [0.0, 0.0, 0, null]);
    });

    test('without a time or a position it is no fix', () {
      expect(GnssFix.fromPlatform({'lat': 45.0, 'lon': 6.0}, receivedAt: 1), isNull);
      expect(GnssFix.fromPlatform({'t': 5, 'lat': 45.0}, receivedAt: 1), isNull);
      expect(GnssFix.fromPlatform({'t': 5, 'lat': double.nan, 'lon': 6.0}, receivedAt: 1), isNull);
      expect(GnssFix.fromPlatform({'t': '5', 'lat': 45.0, 'lon': 6.0}, receivedAt: 1), isNull);
      expect(GnssFix.fromPlatform(const {}, receivedAt: 1), isNull);
    });
  });

  group('as the recorder takes it', () {
    test('its time is the phone clock\'s, and everything else is the receiver\'s', () {
      final f = RawFix.ofReceiver(const GnssFix(
        source: GnssSource.gps,
        t: 1796900000123,
        clockTime: 1796899999718,
        receivedAt: 1796900000200,
        lat: 45.3212345,
        lon: 6.5398765,
        alt: 2412.337890625,
        accuracy: 3.79,
        speed: 12.25,
        bearing: 181.5,
      ));
      expect([f.t, f.lat, f.lon, f.alt, f.speed, f.heading, f.accuracy],
          [1796899999718, 45.3212345, 6.5398765, 2412.337890625, 12.25, 181.5, 3.79]);
    });

    test('without the phone clock\'s time (an older plugin) the satellites\' time is used', () {
      const f = GnssFix(source: GnssSource.gps, t: 1796900000123, receivedAt: 1796900000200, lat: 45.3, lon: 6.5, alt: 2400);
      expect(RawFix.ofReceiver(f).t, 1796900000123);
    });

    test('what the receiver did not report is not a number, never 0', () {
      final f = RawFix.ofReceiver(const GnssFix(source: GnssSource.gps, t: 5, receivedAt: 9, lat: 45.3, lon: 6.5));
      expect(f.alt, isNaN);
      expect(f.speed, isNaN);
      expect(f.heading, isNaN);
      expect(f.accuracy, -1);
    });
  });

  group('fixes passed on after moving', () {
    // 0.00001° of latitude is 1.11 m.
    RawFix at(int i, double metresNorth) =>
        RawFix(t: 1000 * i, lat: 45.3 + metresNorth / 111195, lon: 6.5, alt: 2400, speed: 0, heading: 0, accuracy: 4);

    test('standing still gives one fix, and moving one every 5 m', () async {
      final got = await afterMoving(
        Stream.fromIterable([
          at(0, 0), at(1, 0.4), at(2, 1.2), at(3, 0.3), // standing, the position wandering
          at(4, 3), at(5, 6), // off: 6 m from the first
          at(6, 9), at(7, 10.9), at(8, 11.1), // 5.1 m from the one passed on at second 5
          at(9, 31), // fast: every fix is far enough
          at(10, 51),
        ]),
        5,
      ).toList();
      expect(got.map((f) => f.t ~/ 1000), [0, 5, 8, 9, 10]);
    });

    test('it is measured from the fix passed on last, so creeping away is seen', () async {
      // A metre a second: never 5 m between two fixes in a row.
      final got = await afterMoving(Stream.fromIterable([for (int i = 0; i <= 20; i++) at(i, i * 1.01)]), 5).toList();
      expect(got.map((f) => f.t ~/ 1000), [0, 5, 10, 15, 20]);
    });

    test('an error of the source comes through, and so does its end', () async {
      final c = StreamController<RawFix>();
      final events = <String>[];
      afterMoving(c.stream, 5).listen((f) => events.add('fix'), onError: (Object e) => events.add('$e'), onDone: () => events.add('done'));
      c
        ..add(at(0, 0))
        ..addError('LOCATION_OFF')
        ..add(at(1, 50));
      await c.close();
      expect(events, ['fix', 'LOCATION_OFF', 'fix', 'done']);
    });

    test('each listening starts afresh', () async {
      Stream<RawFix> once() => afterMoving(Stream.fromIterable([at(0, 0), at(1, 1)]), 5);
      expect(await once().length, 1);
      expect(await once().length, 1);
    });
  });

  test('what the recorder says when the receiver cannot be listened to', () {
    String plugin(String code, String message) => 'PlatformException($code, $message, null, null)';
    expect(gpsProblemText(plugin('LOCATION_OFF', 'Location is switched off')), 'No GPS: location is switched off');
    expect(gpsProblemText(plugin('PERMISSION_DENIED', 'Fine location is not granted')), 'No GPS: location permission was removed');
    expect(gpsProblemText(plugin('NO_GPS_PROVIDER', 'This device has no GPS provider')), 'No GPS: this phone has no GPS receiver');
    expect(gpsProblemText(plugin('FAILED', 'java.lang.IllegalStateException')), startsWith('GPS problem: PlatformException(FAILED'));
    // iOS, through geolocator.
    expect(gpsProblemText('LocationServiceDisabledException'), 'No GPS: location is switched off');
    expect(gpsProblemText('PermissionDeniedException: denied'), 'No GPS: location permission was removed');
  });
}
