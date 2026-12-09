import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../services/app.dart';
import '../services/export.dart';
import '../services/permissions.dart';
import 'onboarding/onboarding_screen.dart';
import 'settings/about.dart';
import 'settings/account_row.dart';
import 'settings/advanced_screen.dart';
import 'settings/altitude.dart';
import 'settings/haptics_setting.dart';
import 'settings/heart_max.dart';
import 'settings/lift_alerts.dart';
import 'settings/offline_maps_row.dart';
import 'settings/setting_rows.dart';
import 'settings/strava_row.dart';
import 'setup_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// The Settings tab: what a skier may want to change, in calm groups. The
/// developer-ish knobs live one level down, in [AdvancedSettingsScreen].
class SettingsScreen extends StatefulWidget {
  /// Takes the user to the Friends tab (the shell knows how). Without it the
  /// Friends row only says where groups are managed.
  final VoidCallback? onOpenFriends;

  const SettingsScreen({super.key, this.onOpenFriends});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  /// What the phone last said; null until it has answered.
  ReliabilityStatus? _status;
  DeviceIdentity? _device;
  String? _version;
  bool _wasVisible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    loadAppVersion().then((v) {
      if (mounted && v != null) setState(() => _version = v);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The tab stays alive while hidden. Whenever it comes into view, ask the
    // phone again: permissions may have been fixed from the Track tab.
    final visible = Visibility.of(context);
    if (visible && !_wasVisible) _refreshChecklist();
    _wasVisible = visible;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Permissions are changed in the system's settings: look again on return.
    if (state == AppLifecycleState.resumed && _wasVisible) _refreshChecklist();
    // Back from Strava's page in the browser.
    if (state == AppLifecycleState.resumed) App.instance.strava.resume();
  }

  Future<void> _refreshChecklist() async {
    final status = await Permissions.check();
    final device = await Permissions.device();
    if (!mounted) return;
    setState(() {
      _status = status;
      _device = device;
    });
  }

  /// The checklist's verdict for what the phone last said and what has been
  /// ticked off by hand since.
  ChecklistSummary? get _checklist {
    final status = _status, device = _device;
    if (status == null || device == null) return null;
    return ChecklistSummary.of(status, device, confirmed: App.instance.settings.setupConfirmed);
  }

  Future<void> _openChecklist() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupScreen()));
    await _refreshChecklist();
  }

  void _openAdvanced() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AdvancedSettingsScreen()));
  }

  Future<void> _editName() async {
    final app = App.instance;
    final v = await promptText(context, title: 'Your name', initial: app.settings.displayName, maxLength: 32);
    if (v != null && v.isNotEmpty) await app.friends.renameSelf(v);
  }

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([app.settings, app.friends]),
      builder: (context, _) {
        final s = app.settings;
        final group = app.friends.group;
        final groupName = group == null ? null : (app.friends.engine.groupName ?? group.groupName);
        return SafeArea(
          child: ListView(
            padding: Space.screen.copyWith(top: Space.lg),
            children: [
              // Most looked-for first: is the recording safe, then what is
              // changed mid-trip (sharing, maps, directions), then the
              // set-once things.
              SettingsGroup(
                title: 'RECORDING',
                children: [
                  _ChecklistRow(summary: _checklist, onTap: _openChecklist),
                  SwitchRow(
                    icon: Icons.vibration,
                    title: 'Vibration',
                    subtitle: 'A double buzz when you board a lift or start a run, and a tick on buttons',
                    value: s.hapticsEnabled,
                    onChanged: (v) => setHapticsEnabled(s, v),
                  ),
                ],
              ),
              const LiftAlertsGroup(),
              SettingsGroup(
                title: 'FRIENDS',
                children: [
                  ListRow(
                    subtitleLines: 6,
                    leading: const Icon(Icons.badge_outlined),
                    title: 'Name',
                    subtitle: s.displayName.isEmpty ? 'Not set. Friends see it next to you on the map.' : s.displayName,
                    onTap: _editName,
                  ),
                  SwitchRow(
                    icon: Icons.share_location,
                    title: 'Share my position',
                    subtitle: 'Only while recording and in a group',
                    value: s.sharingEnabled,
                    onChanged: (v) => app.friends.setSharing(v),
                  ),
                  ListRow(
                    subtitleLines: 6,
                    leading: const Icon(Icons.groups_outlined),
                    title: groupName ?? 'No group yet',
                    subtitle: groupName == null
                        ? 'Create or join one in the Friends tab'
                        : 'Invite friends or leave the group in the Friends tab',
                    onTap: widget.onOpenFriends,
                  ),
                ],
              ),
              // Saving maps (and pistes) belongs to OfflineMapsScreen; map
              // style and the piste overlay to the map's own layers sheet.
              SettingsGroup(
                title: 'MAP',
                footnote: 'Map style and the piste overlay are under the layers button on the map.',
                children: [
                  SwitchRow(
                    icon: Icons.auto_awesome_outlined,
                    title: 'Piste maps as you go',
                    subtitle: 'Opening the map in an unsaved ski area saves its pistes, lifts and relief (about 10 MB)',
                    value: s.autoPisteMaps,
                    onChanged: s.setAutoPisteMaps,
                  ),
                  const OfflineMapsRow(),
                ],
              ),
              SettingsGroup(
                title: 'DIRECTIONS',
                footnote: 'Worked out on this phone from the saved piste map; nothing is sent. Times are estimates, '
                    'and lift hours are unofficial.',
                children: [
                  SwitchRow(
                    icon: Icons.spa_outlined,
                    title: 'Prefer the easiest way',
                    subtitle: 'Greens and blues over reds and blacks when the detour is worth it, meet-ups included',
                    value: s.routeEasy,
                    onChanged: s.setRouteEasy,
                  ),
                  SwitchRow(
                    icon: Icons.block_rounded,
                    title: 'Avoid blacks',
                    subtitle: 'No black or expert runs, unless there is no other way (then it says so)',
                    value: s.routeAvoidBlack,
                    onChanged: s.setRouteAvoidBlack,
                  ),
                  // Every buzz goes through Vibration: with it off this one
                  // cannot be felt either, so the row says so.
                  SwitchRow(
                    icon: Icons.turn_right_rounded,
                    title: 'Tick at each step',
                    subtitle: s.hapticsEnabled
                        ? 'A short buzz when guidance moves on to the next piste or lift'
                        : 'Needs Vibration, under Recording',
                    value: s.routeStepHaptics && s.hapticsEnabled,
                    onChanged: s.hapticsEnabled ? s.setRouteStepHaptics : null,
                  ),
                  ListRow(
                    subtitleLines: 6,
                    leading: const Icon(Icons.home_outlined),
                    title: 'Home',
                    subtitle: s.home == null
                        ? 'Not set. Press and hold your chalet on the map, then "Save as home".'
                        : 'Saved. One tap in Where to?, and a warning before the last lift home.',
                    trailing: s.home == null
                        ? null
                        : IconButton(
                            tooltip: 'Forget home',
                            constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
                            icon: const Icon(Icons.close, color: AppColors.textDim),
                            onPressed: () async {
                              final ok = await confirm(context,
                                  title: 'Forget home?',
                                  message: 'Directions home and the warning before the last lift go with it.',
                                  action: 'Forget');
                              if (ok) await s.setHome(null);
                            },
                          ),
                    chevron: false,
                  ),
                  if (s.routeRecents.isNotEmpty)
                    ListRow(
                      subtitleLines: 6,
                      leading: const Icon(Icons.history_rounded),
                      title: 'Recent places',
                      subtitle: '${s.routeRecents.length} kept on this phone for Where to?',
                      trailing: TextButton(onPressed: s.clearRouteRecents, child: const Text('Clear')),
                      chevron: false,
                    ),
                ],
              ),
              SettingsGroup(
                title: 'LIFTS AND WEATHER',
                footnote: 'Both are asked only while the app is on screen. Lift status is unofficial: the signs and '
                    'lift staff on the mountain are what counts.',
                children: [
                  SwitchRow(
                    icon: Icons.rule,
                    title: 'Open lifts and pistes',
                    subtitle: 'Three Valleys only: closed ones are barred on the map. Sends no position.',
                    value: s.slopeStatusEnabled,
                    onChanged: s.setSlopeStatusEnabled,
                  ),
                  SwitchRow(
                    icon: Icons.cloud_outlined,
                    title: 'Mountain weather',
                    subtitle: 'On the Track screen. Sends Open\u2011Meteo the ski area\'s position, to about 1 km.',
                    value: s.weatherEnabled,
                    onChanged: s.setWeatherEnabled,
                  ),
                ],
              ),
              SettingsGroup(
                title: 'UNITS AND HEIGHTS',
                children: [
                  SwitchRow(
                    icon: Icons.speed,
                    title: 'Miles and mph',
                    subtitle: 'Speeds in mph and distances in miles. Heights stay in metres.',
                    value: s.useMiles,
                    onChanged: (v) async {
                      await s.setUseMiles(v);
                      // Every screen that shows a speed or a distance, built or kept alive.
                      void rebuild(Element e) {
                        e.markNeedsBuild();
                        e.visitChildren(rebuild);
                      }

                      WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
                    },
                  ),
                  ListRow(
                    subtitleLines: 6,
                    leading: const Icon(Icons.terrain),
                    title: 'Altitude',
                    subtitle: altitudeSummary(),
                    onTap: () => showAltitudeSheet(context, onOpenAdvanced: _openAdvanced),
                  ),
                ],
              ),
              SettingsGroup(
                title: 'HEALTH',
                footnote: 'Heart rate shows up once the watch\'s own app has synced. It stays on this phone: '
                    'nothing is sent anywhere, unless you upload a day to Strava yourself.',
                children: [
                  SwitchRow(
                    icon: Icons.favorite_border,
                    title: healthStoreName,
                    subtitle: 'Heart rate from your watch on each day and run. Each ski day is saved there as a workout.',
                    value: s.healthEnabled,
                    onChanged: (v) async {
                      if (!v) {
                        await s.setHealthEnabled(false);
                        return;
                      }
                      final ok = await App.instance.health.connect();
                      if (ok) {
                        await s.setHealthEnabled(true);
                      } else if (context.mounted) {
                        showSnack(context, App.instance.health.problem ?? 'Could not connect to the health data.');
                      }
                    },
                  ),
                  if (s.healthEnabled)
                    ListRow(
                      subtitleLines: 6,
                      leading: const Icon(Icons.monitor_heart_outlined),
                      title: 'Maximum heart rate',
                      subtitle: heartMaxSummary(),
                      onTap: () => showHeartMaxSheet(context),
                    ),
                ],
              ),
              const StravaSettings(),
              const _DataSection(),
              SettingsGroup(
                title: 'ABOUT',
                children: [
                  ListRow(
                    subtitleLines: 6,
                    leading: const Icon(Icons.downhill_skiing),
                    title: appDisplayName,
                    subtitle: [if (_version != null) 'Version $_version', 'No account needed, no adverts'].join(' · '),
                  ),
                  ListRow(
                    subtitleLines: 6,
                    leading: const Icon(Icons.school_outlined),
                    title: 'How it works',
                    subtitle: 'The short introduction, again',
                    onTap: () => Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (route) => OnboardingScreen(onDone: () => Navigator.of(route).pop()))),
                  ),
                  ListRow(
                    subtitleLines: 6,
                    leading: const Icon(Icons.outbox_outlined),
                    title: 'What leaves this phone',
                    subtitle: 'Every server the app talks to, and what it tells them',
                    onTap: () => showDataFlowsSheet(context, s, accounts: app.account.available),
                  ),
                  ListRow(
                    subtitleLines: 6,
                    leading: const Icon(Icons.public),
                    title: 'Map and data credits',
                    subtitle: 'OpenStreetMap, Open-Meteo and others',
                    onTap: () => showCreditsSheet(context, baseTileUrl: s.baseTileUrl),
                  ),
                  ListRow(
                    subtitleLines: 6,
                    leading: const Icon(Icons.description_outlined),
                    title: 'Open-source licences',
                    onTap: () => showAppLicences(context, version: _version),
                  ),
                ],
              ),
              RowGroup(
                children: [
                  ListRow(
                    subtitleLines: 6,
                    leading: const Icon(Icons.tune),
                    title: 'Advanced',
                    subtitle: 'Friends server, map source, fixed altitude correction',
                    onTap: _openAdvanced,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The entry to the background checklist, with its live verdict: a green
/// "Ready", or in amber how many things are left.
class _ChecklistRow extends StatelessWidget {
  /// Null while the phone is still being asked.
  final ChecklistSummary? summary;
  final VoidCallback onTap;
  const _ChecklistRow({required this.summary, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final (IconData icon, Color color, String status) = s == null
        ? (Icons.verified_user_outlined, AppColors.textDim, 'Checking…')
        : s.toFix > 0
            ? (Icons.gpp_maybe_outlined, AppColors.warning, s.label)
            : s.toCheck > 0
                ? (Icons.verified_user_outlined, AppColors.textDim, s.label)
                : (Icons.verified_user, AppColors.start, s.label);
    final base = DefaultTextStyle.of(context).style;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () {
              Haptics.tick();
              onTap();
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Sizes.glove),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                child: Row(
                  children: [
                    Icon(icon, color: color, size: 24),
                    const SizedBox(width: Space.md + 2),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Background recording', style: base.merge(AppType.heading).copyWith(fontSize: 17)),
                          const SizedBox(height: Space.xxs),
                          Text(
                            status,
                            key: const ValueKey('checklist-status'),
                            style: base.merge(AppType.caption).copyWith(
                                  color: s != null && (s.toFix > 0 || s.complete) ? color : AppColors.textDim,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: Space.xs),
                    const Icon(Icons.chevron_right, color: AppColors.textFaint, size: 24),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// YOUR DATA
// ---------------------------------------------------------------------------

class _DataSection extends StatefulWidget {
  const _DataSection();

  @override
  State<_DataSection> createState() => _DataSectionState();
}

class _DataSectionState extends State<_DataSection> {
  /// The action in progress ('export' or 'diagnostics') and its progress text.
  String? _busy;
  String? _exportProgress;

  @override
  void initState() {
    super.initState();
    // Whether the app's server has accounts: asked once, and again when the
    // server set in Advanced changes.
    App.instance.settings.addListener(_checkAccounts);
    _checkAccounts();
  }

  @override
  void dispose() {
    App.instance.settings.removeListener(_checkAccounts);
    super.dispose();
  }

  void _checkAccounts() => App.instance.account.check();

  Future<void> _share(ExportFile f, {required String mimeType, required String subject}) async {
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(ShareParams(
      files: [XFile(f.file.path, mimeType: mimeType, name: f.name)],
      subject: subject,
      // iPad needs an anchor for the share popover.
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    ));
  }

  Future<void> _exportAll() async {
    if (_busy != null) return;
    final app = App.instance;
    setState(() {
      _busy = 'export';
      _exportProgress = 'Preparing…';
    });
    try {
      final f = await writeExportArchive(
        db: app.db,
        dir: await getTemporaryDirectory(),
        diagnostics: await appDiagnosticsText(app),
        onProgress: (done, total) {
          if (mounted) setState(() => _exportProgress = 'Writing day ${done < total ? done + 1 : total} of $total…');
        },
      );
      if (!mounted) return;
      if (f.days == 0) {
        showSnack(context, 'No recorded days yet.');
        return;
      }
      await _share(f, mimeType: 'application/zip', subject: 'Fall Line: Ski Tracker: ${f.days} recorded ${f.days == 1 ? 'day' : 'days'}');
    } catch (e) {
      if (mounted) showSnack(context, 'Could not export: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = null;
          _exportProgress = null;
        });
      }
    }
  }

  Future<void> _shareDiagnostics() async {
    if (_busy != null) return;
    final app = App.instance;
    setState(() => _busy = 'diagnostics');
    try {
      final f = await writeDiagnosticsFile(await getTemporaryDirectory(), await appDiagnosticsText(app));
      if (!mounted) return;
      await _share(f, mimeType: 'text/plain', subject: 'Fall Line: Ski Tracker diagnostics');
    } catch (e) {
      if (mounted) showSnack(context, 'Could not share diagnostics: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = App.instance.account;
    return ListenableBuilder(listenable: account, builder: (context, _) => _group(account.available, account.signedIn));
  }

  /// [accounts]: the server offers them, so the Account row is shown.
  Widget _group(bool accounts, bool signedIn) {
    return SettingsGroup(
      title: 'YOUR DATA',
      footnote: signedIn
          ? 'Your days are on this phone and, backed up, on the app\'s server. An export is a copy of your own: '
              'one zip to keep wherever you like.'
          : accounts
              ? 'Your days are kept only on this phone. Sign in to an account to back them up, or export them '
                  'now and then, so a lost or broken phone does not take the trip with it.'
              : 'Your days are kept only on this phone. Export them now and then, so a lost or broken phone '
                  'does not take the trip with it.',
      children: [
        if (accounts) const AccountRow(),
        ListRow(
          subtitleLines: 6,
          leading: _busy == 'export' ? const RowSpinner() : const Icon(Icons.archive_outlined),
          title: 'Export all days',
          subtitle: _exportProgress ?? 'One zip with a GPX track of every recorded day',
          chevron: false,
          enabled: _busy == null || _busy == 'export',
          onTap: _busy == null ? _exportAll : null,
        ),
        ListRow(
          subtitleLines: 6,
          leading: _busy == 'diagnostics' ? const RowSpinner() : const Icon(Icons.bug_report_outlined),
          title: 'Share diagnostics',
          subtitle: 'A log of what the recorder did, for when a recording went wrong',
          chevron: false,
          enabled: _busy == null || _busy == 'diagnostics',
          onTap: _busy == null ? _shareDiagnostics : null,
        ),
      ],
    );
  }
}
