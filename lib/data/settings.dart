import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/friends/models.dart';

const defaultServerUrl = 'https://ski-tracker.maxkendall.com';
const defaultBaseTileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const pisteTileUrl = 'https://tiles.opensnowmap.org/pistes/{z}/{x}/{y}.png';

/// Android reports height above the WGS84 ellipsoid, which in the French Alps
/// is about 51 m more than height above sea level. iOS already reports MSL.
const defaultAndroidGeoidOffsetM = 51.0;

/// User settings, persisted with shared_preferences.
class AppSettings extends ChangeNotifier {
  late SharedPreferences _prefs;

  String displayName = '';
  String serverUrl = defaultServerUrl;
  bool sharingEnabled = true;
  GroupCredentials? group;
  double geoidOffsetM = 0;
  String baseTileUrl = defaultBaseTileUrl;
  bool showPisteOverlay = true;
  bool setupSeen = false;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _read();
  }

  /// Re-read values written by another isolate (the Android recording service
  /// and the UI each have their own copy of the preferences).
  Future<void> reload() async {
    await _prefs.reload();
    _read();
    notifyListeners();
  }

  void _read() {
    group = null;
    displayName = _prefs.getString('displayName') ?? '';
    serverUrl = _prefs.getString('serverUrl') ?? defaultServerUrl;
    sharingEnabled = _prefs.getBool('sharingEnabled') ?? true;
    geoidOffsetM = _prefs.getDouble('geoidOffsetM') ?? (Platform.isAndroid ? defaultAndroidGeoidOffsetM : 0);
    baseTileUrl = _prefs.getString('baseTileUrl') ?? defaultBaseTileUrl;
    showPisteOverlay = _prefs.getBool('showPisteOverlay') ?? true;
    setupSeen = _prefs.getBool('setupSeen') ?? false;
    final g = _prefs.getString('group');
    if (g != null) {
      try {
        group = GroupCredentials.fromJson(jsonDecode(g));
      } catch (_) {
        group = null;
      }
    }
  }

  Future<void> setDisplayName(String v) async {
    displayName = v.trim();
    await _prefs.setString('displayName', displayName);
    notifyListeners();
  }

  Future<void> setServerUrl(String v) async {
    serverUrl = v.trim().isEmpty ? defaultServerUrl : v.trim();
    await _prefs.setString('serverUrl', serverUrl);
    notifyListeners();
  }

  Future<void> setSharingEnabled(bool v) async {
    sharingEnabled = v;
    await _prefs.setBool('sharingEnabled', v);
    notifyListeners();
  }

  Future<void> setGroup(GroupCredentials? g) async {
    group = g;
    if (g == null) {
      await _prefs.remove('group');
    } else {
      await _prefs.setString('group', jsonEncode(g.toJson()));
    }
    notifyListeners();
  }

  Future<void> setGeoidOffset(double v) async {
    geoidOffsetM = v;
    await _prefs.setDouble('geoidOffsetM', v);
    notifyListeners();
  }

  Future<void> setBaseTileUrl(String v) async {
    baseTileUrl = v.trim().isEmpty ? defaultBaseTileUrl : v.trim();
    await _prefs.setString('baseTileUrl', baseTileUrl);
    notifyListeners();
  }

  Future<void> setShowPisteOverlay(bool v) async {
    showPisteOverlay = v;
    await _prefs.setBool('showPisteOverlay', v);
    notifyListeners();
  }

  Future<void> setSetupSeen() async {
    setupSeen = true;
    await _prefs.setBool('setupSeen', true);
  }
}
