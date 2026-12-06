// Classify a GPX file and print what the app would make of it.
//
//   dart run tool/analyze_gpx.dart <file.gpx>... [options]
//
// See `--help`. Pure Dart: runs without a device or the Flutter engine.
import 'dart:convert';
import 'dart:io';

import 'package:skitracker/core/gpx_import.dart';
import 'package:skitracker/core/lift_oracle.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_report.dart';

const _usage = '''
Usage: dart run tool/analyze_gpx.dart <file.gpx>... [options]

Prints one row per detected segment (lift / run / idle) and the day totals.

  --json               Machine-readable output instead of the table.
  --utc-offset +01:00  Show local times (default: the offset written in the
                       file, else the one in the expect file, else UTC).
  --map <file>         Lift and piste lines (Overpass JSON): lifts are found
                       with the help of the lift lines, segments are named and
                       the lifts are checked against the lines.
                       <file>.map.json next to the GPX is used automatically.
  --no-lift-lines      Classify as on a day without a map; the map then only
                       names and checks.
  --fetch-map          Download that map data from Overpass for the area of
                       the track and save it as <file>.map.json.
  --expect <file>      Ground truth to check (format: test/corpus/README.md).
                       <file>.expect.json next to the GPX is used automatically.

Exit code: 0 fine, 1 expectations not met, 2 cannot read a file.''';

String _sibling(String gpxPath, String suffix) {
  final base = gpxPath.toLowerCase().endsWith('.gpx') ? gpxPath.substring(0, gpxPath.length - 4) : gpxPath;
  return '$base$suffix';
}

Future<String> _fetchMap(GpxImport gpx) async {
  final pts = allPoints(gpx);
  if (pts.isEmpty) throw const FormatException('no fixes to take the area from');
  double s = 90, w = 180, n = -90, e = -180;
  for (final p in pts) {
    if (p.lat < s) s = p.lat;
    if (p.lat > n) n = p.lat;
    if (p.lon < w) w = p.lon;
    if (p.lon > e) e = p.lon;
  }
  if (n - s > 1 || e - w > 1.5) throw const FormatException('track covers too large an area to fetch map data for');
  const pad = 0.005;
  final query = overpassQuery(south: s - pad, west: w - pad, north: n + pad, east: e + pad);
  final client = HttpClient()
    ..findProxy = HttpClient.findProxyFromEnvironment
    ..userAgent = 'gpx-analyzer/1.0';
  try {
    final req = await client.postUrl(Uri.parse('https://overpass-api.de/api/interpreter'));
    req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
    req.write('data=${Uri.encodeQueryComponent(query)}');
    final res = await req.close().timeout(const Duration(seconds: 120));
    final body = await utf8.decodeStream(res);
    if (res.statusCode != 200) throw HttpException('Overpass answered ${res.statusCode}');
    readMapWays(body); // make sure it is usable before saving it
    return body;
  } finally {
    client.close(force: true);
  }
}

Future<void> main(List<String> args) async {
  final files = <String>[];
  bool json = false, fetch = false, liftLines = true;
  String? mapPath, expectPath;
  Duration? offset;
  for (int i = 0; i < args.length; i++) {
    final a = args[i];
    String value() {
      if (i + 1 >= args.length) {
        stderr.writeln('$a needs a value\n\n$_usage');
        exit(2);
      }
      return args[++i];
    }

    switch (a) {
      case '-h' || '--help':
        stdout.writeln(_usage);
        return;
      case '--json':
        json = true;
      case '--fetch-map':
        fetch = true;
      case '--no-lift-lines':
        liftLines = false;
      case '--map':
        mapPath = value();
      case '--expect':
        expectPath = value();
      case '--utc-offset':
        final v = value();
        offset = parseUtcOffset(v);
        if (offset == null) {
          stderr.writeln('--utc-offset must look like +01:00, got "$v"');
          exit(2);
        }
      default:
        if (a.startsWith('--')) {
          stderr.writeln('Unknown option $a\n\n$_usage');
          exit(2);
        }
        files.add(a);
    }
  }
  if (files.isEmpty) {
    stderr.writeln(_usage);
    exit(2);
  }
  if (files.length > 1 && (mapPath != null || expectPath != null)) {
    stderr.writeln('--map and --expect apply to a single file');
    exit(2);
  }

  int status = 0;
  final out = <Object>[];
  for (final path in files) {
    final GpxImport gpx;
    List<MapWay>? map;
    TrackExpectations? expect;
    try {
      gpx = parseGpxBytes(File(path).readAsBytesSync());
      final mapFile = File(mapPath ?? _sibling(path, '.map.json'));
      if (fetch && !mapFile.existsSync()) {
        stderr.writeln('Fetching lift and piste lines from Overpass...');
        try {
          mapFile.writeAsStringSync(await _fetchMap(gpx));
          stderr.writeln('Saved ${mapFile.path}');
        } on Exception catch (e) {
          // The track is still worth seeing without names and the lift check.
          stderr.writeln('No map data: $e');
        }
      }
      if (mapPath != null || mapFile.existsSync()) map = readMapWays(mapFile.readAsStringSync());
      final expectFile = File(expectPath ?? _sibling(path, '.expect.json'));
      if (expectPath != null || expectFile.existsSync()) {
        expect = TrackExpectations.fromJson(jsonDecode(expectFile.readAsStringSync()));
      }
    } on Exception catch (e) {
      stderr.writeln('$path: $e');
      status = 2;
      continue;
    }
    final report = TrackReport.of(
      gpx,
      map: map,
      liftLines: liftLines,
      utcOffset: offset ?? gpx.utcOffset ?? expect?.utcOffset ?? Duration.zero,
    );
    final problems = expect?.check(report);
    if (json) {
      out.add({
        'file': path,
        ...report.toJson(),
        'expectationProblems': ?problems,
      });
    } else {
      stdout.write(report.format(title: path.split(Platform.pathSeparator).last));
      if (problems != null) {
        stdout.writeln();
        stdout.writeln(problems.isEmpty
            ? 'expectations: all met'
            : 'expectations NOT met${expect!.pending ? ' (marked pending)' : ''}:\n${problems.map((p) => '  $p').join('\n')}');
      }
      if (files.length > 1) stdout.writeln();
    }
    if (problems != null && problems.isNotEmpty && !expect!.pending && status == 0) status = 1;
  }
  if (json) stdout.writeln(const JsonEncoder.withIndent('  ').convert(files.length == 1 && out.length == 1 ? out.single : out));
  await stdout.flush();
  exit(status);
}
