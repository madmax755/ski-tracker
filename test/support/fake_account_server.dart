// The account part of the app's server, in memory: the contract the app is
// written against (config, code by email, session, the list of days, and a
// gzip file per day). Reached through a MockClient, or bound to a real
// HttpServer on the loopback interface.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skitracker/core/account/api.dart';

class FakeAnswer {
  final int status;
  final List<int> body;
  final Map<String, String> headers;
  const FakeAnswer(this.status, this.body, this.headers);
}

class FakeAccountServer {
  static const base = 'https://ski.example.org';

  /// False: a server without accounts (every account route is a 404).
  bool accounts = true;
  int maxDayBytes = 4 * 1024 * 1024;
  int maxDays = 400;

  /// No answer at all: the phone has no signal.
  bool offline = false;

  /// Answer every request with this status instead (500: server trouble).
  int? failStatus;
  bool rateLimited = false;
  bool mailFails = false;

  /// The code the next email carries.
  String nextCode = '424242';

  /// Codes "sent", newest last: (address, code).
  final mails = <(String, String)>[];
  final _codes = <String, String>{};

  /// email → account id; token → account id; account id → day → file.
  final ids = <String, String>{};
  final sessions = <String, String>{};
  final days = <String, Map<int, Uint8List>>{};
  final stamps = <String, Map<int, int>>{};
  int clock = 1796470000000;
  int _n = 0;

  /// Every request made, as "METHOD /path".
  final log = <String>[];

  /// What stands in front of the server (a proxy with limits of its own):
  /// an answer from here is given instead of the server's, and is not JSON.
  FakeAnswer? Function(String request, List<int> body)? front;

  /// An answer as a proxy gives it: a status and a page of HTML.
  static FakeAnswer page(int status) =>
      FakeAnswer(status, utf8.encode('<html><body><h1>$status</h1></body></html>'), const {'content-type': 'text/html'});

  /// How long every answer takes (none: at once).
  Duration? latency;

  /// Called before each request is answered (to pull the plug half-way).
  void Function(String request)? before;

  /// The days of the only account there is.
  Map<int, Uint8List> get onlyDays => days.values.single;

  static String _sum(List<int> bytes) {
    int h = 0x811c9dc5;
    for (final b in bytes) {
      h = ((h ^ b) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0') * 8;
  }

  FakeAnswer _json(int status, Object body) =>
      FakeAnswer(status, utf8.encode(jsonEncode(body)), const {'content-type': 'application/json; charset=utf-8'});

  FakeAnswer _error(int status, String code) => _json(status, {'error': code, 'message': 'fake: $code'});

  Map<String, Object?> _day(String id, int day) => {
        'day': day,
        'size': days[id]![day]!.length,
        'sha256': _sum(days[id]![day]!),
        'at': stamps[id]![day],
      };

  FakeAnswer handle(String method, Uri uri, Map<String, String> headers, List<int> body) {
    log.add('$method ${uri.path}');
    final stopped = front?.call('$method ${uri.path}', body);
    if (stopped != null) return stopped;
    if (failStatus != null) return _error(failStatus!, 'server_trouble');
    final path = uri.path;
    if (!accounts || !path.startsWith('/api/account')) return _error(404, 'not_found');
    Map<String, dynamic> sent() {
      try {
        return jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      } catch (_) {
        return const {};
      }
    }

    if (path == '/api/account/config' && method == 'GET') {
      return _json(200, {'signIn': 'email-code', 'codeLength': 6, 'maxDayBytes': maxDayBytes, 'maxDays': maxDays});
    }
    if (path == '/api/account/code' && method == 'POST') {
      final email = sent()['email'];
      if (email is! String || !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) return _error(400, 'bad_email');
      if (rateLimited) return _error(429, 'rate_limited');
      if (mailFails) return _error(503, 'mail_failed');
      _codes[email.toLowerCase()] = nextCode;
      mails.add((email, nextCode));
      return _json(200, {'ok': true});
    }
    if (path == '/api/account/session' && method == 'POST') {
      final j = sent();
      final email = '${j['email']}'.toLowerCase();
      if (_codes[email] == null || _codes[email] != j['code']) return _error(403, 'bad_code');
      _codes.remove(email); // used up
      final created = !ids.containsKey(email);
      final id = ids.putIfAbsent(email, () => 'acc-${++_n}');
      days.putIfAbsent(id, () => {});
      stamps.putIfAbsent(id, () => {});
      final token = 'tok-${++_n}';
      sessions[token] = id;
      return _json(200, {'accountId': id, 'email': email, 'token': token, 'created': created});
    }

    final auth = headers.entries.where((e) => e.key.toLowerCase() == 'authorization').map((e) => e.value).firstOrNull;
    final token = auth != null && auth.startsWith('Bearer ') ? auth.substring(7) : null;
    final id = sessions[token];
    if (id == null) return _error(401, 'unauthorized');
    final mine = days[id]!;

    if (path == '/api/account') {
      if (method == 'GET') {
        return _json(200, {
          'accountId': id,
          'email': ids.entries.firstWhere((e) => e.value == id).key,
          'createdAt': 1796400000000,
          'serverTime': clock,
          'days': [for (final d in mine.keys.toList()..sort()) _day(id, d)],
          'bytes': mine.values.fold<int>(0, (n, b) => n + b.length),
          'maxDayBytes': maxDayBytes,
          'maxDays': maxDays,
        });
      }
      if (method == 'DELETE') {
        sessions.removeWhere((_, v) => v == id);
        ids.removeWhere((_, v) => v == id);
        days.remove(id);
        stamps.remove(id);
        return _json(200, {'ok': true});
      }
    }
    if (path == '/api/account/session' && method == 'DELETE') {
      sessions.remove(token);
      return _json(200, {'ok': true});
    }
    final m = RegExp(r'^/api/account/days/([^/]+)$').firstMatch(path);
    if (m != null) {
      final day = int.tryParse(m.group(1)!);
      if (day == null || m.group(1)!.length != 8) return _error(400, 'bad_day');
      switch (method) {
        case 'PUT':
          if (body.isEmpty) return _error(400, 'empty_body');
          if (body.length < 2 || body[0] != 0x1f || body[1] != 0x8b) return _error(400, 'not_gzip');
          if (body.length > maxDayBytes) return _error(413, 'body_too_large');
          if (!mine.containsKey(day) && mine.length >= maxDays) return _error(409, 'too_many_days');
          mine[day] = Uint8List.fromList(body);
          stamps[id]![day] = ++clock;
          return _json(200, _day(id, day));
        case 'GET':
          final file = mine[day];
          if (file == null) return _error(404, 'no_such_day');
          return FakeAnswer(200, file, {'content-type': 'application/gzip', 'x-content-sha256': _sum(file)});
        case 'DELETE':
          mine.remove(day);
          return _json(200, {'ok': true});
      }
    }
    return _error(404, 'not_found');
  }

  /// A client that reaches this server without a socket.
  http.Client get client => MockClient((r) async {
        before?.call('${r.method} ${r.url.path}');
        if (latency != null) await Future<void>.delayed(latency!);
        if (offline) throw const SocketException('Network is unreachable');
        final a = handle(r.method, r.url, r.headers, r.bodyBytes);
        return http.Response.bytes(a.body, a.status, headers: a.headers);
      });

  /// The app's own client, talking to this server.
  HttpAccountApi get api => HttpAccountApi(client: client);

  /// Listen on the loopback interface; returns the address to use as the
  /// server URL. Close the returned server when done.
  Future<(HttpServer, String)> serve() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final body = await req.fold<List<int>>([], (all, chunk) => all..addAll(chunk));
      final headers = <String, String>{};
      req.headers.forEach((name, values) => headers[name] = values.join(','));
      final a = handle(req.method, req.uri, headers, body);
      req.response.statusCode = a.status;
      a.headers.forEach(req.response.headers.set);
      req.response.add(a.body);
      await req.response.close();
    });
    return (server, 'http://127.0.0.1:${server.port}');
  }
}
