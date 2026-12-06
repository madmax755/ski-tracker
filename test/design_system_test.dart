import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/widgets.dart';

/// One of everything in the design system, with awkward content.
Widget gallery({VoidCallback? onTap}) {
  return ListView(
    padding: Space.screen,
    children: [
      const SectionHeader('SECTION', trailing: '08:12–15:40'),
      GlassPanel(
        tint: AppColors.skiing,
        glow: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(children: [
              Flexible(child: ActivityBadge(Activity.lift)),
              SizedBox(width: 8),
              StatusDot(color: AppColors.stop, pulse: true),
            ]),
            AnimatedNumber(value: 112.3, format: (v) => v.toStringAsFixed(1), style: AppType.readoutXl),
            const Wrap(spacing: 8, runSpacing: 8, children: [
              Pill(label: 'PAUSED', icon: Icons.pause),
              Pill(label: 'A VERY LONG CATEGORY NAME', color: AppColors.warning),
              ActivityBadge(Activity.skiing, size: PillSize.small),
            ]),
          ],
        ),
      ),
      const SizedBox(height: 8),
      GlassPanel(onTap: onTap, semanticLabel: 'Glass button', child: const Text('Tappable glass')),
      const SizedBox(height: 8),
      const StatGrid(size: StatSize.hero, columns: 1, tiles: [
        StatTile(label: 'Vertical descent today', value: '12,345', unit: 'm', icon: Icons.south_east, size: StatSize.hero),
      ]),
      const SizedBox(height: 8),
      const StatGrid(tiles: [
        StatTile(label: 'Vertical', value: '12,345', unit: 'm', icon: Icons.south_east),
        StatTile(label: 'Top speed', value: '112.3', unit: 'km/h'),
        StatTile(label: 'Skiing', value: '12h 34m', color: AppColors.skiing),
      ]),
      const SizedBox(height: 8),
      StatGrid(size: StatSize.compact, columns: 3, tiles: [
        const StatTile(label: 'Ski distance', value: '123.4', unit: 'km', size: StatSize.compact),
        StatTile.number(label: 'Lifts', number: 14, format: (v) => v.round().toString(), size: StatSize.compact, onTap: onTap),
        const StatTile(label: 'Max altitude', value: '3,230', unit: 'm', icon: Icons.terrain, size: StatSize.compact),
      ]),
      const SizedBox(height: 8),
      const StatStrip(flex: [5, 7, 7], stats: [
        InlineStat(label: 'Runs', value: '24', color: AppColors.skiing, size: StatSize.hero),
        InlineStat(label: 'Vertical', value: '12,345', unit: 'm', size: StatSize.hero),
        InlineStat(label: 'Top speed', value: '112.3', unit: 'km/h', size: StatSize.hero),
      ]),
      const SizedBox(height: 8),
      const SurfaceCard(
        child: SplitBar(parts: [
          SplitPart(label: 'Skiing', amount: 80, text: '1h 20m', color: AppColors.skiing),
          SplitPart(label: 'On lifts', amount: 0, text: '0s', color: AppColors.lift),
          SplitPart(label: 'Idle', amount: 1, text: '1m', color: AppColors.textFaint),
        ]),
      ),
      const SizedBox(height: 8),
      const SurfaceCard(child: SplitBar(parts: [SplitPart(label: 'Skiing', amount: 0, text: '0s', color: AppColors.skiing)])),
      const SizedBox(height: 8),
      PrimaryButton(label: 'START', icon: Icons.play_arrow_rounded, size: ButtonSize.hero, color: AppColors.start, onPressed: onTap),
      const SizedBox(height: 8),
      PrimaryButton(label: 'Create a group with a long label', icon: Icons.add, size: ButtonSize.glove, onPressed: onTap),
      const SizedBox(height: 8),
      const PrimaryButton(label: 'Disabled', onPressed: null),
      const SizedBox(height: 8),
      SecondaryButton(label: 'Join with a code', icon: Icons.login, onPressed: onTap),
      const SizedBox(height: 8),
      Row(children: [
        SecondaryButton(label: 'Leave', color: AppColors.stop, size: ButtonSize.compact, expand: false, onPressed: onTap),
        const SizedBox(width: 8),
        PrimaryButton(label: 'OK', size: ButtonSize.compact, expand: false, onPressed: onTap),
      ]),
      const SizedBox(height: 8),
      HoldButton(label: 'STOP', hint: 'HOLD TO STOP', icon: Icons.stop_rounded, onConfirmed: onTap),
      const SizedBox(height: 8),
      PulseRing(color: AppColors.stop, child: SurfaceCard(tint: AppColors.stop, child: const Text('Live'))),
      const SizedBox(height: 8),
      ListRow(
        card: true,
        leading: const IconDisc(text: '12', color: AppColors.skiing),
        title: 'Jerusalem · Biolley · Combe de Caron · a very long piste name',
        subtitle: '446 m · 3.2 km · max 59.5 km/h',
        value: '09:42',
        onTap: onTap,
      ),
      const SizedBox(height: 8),
      RowGroup(children: [
        ListRow(leading: const Icon(Icons.terrain), title: 'Altitude correction', subtitle: '51 m subtracted', onTap: onTap),
        ListRow(leading: const Icon(Icons.dns_outlined), title: 'Server', value: 'default', onTap: onTap, chevron: false),
        const ListRow(leading: Icon(Icons.delete_outline), title: 'Delete offline map', enabled: false),
        ListRow(
          leading: const Icon(Icons.share_location),
          title: 'Share my position',
          trailing: Switch(value: true, onChanged: (_) {}),
        ),
      ]),
      const SizedBox(height: 8),
      const InlineBanner(title: 'Sharing with Menuires crew'),
      const SizedBox(height: 8),
      const InlineBanner(tone: BannerTone.success, title: 'Offline map ready', message: '1,234 tiles stored'),
      const SizedBox(height: 8),
      InlineBanner(
        tone: BannerTone.warning,
        title: 'Battery optimisation may stop recording when the screen is off.',
        onTap: onTap,
        actionLabel: 'Fix',
      ),
      const SizedBox(height: 8),
      InlineBanner(tone: BannerTone.error, title: 'GPS stopped responding', onTap: onTap),
      const SizedBox(height: 8),
      const SurfaceCard(
        child: EmptyState(compact: true, icon: Icons.downhill_skiing, title: 'Nothing yet', message: 'It appears here.'),
      ),
      SizedBox(
        height: 420,
        child: EmptyState(
          icon: Icons.calendar_month,
          title: 'No days recorded yet',
          message: 'Press START on the Track tab when you head out.',
          actionLabel: 'Go to Track',
          onAction: onTap,
        ),
      ),
      SwapFade(child: Text('swap', key: ValueKey(onTap == null))),
    ],
  );
}

void main() {
  Future<void> pump(WidgetTester tester, Widget body, {Size size = const Size(412, 892), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: body)));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('with animations off, content that changes size swaps at once and without error', (tester) async {
    Widget host(bool big) => MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            theme: buildTheme(),
            home: Scaffold(
              body: Column(
                children: [
                  SwapFade(child: SizedBox(key: ValueKey(big), height: big ? 200 : 40, child: Text(big ? 'big' : 'small'))),
                  EaseSize(child: SizedBox(height: big ? 120 : 0, width: double.infinity)),
                ],
              ),
            ),
          ),
        );
    await tester.pumpWidget(host(false));
    await tester.pumpWidget(host(true));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('big'), findsOneWidget);
    await tester.pumpWidget(host(false));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale) in const [(Size(320, 568), 1.0), (Size(320, 568), 1.3), (Size(412, 892), 1.0), (Size(412, 892), 1.3)]) {
    testWidgets('every component lays out at ${size.width.toInt()} dp, text scale $scale', (tester) async {
      await pump(tester, gallery(onTap: () {}), size: size, textScale: scale);
      expect(tester.takeException(), isNull);
      // Scroll through all of it: lazily built items must lay out too.
      for (int i = 0; i < 12; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: 'after scroll $i');
      }
    });
  }

  testWidgets('tappable surfaces are buttons to a screen reader and respond to taps', (tester) async {
    final handle = tester.ensureSemantics();
    int taps = 0;
    await pump(
      tester,
      Column(children: [
        SurfaceCard(onTap: () => taps++, child: const Text('Friday 4 December')),
        ListRow(title: 'Server', subtitle: 'default', onTap: () => taps++),
        PrimaryButton(label: 'START', semanticLabel: 'Start recording', onPressed: () => taps++),
        const StatTile(label: 'Top speed', value: '87.5', unit: 'km/h'),
      ]),
    );
    expect(tester.getSemantics(find.text('Friday 4 December')),
        matchesSemantics(label: 'Friday 4 December', isButton: true, hasTapAction: true, isFocusable: true, hasFocusAction: true));
    expect(tester.getSemantics(find.text('Server')),
        matchesSemantics(label: 'Server\ndefault', isButton: true, hasTapAction: true, isFocusable: true, hasFocusAction: true));
    expect(find.bySemanticsLabel('Start recording'), findsOneWidget);
    expect(find.bySemanticsLabel('Top speed: 87.5 km/h'), findsOneWidget);
    await tester.tap(find.text('Friday 4 December'));
    await tester.tap(find.text('Server'));
    await tester.tap(find.text('START'));
    expect(taps, 3);
    handle.dispose();
  });

  testWidgets('HoldButton: fires only after a full hold; a short tap shows it is a hold', (tester) async {
    int fired = 0, accessible = 0;
    await pump(
      tester,
      Center(
        child: HoldButton(
          label: 'STOP',
          hint: 'HOLD TO STOP',
          onConfirmed: () => fired++,
          onAccessibleActivate: () => accessible++,
          semanticLabel: 'Stop recording',
        ),
      ),
    );
    final centre = tester.getCenter(find.byType(HoldButton));

    await tester.tap(find.byType(HoldButton));
    await tester.pump(const Duration(milliseconds: 500));
    expect(fired, 0);

    // Sliding off the button cancels.
    var g = await tester.startGesture(centre);
    await tester.pump(Motion.hold ~/ 2);
    await g.moveBy(const Offset(0, 80));
    await tester.pump(Motion.hold);
    await g.up();
    expect(fired, 0);

    g = await tester.startGesture(centre);
    await tester.pump();
    await tester.pump(Motion.hold + const Duration(milliseconds: 20));
    expect(fired, 1);
    await tester.pump(const Duration(seconds: 1));
    await g.up();
    expect(fired, 1, reason: 'fires once per hold');

    // A screen reader activates it with a (double) tap instead.
    final handle = tester.ensureSemantics();
    await tester.pump();
    tester.semantics.tap(find.semantics.byLabel('Stop recording'));
    expect(accessible, 1);
    expect(fired, 1);
    handle.dispose();
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('AnimatedNumber eases between values and lands exactly', (tester) async {
    Widget at(double v) => Center(child: AnimatedNumber(value: v, format: (x) => x.toStringAsFixed(1)));
    await pump(tester, at(10));
    expect(find.text('10.0'), findsOneWidget);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: at(20))));
    await tester.pump(Motion.number ~/ 3);
    final mid = double.parse(tester.widget<Text>(find.byType(Text)).data!);
    expect(mid, allOf(greaterThan(10.0), lessThan(20.0)));
    await tester.pump(Motion.number);
    expect(find.text('20.0'), findsOneWidget);
  });

  testWidgets('animations are skipped when the system asks for reduced motion', (tester) async {
    Widget at(double v) => MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Center(child: AnimatedNumber(value: v, format: (x) => x.toStringAsFixed(1))),
        );
    await pump(tester, at(10));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: at(20))));
    await tester.pump();
    await tester.pump();
    expect(find.text('20.0'), findsOneWidget);
  });

  testWidgets('haptics use the platform channel and can be switched off', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add('${call.arguments}');
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    Haptics.confirm();
    Haptics.heavy();
    expect(calls, ['HapticFeedbackType.mediumImpact', 'HapticFeedbackType.heavyImpact']);
    Haptics.enabled = false;
    addTearDown(() => Haptics.enabled = true);
    Haptics.confirm();
    expect(calls.length, 2);
  });

  testWidgets('bottom sheet scaffold opens with title, content and actions', (tester) async {
    await pump(
      tester,
      Builder(
        builder: (context) => Center(
          child: PrimaryButton(
            label: 'Open',
            onPressed: () => showAppSheet<void>(
              context,
              title: 'Samantha',
              subtitle: 'On a lift · 40 s ago',
              builder: (_) => const Text('Details'),
              actions: [PrimaryButton(label: 'Show on map', onPressed: () => Navigator.pop(context))],
            ),
          ),
        ),
      ),
      size: const Size(320, 568),
      textScale: 1.3,
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(find.text('Samantha'), findsOneWidget);
    expect(find.text('Details'), findsOneWidget);
    expect(find.text('Show on map'), findsOneWidget);
  });
}
