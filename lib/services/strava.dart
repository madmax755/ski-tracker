import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../data/settings.dart';

/// Strava's own pages: where a file is uploaded by hand, and an activity.
const stravaUploadPage = 'https://www.strava.com/upload/select';
String stravaActivityUrl(int id) => 'https://www.strava.com/activities/$id';

/// Strava's API. Moves to api-v3.strava.com (open from 4 January 2027, the
/// old address supported until then at least).
const _stravaApi = 'https://www.strava.com/api/v3';
const _stravaAuthorize = 'https://www.strava.com/oauth/mobile/authorize';

/// What the app may do with the account: upload, nothing else (no reading
/// of activities, profile or anything private).
const stravaScope = 'activity:write';

/// A connected Strava account. The tokens are kept in the app's settings on
/// this phone and sent to Strava only, and the refresh token also to the
/// friends server, which holds the app's Strava secret and swaps it for a
/// new access token.
class StravaAccount {
  final String accessToken;
  final String refreshToken;

  /// When [accessToken] stops working, seconds since the epoch.
  final int expiresAt;
  final int? athleteId;
  final String athleteName;

  /// What the skier allowed, as Strava reports it; null if not reported.
  final String? scope;

  const StravaAccount({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    this.athleteId,
    this.athleteName = '',
    this.scope,
  });

  /// Uploading was allowed (Strava lets the skier untick it).
  bool get canUpload => scope == null || scope!.split(RegExp(r'[ ,]')).contains(stravaScope);

  /// From Strava's token answer, as passed on by the server (`athlete` may be
  /// left out by a refresh; [previous] fills it in).
  static StravaAccount? fromJson(Object? j, {StravaAccount? previous}) {
    if (j is! Map) return null;
    final access = j['access_token'], refresh = j['refresh_token'], expires = j['expires_at'];
    if (access is! String || access.isEmpty || refresh is! String || refresh.isEmpty || expires is! num) return null;
    final athlete = j['athlete'];
    String name = previous?.athleteName ?? '';
    int? id = previous?.athleteId;
    if (athlete is Map) {
      name = [athlete['firstname'], athlete['lastname']].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).join(' ');
      if (athlete['id'] is num) id = (athlete['id'] as num).toInt();
    }
    final scope = j['scope'];
    return StravaAccount(
      accessToken: access,
      refreshToken: refresh,
      expiresAt: expires.toInt(),
      athleteId: id,
      athleteName: name,
      scope: scope is String ? scope : previous?.scope,
    );
  }

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_at': expiresAt,
        'athlete': {'id': athleteId, 'firstname': athleteName},
        'scope': scope,
      };
}

/// Something went wrong, in words for the skier.
class StravaException implements Exception {
  final String message;

  /// The account no longer works: connect again.
  final bool reconnect;

  /// Strava turned the access token down: worth renewing it once.
  final bool renew;
  const StravaException(this.message, {this.reconnect = false, this.renew = false});

  @override
  String toString() => message;
}

/// A connection begun on the server: [state] goes to Strava and back, [key]
/// stays in the app and fetches the tokens.
class StravaPending {
  final String clientId;
  final String state;
  final String key;
  const StravaPending(this.clientId, this.state, this.key);
}

/// An upload being processed, or done.
class StravaUploadStatus {
  final int uploadId;
  final int? activityId;
  final String? error;
  const StravaUploadStatus(this.uploadId, {this.activityId, this.error});

  /// The activity Strava says this file duplicates, if that is the error.
  int? get duplicateOf {
    final e = error;
    if (e == null || !e.toLowerCase().contains('duplicate')) return null;
    final m = RegExp(r'activities/(\d+)').firstMatch(e) ?? RegExp(r'(\d{4,})').firstMatch(e);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  static StravaUploadStatus? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    if (id is! num) return null;
    final activity = j['activity_id'];
    final error = j['error'];
    return StravaUploadStatus(id.toInt(),
        activityId: activity is num ? activity.toInt() : null, error: error is String && error.isNotEmpty ? error : null);
  }
}

/// The requests: to the friends server for the account (it holds the
/// secret Strava requires, which an app cannot keep), and to Strava for the
/// upload itself.
class StravaApi {
  final http.Client _client;
  final Duration timeout;
  StravaApi({http.Client? client, this.timeout = const Duration(seconds: 20)}) : _client = client ?? http.Client();

  Uri _server(String server, String path) => Uri.parse('${server.replaceAll(RegExp(r'/+$'), '')}/strava/$path');

  Future<http.Response> _post(Uri uri, Map<String, Object?> body) => _client
      .post(uri, headers: {'content-type': 'application/json'}, body: jsonEncode(body))
      .timeout(timeout);

  static Object? _json(http.Response r) {
    try {
      return jsonDecode(r.body);
    } catch (_) {
      return null;
    }
  }

  /// The server's Strava client id, or null when it has no Strava set up.
  Future<String?> clientId(String server) async {
    final r = await _client.get(_server(server, 'config')).timeout(timeout);
    if (r.statusCode == 404) return null;
    final j = _json(r);
    if (r.statusCode != 200 || j is! Map || j['clientId'] is! String) {
      throw StravaException('The server answered ${r.statusCode}.');
    }
    return j['clientId'] as String;
  }

  Future<StravaPending?> begin(String server) async {
    final r = await _post(_server(server, 'begin'), const {});
    if (r.statusCode == 404) return null;
    final j = _json(r);
    if (r.statusCode != 200 || j is! Map || j['state'] is! String || j['key'] is! String || j['clientId'] is! String) {
      throw StravaException('The server answered ${r.statusCode}.');
    }
    return StravaPending(j['clientId'] as String, j['state'] as String, j['key'] as String);
  }

  /// Strava's page asking the skier to allow uploads. Opens the Strava app
  /// where it is installed, else the website.
  Uri authorizeUrl(String server, StravaPending p) => Uri.parse(_stravaAuthorize).replace(queryParameters: {
        'client_id': p.clientId,
        'redirect_uri': _server(server, 'callback').toString(),
        'response_type': 'code',
        'approval_prompt': 'auto',
        'scope': stravaScope,
        'state': p.state,
      });

  /// The account once the skier has answered Strava; null while not yet.
  Future<StravaAccount?> claim(String server, StravaPending p) async {
    final r = await _post(_server(server, 'claim'), {'state': p.state, 'key': p.key});
    if (r.statusCode == 202) return null;
    final j = _json(r);
    if (r.statusCode == 403 && j is Map && j['error'] == 'denied') {
      throw const StravaException('Strava was not given access. Nothing was connected.');
    }
    if (r.statusCode == 404) throw const StravaException('The connection took too long. Try again.');
    final account = r.statusCode == 200 ? StravaAccount.fromJson(j) : null;
    if (account == null) throw StravaException('The server answered ${r.statusCode}.');
    return account;
  }

  Future<StravaAccount> refresh(String server, StravaAccount a) async {
    final r = await _post(_server(server, 'refresh'), {'refresh_token': a.refreshToken});
    final j = _json(r);
    if (r.statusCode == 400 || r.statusCode == 401) {
      throw const StravaException('Strava no longer accepts this connection. Connect again.', reconnect: true);
    }
    final fresh = r.statusCode == 200 ? StravaAccount.fromJson(j, previous: a) : null;
    if (fresh == null) throw StravaException('The server answered ${r.statusCode}.');
    return fresh;
  }

  /// Ask Strava to forget the app's access (best effort).
  Future<void> revoke(String server, StravaAccount a) async {
    await _post(_server(server, 'revoke'), {'token': a.refreshToken});
  }

  /// Send a gzipped GPX file. [onProgress] is told how much is sent, 0 to 1.
  Future<StravaUploadStatus> upload(
    StravaAccount a, {
    required List<int> gpxGz,
    required String fileName,
    required String name,
    required String description,
    required String sportType,
    required String externalId,
    void Function(double sent)? onProgress,
  }) async {
    final uri = Uri.parse('$_stravaApi/uploads');
    final form = http.MultipartRequest('POST', uri)
      ..fields.addAll({
        'data_type': 'gpx.gz',
        'name': name,
        'description': description,
        'sport_type': sportType,
        'external_id': externalId,
      })
      ..files.add(http.MultipartFile.fromBytes('file', gpxGz, filename: '$fileName.gz'));
    final body = form.finalize();
    final total = form.contentLength;
    final req = http.StreamedRequest('POST', uri)
      ..headers.addAll(form.headers)
      ..headers['authorization'] = 'Bearer ${a.accessToken}'
      ..contentLength = total;
    int sent = 0;
    body.listen(
      (chunk) {
        sent += chunk.length;
        onProgress?.call(total == 0 ? 1 : sent / total);
        req.sink.add(chunk);
      },
      onError: req.sink.addError,
      onDone: req.sink.close,
    );
    final r = await http.Response.fromStream(await _client.send(req).timeout(const Duration(minutes: 2)));
    return _uploadAnswer(r);
  }

  Future<StravaUploadStatus> status(StravaAccount a, int uploadId) async {
    final r = await _client
        .get(Uri.parse('$_stravaApi/uploads/$uploadId'), headers: {'authorization': 'Bearer ${a.accessToken}'})
        .timeout(timeout);
    return _uploadAnswer(r);
  }

  StravaUploadStatus _uploadAnswer(http.Response r) {
    final j = _json(r);
    if (r.statusCode == 401) {
      throw const StravaException('Strava did not accept the connection. Connect again.', reconnect: true, renew: true);
    }
    if (r.statusCode == 403) {
      throw const StravaException('Strava did not allow the upload. Connect again and leave "Upload your activities" ticked.',
          reconnect: true);
    }
    if (r.statusCode == 429) {
      throw const StravaException('Strava is taking no more uploads from this app for now. Try again in a quarter of an hour.');
    }
    final status = StravaUploadStatus.fromJson(j);
    // A file Strava refuses outright comes back as 400 with the reason.
    if (status != null && (r.statusCode == 200 || r.statusCode == 201 || status.error != null)) return status;
    if (r.statusCode >= 500) throw const StravaException('Strava is having trouble. Try again later.');
    final message = j is Map && j['message'] is String ? ': ${j['message']}' : '';
    throw StravaException('Strava answered ${r.statusCode}$message.');
  }
}

/// Where the connection stands, for Settings.
enum StravaLink {
  /// Asking the server.
  checking,

  /// The friends server has no Strava set up (or could not be reached).
  unavailable,
  disconnected,

  /// Waiting for the skier to answer Strava in the browser.
  connecting,
  connected,
}

/// Where an upload is.
enum StravaStage { sending, processing }

/// Connecting a Strava account and sending days to it. Nothing is sent
/// without a tap on Upload, one day at a time.
///
/// Strava requires the app's client secret to swap the code it hands out for
/// tokens, and to refresh them; an app cannot keep a secret, so the friends
/// server does that part (see server/README.md, "Strava"). Without it set up
/// there, this stays [StravaLink.unavailable] and the Day screen offers the
/// file instead.
class StravaService extends ChangeNotifier {
  final AppSettings settings;
  final StravaApi api;

  /// Opens a web address in the browser (or the Strava app).
  final Future<bool> Function(Uri) launch;
  final DateTime Function() _now;

  /// False: never asks the server, and stays [StravaLink.unavailable] unless
  /// an account is stored (widget tests).
  final bool online;

  StravaService(this.settings, {StravaApi? api, required this.launch, DateTime Function()? now, this.online = true})
      : api = api ?? StravaApi(),
        _now = now ?? DateTime.now;

  StravaAccount? get account {
    final s = settings.stravaAccount;
    if (s == null) return null;
    try {
      return StravaAccount.fromJson(jsonDecode(s));
    } catch (_) {
      return null;
    }
  }

  bool? _available;
  String? _checkedServer;
  StravaPending? _pending;
  Timer? _poll;
  DateTime? _pollUntil;

  /// Why the last connection did not work, for Settings.
  String? problem;

  StravaLink get link {
    if (account != null) return StravaLink.connected;
    if (_pending != null) return StravaLink.connecting;
    if (_checkedServer != settings.serverUrl || _available == null) return StravaLink.checking;
    return _available! ? StravaLink.disconnected : StravaLink.unavailable;
  }

  /// The last check could not reach the server: ask again next time.
  bool _unreached = false;
  bool get unreached => _unreached;

  /// Ask the server whether it can connect Strava (once per server address,
  /// again after it could not be reached).
  Future<void> check({bool again = false}) async {
    final server = settings.serverUrl;
    if (!again && !_unreached && _checkedServer == server && _available != null) return;
    _checkedServer = server;
    _available = null;
    if (!online) {
      _available = false;
      return;
    }
    try {
      _available = await api.clientId(server) != null;
      _unreached = false;
    } catch (_) {
      _available = false;
      _unreached = true;
    }
    if (settings.serverUrl == server) notifyListeners();
  }

  /// Begin connecting: Strava's page opens; the account arrives once the
  /// skier has allowed it there (see [resume]).
  Future<void> connect() async {
    problem = null;
    final server = settings.serverUrl;
    try {
      final p = await api.begin(server);
      if (p == null) {
        _available = false;
        problem = 'The friends server has no Strava connection set up.';
        notifyListeners();
        return;
      }
      _pending = p;
      notifyListeners();
      if (!await launch(api.authorizeUrl(server, p))) {
        _pending = null;
        problem = 'Could not open Strava\'s page.';
        notifyListeners();
        return;
      }
      _pollUntil = _now().add(const Duration(minutes: 10));
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 2), (_) => resume());
    } catch (e) {
      _pending = null;
      problem = e is StravaException ? e.message : 'Could not reach the friends server.';
      notifyListeners();
    }
  }

  bool _claiming = false;

  /// Ask whether the skier has answered Strava yet: every few seconds while
  /// connecting, and when the app comes back to the front.
  Future<void> resume() async {
    final p = _pending;
    if (p == null || _claiming) return;
    if (_pollUntil != null && _now().isAfter(_pollUntil!)) {
      cancelConnect();
      problem = 'Strava did not answer in time. Try again.';
      notifyListeners();
      return;
    }
    _claiming = true;
    try {
      final a = await api.claim(settings.serverUrl, p);
      if (a == null || !identical(p, _pending)) return;
      _stopPolling();
      if (!a.canUpload) {
        problem = 'Strava was connected without "Upload your activities". Connect again and leave it ticked.';
        unawaited(api.revoke(settings.serverUrl, a).catchError((_) {}));
        notifyListeners();
        return;
      }
      await settings.setStravaAccount(jsonEncode(a.toJson()));
      notifyListeners();
    } on StravaException catch (e) {
      if (!identical(p, _pending)) return;
      _stopPolling();
      problem = e.message;
      notifyListeners();
    } catch (_) {
      // No network for a moment: ask again.
    } finally {
      _claiming = false;
    }
  }

  void _stopPolling() {
    _poll?.cancel();
    _poll = null;
    _pending = null;
  }

  void cancelConnect() {
    _stopPolling();
    notifyListeners();
  }

  /// Forget the account here, and ask Strava to forget the app.
  Future<void> disconnect() async {
    final a = account;
    await settings.setStravaAccount(null);
    notifyListeners();
    if (a != null) {
      try {
        await api.revoke(settings.serverUrl, a);
      } catch (_) {
        // Strava still lists the app under My Apps; it can be revoked there.
      }
    }
  }

  Future<StravaAccount> _fresh() async {
    final a = account;
    if (a == null) throw const StravaException('Strava is not connected.', reconnect: true);
    if (a.expiresAt - _now().millisecondsSinceEpoch ~/ 1000 > 600) return a;
    return _refresh(a);
  }

  Future<StravaAccount> _refresh(StravaAccount a) async {
    try {
      final fresh = await api.refresh(settings.serverUrl, a);
      await settings.setStravaAccount(jsonEncode(fresh.toJson()));
      return fresh;
    } on StravaException catch (e) {
      if (e.reconnect) await _lost();
      rethrow;
    } catch (_) {
      throw const StravaException('Could not reach the friends server to renew the Strava connection.');
    }
  }

  Future<void> _lost() async {
    await settings.setStravaAccount(null);
    notifyListeners();
  }

  /// Send [day]'s file and wait for Strava to make the activity of it.
  /// Returns the activity's id; a day Strava already has comes back as that
  /// activity.
  Future<int> upload({
    required int day,
    required String gpx,
    required String fileName,
    required String name,
    required String description,
    required String sportType,
    required String externalId,
    void Function(StravaStage stage, double progress)? onStage,
    Duration pollEvery = const Duration(seconds: 2),
    int maxPolls = 45,
  }) async {
    var a = await _fresh();
    final gz = gzip.encode(utf8.encode(gpx));
    Future<StravaUploadStatus> send(StravaAccount a) => api.upload(a,
        gpxGz: gz,
        fileName: fileName,
        name: name,
        description: description,
        sportType: sportType,
        externalId: externalId,
        onProgress: (v) => onStage?.call(StravaStage.sending, v));
    StravaUploadStatus s;
    try {
      onStage?.call(StravaStage.sending, 0);
      s = await send(a);
    } on StravaException catch (e) {
      if (!e.renew) {
        if (e.reconnect) await _lost();
        rethrow;
      }
      // An access token Strava ended early: renew once.
      a = await _refresh(a);
      try {
        s = await send(a);
      } on StravaException catch (e) {
        if (e.reconnect) await _lost();
        rethrow;
      }
    } on TimeoutException {
      throw const StravaException('Strava did not answer. Check the connection and try again.');
    } on http.ClientException {
      throw const StravaException('No connection to Strava. Try again with signal or Wi-Fi.');
    }
    for (int i = 0; s.activityId == null && s.error == null; i++) {
      if (i >= maxPolls) {
        throw const StravaException('Strava is still working on it. The activity will show up in Strava shortly.');
      }
      onStage?.call(StravaStage.processing, i / maxPolls);
      await Future<void>.delayed(pollEvery);
      try {
        s = await api.status(a, s.uploadId);
      } on StravaException {
        rethrow;
      } catch (_) {
        // A dropped poll: ask again.
      }
    }
    final id = s.activityId ?? s.duplicateOf;
    if (id == null) throw StravaException('Strava could not make an activity of the file: ${s.error}');
    await settings.setStravaSent(day, id);
    return id;
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }
}
