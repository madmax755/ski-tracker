import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/friends_service.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/services/tracking_service.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/track_screen.dart';

import 'support/fake_phone.dart';
import 'support/app_host.dart';

/// Renders the recording screen (idle / READY state) and writes a PNG to
/// [outPath] for visual review. Not a golden test: nothing is compared and no
/// PNG lives in git.
const outPath = '/workspace/ski-tracker-dist/track-screen.png';

/// Best effort: load real fonts so the PNG is readable instead of Ahem boxes.
/// Missing files are skipped; the test still passes without them.
Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '${Platform.environment['HOME']}/flutter';
  final materialFonts = '$flutterRoot/bin/cache/artifacts/material_fonts';
  const monoDir = '/usr/share/fonts/truetype/sand-box/google/Roboto Mono';
  final families = <String, List<String>>{
    'Roboto': [
      for (final w in ['Regular', 'Medium', 'Bold', 'Black']) '$materialFonts/Roboto-$w.ttf',
    ],
    'MaterialIcons': ['$materialFonts/MaterialIcons-Regular.otf'],
    monoFamily: ['$monoDir/RobotoMono-VariableFont_wght.ttf'],
  };
  for (final e in families.entries) {
    final files = e.value.map(File.new).where((f) => f.existsSync()).toList();
    if (files.isEmpty) continue;
    final loader = FontLoader(e.key);
    for (final f in files) {
      loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
    }
    await loader.load();
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('ski-shot-test-'));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets('track screen screenshot (idle)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    // Location on, permission granted, precise: the screen reports READY.
    const geolocator = MethodChannel('flutter.baseflow.com/geolocator');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      geolocator,
      (call) async => switch (call.method) {
        'isLocationServiceEnabled' => true,
        'checkPermission' => 2,
        'getLocationAccuracy' => 1,
        _ => null,
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(geolocator, null));
    // The phone the background checklist asks: everything granted.
    usePhone(fakePhone());
    late App app;
    await tester.runAsync(() async {
      await _loadFonts();
      final settings = AppSettings();
      await settings.load();
      final db = AppDatabase();
      final tracking = TrackingService(db, settings);
      final friends = FriendsService(settings, tracking);
      final tiles = TileStore(Directory('${dir.path}/tiles'));
      app = useApp(App.forTesting(settings, db, tracking, friends, tiles, AreaDownloader(tiles), PisteService(dir)));
      await friends.init(dir);
    });
    addTearDown(() => app.friends.dispose());

    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2; // 412x915 logical
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    await tester.pumpWidget(inApp(RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: const Scaffold(body: TrackScreen()),
      ),
    )));
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(find.text('START'), findsOneWidget);
    expect(find.text('READY'), findsOneWidget);
    expect(find.text('TODAY'), findsOneWidget);

    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final png = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    expect(png, isNotNull);
    expect(png!.length, greaterThan(1000));
    try {
      final file = File(outPath);
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(png);
    } on FileSystemException catch (e) {
      // e.g. CI runners without /workspace: the render itself is still tested.
      debugPrint('Screenshot not written: $e');
    }
  });
}
