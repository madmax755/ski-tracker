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
        for (final c in list.checks) ...[
          CheckCard(item: c, busy: fixing == c.id, onFix: fixing == null ? () => onFix(c) : null),
          const SizedBox(height: Space.sm + 2),
        ],
        const SizedBox(height: Space.lg - 2),
        SectionHeader(phone, trailing: list.manual.isEmpty ? null : '$manualDone OF ${list.manual.length}'),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.xs, 0, Space.xs, Space.md),
          child: Text(g.intro, style: base.merge(AppType.caption).copyWith(fontSize: 15)),
        ),
        for (final c in list.manual) ...[
          CheckCard(
            item: c,
            busy: fixing == c.id,
            onFix: fixing == null ? () => onFix(c) : null,
            onConfirm: (done) => onConfirm(c, done),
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
        ? ('NOT READY YET', Icons.error, AppColors.warning)
        : doubt
            ? ('CHECK AGAIN', Icons.history, AppColors.idle)
            : s.toCheck > 0
                ? ('NEARLY READY', Icons.radio_button_unchecked, AppColors.idle)
                : ('ALL SET', Icons.check_circle_outline, AppColors.start);
    final headline = doubt ? 'Everything looks set' : s.headline;
    final detail = doubt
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
              child: ExcludeSemantics(child: Pill(label: pill, icon: icon, color: color, size: PillSize.large)),
            ),
            const SizedBox(height: Space.md + 2),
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
          ],
        ),
      ),
    );
  }
}
