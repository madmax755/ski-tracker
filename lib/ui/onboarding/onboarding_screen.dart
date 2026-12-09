import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/app.dart';
import '../../services/permissions.dart';
import '../setup/check_card.dart';
import '../setup/checklist.dart';
import '../setup_screen.dart';
import '../theme.dart';
import '../widgets.dart';

/// The first-run introduction: what the app does, your name, the permissions
/// (each asked for after saying why), and what keeps the recording alive in a
/// pocket. Four pages, all of them skippable; [onDone] is called when the
/// last one is finished or "Skip" is pressed.
///
/// Also reachable from Settings ("How it works"), where it simply closes.
class OnboardingScreen extends StatefulWidget {
  final VoidCallback onDone;
  const OnboardingScreen({super.key, required this.onDone});

  static const int pageCount = 4;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> with WidgetsBindingObserver {
  static const _namePage = 1;
  static const _permissionsPage = 2;
  static const _backgroundPage = 3;

  final _pages = PageController();
  late final TextEditingController _name = TextEditingController(text: App.instance.settings.displayName);
  int _page = 0;
  ReliabilityStatus? _status;
  DeviceIdentity? _device;
  String? _fixing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pages.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final status = await Permissions.check();
    final device = await Permissions.device();
    if (!mounted) return;
    setState(() {
      _status = status;
      _device = device;
    });
  }

  Future<void> _fix(CheckItem item) async {
    final action = item.fix;
    if (action == null || _fixing != null) return;
    setState(() => _fixing = item.id);
    try {
      await Permissions.perform(action);
      await _refresh();
    } finally {
      if (mounted) setState(() => _fixing = null);
    }
  }

  /// Keep what was typed, whichever way the name page is left.
  Future<void> _saveName() async {
    final name = _name.text.trim();
    final app = App.instance;
    if (name.isEmpty || name == app.settings.displayName) return;
    await app.friends.renameSelf(name);
  }

  void _goTo(int page) {
    FocusScope.of(context).unfocus();
    if (Motion.reduced(context)) {
      _pages.jumpToPage(page);
    } else {
      _pages.animateToPage(page, duration: Motion.slow, curve: Motion.emphasized);
    }
  }

  Future<void> _next() async {
    if (_page < OnboardingScreen.pageCount - 1) {
      _goTo(_page + 1);
    } else {
      await _finish();
    }
  }

  Future<void> _finish() async {
    FocusScope.of(context).unfocus();
    await _saveName();
    widget.onDone();
  }

  void _onPageChanged(int page) {
    if (_page == _namePage && page != _namePage) _saveName();
    // Having seen the background page here, the user has been walked through
    // the checklist: the Track screen will not open it again after START.
    if (page == _backgroundPage) unawaited(_rememberSetupSeen());
    setState(() => _page = page);
  }

  Future<void> _rememberSetupSeen() async {
    try {
      await App.instance.settings.setSetupSeen();
    } catch (_) {
      // Not stored: the checklist is offered once more after the first START.
    }
  }

  /// Whether the page on screen has a request that is still open.
  bool _asking(RecordingChecklist? list) {
    if (list == null) return false;
    final ids = switch (_page) {
      _permissionsPage => _PermissionsPage.ids,
      _backgroundPage => _BackgroundPage.ids,
      _ => const <String>{},
    };
    return list.checks.any((c) => ids.contains(c.id) && c.state == CheckState.needsAction);
  }

  Future<void> _openChecklist() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupScreen()));
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status, device = _device;
    final list = status == null || device == null
        ? null
        : RecordingChecklist.build(status: status, device: device, confirmed: App.instance.settings.setupConfirmed);
    final last = _page == OnboardingScreen.pageCount - 1;
    // Green and "Ready to ski" only when the checklist would say READY too.
    final allSet = list != null && list.summary.complete;
    return PopScope(
      // Back steps through the pages first.
      canPop: _page == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goTo(_page - 1);
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              _TopBar(
                page: _page,
                onBack: _page == 0 ? null : () => _goTo(_page - 1),
                onSkip: last ? null : _finish,
              ),
              Expanded(
                child: PageView(
                  controller: _pages,
                  onPageChanged: _onPageChanged,
                  children: [
                    const _WelcomePage(),
                    _NamePage(controller: _name, onSubmitted: _next),
                    _PermissionsPage(list: list, fixing: _fixing, onFix: _fix),
                    _BackgroundPage(list: list, fixing: _fixing, onFix: _fix, onOpenChecklist: _openChecklist),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.xl - 4, Space.sm, Space.xl - 4, Space.lg),
                // One loud button at a time: while the page still asks for
                // something, moving on is the quiet choice.
                child: _asking(list)
                    ? SecondaryButton(
                        key: const ValueKey('onboarding-next'),
                        label: last ? 'Finish without it' : 'Not now',
                        size: ButtonSize.glove,
                        onPressed: _next,
                      )
                    : PrimaryButton(
                        key: const ValueKey('onboarding-next'),
                        label: switch (_page) {
                          0 => 'Get started',
                          _ when last => allSet ? 'Ready to ski' : 'Done',
                          _ => 'Continue',
                        },
                        icon: last && allSet ? Icons.check : null,
                        color: last && allSet ? AppColors.start : AppColors.accent,
                        size: ButtonSize.glove,
                        onPressed: _next,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Back, where you are in the four pages, and Skip.
class _TopBar extends StatelessWidget {
  final int page;
  final VoidCallback? onBack;
  final VoidCallback? onSkip;
  const _TopBar({required this.page, required this.onBack, required this.onSkip});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.sm),
        child: Row(
          children: [
            SizedBox(
              width: 72,
              child: Align(
                alignment: Alignment.centerLeft,
                child: onBack == null
                    ? null
                    : IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back), onPressed: onBack),
              ),
            ),
            Expanded(
              child: Semantics(
                label: 'Step ${page + 1} of ${OnboardingScreen.pageCount}',
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (int i = 0; i < OnboardingScreen.pageCount; i++)
                      AnimatedContainer(
                        duration: Motion.of(context),
                        curve: Motion.standard,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == page ? 22 : 8,
                        height: 6,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(3),
                          color: i == page
                              ? AppColors.accent
                              : (i < page ? AppColors.accent.withValues(alpha: 0.45) : AppColors.hairline),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox(
              width: 72,
              child: Align(
                alignment: Alignment.centerRight,
                child: onSkip == null ? null : TextButton(onPressed: onSkip, child: const Text('Skip')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The scrolling body of a page: a headline, a sentence, then [children].
class _Page extends StatelessWidget {
  final Widget? hero;
  final String title;
  final double titleSize;
  final String body;
  final List<Widget> children;
  const _Page({this.hero, required this.title, this.titleSize = 26, required this.body, this.children = const []});

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Space.xl - 4, Space.sm, Space.xl - 4, Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hero != null) ...[
            hero!,
            const SizedBox(height: Space.xl),
          ],
          Semantics(header: true, child: Text(title, style: base.merge(AppType.title).copyWith(fontSize: titleSize))),
          const SizedBox(height: Space.sm),
          Text(body, style: base.merge(AppType.body).copyWith(color: AppColors.textDim)),
          const SizedBox(height: Space.xl - 4),
          ...children,
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 1. What it does
// ---------------------------------------------------------------------------

class _WelcomePage extends StatelessWidget {
  const _WelcomePage();

  @override
  Widget build(BuildContext context) {
    return const _Page(
      hero: _DayProfile(),
      // The app's name, said once, where it is met first.
      title: 'Fall Line',
      titleSize: 34,
      body: 'Your ski day, recorded by itself. Press START in the morning and put the phone away: in the evening '
          'the whole day is there.',
      children: [
        _Point(
          icon: Icons.radio_button_checked,
          color: AppColors.stop,
          title: 'Records with the screen off',
          text: 'In your pocket, all day, with or without signal.',
        ),
        _Point(
          icon: Icons.auto_awesome,
          color: AppColors.skiing,
          title: 'Tells lifts from runs',
          text: 'Nothing to press on the mountain. Runs, vertical and top speed are counted for you.',
        ),
        _Point(
          icon: Icons.lock_outline,
          color: AppColors.start,
          title: 'Stays on your phone',
          text: 'No account needed. Your recorded days stay here unless you export them or choose to back them up.',
        ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String text;
  const _Point({required this.icon, required this.color, required this.title, required this.text});

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: IconDisc(icon: icon, color: color)),
          const SizedBox(width: Space.md + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: base.merge(AppType.heading)),
                const SizedBox(height: Space.xxs),
                Text(text, style: base.merge(AppType.caption).copyWith(fontSize: 15)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A day on the mountain as the app sees it: up in amber, down in cyan.
class _DayProfile extends StatelessWidget {
  const _DayProfile();

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    Widget key(Color color, String label) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 14, height: 4, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: Space.sm - 2),
            Text(label, style: base.merge(AppType.monoLabel).copyWith(letterSpacing: 1.6)),
          ],
        );
    return ExcludeSemantics(
      child: GlassPanel(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ReadoutScale(
              child: Row(
                children: [
                  key(AppColors.lift, 'LIFT'),
                  const SizedBox(width: Space.lg),
                  key(AppColors.skiing, 'RUN'),
                  const Spacer(),
                  const StatusDot(color: AppColors.stop, size: 8),
                  const SizedBox(width: Space.sm - 2),
                  Text('REC', style: base.merge(AppType.monoLabel)),
                ],
              ),
            ),
            const SizedBox(height: Space.md),
            const SizedBox(height: 112, width: double.infinity, child: CustomPaint(painter: _ProfilePainter())),
            const SizedBox(height: Space.md),
            const ReadoutScale(
              child: Row(
                children: [
                  Expanded(child: _Sample(label: 'RUNS', value: '4')),
                  Expanded(flex: 2, child: _Sample(label: 'VERTICAL', value: '3,120', unit: 'm')),
                  Expanded(flex: 2, child: _Sample(label: 'TOP SPEED', value: '62.4', unit: 'km/h')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A made-up read-out under the picture: what a day adds up to.
class _Sample extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  const _Sample({required this.label, required this.value, this.unit});

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, maxLines: 1, style: base.merge(AppType.monoLabel).copyWith(letterSpacing: 1.4)),
        const SizedBox(height: Space.xxs),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            TextSpan(
              text: value,
              style: base.merge(AppType.readoutSm),
              children: [
                if (unit != null) TextSpan(text: ' $unit', style: base.merge(AppType.unit).copyWith(fontSize: 13)),
              ],
            ),
            maxLines: 1,
          ),
        ),
      ],
    );
  }
}

class _ProfilePainter extends CustomPainter {
  const _ProfilePainter();

  /// Altitude (0 valley, 1 summit) at each turning point; even legs are lifts.
  static const _turns = [0.08, 0.72, 0.30, 0.96, 0.18, 0.80, 0.42, 0.90, 0.05];

  @override
  void paint(Canvas canvas, Size size) {
    final rule = Paint()
      ..color = AppColors.hairline
      ..strokeWidth = 1;
    for (int i = 0; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rule);
    }
    // Lifts are short in time and straight; runs take longer and wander.
    const liftShare = 0.38;
    final legs = _turns.length - 1;
    final pair = size.width / (legs / 2);
    double x = 0;
    Offset at(double x, double alt) => Offset(x, size.height * (1 - alt) * 0.92 + size.height * 0.04);
    for (int i = 0; i < legs; i++) {
      final lift = i.isEven;
      final w = pair * (lift ? liftShare : 1 - liftShare);
      final from = at(x, _turns[i]), to = at(x + w, _turns[i + 1]);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = lift ? 2.5 : 3.5
        ..color = lift ? AppColors.lift : AppColors.skiing;
      if (lift) {
        // Dashed, like lifts on the map.
        const dash = 7.0, gap = 5.0;
        final d = to - from;
        final len = d.distance;
        for (double s = 0; s < len; s += dash + gap) {
          canvas.drawLine(from + d * (s / len), from + d * ((s + dash).clamp(0, len) / len), paint);
        }
      } else {
        final path = Path()
          ..moveTo(from.dx, from.dy)
          ..cubicTo(from.dx + w * 0.35, from.dy + (to.dy - from.dy) * 0.05, from.dx + w * 0.45,
              from.dy + (to.dy - from.dy) * 0.95, to.dx, to.dy);
        canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 9
              ..color = AppColors.skiing.withValues(alpha: 0.16)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
        canvas.drawPath(path, paint);
      }
      x += w;
    }
  }

  @override
  bool shouldRepaint(_ProfilePainter oldDelegate) => false;
}

// ---------------------------------------------------------------------------
// 2. Your name
// ---------------------------------------------------------------------------

class _NamePage extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onSubmitted;
  const _NamePage({required this.controller, required this.onSubmitted});

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    return _Page(
      hero: const Align(
        alignment: Alignment.centerLeft,
        child: ExcludeSemantics(child: IconDisc(icon: Icons.groups, size: 72)),
      ),
      title: 'What should friends call you?',
      body: 'If you ski with friends, you can see each other on the piste map. This is the name they see next to you.',
      children: [
        TextField(
          controller: controller,
          maxLength: 32,
          textCapitalization: TextCapitalization.words,
          autocorrect: false,
          textInputAction: TextInputAction.done,
          style: base.merge(AppType.body).copyWith(fontSize: 20),
          // The limit is kept; a "0/32" counter on the only field is noise.
          decoration: const InputDecoration(labelText: 'Your name', hintText: 'Optional', counterText: ''),
          onSubmitted: (_) => onSubmitted(),
        ),
        const SizedBox(height: Space.xs),
        Text(
          'Leave it empty if you ski alone. You can set or change it later in Settings.',
          style: base.merge(AppType.caption),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 3. Permissions, with the reason first
// ---------------------------------------------------------------------------

class _PermissionsPage extends StatelessWidget {
  final RecordingChecklist? list;
  final String? fixing;
  final ValueChanged<CheckItem> onFix;
  const _PermissionsPage({required this.list, required this.fixing, required this.onFix});

  /// What is asked for here; the rest of the checklist is on the next page.
  static const ids = {'location-on', 'location-permission', 'notifications'};

  @override
  Widget build(BuildContext context) {
    final list = this.list;
    final items = list == null
        ? const <CheckItem>[]
        : [
            for (final c in list.checks)
              // "Location is on" is only worth a card when it is not.
              if (ids.contains(c.id) && !(c.id == 'location-on' && c.state == CheckState.done)) c,
          ];
    final base = DefaultTextStyle.of(context).style;
    return _Page(
      title: 'What the app needs, and why',
      body: 'Each button brings up the phone\'s own question. Nothing is asked that recording does not need.',
      children: [
        if (list == null) const Center(child: Padding(padding: EdgeInsets.all(Space.xl), child: CircularProgressIndicator())),
        for (final c in items) ...[
          CheckCard(item: c, calm: true, busy: fixing == c.id, onFix: fixing == null ? () => onFix(c) : null),
          const SizedBox(height: Space.sm + 2),
        ],
        if (list != null) ...[
          const SizedBox(height: Space.xs),
          Text(
            items.any((c) => c.state == CheckState.needsAction)
                ? 'Not now? START asks again the first time you record.'
                : 'That is everything the app needs to record.',
            style: base.merge(AppType.caption),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 4. Staying alive in a pocket
// ---------------------------------------------------------------------------

class _BackgroundPage extends StatelessWidget {
  final RecordingChecklist? list;
  final String? fixing;
  final ValueChanged<CheckItem> onFix;
  final VoidCallback onOpenChecklist;
  const _BackgroundPage({required this.list, required this.fixing, required this.onFix, required this.onOpenChecklist});

  /// What is asked for on this page.
  static const ids = {'battery'};

  @override
  Widget build(BuildContext context) {
    final list = this.list;
    final base = DefaultTextStyle.of(context).style;
    final battery = list?.checks.where((c) => c.id == 'battery').firstOrNull;
    final g = list?.guidance;
    final byHand = list?.manual.where((c) => c.state == CheckState.cantTell).length ?? 0;
    final android = battery != null;
    return _Page(
      title: 'Keep recording in your pocket',
      body: android
          ? 'Phones save battery by stopping apps once the screen is off. For a recording, that means losing '
              'the day, so this is the setting that matters most.'
          : 'An iPhone keeps recording with the screen locked, as long as the app stays open in the background.',
      children: [
        if (list == null) const Center(child: Padding(padding: EdgeInsets.all(Space.xl), child: CircularProgressIndicator())),
        if (battery != null) ...[
          CheckCard(
            item: battery,
            calm: true,
            busy: fixing == battery.id,
            onFix: fixing == null ? () => onFix(battery) : null,
          ),
          const SizedBox(height: Space.sm + 2),
        ],
        if (list != null && g != null) ...[
          SurfaceCard(
            padding: const EdgeInsets.all(Space.lg - 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  byHand == 0
                      ? 'The full checklist'
                      : byHand == 1
                          ? 'One more setting on your ${g.maker}'
                          : '$byHand more settings on your ${g.maker}',
                  style: base.merge(AppType.heading).copyWith(fontSize: 17),
                ),
                const SizedBox(height: Space.xxs),
                Text(
                  byHand == 0
                      ? 'Everything that keeps a recording alive, with what each one is for.'
                      : g.system != null
                          ? '${g.system} has its own battery saving that the app cannot change for you. '
                              'The checklist shows where each setting is.'
                          : 'The checklist shows where it is, and what else is worth knowing.',
                  style: base.merge(AppType.caption),
                ),
                const SizedBox(height: Space.md),
                SecondaryButton(label: 'Open the checklist', icon: Icons.checklist, onPressed: onOpenChecklist),
              ],
            ),
          ),
          const SizedBox(height: Space.lg),
          // The first of the maker's notes is the one about closing the app:
          // what is and is not safe to do while recording.
          // The worry that comes with "turn off battery optimisation".
          const _Note(
            icon: Icons.bolt_outlined,
            text: 'GPS, the part that costs battery, is only on between START and STOP. Press STOP at the '
                'end of the day.',
          ),
          // On an iPhone the maker's first note is the one warning that
          // matters here (do not swipe the app away). Android's points at
          // the checklist's steps, which are not on this page.
          if (!android && g.goodToKnow.isNotEmpty) _Note(text: g.goodToKnow.first),
          const _Note(text: 'The checklist is always in Settings › Background recording.'),
        ],
      ],
    );
  }
}

class _Note extends StatelessWidget {
  final String text;
  final IconData icon;
  const _Note({required this.text, this.icon = Icons.info_outline});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 18, color: AppColors.textDim),
          ),
          const SizedBox(width: Space.md),
          Expanded(
            child: Text(text, style: DefaultTextStyle.of(context).style.merge(AppType.caption)),
          ),
        ],
      ),
    );
  }
}
