import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/database.dart';
import '../core/format.dart' as format;
import '../data/settings.dart';
import 'account_service.dart';
import 'altitude_mending.dart';
import 'diagnostics.dart';
import 'friends_service.dart';
import 'health_service.dart';
import 'lift_alert_notifier.dart';
import 'lift_speeds.dart';
import 'piste_service.dart';
import 'ratings.dart';
import 'ski_router.dart';
import 'recorder_link.dart';
import 'tile_cache.dart';
import 'tracking_service.dart';
import 'slope_status_service.dart';
import 'strava.dart';
import 'weather_service.dart';

/// The app's long-lived objects, created once in main().
class App {
  final AppSettings settings;
  final AppDatabase db;
  final TrackingService tracking;
  final FriendsService friends;
  final TileStore tiles;
  final AreaDownloader downloader;
  final PisteService pistes;
  final Diagnostics diagnostics;
  final WeatherService weather;
  final SlopeStatusService slopeStatus;
  final RatingsService ratings;
  final HealthService health;
  final StravaService strava;

  /// The optional account and the backup of recorded days to it.
  final AccountService account;

  /// The "nearly at the top" warnings: Settings tries them out with it, and
  /// on iOS the recorder gives them through it.
  final LiftAlertNotifier liftNotifier;

  /// Lift speeds learned from recorded rides.
  late final LiftSpeedLearner liftSpeeds =
      LiftSpeedLearner(stored: settings.liftSpeeds, save: settings.setLiftSpeeds);

  /// The app's one router: its graph of the piste map and the ways found on it.
  final SkiRoutes routes = SkiRoutes();

  /// Bumped when stored days change outside History (a deletion undone,
  /// something restored), so History reads its list again.
  final ValueNotifier<int> historyChanged = ValueNotifier(0);

  App._(this.settings, this.db, this.tracking, this.friends, this.tiles, this.downloader, this.pistes, this.diagnostics,
      this.weather, this.slopeStatus, this.ratings, this.health, this.strava, this.account, this.liftNotifier);

  /// Assemble an app from parts without touching any plugin (widget tests).
  @visibleForTesting
  App.forTesting(this.settings, this.db, this.tracking, this.friends, this.tiles, this.downloader, this.pistes,
      {WeatherService? weather,
      SlopeStatusService? slopeStatus,
      RatingsService? ratings,
      HealthService? health,
      StravaService? strava,
      AccountService? account,
      LiftAlertNotifier? liftNotifier})
      : liftNotifier = liftNotifier ?? LiftAlertNotifier(),
        diagnostics = Diagnostics(db, source: 'app'),
        weather = weather ?? WeatherService(Directory.systemTemp, enabled: false),
        slopeStatus = slopeStatus ?? SlopeStatusService(Directory.systemTemp, enabled: false),
        ratings = ratings ?? RatingsService(Directory.systemTemp.createTempSync('ratings')),
        health = health ?? HealthService(Directory.systemTemp, backend: const NoHealthBackend()),
        strava = strava ?? StravaService(settings, launch: (_) async => false, online: false),
        account = account ?? AccountService(settings, db, online: false) {
    _followAccount();
  }

  /// Days brought back from the account show up in History and on Track.
  void _followAccount() {
    account.onRestored = () {
      unawaited(tracking.reloadToday().catchError((Object _) {}));
      historyChanged.value++;
    };
  }

  static Future<App> create() async {
    final settings = AppSettings();
    await settings.load();
    final db = AppDatabase();
    await db.openRetrying();
    final diagnostics = Diagnostics(db, source: 'app');
    diagnostics.log(DiagKind.appStart, 'App opened');
    // Phone, permissions and battery settings as they are right now; several
    // platform calls, so startup does not wait for them.
    unawaited(diagnostics.prune().then((_) => diagnostics.logEnvironment()));
    // Days recorded with a stuck fused altitude get the GPS receiver's, once,
    // before anything reads them; the fixes they get it from go after 30 days.
    try {
      await mendStuckAltitudes(db, settings, diagnostics: diagnostics);
    } catch (e) {
      diagnostics.log(DiagKind.error, 'Stuck altitudes could not be mended: $e');
    }
    unawaited(db.pruneGnssFixes().then((_) {}, onError: (_) {}));
    final support = await getApplicationSupportDirectory();
    final tiles = TileStore(Directory(p.join(support.path, 'tiles')));
    // Piste tiles come from the friend server set in Settings.
    final pistes = PisteService(support, serverUrl: () => settings.serverUrl);
    final liftNotifier = LiftAlertNotifier();
    final RecorderLink link = Platform.isAndroid
        ? AndroidServiceLink()
        : LocalRecorderLink(
            db: db, settings: settings, supportDir: support, diagnostics: diagnostics, liftAlerts: liftNotifier);
    final tracking = TrackingService(db, settings, link: link, diagnostics: diagnostics);
    tracking.analyseInBackground = true;
    final friends = FriendsService(settings, tracking);
    final weather = WeatherService(support, enabled: settings.weatherEnabled);
    settings.addListener(() => weather.enabled = settings.weatherEnabled);
    format.useMiles = settings.useMiles;
    settings.addListener(() => format.useMiles = settings.useMiles);
    final slopeStatus = SlopeStatusService(support, enabled: settings.slopeStatusEnabled);
    settings.addListener(() => slopeStatus.enabled = settings.slopeStatusEnabled);
    unawaited(slopeStatus.load());
    final health = HealthService(support, enabled: settings.healthEnabled);
    settings.addListener(() => health.enabled = settings.healthEnabled);
    final ratings = RatingsService(support);
    unawaited(ratings.load());
    final strava = StravaService(settings, launch: (uri) => launchUrl(uri, mode: LaunchMode.externalApplication));
    final account = AccountService(settings, db,
        isRecording: () => tracking.isRecording, device: Platform.isIOS ? 'iPhone' : 'Android')
      ..packInBackground = true;
    // What was deleted more than 30 days ago goes for good; a backed-up day
    // among it is first written down as deleted, for the server to be told.
    unawaited(account.noteDeletions().then((_) => db.purgeDeleted()).then((_) {}, onError: (_) {}));
    final app = App._(settings, db, tracking, friends, tiles, AreaDownloader(tiles), pistes, diagnostics, weather, slopeStatus,
        ratings, health, strava, account, liftNotifier);
    app._followAccount();
    // A recording that has just stopped goes to the health store as a workout.
    bool wasRecording = tracking.isRecording;
    tracking.addListener(() {
      final now = tracking.isRecording;
      if (wasRecording && !now && health.enabled) {
        unawaited(health.writeWorkouts(workoutsOf(tracking.todayAnalysis.sessions)));
      }
      // And, signed in to an account, the finished day is backed up.
      if (wasRecording && !now) unawaited(account.recordingStopped());
      // The day's runs, for the pace directions reckon with.
      if (wasRecording && !now) unawaited(rememberPace(app));
      // And its lift rides, for how fast each lift runs.
      if (wasRecording && !now) {
        unawaited(app.liftSpeeds
            .learn(tracking.todayAnalysis.sessions, pistes.index)
            .then((_) => app.liftSpeeds.sync(friends.engine))
            .catchError((Object _) {}));
      }
      wasRecording = now;
    });
    // Learned lift speeds are in force from the start; the server's are
    // asked for now and then while the group is being talked to anyway.
    app.liftSpeeds;
    friends.addListener(() => unawaited(app.liftSpeeds.sync(friends.engine)));
    // The forecast kept from last time, if any: no network here.
    unawaited(weather.load());
    // Piste names are a nicety: load them without holding up startup.
    pistes.addListener(() => tracking.pisteIndex = pistes.index);
    pistes.load();
    await friends.init(support);
    await tracking.init();
    // Whether the server has accounts, and a backup if signed in: neither
    // holds up startup, and neither runs while a recording does.
    unawaited(account.start());
    return app;
  }
}
