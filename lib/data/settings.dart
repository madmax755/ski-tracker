import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/lift_alert.dart';
import '../core/account/models.dart';
import '../core/friends/models.dart';
import '../core/heart_zones.dart';
import '../core/pace.dart';
import '../core/route_places.dart';

const defaultServerUrl = 'https://ski-tracker.maxkendall.com';
const defaultBaseTileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const pisteTileUrl = 'https://tiles.opensnowmap.org/pistes/{z}/{x}/{y}.png';

/// Android reports height above the WGS84 ellipsoid, which in the French Alps
/// is about 51 m more than height above sea level. iOS already reports MSL.
/// Only used when the geoid model cannot be read and no value was typed in.
const defaultAndroidGeoidOffsetM = 51.0;

/// User settings, persisted with shared_preferences.
class AppSettings extends ChangeNotifier {
  late SharedPreferences _prefs;

  String displayName = '';
  String serverUrl = defaultServerUrl;
  bool sharingEnabled = true;

  /// Show the mountain forecast. It sends the ski area's position, rounded to
  /// about 1 km, to the weather provider.
  bool weatherEnabled = true;

  /// Show which lifts and pistes are open (asks open-piste and the resort's
  /// site; sends no position).
  bool slopeStatusEnabled = true;

  /// The explanation of what location is used for was read and agreed to.
  bool locationDisclosed = false;

  /// Read heart rate from, and save ski days to, Health Connect or Apple
  /// Health. Off until the skier switches it on and gives access.
  bool healthEnabled = false;

  /// Maximum heart rate the skier typed in; wins over [heartAge].
  int? heartMaxBpm;

  /// Age, to estimate the maximum heart rate from when none was typed in.
  int? heartAge;

  /// The maximum heart rate the zones are worked out from; null when unset.
  int? get heartMax => heartMaxBpm ?? (heartAge == null ? null : estimatedMaxHeartRate(heartAge!));

  /// Whether [heartMax] is only estimated from age.
  bool get heartMaxEstimated => heartMaxBpm == null && heartAge != null;

  /// Speeds in mph and distances in miles, instead of km/h and km.
  bool useMiles = false;
  GroupCredentials? group;

  /// Metres subtracted from the platform's altitude when [geoidOffsetIsManual],
  /// or when the correction cannot be worked out from the position.
  double geoidOffsetM = 0;

  /// Whether the user typed [geoidOffsetM] in. If not, the recorder works the
  /// correction out by itself for where the recording starts.
  bool geoidOffsetIsManual = false;
  String baseTileUrl = defaultBaseTileUrl;
  bool showPisteOverlay = true;

  /// Save the ski area on the map by itself where none is saved yet.
  bool autoPisteMaps = true;
  bool setupSeen = false;

  /// Vibration feedback: button presses, and the double beat when a lift is
  /// boarded or a run begins.
  bool hapticsEnabled = true;

  /// Whether the first-run introduction was finished or skipped. Null until
  /// that has been decided for this install (`OnboardingGate` decides once,
  /// from what is stored, and writes the answer down).
  bool? onboardingSeen;

  /// True when this install already had settings stored when they were first
  /// loaded: it has been used before, so it is not a first run.
  bool hadStoredValues = false;

  /// Directions: the easiest way rather than the quickest, when there is
  /// one worth taking (`route.easy`).
  bool routeEasy = false;

  /// Directions leave out blacks and expert runs (`route.avoidBlack`).
  bool routeAvoidBlack = false;

  /// A tick at each new step while guided (`route.stepHaptics`).
  bool routeStepHaptics = true;

  /// A notification with its own buzz when the lift being ridden is
  /// nearly at its top (`lift.alerts`); how early is [liftAlertTiming].
  bool liftAlerts = true;

  /// The same out loud as well (`lift.alertChime`).
  bool liftAlertChime = false;

  /// How early: half a minute out, a minute out, or both (`lift.alertTiming`).
  LiftAlertTiming liftAlertTiming = LiftAlertTiming.halfMinute;

  /// Whether the days recorded with a stuck fused altitude have been given
  /// the receiver's (`gnss.altitudesMended`; see `mendStuckAltitudes`).
  bool altitudesMended = false;

  /// The skier's home or chalet, for one-tap directions (`route.home`).
  SavedPlace? home;

  /// The last places directions were asked for, newest first
  /// (`route.recents`).
  List<SavedPlace> routeRecents = const [];

  /// Directions being followed when the app last stopped, as JSON
  /// (`route.resume`); see the directions controller.
  String? routeResume;

  /// This skier's runs by colour, day by day (`pace.days`).
  PaceLog paceLog = const PaceLog({});

  /// Lift speeds learned from rides (`lifts.learned`), as `LiftSpeedBook` writes them.
  String? liftSpeeds;

  /// Steps of the background checklist that the app cannot read from the
  /// phone and the user ticked off by hand (ids from `device_guidance.dart`).
  Set<String> setupConfirmed = const {};

  /// The last picture shared: its format, look and big number, by name
  /// (`recap.format`, `recap.style`, `recap.hero`), and whether it named
  /// the place (`recap.place`).
  String? recapFormat, recapStyle, recapHero;
  bool recapPlace = true;

  /// Strava: the connected account as JSON (tokens included; `strava.account`),
  /// the activity each day was sent as (`strava.sent`, day → activity id) and
  /// the sport chosen last (`strava.sport`). See `services/strava.dart`.
  String? stravaAccount;
  Map<int, int> stravaSent = const {};
  String? stravaSport;

  /// The account signed in to, if any (`account`), and what this phone
  /// remembers of its backup there (`account.sync`): the days it uploaded.
  // The token is kept like the group's credentials; a secure-storage plugin cannot be build-tested here.
  AccountCredentials? account;
  AccountSyncState accountSync = const AccountSyncState();

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    hadStoredValues = _prefs.getKeys().any((k) => k != 'onboardingSeen');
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
    weatherEnabled = _prefs.getBool('weatherEnabled') ?? true;
    useMiles = _prefs.getBool('useMiles') ?? false;
    healthEnabled = _prefs.getBool('healthEnabled') ?? false;
    slopeStatusEnabled = _prefs.getBool('slopeStatusEnabled') ?? true;
    locationDisclosed = _prefs.getBool('locationDisclosed') ?? false;
    heartMaxBpm = _prefs.getInt('heartMaxBpm');
    heartAge = _prefs.getInt('heartAge');
    final typedOffset = _prefs.getDouble('geoidOffsetM');
    geoidOffsetIsManual = typedOffset != null;
    geoidOffsetM = typedOffset ?? (Platform.isAndroid ? defaultAndroidGeoidOffsetM : 0);
    baseTileUrl = _prefs.getString('baseTileUrl') ?? defaultBaseTileUrl;
    showPisteOverlay = _prefs.getBool('showPisteOverlay') ?? true;
    autoPisteMaps = _prefs.getBool('autoPisteMaps') ?? true;
    setupSeen = _prefs.getBool('setupSeen') ?? false;
    hapticsEnabled = _prefs.getBool('hapticsEnabled') ?? true;
    onboardingSeen = _prefs.getBool('onboardingSeen');
    setupConfirmed = {...?_prefs.getStringList('setupConfirmed')};
    routeEasy = _prefs.getBool('route.easy') ?? false;
    routeAvoidBlack = _prefs.getBool('route.avoidBlack') ?? false;
    routeStepHaptics = _prefs.getBool('route.stepHaptics') ?? true;
    liftAlerts = _prefs.getBool('lift.alerts') ?? true;
    liftAlertChime = _prefs.getBool('lift.alertChime') ?? false;
    liftAlertTiming = LiftAlertTiming.named(_prefs.getString('lift.alertTiming'));
    altitudesMended = _prefs.getBool('gnss.altitudesMended') ?? false;
    home = SavedPlace.decode(_prefs.getString('route.home'));
    routeRecents = SavedPlace.decodeList(_prefs.getString('route.recents'));
    routeResume = _prefs.getString('route.resume');
    paceLog = PaceLog.decode(_prefs.getString('pace.days'));
    liftSpeeds = _prefs.getString('lifts.learned');
    recapFormat = _prefs.getString('recap.format');
    recapStyle = _prefs.getString('recap.style');
    recapHero = _prefs.getString('recap.hero');
    recapPlace = _prefs.getBool('recap.place') ?? true;
    stravaAccount = _prefs.getString('strava.account');
    stravaSent = _decodeSent(_prefs.getString('strava.sent'));
    stravaSport = _prefs.getString('strava.sport');
    account = _decoded('account', AccountCredentials.fromJson);
    accountSync = _decoded('account.sync', AccountSyncState.fromJson) ?? const AccountSyncState();
    final g = _prefs.getString('group');
    if (g != null) {
      try {
        group = GroupCredentials.fromJson(jsonDecode(g));
      } catch (_) {
        group = null;
      }
    }
  }

  /// What is stored as JSON under [key], read with [read]; null when there
  /// is nothing or it cannot be read.
  T? _decoded<T>(String key, T? Function(Object? json) read) {
    final s = _prefs.getString(key);
    if (s == null) return null;
    try {
      return read(jsonDecode(s));
    } catch (_) {
      return null;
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

  Future<void> setLocationDisclosed(bool v) async {
    locationDisclosed = v;
    await _prefs.setBool('locationDisclosed', v);
  }

  Future<void> setSlopeStatusEnabled(bool v) async {
    slopeStatusEnabled = v;
    await _prefs.setBool('slopeStatusEnabled', v);
    notifyListeners();
  }

  Future<void> setHealthEnabled(bool v) async {
    healthEnabled = v;
    await _prefs.setBool('healthEnabled', v);
    notifyListeners();
  }

  /// A maximum heart rate, or null to go back to the estimate (if any).
  Future<void> setHeartMaxBpm(int? v) async {
    heartMaxBpm = v;
    if (v == null) {
      await _prefs.remove('heartMaxBpm');
    } else {
      await _prefs.setInt('heartMaxBpm', v);
    }
    notifyListeners();
  }

  /// An age to estimate the maximum heart rate from, or null.
  Future<void> setHeartAge(int? v) async {
    heartAge = v;
    if (v == null) {
      await _prefs.remove('heartAge');
    } else {
      await _prefs.setInt('heartAge', v);
    }
    notifyListeners();
  }

  Future<void> setUseMiles(bool v) async {
    useMiles = v;
    await _prefs.setBool('useMiles', v);
    notifyListeners();
  }

  Future<void> setWeatherEnabled(bool v) async {
    weatherEnabled = v;
    await _prefs.setBool('weatherEnabled', v);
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

  /// The account signed in to, or null to forget it.
  Future<void> setAccount(AccountCredentials? a) async {
    account = a;
    if (a == null) {
      await _prefs.remove('account');
    } else {
      await _prefs.setString('account', jsonEncode(a.toJson()));
    }
    notifyListeners();
  }

  /// What the backup remembers; written after every day sent or restored.
  Future<void> setAccountSync(AccountSyncState state) async {
    accountSync = state;
    await _prefs.setString('account.sync', jsonEncode(state.toJson()));
  }

  /// A fixed altitude correction, or null to go back to the automatic one.
  Future<void> setGeoidOffset(double? v) async {
    if (v == null) {
      await _prefs.remove('geoidOffsetM');
    } else {
      await _prefs.setDouble('geoidOffsetM', v);
    }
    _read();
    notifyListeners();
  }

  Future<void> setBaseTileUrl(String v) async {
    baseTileUrl = v.trim().isEmpty ? defaultBaseTileUrl : v.trim();
    await _prefs.setString('baseTileUrl', baseTileUrl);
    notifyListeners();
  }

  Future<void> setAutoPisteMaps(bool v) async {
    autoPisteMaps = v;
    await _prefs.setBool('autoPisteMaps', v);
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

  Future<void> setHapticsEnabled(bool v) async {
    hapticsEnabled = v;
    await _prefs.setBool('hapticsEnabled', v);
    notifyListeners();
  }

  Future<void> setOnboardingSeen(bool v) async {
    onboardingSeen = v;
    await _prefs.setBool('onboardingSeen', v);
  }

  Future<void> setRouteEasy(bool v) async {
    if (v == routeEasy) return;
    routeEasy = v;
    await _prefs.setBool('route.easy', v);
    notifyListeners();
  }

  Future<void> setRouteAvoidBlack(bool v) async {
    if (v == routeAvoidBlack) return;
    routeAvoidBlack = v;
    await _prefs.setBool('route.avoidBlack', v);
    notifyListeners();
  }

  Future<void> setRouteStepHaptics(bool v) async {
    routeStepHaptics = v;
    await _prefs.setBool('route.stepHaptics', v);
    notifyListeners();
  }

  Future<void> setLiftAlerts(bool v) async {
    liftAlerts = v;
    await _prefs.setBool('lift.alerts', v);
    notifyListeners();
  }

  Future<void> setLiftAlertChime(bool v) async {
    liftAlertChime = v;
    await _prefs.setBool('lift.alertChime', v);
    notifyListeners();
  }

  Future<void> setLiftAlertTiming(LiftAlertTiming v) async {
    liftAlertTiming = v;
    await _prefs.setString('lift.alertTiming', v.name);
    notifyListeners();
  }

  Future<void> setAltitudesMended() async {
    altitudesMended = true;
    await _prefs.setBool('gnss.altitudesMended', true);
  }

  /// Home, or null to forget it.
  Future<void> setHome(SavedPlace? place) async {
    home = place;
    if (place == null) {
      await _prefs.remove('route.home');
    } else {
      await _prefs.setString('route.home', jsonEncode(place.toJson()));
    }
    notifyListeners();
  }

  /// [place] as the newest of the recent destinations.
  Future<void> addRouteRecent(SavedPlace place) async {
    routeRecents = withRecent(routeRecents, place);
    await _prefs.setString('route.recents', jsonEncode([for (final p in routeRecents) p.toJson()]));
    notifyListeners();
  }

  Future<void> clearRouteRecents() async {
    routeRecents = const [];
    await _prefs.remove('route.recents');
    notifyListeners();
  }

  /// What to offer to resume after a restart, or null for nothing.
  Future<void> setRouteResume(String? json) async {
    if (json == routeResume) return;
    routeResume = json;
    if (json == null) {
      await _prefs.remove('route.resume');
    } else {
      await _prefs.setString('route.resume', json);
    }
  }

  Future<void> setLiftSpeeds(String json) async {
    liftSpeeds = json;
    await _prefs.setString('lifts.learned', json);
  }

  Future<void> setPaceLog(PaceLog log) async {
    paceLog = log;
    await _prefs.setString('pace.days', log.encode());
  }

  /// Tick a by-hand step of the background checklist off, or un-tick it.
  Future<void> setSetupConfirmed(String id, bool done) async {
    final next = {...setupConfirmed};
    if (done ? !next.add(id) : !next.remove(id)) return;
    setupConfirmed = next;
    await _prefs.setStringList('setupConfirmed', next.toList()..sort());
    notifyListeners();
  }

  /// Remember the choices of the share sheet for next time.
  Future<void> setRecapChoice({String? format, String? style, String? hero, bool? place}) async {
    if (format != null) await _prefs.setString('recap.format', recapFormat = format);
    if (style != null) await _prefs.setString('recap.style', recapStyle = style);
    if (hero != null) await _prefs.setString('recap.hero', recapHero = hero);
    if (place != null) await _prefs.setBool('recap.place', recapPlace = place);
  }

  /// The Strava account, or null to forget it.
  Future<void> setStravaAccount(String? json) async {
    stravaAccount = json;
    if (json == null) {
      await _prefs.remove('strava.account');
    } else {
      await _prefs.setString('strava.account', json);
    }
    notifyListeners();
  }

  /// [day] was sent to Strava as [activityId].
  Future<void> setStravaSent(int day, int activityId) async {
    stravaSent = {...stravaSent, day: activityId};
    await _prefs.setString('strava.sent', jsonEncode({for (final e in stravaSent.entries) '${e.key}': e.value}));
    notifyListeners();
  }

  Future<void> setStravaSport(String v) async {
    stravaSport = v;
    await _prefs.setString('strava.sport', v);
  }

  static Map<int, int> _decodeSent(String? s) {
    if (s == null) return const {};
    try {
      final j = jsonDecode(s);
      if (j is! Map) return const {};
      return {
        for (final e in j.entries)
          if (int.tryParse('${e.key}') case final day? when e.value is num) day: (e.value as num).toInt(),
      };
    } catch (_) {
      return const {};
    }
  }
}
