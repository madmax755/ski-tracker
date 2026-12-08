import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/day_profile.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/strava_file.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/strava.dart';
import 'package:skitracker/ui/day/strava_sheet.dart';
import 'package:skitracker/ui/settings/strava_row.dart';

import 'support/settings_app.dart';
import 'support/synthetic_day.dart';

const _server = 'https://ski.example.org';
const _day = 20260115;

/// A fake friends server and Strava in one: records every request and
/// answers from what the test set.
class FakeStrava {
  final requests = <http.Request>[];
  bool configured = true;
  int claimStatus = 200;
  Map<String, Object?> claimBody = {
    'access_token': 'acc-1',
    'refresh_token': 'ref-1',
    'expires_at': 4102444800, // 2100
    'scope': 'read,activity:write',
    'athlete': {'id': 77, 'firstname': 'Max', 'lastname': 'K'},
  };
  int refreshStatus = 200;
  List<int> uploadStatuses = [201];
  Map<String, Object?> uploadAnswer = {'id': 900, 'id_str': '900', 'status': 'Your activity is still being processed.', 'error': null, 'activity_id': null};
  List<Map<String, Object?>> polls = [
    {'id': 900, 'status': 'Your activity is ready.', 'error': null, 'activity_id': 123456789},
  ];

  late final client = MockClient((r) async {
    requests.add(r);
    final path = r.url.path;
    http.Response json(int status, Object? body) =>
        http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});
    if (r.url.host == 'ski.example.org') {
      if (!configured) return json(404, {'error': 'not_found'});
      switch (path) {
        case '/strava/config':
          return json(200, {'clientId': '4242', 'scope': 'activity:write'});
        case '/strava/begin':
          return json(200, {'clientId': '4242', 'state': 'st', 'key': 'ky'});
        case '/strava/claim':
          return json(claimStatus, claimStatus == 200 ? claimBody : {'error': claimStatus == 403 ? 'denied' : 'x'});
        case '/strava/refresh':
          return json(refreshStatus,
              refreshStatus == 200 ? {'access_token': 'acc-2', 'refresh_token': 'ref-2', 'expires_at': 4102444800} : {'error': 'strava_refused'});
        case '/strava/revoke':
          return json(200, {'ok': true});
      }
    }
    if (r.url.host == 'www.strava.com' && path == '/api/v3/uploads') {
      final status = uploadStatuses.length > 1 ? uploadStatuses.removeAt(0) : uploadStatuses.first;
      return json(status, status == 201 ? uploadAnswer : {'message': 'Authorization Error'});
    }
    if (r.url.host == 'www.strava.com' && path == '/api/v3/uploads/900') {
      return json(200, polls.length > 1 ? polls.removeAt(0) : polls.first);
    }
    return json(404, {'error': 'not_found'});
  });

  Iterable<http.Request> to(String path) => requests.where((r) => r.url.path == path);
}

/// The parts of a multipart body: field name to text, or to bytes for the file.
Map<String, List<int>> _multipart(http.Request r) {
  final boundary = RegExp(r'boundary=(.+)$').firstMatch(r.headers['content-type']!)!.group(1)!;
  final body = r.bodyBytes;
  final sep = utf8.encode('--$boundary');
  final out = <String, List<int>>{};
  int indexOf(List<int> what, int from) {
    for (int i = from; i <= body.length - what.length; i++) {
      bool ok = true;
      for (int j = 0; j < what.length && ok; j++) {
        ok = body[i + j] == what[j];
      }
      if (ok) return i;
    }
    return -1;
  }

  int at = indexOf(sep, 0);
  while (at >= 0) {
    final start = at + sep.length + 2;
    final next = indexOf(sep, start);
    if (next < 0) break;
    final part = body.sublist(start, next - 2);
    final headEnd = indexOf(utf8.encode('\r\n\r\n'), start) - start;
    final head = latin1.decode(part.sublist(0, headEnd));
    final name = RegExp(r'name="([^"]+)"').firstMatch(head)!.group(1)!;
    out[name] = part.sublist(headEnd + 4);
    at = next;
  }
  return out;
}

Future<AppSettings> _settings([Map<String, Object> prefs = const {}]) async {
  SharedPreferences.setMockInitialValues({'serverUrl': _server, ...prefs});
  final s = AppSettings();
  await s.load();
  return s;
}

String _stored({int expiresAt = 4102444800, String scope = 'activity:write'}) => jsonEncode({
      'access_token': 'acc-1',
      'refresh_token': 'ref-1',
      'expires_at': expiresAt,
      'athlete': {'id': 77, 'firstname': 'Max K'},
      'scope': scope,
    });

void main() {
  group('connecting', () {
    test('a server without Strava: unavailable, and nothing else is asked', () async {
      final fake = FakeStrava()..configured = false;
      final s = StravaService(await _settings(), api: StravaApi(client: fake.client), launch: (_) async => true);
      expect(s.link, StravaLink.checking);
      await s.check();
      expect(s.link, StravaLink.unavailable);
      await s.check();
      expect(fake.requests, hasLength(1), reason: 'asked once per server address');
      final offline = StravaService(await _settings(), api: StravaApi(client: fake.client), launch: (_) async => true, online: false);
      await offline.check();
      expect(offline.link, StravaLink.unavailable);
      expect(fake.requests, hasLength(1));
    });

    test('connect opens Strava\'s page, then the account arrives once allowed', () async {
      final fake = FakeStrava()..claimStatus = 202;
      final settings = await _settings();
      final opened = <Uri>[];
      final s = StravaService(settings, api: StravaApi(client: fake.client), launch: (u) async {
        opened.add(u);
        return true;
      });
      await s.check();
      expect(s.link, StravaLink.disconnected);
      await s.connect();
      expect(s.link, StravaLink.connecting);
      final url = opened.single;
      expect(url.host, 'www.strava.com');
      expect(url.path, '/oauth/mobile/authorize');
      expect(url.queryParameters, {
        'client_id': '4242',
        'redirect_uri': '$_server/strava/callback',
        'response_type': 'code',
        'approval_prompt': 'auto',
        'scope': 'activity:write',
        'state': 'st',
      });
      await s.resume();
      expect(s.link, StravaLink.connecting, reason: 'not answered on Strava yet');
      fake.claimStatus = 200;
      await s.resume();
      expect(s.link, StravaLink.connected);
      expect(s.account!.athleteName, 'Max K');
      expect(s.account!.accessToken, 'acc-1');
      expect(jsonDecode(fake.to('/strava/claim').last.body), {'state': 'st', 'key': 'ky'});
      // Kept with the settings, so a restart keeps the connection.
      final again = AppSettings();
      await again.load();
      expect(StravaService(again, launch: (_) async => true).link, StravaLink.connected);
      s.dispose();
    });

    test('refused on Strava, or allowed without uploads: not connected, and said why', () async {
      final fake = FakeStrava()..claimStatus = 403;
      final s = StravaService(await _settings(), api: StravaApi(client: fake.client), launch: (_) async => true);
      await s.check();
      await s.connect();
      await s.resume();
      expect(s.link, StravaLink.disconnected);
      expect(s.problem, contains('not given access'));

      fake
        ..claimStatus = 200
        ..claimBody = {...fake.claimBody, 'scope': 'read'};
      await s.connect();
      await s.resume();
      expect(s.link, StravaLink.disconnected);
      expect(s.problem, contains('Upload your activities'));
      await Future<void>.delayed(Duration.zero);
      expect(fake.to('/strava/revoke'), hasLength(1), reason: 'the useless access is handed back');
      s.dispose();
    });

    test('the browser cannot be opened: nothing pending', () async {
      final fake = FakeStrava();
      final s = StravaService(await _settings(), api: StravaApi(client: fake.client), launch: (_) async => false);
      await s.check();
      await s.connect();
      expect(s.link, StravaLink.disconnected);
      expect(s.problem, contains('Could not open'));
    });

    test('disconnect forgets the account and asks Strava to forget the app', () async {
      final fake = FakeStrava();
      final settings = await _settings({'strava.account': _stored()});
      final s = StravaService(settings, api: StravaApi(client: fake.client), launch: (_) async => true);
      expect(s.link, StravaLink.connected);
      await s.disconnect();
      expect(settings.stravaAccount, isNull);
      expect(jsonDecode(fake.to('/strava/revoke').single.body), {'token': 'ref-1'});
    });
  });

  group('uploading', () {
    Future<(StravaService, AppSettings)> connected(FakeStrava fake, {int expiresAt = 4102444800}) async {
      final settings = await _settings({'strava.account': _stored(expiresAt: expiresAt)});
      return (
        StravaService(settings, api: StravaApi(client: fake.client), launch: (_) async => true, now: () => DateTime.utc(2026, 1, 15, 18)),
        settings
      );
    }

    Future<int> send(StravaService s, {List<(StravaStage, double)>? stages}) => s.upload(
          day: _day,
          gpx: '<gpx>the day</gpx>',
          fileName: 'ski-2026-01-15-strava.gpx',
          name: 'Les Menuires · 12 runs · 6,480 m',
          description: '12 runs',
          sportType: 'AlpineSki',
          externalId: 'fall-line-20260115-1',
          pollEvery: Duration.zero,
          onStage: stages == null ? null : (st, v) => stages.add((st, v)),
        );

    test('one multipart POST to Strava, gzipped GPX, then the activity', () async {
      final fake = FakeStrava()
        ..polls = [
          {'id': 900, 'status': 'Your activity is still being processed.', 'error': null, 'activity_id': null},
          {'id': 900, 'status': 'Your activity is ready.', 'error': null, 'activity_id': 123456789},
        ];
      final (s, settings) = await connected(fake);
      final stages = <(StravaStage, double)>[];
      expect(await send(s, stages: stages), 123456789);
      final up = fake.to('/api/v3/uploads').single;
      expect(up.method, 'POST');
      expect(up.url.toString(), 'https://www.strava.com/api/v3/uploads');
      expect(up.headers['authorization'], 'Bearer acc-1');
      final parts = _multipart(up);
      String field(String n) => utf8.decode(parts[n]!);
      expect(field('data_type'), 'gpx.gz');
      expect(field('sport_type'), 'AlpineSki');
      expect(field('external_id'), 'fall-line-20260115-1');
      expect(field('name'), 'Les Menuires · 12 runs · 6,480 m');
      expect(field('description'), '12 runs');
      expect(utf8.decode(gzip.decode(parts['file']!)), '<gpx>the day</gpx>');
      expect(fake.to('/api/v3/uploads/900'), hasLength(2));
      expect(fake.requests.where((r) => r.url.host == 'ski.example.org'), isEmpty, reason: 'the token was still good');
      expect(settings.stravaSent, {_day: 123456789});
      expect(stages.first, (StravaStage.sending, 0.0));
      expect(stages.where((e) => e.$1 == StravaStage.sending).last.$2, 1.0);
      expect(stages.map((e) => e.$1), contains(StravaStage.processing));
    });

    test('an access token about to run out is renewed through the server first', () async {
      final fake = FakeStrava();
      final (s, settings) = await connected(fake, expiresAt: DateTime.utc(2026, 1, 15, 18, 5).millisecondsSinceEpoch ~/ 1000);
      await send(s);
      expect(jsonDecode(fake.to('/strava/refresh').single.body), {'refresh_token': 'ref-1'});
      expect(fake.to('/api/v3/uploads').single.headers['authorization'], 'Bearer acc-2');
      expect(s.account!.refreshToken, 'ref-2', reason: 'the old refresh token stops working');
      expect(s.account!.athleteName, 'Max K', reason: 'a refresh does not name the athlete');
      expect(settings.stravaAccount, contains('acc-2'));
    });

    test('a token Strava turns down is renewed once and the upload tried again', () async {
      final fake = FakeStrava()..uploadStatuses = [401, 201];
      final (s, _) = await connected(fake);
      expect(await send(s), 123456789);
      expect(fake.to('/api/v3/uploads'), hasLength(2));
      expect(fake.to('/api/v3/uploads').last.headers['authorization'], 'Bearer acc-2');
    });

    test('a day Strava has already: its activity, not an error', () async {
      final fake = FakeStrava()
        ..polls = [
          {'id': 900, 'status': 'There was an error processing your activity.', 'error': 'fall-line-20260115-1.gpx.gz duplicate of <a href=\'/activities/555444333\'>Les Menuires</a>', 'activity_id': null},
        ];
      final (s, settings) = await connected(fake);
      expect(await send(s), 555444333);
      expect(settings.stravaSent[_day], 555444333);
    });

    test('a file Strava cannot read: its reason, nothing remembered', () async {
      final fake = FakeStrava()
        ..polls = [
          {'id': 900, 'status': 'There was an error processing your activity.', 'error': 'Time information is missing', 'activity_id': null},
        ];
      final (s, settings) = await connected(fake);
      await expectLater(send(s), throwsA(isA<StravaException>().having((e) => e.message, 'message', contains('Time information is missing'))));
      expect(settings.stravaSent, isEmpty);
    });

    test('rate limit, and a connection Strava no longer accepts', () async {
      final busy = FakeStrava()..uploadStatuses = [429];
      final (s1, _) = await connected(busy);
      await expectLater(send(s1), throwsA(isA<StravaException>().having((e) => e.message, 'message', contains('quarter of an hour'))));
      expect(s1.link, StravaLink.connected, reason: 'busy is not broken');

      final gone = FakeStrava()
        ..uploadStatuses = [401]
        ..refreshStatus = 401;
      final (s2, settings) = await connected(gone);
      await expectLater(send(s2), throwsA(isA<StravaException>().having((e) => e.reconnect, 'reconnect', isTrue)));
      expect(settings.stravaAccount, isNull);
    });

    test('nothing goes without an account', () async {
      final fake = FakeStrava();
      final s = StravaService(await _settings(), api: StravaApi(client: fake.client), launch: (_) async => true);
      await expectLater(send(s), throwsA(isA<StravaException>()));
      expect(fake.requests, isEmpty);
    });
  });

  group('settings', () {
    Future<FakeStrava> open(WidgetTester tester, {bool configured = true, String? account, List<Uri>? opened}) async {
      final fake = FakeStrava()..configured = configured;
      usePhoneSize(tester);
      await makeTestApp(tester,
          prefs: {'serverUrl': _server, 'strava.account': ?account},
          strava: (settings) => StravaService(settings, api: StravaApi(client: fake.client), launch: (u) async {
                opened?.add(u);
                return true;
              }));
      await pumpScreen(tester, const SingleChildScrollView(child: StravaSettings()), inScaffold: true);
      return fake;
    }

    testWidgets('not set up on the server: says so, and that the file still works', (tester) async {
      await open(tester, configured: false);
      expect(find.text('STRAVA'), findsOneWidget);
      expect(find.textContaining('not set up on this app\'s server'), findsOneWidget);
      expect(find.text('Connect with Strava'), findsNothing);
      expect(find.textContaining('Compatible with Strava'), findsOneWidget);
    });

    testWidgets('set up: Connect with Strava opens Strava\'s page', (tester) async {
      final opened = <Uri>[];
      await open(tester, opened: opened);
      expect(find.textContaining('one tap each time'), findsOneWidget);
      await tester.tap(find.text('Connect with Strava'));
      await settle(tester);
      expect(opened.single.path, '/oauth/mobile/authorize');
      expect(find.textContaining('Waiting for Strava'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(find.text('Connect with Strava'), findsOneWidget);
    });

    testWidgets('connected: by name, and Disconnect after asking', (tester) async {
      final fake = await open(tester, account: _stored());
      expect(find.textContaining('Connected as Max K'), findsOneWidget);
      await tester.tap(find.text('Disconnect'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Disconnect'));
      await settle(tester);
      expect(find.text('Connect with Strava'), findsOneWidget);
      expect(fake.to('/strava/revoke'), hasLength(1));
    });
  });

  group('send sheet', () {
    final g = SyntheticDayGenerator(seed: 9, start: DateTime.utc(2026, 1, 15, 9))
      ..idle(60)
      ..lift(gainM: 300, speed: 4, vertRate: 2)
      ..idle(30)
      ..ski(dropM: 300, speed: 11)
      ..idle(60);
    final analysis = const MotionClassifier().analyze(g.build().points);

    Future<FakeStrava> open(WidgetTester tester, {bool configured = true, String? account}) async {
      final fake = FakeStrava()..configured = configured;
      usePhoneSize(tester);
      await makeTestApp(tester,
          prefs: {'serverUrl': _server, 'strava.account': ?account},
          strava: (settings) => StravaService(settings, api: StravaApi(client: fake.client), launch: (_) async => true));
      await pumpScreen(
          tester,
          SingleChildScrollView(
            child: StravaSheet(
                day: _day,
                sessions: [analysis],
                stats: analysis.stats,
                profile: DayProfile.of([analysis]),
                place: 'Les Menuires'),
          ),
          inScaffold: true);
      return fake;
    }

    testWidgets('without a connection: the file, and honest steps for strava.com', (tester) async {
      await open(tester, configured: false);
      expect(find.text(stravaActivityName(analysis.stats, place: 'Les Menuires')), findsOneWidget);
      expect(find.text('Upload to Strava'), findsNothing);
      expect(find.textContaining('phone app does not open files'), findsOneWidget);
      expect(find.textContaining('strava.com/upload/select'), findsOneWidget);
      expect(find.text('Save the file'), findsOneWidget);
      expect(find.text('Share the file'), findsOneWidget);
      expect(find.textContaining('Strava leaves lift time out'), findsOneWidget);
      expect(find.textContaining('Strava\'s own map'), findsOneWidget, reason: 'no pressure in this recording');
    });

    testWidgets('snowboard: the name and the sport follow, and the choice is kept', (tester) async {
      await open(tester, configured: false);
      await tester.tap(find.text('Snowboard'));
      await settle(tester);
      expect(find.text(stravaActivityName(analysis.stats, place: 'Les Menuires', sport: StravaSport.snowboard)), findsOneWidget);
      expect(find.textContaining('the sport says Snowboard'), findsOneWidget);
    });

    testWidgets('connected: one tap uploads, then View on Strava', (tester) async {
      final fake = await open(tester, account: _stored());
      expect(find.text('Connect with Strava'), findsNothing);
      await tester.tap(find.text('Upload to Strava'));
      // Sending, then a poll every two seconds of the test's clock.
      for (int i = 0; i < 20 && find.text('View on Strava').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('On Strava now.'), findsOneWidget);
      expect(find.text('View on Strava'), findsOneWidget);
      expect(find.text('Upload again'), findsOneWidget);
      final parts = _multipart(fake.to('/api/v3/uploads').single);
      expect(utf8.decode(parts['sport_type']!), 'AlpineSki');
      expect(utf8.decode(parts['name']!), stravaActivityName(analysis.stats, place: 'Les Menuires'));
      final gpx = utf8.decode(gzip.decode(parts['file']!));
      expect(gpx, contains('<trkseg>'));
      expect('<trkpt'.allMatches(gpx).length, analysis.points.length);
      expect(utf8.decode(parts['external_id']!), stravaExternalId(_day, analysis.points.first.t));
      expect(tester.takeException(), isNull);
    });
  });
}
