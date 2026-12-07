import 'package:material_ui/material_ui.dart';

import '../services/app.dart';
import '../services/permissions.dart';
import 'setup/check_card.dart';
import 'setup/checklist.dart';
import 'setup/interruptions.dart';
import 'theme.dart';
import 'widgets.dart';

export 'setup/checklist.dart' show ChecklistSummary;

/// Everything needed for a recording to survive a whole day in a pocket, as a
/// checklist: what the app can verify (each with one button that fixes it),
/// what has to be set by hand on this make of phone, and what is worth
/// knowing. Checked again every time the app comes back to the front, since
/// most fixes happen in the system's settings.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> with WidgetsBindingObserver {
  ReliabilityStatus? _status;
  DeviceIdentity? _device;
  RecordingInterruptions? _interruptions;

  /// The check whose fix is running.
  String? _fixing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    App.instance.settings.addListener(_onSettings);
    _refresh();
    _loadInterruptions();
  }

  @override
  void dispose() {
    App.instance.settings.removeListener(_onSettings);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _onSettings() {
    if (mounted) setState(() {});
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

  Future<void> _loadInterruptions() async {
    final found = await loadRecentInterruptions(App.instance.db);
    if (mounted && found != null) setState(() => _interruptions = found);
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

  Future<void> _confirm(CheckItem item, bool done) async {
    if (done) Haptics.confirm();
    await App.instance.settings.setSetupConfirmed(item.id, done);
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final device = _device;
    return Scaffold(
      appBar: AppBar(title: const Text('Background recording')),
      body: status == null || device == null
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: _ChecklistView(
                list: RecordingChecklist.build(
                    status: status, device: device, confirmed: App.instance.settings.setupConfirmed),
                device: device,
                interruptions: _interruptions,
                fixing: _fixing,
                onFix: _fix,
                onConfirm: _confirm,
              ),
            ),
    );
  }
}

class _ChecklistView extends StatelessWidget {
  final RecordingChecklist list;
  final DeviceIdentity device;
  final RecordingInterruptions? interruptions;
  final String? fixing;
  final ValueChanged<CheckItem> onFix;
  final void Function(CheckItem item, bool done) onConfirm;

  const _ChecklistView({
    required this.list,
    required this.device,
    required this.interruptions,
    required this.fixing,
    required this.onFix,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final interruptions = this.interruptions;
    final required = list.checks.where((c) => !c.optional).toList();
    final requiredDone = required.where((c) => c.state == CheckState.done).length;
    final manualDone = list.manual.where((c) => c.state == CheckState.done).length;
    final open = [
      ...list.checks.where((c) => c.state == CheckState.needsAction),
      ...list.checks.where((c) => c.state != CheckState.needsAction && c.state != CheckState.done),
    ];
    final done = list.checks.where((c) => c.state == CheckState.done).toList();
    final g = list.guidance;
    final phone = device.android
        ? (g.maker == 'Android' ? 'ON THIS PHONE' : 'ON YOUR ${g.maker.toUpperCase()}')
        : 'ON YOUR IPHONE';
    final about = [device.manufacturer, device.model, device.os].where((s) => s.isNotEmpty).join(' · ');
    final base = DefaultTextStyle.of(context).style;
    return ListView(
      padding: Space.screen,
      children: [
        if (interruptions != null) ...[
          InlineBanner(
            tone: BannerTone.warning,
            icon: Icons.history,
            title: interruptions.title(DateTime.now()),
            message: interruptions.message(android: device.android),
          ),
          const SizedBox(height: Space.sm + 2),
        ],
        _SummaryPanel(list: list, interrupted: interruptions != null),
        const SizedBox(height: Space.xl),
        SectionHeader('CHECKED BY THE APP', trailing: '$requiredDone OF ${required.length}'),
        // What is left to do first, each with its button; what is already
        // set below, together in one quiet card.
        for (final c in open) ...[
          CheckCard(item: c, busy: fixing == c.id, onFix: fixing == null ? () => onFix(c) : null),
          const SizedBox(height: Space.sm + 2),
        ],
        if (done.isNotEmpty) ...[
          _DoneChecks(items: done),
          const SizedBox(height: Space.sm + 2),
        ],
        const SizedBox(height: Space.lg - 2),
        SectionHeader(phone, trailing: list.manual.isEmpty ? null : '$manualDone OF ${list.manual.length}'),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.xs, 0, Space.xs, Space.md),
          child: Text(g.intro, style: base.merge(AppType.caption).copyWith(fontSize: 15)),
        ),
        for (final c in list.manual)
          if (c.state != CheckState.done) ...[
            CheckCard(
              item: c,
              busy: fixing == c.id,
              onFix: fixing == null ? () => onFix(c) : null,
              onConfirm: (done) => onConfirm(c, done),
            ),
            const SizedBox(height: Space.sm + 2),
          ],
        // Ticked off: together in one quiet card, like the checks above,
        // each with a way to take the tick back.
        if (manualDone > 0) ...[
          _DoneChecks(
            items: [for (final c in list.manual) if (c.state == CheckState.done) c],
            onUndo: (c) => onConfirm(c, false),
          ),
          const SizedBox(height: Space.sm + 2),
        ],
        const SizedBox(height: Space.lg - 2),
        const SectionHeader('GOOD TO KNOW'),
        SurfaceCard(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
          child: Column(
            children: [
              for (int i = 0; i < g.goodToKnow.length; i++) ...[
                if (i > 0) const Hairline(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Space.md),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Icon(Icons.info_outline, size: 18, color: AppColors.textDim),
                      ),
                      const SizedBox(width: Space.md),
                      Expanded(
                        child: Text(g.goodToKnow[i],
                            style: base.merge(AppType.caption).copyWith(fontSize: 15, color: AppColors.text)),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (about.isNotEmpty) ...[
          const SizedBox(height: Space.lg),
          Center(
            child: Text(
              about.toUpperCase(),
              textAlign: TextAlign.center,
              style: base.merge(AppType.monoLabel).copyWith(color: AppColors.textFaint, letterSpacing: 1.4),
            ),
          ),
        ],
      ],
    );
  }
}

/// The verdict at the top: ready, or how much is left, with one segment per
/// check so the whole list is seen at a glance.
class _SummaryPanel extends StatelessWidget {
  final RecordingChecklist list;

  /// A recent recording was cut into although nothing may look wrong now.
  final bool interrupted;
  const _SummaryPanel({required this.list, required this.interrupted});

  @override
  Widget build(BuildContext context) {
    final s = list.summary;
    // Nothing looks wrong now, yet the phone cut into a recent recording:
    // do not call that ready.
    final doubt = interrupted && s.toFix == 0;
    final (String pill, IconData icon, Color color) = s.toFix > 0
        ? (s.verdict, Icons.error, AppColors.warning)
        : doubt
            ? ('CHECK AGAIN', Icons.history, AppColors.idle)
            : s.toCheck > 0
                ? (s.verdict, Icons.radio_button_unchecked, AppColors.idle)
                : (s.verdict, Icons.check_circle_outline, AppColors.start);
    // The short label as the headline: "1 setting to check" fits one line,
    // and the sentence under it already says "by hand".
    final headline = doubt && s.complete
        ? 'Everything looks set'
        : s.toFix == 0 && s.toCheck > 0
            ? s.label
            : s.headline;
    // With steps still open, the banner above already says why they matter.
    final detail = doubt && s.complete
        ? 'But a recent recording was still interrupted. Go through the phone settings below once more.'
        : s.detail;
    final base = DefaultTextStyle.of(context).style;
    final segments = [
      for (final c in list.checks)
        if (!c.optional) c.state,
      for (final c in list.manual) c.state,
    ];
    return GlassPanel(
      tint: s.toFix > 0 ? AppColors.warning : (s.complete && !doubt ? AppColors.start : null),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              // The headline under it is the loud part; the pill is the
              // verdict word, the same as on the Track screen.
              child: ExcludeSemantics(child: Pill(label: pill, icon: icon, color: color)),
            ),
            const SizedBox(height: Space.md),
            Text(headline, style: base.merge(AppType.title)),
            const SizedBox(height: Space.xs),
            Text(detail, style: base.merge(AppType.body).copyWith(color: AppColors.textDim)),
            const SizedBox(height: Space.lg),
            ExcludeSemantics(
              child: Row(
                children: [
                  for (int i = 0; i < segments.length; i++) ...[
                    if (i > 0) const SizedBox(width: Space.xs),
                    Expanded(
                      child: AnimatedContainer(
                        duration: Motion.of(context),
                        height: 6,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(3),
                          color: switch (segments[i]) {
                            CheckState.done => AppColors.start,
                            CheckState.needsAction => AppColors.warning,
                            _ => AppColors.textFaint.withValues(alpha: 0.5),
                          },
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Space.sm),
            _Legend(segments: segments),
          ],
        ),
      ),
    );
  }
}

/// What the colours of the bar stand for, with how many of each: "4 SET ·
/// 2 TO FIX · 2 BY HAND". Only the colours in the bar are named.
class _Legend extends StatelessWidget {
  final List<CheckState> segments;
  const _Legend({required this.segments});

  @override
  Widget build(BuildContext context) {
    final done = segments.where((s) => s == CheckState.done).length;
    final toFix = segments.where((s) => s == CheckState.needsAction).length;
    final rest = segments.length - done - toFix;
    final style = DefaultTextStyle.of(context).style.merge(AppType.monoLabel).copyWith(letterSpacing: 1.2);
    Widget key(Color color, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
                width: 8, height: 8, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4))),
            const SizedBox(width: Space.xs + 2),
            Text(text, style: style),
          ],
        );
    return ExcludeSemantics(
      child: Wrap(
        spacing: Space.md,
        runSpacing: Space.xs,
        children: [
          if (done > 0) key(AppColors.start, '$done SET'),
          if (toFix > 0) key(AppColors.warning, '$toFix TO FIX'),
          if (rest > 0) key(AppColors.textFaint, '$rest BY HAND'),
        ],
      ),
    );
  }
}

/// The checks that are already as they should be, as one quiet card: a tick,
/// what is set, and what it does for the recording. By-hand steps ticked off
/// by the user can be taken back with [onUndo].
class _DoneChecks extends StatelessWidget {
  final List<CheckItem> items;
  final ValueChanged<CheckItem>? onUndo;
  const _DoneChecks({required this.items, this.onUndo});

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    return SurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(
        children: [
          for (int i = 0; i < items.length; i++) ...[
            if (i > 0) const Hairline(indent: 38),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Same column as the cards above, so the titles line up.
                  Semantics(label: 'Done', child: const Icon(Icons.check_circle, color: AppColors.start, size: 26)),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(items[i].title, style: base.merge(AppType.heading).copyWith(fontSize: 16)),
                        const SizedBox(height: Space.xxs),
                        Text(
                          // Not counted in "N OF M": say why.
                          items[i].optional
                              ? 'Optional. ${items[i].protects}'
                              : items[i].manual
                                  ? 'Ticked off by you. ${items[i].protects}'
                                  : items[i].protects,
                          style: base.merge(AppType.caption).copyWith(fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                  if (onUndo != null && items[i].manual) ...[
                    const SizedBox(width: Space.xs),
                    UndoTickButton(onPressed: () => onUndo!(items[i])),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
