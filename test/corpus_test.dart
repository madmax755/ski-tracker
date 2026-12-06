// Runs the classifier over every real recording in test/corpus and checks it
// against the ground truth written next to it. See test/corpus/README.md.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/gpx_import.dart';
import 'package:skitracker/core/lift_oracle.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_report.dart';

void main() {
  final dir = Directory('test/corpus');
  final files = dir.existsSync()
      ? (dir.listSync().whereType<File>().where((f) => f.path.toLowerCase().endsWith('.gpx')).toList()
        ..sort((a, b) => a.path.compareTo(b.path)))
      : <File>[];

  test('corpus: ${files.length} recording(s)', () {
    // Always present, so an empty corpus is a pass rather than "no tests".
    if (files.isEmpty) printOnFailure('test/corpus has no .gpx files yet');
  });

  for (final file in files) {
    final name = file.uri.pathSegments.last;
    final base = file.path.substring(0, file.path.length - 4);
    test('corpus: $name', () {
      final gpx = parseGpxBytes(file.readAsBytesSync());
      final expectFile = File('$base.expect.json');
      final mapFile = File('$base.map.json');
      final expected =
          expectFile.existsSync() ? TrackExpectations.fromJson(jsonDecode(expectFile.readAsStringSync())) : null;
      final List<MapWay>? map = mapFile.existsSync() ? readMapWays(mapFile.readAsStringSync()) : null;
      final report = TrackReport.of(
        gpx,
        map: map,
        utcOffset: gpx.utcOffset ?? expected?.utcOffset ?? Duration.zero,
      );
      // ignore: avoid_print
      print(report.format(title: name));
      expect(gpx.truncated, isFalse, reason: '$name is cut off');
      expect(report.stats.isEmpty, isFalse, reason: '$name has no usable fixes');
      if (expected == null) {
        // ignore: avoid_print
        print('(no ${expectFile.uri.pathSegments.last}: nothing checked)\n');
        return;
      }
      final problems = expected.check(report);
      if (problems.isEmpty) {
        // ignore: avoid_print
        print('expectations: all met${expected.pending ? ' (remove "pending")' : ''}\n');
      } else {
        // ignore: avoid_print
        print('expectations NOT met${expected.pending ? ' (pending, not failing)' : ''}:\n'
            '${problems.map((p) => '  $p').join('\n')}\n');
      }
      if (!expected.pending) expect(problems, isEmpty, reason: name);
    });
  }
}
