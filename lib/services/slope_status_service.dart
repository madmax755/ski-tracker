import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/slope_status.dart';

/// Which lifts and pistes are open, from the open-piste API and the resort's
/// own opening pages, merged and cached on disk so the last answer shows at
/// once and without signal.
///
/// Privacy: the requests name a resort and nothing else (no position, no key,
/// no account, a generic User-Agent). Only made for a person looking at the
/// map in the foreground, never by the background recorder.
class SlopeStatusService extends ChangeNotifier {
  static const attribution = 'Open/closed: open-piste and les3vallees.com';

  static const openPisteBase = 'https://open-piste.raed.workers.dev/resorts';
  static const resortPageBase = 'https://www.les3vallees.com/en/live/lifts-and-trails-opening';

  /// The resort pages are live: asked again this often while the map is open.
  static const pageInterval = Duration(minutes: 10);

  /// open-piste itself refreshes a few times a day.
  static const openPisteInterval = Duration(minutes: 45);

  /// Older than this, a status is no longer shown as fact.
  static const staleAfter = Duration(hours: 3);

  static const requestTimeout = Duration(seconds: 12);
  static const userAgent = 'Mozilla/5.0 (compatible; SlopeStatus/1.0)';
  static const _cacheVersion = 1;

  final Directory dir;
  final http.Client _client;
  final bool _ownsClient;
  final DateTime Function() _now;

  SlopeStatusService(this.dir, {http.Client? client, DateTime Function()? now, this._enabled = true})
      : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _now = now ?? DateTime.now;

  SlopeBoard _board = SlopeBoard.empty;
  bool _enabled;
  bool busy = false;
  Future<void>? _loading;
  DateTime? _pagesAt, _openPisteAt, _lastAttempt;

  // What each source said last, kept apart so one failing keeps the other.
  final Map<String, List<SlopeStatus>> _bySource = {};

  File get _file => File(p.join(dir.path, 'slope_status.json'));

  DateTime get now => _now();

  /// The merged statuses; empty when switched off, never loaded, or too old.
  SlopeBoard get board {
    if (!_enabled || _board.isEmpty) return SlopeBoard.empty;
    final age = _now().millisecondsSinceEpoch - _board.checkedAt;
    return age > staleAfter.inMilliseconds ? SlopeBoard.empty : _board;
  }

  /// When the freshest status was checked; null with none.
  DateTime? get checkedAt => board.isEmpty ? null : DateTime.fromMillisecondsSinceEpoch(board.checkedAt);

  bool get enabled => _enabled;
  set enabled(bool v) {
    if (v == _enabled) return;
    _enabled = v;
    notifyListeners();
  }

  /// Read the cache. Safe to call more than once.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      if (!_file.existsSync()) return;
      final j = jsonDecode(await _file.readAsString());
      if (j is! Map || j['v'] != _cacheVersion) return;
      final sources = j['sources'];
      if (sources is! Map) return;
      for (final e in sources.entries) {
        final list = e.value;
        if (e.key is! String || list is! List) continue;
        _bySource[e.key as String] = [for (final x in list) SlopeStatus.fromJson(x)].whereType<SlopeStatus>().toList();
      }
      _remerge();
    } catch (_) {
      // A damaged cache is no cache.
    }
  }

  void _remerge() {
    _board = SlopeBoard(mergeSlopeStatus(_bySource.values.expand((l) => l)));
    notifyListeners();
  }

  bool _fixed = false;

  /// Show [reports] as if both sources had just said so, and ask nobody.
  @visibleForTesting
  void setForTesting(List<SlopeStatus> reports) {
    _fixed = true;
    _enabled = true;
    _bySource
      ..clear()
      ..['test'] = reports;
    _remerge();
  }

  /// Ask the sources again if what we have is due. Cheap to call often: it
  /// does nothing when switched off, busy, or recently asked.
  Future<void> refresh({bool force = false}) async {
    if (!_enabled || busy || _fixed) return;
    await load();
    final now = _now();
    final wantPages = force || _pagesAt == null || now.difference(_pagesAt!) >= pageInterval;
    final wantOpenPiste = force || _openPisteAt == null || now.difference(_openPisteAt!) >= openPisteInterval;
    if (!wantPages && !wantOpenPiste) return;
    // A failing network is not hammered.
    if (!force && _lastAttempt != null && now.difference(_lastAttempt!) < const Duration(minutes: 2)) return;
    _lastAttempt = now;
    busy = true;
    notifyListeners();
    try {
      final jobs = <Future<void>>[];
      int got = 0;
      for (final a in slopeAreas) {
        if (wantOpenPiste) {
          for (final slug in a.openPiste) {
            jobs.add(_get('$openPisteBase/$slug', 'application/json').then((body) {
              if (body == null) return;
              final at = _now().millisecondsSinceEpoch;
              final list = parseOpenPiste(body, a.id, at);
              // An empty answer (a resort the source has stopped listing) must
              // not wipe what the other one knows; it just holds nothing.
              _bySource['op:$slug'] = list;
              got++;
            }));
          }
        }
        if (wantPages && a.page != null) {
          jobs.add(_get('$resortPageBase/${a.page}', 'text/html').then((body) {
            if (body == null) return;
            final list = parseResortPage(body, a.id, _now().millisecondsSinceEpoch);
            // A page that no longer parses keeps its last good answer.
            if (list.isEmpty) return;
            _bySource['page:${a.page}'] = list;
            got++;
          }));
        }
      }
      await Future.wait(jobs);
      if (got > 0) {
        if (wantPages) _pagesAt = now;
        if (wantOpenPiste) _openPisteAt = now;
        _board = SlopeBoard(mergeSlopeStatus(_bySource.values.expand((l) => l)));
        unawaited(_save());
      }
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<String?> _get(String url, String accept) async {
    try {
      final res = await _client.get(Uri.parse(url), headers: {'User-Agent': userAgent, 'Accept': accept}).timeout(requestTimeout);
      if (res.statusCode != 200) return null;
      return utf8.decode(res.bodyBytes, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  Future<void> _save() async {
    try {
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(jsonEncode({
        'v': _cacheVersion,
        'sources': {for (final e in _bySource.entries) e.key: [for (final s in e.value) s.toJson()]},
      }));
      await tmp.rename(_file.path);
    } catch (_) {
      // No cache this time.
    }
  }

  @override
  void dispose() {
    if (_ownsClient) _client.close();
    super.dispose();
  }
}
