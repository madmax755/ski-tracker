// What HttpAccountApi puts on the wire and how it reads the answers, against
// a real HTTP server on the loopback interface that keeps to the contract.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skitracker/core/account/api.dart';
import 'package:skitracker/core/account/day_file.dart';
import 'package:skitracker/core/account/models.dart';

import 'support/fake_account_server.dart';

const email = 'skier@example.com';

void main() {
  late FakeAccountServer fake;
  late HttpServer server;
  late String url;
  late HttpAccountApi api;

  setUp(() async {
    fake = FakeAccountServer();
    (server, url) = await fake.serve();
    api = HttpAccountApi(timeout: const Duration(seconds: 5));
  });

  tearDown(() async {
    api.close();
    await server.close(force: true);
  });

  Future<AccountCredentials> signIn() async {
    await api.requestCode(serverUrl: url, email: email);
    return api.signIn(serverUrl: url, email: email, code: fake.nextCode, device: 'Android');
  }

  Matcher fails(int? status, String code) =>
      throwsA(isA<ApiException>().having((e) => e.status, 'status', status).having((e) => e.code, 'code', code));

  test('config: what the server allows, or null for a server without accounts', () async {
    final config = await api.config('$url/');
    expect(config!.signIn, 'email-code');
    expect(config.codeLength, 6);
    expect(config.maxDayBytes, fake.maxDayBytes);
    expect(config.maxDays, fake.maxDays);
    fake.accounts = false;
    expect(await api.config(url), isNull);
    // Trouble is not "no accounts".
    fake.failStatus = 500;
    await expectLater(api.config(url), fails(500, 'server_trouble'));
  });

  test('a code by email, then a session', () async {
    await api.requestCode(serverUrl: url, email: email);
    expect(fake.mails.single, (email, '424242'));
    await expectLater(api.signIn(serverUrl: url, email: email, code: '000000'), fails(403, 'bad_code'));
    final c = await api.signIn(serverUrl: url, email: email, code: '424242', device: 'Android');
    expect(c.serverUrl, url);
    expect(c.email, email);
    expect(c.accountId, isNotEmpty);
    expect(c.token, isNotEmpty);
    // A code works once.
    await expectLater(api.signIn(serverUrl: url, email: email, code: '424242'), fails(403, 'bad_code'));
    // What is stored of a sign-in reads back as it was.
    final back = AccountCredentials.fromJson(jsonDecode(jsonEncode(c.toJson())))!;
    expect([back.serverUrl, back.accountId, back.email, back.token], [c.serverUrl, c.accountId, c.email, c.token]);
    expect(AccountCredentials.fromJson({'serverUrl': url, 'accountId': 'a'}), isNull);
  });

  test('asking for a code: a bad address, too many tries, mail trouble', () async {
    await expectLater(api.requestCode(serverUrl: url, email: 'not an address'), fails(400, 'bad_email'));
    fake.rateLimited = true;
    await expectLater(api.requestCode(serverUrl: url, email: email), fails(429, 'rate_limited'));
    fake.rateLimited = false;
    fake.mailFails = true;
    await expectLater(api.requestCode(serverUrl: url, email: email), fails(503, 'mail_failed'));
    expect(fake.mails, isEmpty);
  });

  test('a day goes up as gzip, is listed, comes back byte for byte, and is deleted', () async {
    final c = await signIn();
    final file = packDayFile('<gpx creator="test"><trk><trkseg></trkseg></trk></gpx>');
    final stored = await api.putDay(c, 20261209, file);
    expect(stored.day, 20261209);
    expect(stored.size, file.length);
    expect(stored.sha256, isNotEmpty);

    final account = await api.account(c);
    expect(account.accountId, c.accountId);
    expect(account.email, email);
    expect(account.days.keys, [20261209]);
    expect(account.days[20261209]!.sha256, stored.sha256);
    expect(account.days[20261209]!.size, file.length);
    expect(account.maxDayBytes, fake.maxDayBytes);
    expect(account.maxDays, fake.maxDays);
    expect(account.serverTime, greaterThan(0));

    expect(await api.getDay(c, 20261209), file);
    await expectLater(api.getDay(c, 20261208), fails(404, 'no_such_day'));
    await api.deleteDay(c, 20261209);
    expect((await api.account(c)).days, isEmpty);
    await api.deleteDay(c, 20261209); // again: no error
  });

  test('what the server refuses about a day', () async {
    final c = await signIn();
    await expectLater(api.putDay(c, 20261209, utf8.encode('<gpx/>')), fails(400, 'not_gzip'));
    await expectLater(api.putDay(c, 20261209, const <int>[]), fails(400, 'empty_body'));
    await expectLater(api.putDay(c, 123, packDayFile('x')), fails(400, 'bad_day'));
    fake.maxDayBytes = 10;
    await expectLater(api.putDay(c, 20261209, packDayFile('x' * 100)), fails(413, 'body_too_large'));
    fake.maxDayBytes = 1000;
    fake.maxDays = 1;
    await api.putDay(c, 20261208, packDayFile('x'));
    await expectLater(api.putDay(c, 20261209, packDayFile('x')), fails(409, 'too_many_days'));
    await api.putDay(c, 20261208, packDayFile('y')); // replacing takes no room
  });

  test('an answer that is not JSON (a proxy in front of the server) still says what happened', () async {
    final c = await signIn();
    fake.front = (r, body) => FakeAccountServer.page(r.startsWith('PUT') ? 413 : 429);
    await expectLater(api.putDay(c, 20261209, packDayFile('x')), fails(413, 'http_413'));
    await expectLater(
        api.account(c), throwsA(isA<ApiException>().having((e) => e.status, 'status', 429).having((e) => e.isAccountTransient, 'transient', isTrue)));
    await expectLater(api.getDay(c, 20261209), fails(429, 'http_429'));
    await expectLater(api.requestCode(serverUrl: url, email: email), fails(429, 'http_429'));
  });

  test('every account request carries the token, and nothing does without one', () async {
    final seen = <http.Request>[];
    final spy = HttpAccountApi(
        userAgent: 'SkiTracker/1.0 (test)',
        client: MockClient((r) async {
          seen.add(r);
          return http.Response('{"ok":true,"accountId":"a","token":"t","days":[]}', 200,
              headers: {'content-type': 'application/json'});
        }));
    const c = AccountCredentials(serverUrl: 'https://ski.example.org', accountId: 'a', email: email, token: 'secret-token');
    await spy.config('ski.example.org/');
    await spy.requestCode(serverUrl: 'https://ski.example.org', email: email);
    await spy.signIn(serverUrl: 'https://ski.example.org/', email: email, code: '123456');
    for (final r in seen) {
      expect(r.headers.containsKey('Authorization'), isFalse, reason: '${r.method} ${r.url}');
      expect(r.headers['User-Agent'], 'SkiTracker/1.0 (test)');
    }
    expect(seen.map((r) => '${r.method} ${r.url}'), [
      'GET https://ski.example.org/api/account/config',
      'POST https://ski.example.org/api/account/code',
      'POST https://ski.example.org/api/account/session',
    ]);
    expect(jsonDecode(seen[1].body), {'email': email});
    expect(jsonDecode(seen[2].body), {'email': email, 'code': '123456'}, reason: 'no device name unless one is given');

    seen.clear();
    await spy.account(c);
    await spy.putDay(c, 20261209, Uint8List.fromList([0x1f, 0x8b, 1, 2, 3]));
    await spy.deleteDay(c, 20261209);
    await spy.signOut(c);
    await spy.deleteAccount(c);
    expect(seen.map((r) => '${r.method} ${r.url.path}'), [
      'GET /api/account',
      'PUT /api/account/days/20261209',
      'DELETE /api/account/days/20261209',
      'DELETE /api/account/session',
      'DELETE /api/account',
    ]);
    for (final r in seen) {
      expect(r.headers['Authorization'], 'Bearer secret-token');
    }
    expect(seen[1].headers['Content-Type'], 'application/gzip');
    expect(seen[1].bodyBytes, [0x1f, 0x8b, 1, 2, 3]);
  });

  test('signing out ends this session only; deleting the account ends everything', () async {
    final a = await signIn();
    final b = await signIn();
    expect(b.accountId, a.accountId);
    expect(b.token, isNot(a.token));
    await api.putDay(a, 20261209, packDayFile('x'));
    await api.signOut(a);
    await expectLater(api.account(a),
        throwsA(isA<ApiException>().having((e) => e.isSignedOut, 'isSignedOut', isTrue).having((e) => e.code, 'code', 'unauthorized')));
    expect((await api.account(b)).days.keys, [20261209]);
    await api.deleteAccount(b);
    await expectLater(api.account(b), fails(401, 'unauthorized'));
    expect(fake.days, isEmpty);
  });

  test('no connection, a timeout and a bad address are told apart from an answer', () async {
    final c = await signIn();
    await server.close(force: true);
    await expectLater(
        api.account(c),
        throwsA(isA<ApiException>()
            .having((e) => e.status, 'status', isNull)
            .having((e) => e.isAccountTransient, 'isAccountTransient', isTrue)));
    await expectLater(api.config('http://'), fails(400, 'bad_url'));

    final slow = HttpAccountApi(
        timeout: const Duration(milliseconds: 50),
        transferTimeout: const Duration(milliseconds: 400),
        client: MockClient((r) async {
          await Future<void>.delayed(const Duration(milliseconds: 150));
          return http.Response('{"day":20261209,"size":1,"sha256":"s","at":1}', 200);
        }));
    await expectLater(slow.account(c), fails(null, 'timeout'));
    // A day file is given longer than a question.
    expect((await slow.putDay(c, 20261209, packDayFile('x'))).day, 20261209);

    // Which failures are worth another try by themselves.
    expect(const ApiException(503, 'mail_failed', '').isAccountTransient, isTrue);
    expect(const ApiException(429, 'rate_limited', '').isAccountTransient, isTrue);
    expect(const ApiException(413, 'body_too_large', '').isAccountTransient, isFalse);
    expect(const ApiException(401, 'unauthorized', '').isAccountTransient, isFalse);
  });
}
