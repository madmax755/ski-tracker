import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/database.dart';
import '../data/settings.dart';
import 'friends_service.dart';
import 'piste_service.dart';
import 'recorder_link.dart';
import 'tile_cache.dart';
import 'tracking_service.dart';

/// The app's long-lived objects, created once in main().
class App {
  final AppSettings settings;
  final AppDatabase db;
  final TrackingService tracking;
  final FriendsService friends;
  final TileStore tiles;
  final AreaDownloader downloader;
  final PisteService pistes;

  App._(this.settings, this.db, this.tracking, this.friends, this.tiles, this.downloader, this.pistes);

  /// Assemble an app from parts without touching any plugin (widget tests).
  @visibleForTesting
  App.forTesting(this.settings, this.db, this.tracking, this.friends, this.tiles, this.downloader, this.pistes) {
    instance = this;
  }

  static late App instance;

  static Future<App> create() async {
    final settings = AppSettings();
    await settings.load();
    final db = AppDatabase();
    await db.open();
    final support = await getApplicationSupportDirectory();
    final tiles = TileStore(Directory(p.join(support.path, 'tiles')));
    final pistes = PisteService(support);
    final RecorderLink link = Platform.isAndroid
        ? AndroidServiceLink()
        : LocalRecorderLink(db: db, settings: settings, supportDir: support);
    final tracking = TrackingService(db, settings, link: link);
    final friends = FriendsService(settings, tracking);
    final app = App._(settings, db, tracking, friends, tiles, AreaDownloader(tiles), pistes);
    instance = app;
    // Piste names are a nicety: load them without holding up startup.
    pistes.addListener(() => tracking.pisteIndex = pistes.index);
    pistes.load();
    await friends.init(support);
    await tracking.init();
    return app;
  }
}
