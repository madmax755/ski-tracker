import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Failure talking to the friend server.
class ApiException implements Exception {
  /// HTTP status, or null when the request never got an answer (offline, DNS,
  /// timeout, TLS...).
  final int? status;
  final String code;
  final String message;
  const ApiException(this.status, this.code, this.message);

  /// Worth retrying later: no connectivity, server trouble or rate limiting.
  bool get isTransient => status == null || status! >= 500 || status == 429 || status == 408;

  /// The server no longer knows this member (purged after 3 idle days, or left).
  bool get isMemberGone => status == 403 && code == 'member_gone';

  @override
  String toString() => status == null ? message : '$message (HTTP $status)';
}

/// The server operations the app needs. Abstract so the sync engine can be
/// tested without a network.
abstract class FriendsApi {
  Future<GroupCredentials> createGroup({required String serverUrl, required String name, String? groupName});
  Future<GroupCredentials> joinGroup({required String serverUrl, required String code, required String name});
  Future<MembersSnapshot> postPositions(GroupCredentials c, List<SharedPosition> positions);
  Future<MembersSnapshot> getMembers(GroupCredentials c);
  Future<void> rename(GroupCredentials c, String name);
  Future<void> leave(GroupCredentials c);
}

String normaliseServerUrl(String url) {
  var u = url.trim();
  if (u.isEmpty) return u;
  if (!u.contains('://')) u = 'https://$u';
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  return u;
}

class HttpFriendsApi implements FriendsApi {
  final http.Client _client;
  final Duration timeout;
  final String userAgent;

  HttpFriendsApi({http.Client? client, this.timeout = const Duration(seconds: 12), this.userAgent = 'SkiTracker/1.0'})
      : _client = client ?? http.Client();

  Future<Map<String, dynamic>> _send(
    String method,
    String url, {
    Map<String, dynamic>? body,
    String? groupToken,
    String? memberSecret,
  }) async {
    final Uri uri;
    try {
      uri = Uri.parse(url);
      if (!uri.hasScheme || uri.host.isEmpty) throw const FormatException('no host');
    } on FormatException {
      throw const ApiException(400, 'bad_url', 'The server address is not a valid URL');
    }
    final req = http.Request(method, uri);
    req.headers['User-Agent'] = userAgent;
    req.headers['Accept'] = 'application/json';
    if (groupToken != null) req.headers['Authorization'] = 'Bearer $groupToken';
    if (memberSecret != null) req.headers['X-Member-Secret'] = memberSecret;
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(req).timeout(timeout)).timeout(timeout);
    } on TimeoutException {
      throw const ApiException(null, 'timeout', 'No answer from the server (timeout)');
    } on SocketException catch (e) {
      throw ApiException(null, 'offline', 'No connection (${e.message})');
    } on http.ClientException catch (e) {
      throw ApiException(null, 'offline', 'No connection (${e.message})');
    } on HandshakeException {
      throw const ApiException(null, 'tls', 'Secure connection failed');
    } on IOException catch (e) {
      throw ApiException(null, 'offline', 'No connection ($e)');
    }
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      json = null;
    }
    if (res.statusCode >= 200 && res.statusCode < 300 && json != null) return json;
    throw ApiException(
      res.statusCode,
      json?['error'] as String? ?? 'http_${res.statusCode}',
      json?['message'] as String? ?? 'Unexpected answer from the server',
    );
  }

  GroupCredentials _creds(String serverUrl, Map<String, dynamic> j) {
    final c = GroupCredentials.fromJson({...j, 'serverUrl': serverUrl});
    if (c == null) throw const ApiException(502, 'bad_response', 'The server sent an incomplete answer');
    return c;
  }

  String _groupUrl(GroupCredentials c) => '${c.serverUrl}/api/groups/${Uri.encodeComponent(c.code)}';

  @override
  Future<GroupCredentials> createGroup({required String serverUrl, required String name, String? groupName}) async {
    final base = normaliseServerUrl(serverUrl);
    final j = await _send('POST', '$base/api/groups', body: {
      'name': name,
      if (groupName != null && groupName.trim().isNotEmpty) 'groupName': groupName.trim(),
    });
    return _creds(base, j);
  }

  @override
  Future<GroupCredentials> joinGroup({required String serverUrl, required String code, required String name}) async {
    final base = normaliseServerUrl(serverUrl);
    final j = await _send('POST', '$base/api/groups/join', body: {'code': code, 'name': name});
    return _creds(base, j);
  }

  @override
  Future<MembersSnapshot> postPositions(GroupCredentials c, List<SharedPosition> positions) async {
    final j = await _send(
      'POST',
      '${_groupUrl(c)}/members/${Uri.encodeComponent(c.memberId)}/positions',
      body: {'positions': [for (final p in positions) p.toJson()]},
      groupToken: c.groupToken,
      memberSecret: c.memberSecret,
    );
    return MembersSnapshot.fromJson(j);
  }

  @override
  Future<MembersSnapshot> getMembers(GroupCredentials c) async {
    final j = await _send('GET', '${_groupUrl(c)}/members', groupToken: c.groupToken);
    return MembersSnapshot.fromJson(j);
  }

  @override
  Future<void> rename(GroupCredentials c, String name) async {
    await _send('PATCH', '${_groupUrl(c)}/members/${Uri.encodeComponent(c.memberId)}',
        body: {'name': name}, groupToken: c.groupToken, memberSecret: c.memberSecret);
  }

  @override
  Future<void> leave(GroupCredentials c) async {
    await _send('DELETE', '${_groupUrl(c)}/members/${Uri.encodeComponent(c.memberId)}',
        groupToken: c.groupToken, memberSecret: c.memberSecret);
  }

  void close() => _client.close();
}
