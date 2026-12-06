// ignore_for_file: avoid_print
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/tile_math.dart';
import 'package:skitracker/ui/map/geometry.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/piste_layer.dart';
import 'package:skitracker/ui/map/piste_scene.dart';
import 'package:skitracker/ui/map/track_layer.dart';

import 'support/piste_fixture.dart';
import 'support/synthetic_day.dart';

/// What the map layers cost per frame, measured where it can be measured in a
/// test: building the paths and handing them to the canvas (not the GPU's
/// share). The numbers are printed; the limits are loose enough for a busy
/// build machine and tight enough to catch a layer that stopped culling.
const _screen = ui.Size(412, 892);
const _lat = 45.3215, _lon = 6.5375; // Les Menuires

ui.Offset _origin(double zoom, [double dx = 0, double dy = 0]) {
  final scale = worldScale(zoom);
  return ui.Offset(mercatorX(_lon) * scale - _screen.width / 2 + dx, mercatorY(_lat) * scale - _screen.height / 2 + dy);
}

/// Median and worst time in microseconds of [frames] runs of [frame].
({int median, int worst}) _time(int frames, void Function(int i) frame) {
  final times = <int>[];
  for (int i = 0; i < frames; i++) {
    final sw = Stopwatch()..start();
    frame(i);
    times.add(sw.elapsedMicroseconds);
  }
  times.sort();
  return (median: times[times.length ~/ 2], worst: times.last);
}

String _ms(int micros) => '${(micros / 1000).toStringAsFixed(2)} ms';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pistes and lifts: one resort and five, panned at every zoom', () {
    for (final copies in [1, 5]) {
      final ways = manyResorts(copies);
      final points = ways.fold<int>(0, (n, w) => n + w.pointCount);
      final build = Stopwatch()..start();
      final scene = PisteScene(ways);
      build.stop();
      print('pistes: ${ways.length} ways, $points points: scene built in ${_ms(build.elapsedMicroseconds)}');
      expect(build.elapsedMilliseconds, lessThan(1500));

      for (final zoom in [11.0, 12.5, 14.0, 15.5, 17.0]) {
        // Labels are placed once per zoom level, on the first frame there.
        final first = Stopwatch()..start();
        final labels = scene.labels(zoom.floor(), (t, lift) => measureLabel(t, lift: lift));
        first.stop();

        int drawnWays = 0, drawnPoints = 0, drawnLabels = 0;
        final t = _time(40, (i) {
          // A pan: every frame the view has moved a few pixels.
          final origin = _origin(zoom, i * 7.0, i * 3.0);
          final recorder = ui.PictureRecorder();
          final canvas = ui.Canvas(recorder);
          final lines = PistePainter(scene, MapPalette.night, zoom, origin, _screen, 0)..paint(canvas, _screen);
          final names = PisteLabelPainter(scene, MapPalette.night, zoom, origin, _screen)..paint(canvas, _screen);
          recorder.endRecording().dispose();
          // The busiest frame of the pan is the one reported.
          if (lines.drawnPoints > drawnPoints) {
            drawnWays = lines.drawnWays;
            drawnPoints = lines.drawnPoints;
          }
          if (names.drawn > drawnLabels) drawnLabels = names.drawn;
        });
        print('  zoom $zoom: $drawnWays ways, $drawnPoints points, $drawnLabels of ${labels.length} names drawn; '
            'frame ${_ms(t.median)} median, ${_ms(t.worst)} worst; names placed in ${_ms(first.elapsedMicroseconds)}');
        // Only what is on screen is drawn, however much is loaded.
        expect(drawnPoints, lessThan(points ~/ 4));
        // From resort zoom on, the other four resorts cost nothing.
        if (zoom >= 14) expect(drawnWays, lessThan(ways.length ~/ (copies * 2)));
        expect(t.median, lessThan(16000), reason: 'a frame of piste drawing at zoom $zoom');
        expect(first.elapsedMilliseconds, lessThan(1500));
      }
    }
  });

  test('my track: a 25 000 point day, panned at every zoom', () {
    // Four long recordings in one day: more than anyone skis.
    final analyses = <TrackAnalysis>[];
    for (int seed = 1; analyses.fold<int>(0, (n, a) => n + a.points.length) < 25000; seed++) {
      analyses.add(const MotionClassifier().analyze(SyntheticDayGenerator.fullDay(seed: seed).points));
    }
    final points = analyses.fold<int>(0, (n, a) => n + a.points.length);
    final segments = analyses.fold<int>(0, (n, a) => n + a.segments.length);
    expect(points, greaterThanOrEqualTo(25000));

    // The first frame projects every point once; later frames reuse that.
    final first = Stopwatch()..start();
    final warm = ui.PictureRecorder();
    TrackPainter(analyses, MapPalette.night, 13, _origin(13), _screen).paint(ui.Canvas(warm), _screen);
    warm.endRecording().dispose();
    first.stop();
    print('track: $points points in $segments segments: first frame ${_ms(first.elapsedMicroseconds)}');
    expect(first.elapsedMilliseconds, lessThan(1000));

    final current = currentSegment(analyses);
    for (final zoom in [11.0, 12.5, 14.0, 15.5, 17.0]) {
      int drawn = 0;
      final t = _time(40, (i) {
        final recorder = ui.PictureRecorder();
        final painter = TrackPainter(analyses, MapPalette.night, zoom, _origin(zoom, i * 7.0, i * 3.0), _screen,
            current: current)
          ..paint(ui.Canvas(recorder), _screen);
        recorder.endRecording().dispose();
        if (painter.drawnPoints > drawn) drawn = painter.drawnPoints;
      });
      print('  zoom $zoom: $drawn points drawn; frame ${_ms(t.median)} median, ${_ms(t.worst)} worst');
      // Zoomed out the day is a few thousand points; zoomed right in most of
      // it is off screen. In between (the whole day filling the screen) GPS
      // jitter is visible and most fixes are drawn.
      if (zoom <= 14 || zoom >= 17) expect(drawn, lessThan(points ~/ 2), reason: 'zoom $zoom');
      expect(t.median, lessThan(16000), reason: 'a frame of track drawing at zoom $zoom');
    }

    // A tap is answered from the same simplified shapes.
    final tap = _time(200, (i) => hitTestTrack(analyses, 14, _origin(14), ui.Offset(20.0 + i, 40.0 + 3 * i)));
    print('  tap hit test: ${_ms(tap.median)} median');
    expect(tap.median, lessThan(4000));
  });
}
