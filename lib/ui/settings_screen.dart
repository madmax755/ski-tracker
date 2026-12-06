import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/tile_math.dart';
import '../data/settings.dart';
import '../services/app.dart';
import '../services/export.dart';
import '../services/permissions.dart';
import '../services/tile_cache.dart';
import 'onboarding/onboarding_screen.dart';
import 'settings/about.dart';
import 'settings/advanced_screen.dart';
import 'settings/altitude.dart';
import 'settings/haptics_setting.dart';
import 'settings/setting_rows.dart';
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
              SettingsGroup(
                title: 'YOU',
                children: [
                  ListRow(
                    leading: const Icon(Icons.badge_outlined),
                    title: 'Name',
                    subtitle: s.displayName.isEmpty ? 'Not set. Friends see it next to you on the map.' : s.displayName,
                    onTap: _editName,
                  ),
                ],
              ),
              SettingsGroup(
                title: 'RECORDING',
                children: [
                  _ChecklistRow(summary: _checklist, onTap: _openChecklist),
                  ListRow(
                    leading: const Icon(Icons.terrain),
                    title: 'Altitude',
                    subtitle: altitudeSummary(),
                    onTap: () => showAltitudeSheet(context, onOpenAdvanced: _openAdvanced),
                  ),
                ],
              ),
              SettingsGroup(
                title: 'FRIENDS',
                children: [
                  SwitchRow(
                    icon: Icons.share_location,
                    title: 'Share my position',
                    subtitle: 'Only while recording and in a group',
                    value: s.sharingEnabled,
                    onChanged: (v) => app.friends.setSharing(v),
                  ),
                  ListRow(
                    leading: const Icon(Icons.groups_outlined),
                    title: groupName ?? 'No group yet',
                    subtitle: groupName == null
                        ? 'Create or join one in the Friends tab'
                        : 'Invite friends or leave the group in the Friends tab',
                    onTap: widget.onOpenFriends,
                  ),
                ],
              ),
              // ---- MAP ----------------------------------------------------
              // Everything about map downloads is in _MapSection, on purpose:
              // once OfflineMapsScreen exists, this whole widget becomes one
              // "Offline maps" row that pushes it (see the note on the class).
              const _MapSection(),
              SettingsGroup(
                title: 'DISPLAY AND FEEL',
                children: [
                  SwitchRow(
                    icon: Icons.vibration,
                    title: 'Vibration',
                    subtitle: 'A double buzz when you board a lift or start a run, and a tick on buttons',
                    value: s.hapticsEnabled,
                    onChanged: (v) => setHapticsEnabled(s, v),
                  ),
                  // CONDITIONS SWITCH GOES HERE: a SwitchRow for the weather
                  // "Conditions" card (icon, title, subtitle, value, onChanged),
                  // exactly like the one above.
                  //
                  // UNITS GO HERE: a ListRow whose subtitle is the current
                  // choice (metric / imperial) and whose onTap opens a sheet.
                ],
              ),
              const _DataSection(),
              SettingsGroup(
                title: 'ABOUT',
                footnote: 'Your tracks stay on this phone. Only your live position is sent to your group, '
                    'and only while you are recording with sharing on.',
                children: [
                  ListRow(
                    leading: const Icon(Icons.downhill_skiing),
                    title: appDisplayName,
                    subtitle: 'Free and private. No account, no adverts.',
                    value: _version,
                  ),
                  ListRow(
                    leading: const Icon(Icons.school_outlined),
                    title: 'How it works',
                    subtitle: 'The short introduction, again',
                    onTap: () => Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (route) => OnboardingScreen(onDone: () => Navigator.of(route).pop()))),
                  ),
                  ListRow(
                    leading: const Icon(Icons.public),
                    title: 'Map and data credits',
                    subtitle: 'OpenStreetMap, OpenSnowMap and others',
                    onTap: () => showCreditsSheet(context, baseTileUrl: s.baseTileUrl),
                  ),
                  ListRow(
                    leading: const Icon(Icons.description_outlined),
                    title: 'Open-source licences',
                    onTap: () => showAppLicences(context, version: _version),
                  ),
                ],
              ),
              RowGroup(
                children: [
                  ListRow(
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
/// "All set", or in amber how many things are left.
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
                          const SizedBox(height: Space.xxs),
                          Text('What keeps the day recording in your pocket', style: base.merge(AppType.caption)),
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
// MAP
//
// TO SWAP AFTER THE OFFLINE-MAPS BRANCH MERGES: delete _MapSection and put
// this in its place in SettingsScreen.build:
//
//   SettingsGroup(title: 'MAP', children: [
//     SwitchRow(icon: Icons.layers_outlined, title: 'Piste overlay', ...),   // keep, from below
//     ListRow(
//       leading: const Icon(Icons.download_for_offline_outlined),
//       title: 'Offline maps',
//       onTap: () => Navigator.of(context)
//           .push(MaterialPageRoute<void>(builder: (_) => const OfflineMapsScreen())),
//     ),
//   ]),
//
// Nothing outside this class touches the tile store, the downloader or the
// piste service. The download flow itself is as it was.
// ---------------------------------------------------------------------------

class _MapSection extends StatefulWidget {
  const _MapSection();

  @override
  State<_MapSection> createState() => _MapSectionState();
}

class _MapSectionState extends State<_MapSection> {
  ({int files, int bytes})? _usage;

  static const _minZoom = 11;
  static const _maxZoom = 16;

  @override
  void initState() {
    super.initState();
    _refreshUsage();
  }

  Future<void> _refreshUsage() async {
    final u = await App.instance.tiles.usage();
    if (mounted) setState(() => _usage = u);
  }

  Future<void> _downloadArea() async {
    final app = App.instance;
    final layers = [
      DownloadLayer('base', app.settings.baseTileUrl),
      const DownloadLayer('pistes', pisteTileUrl),
    ];
    final count = AreaDownloader.tileCount(threeValleysBounds, _minZoom, _maxZoom, layers.length);
    final ok = await confirm(
      context,
      title: 'Download Three Valleys?',
      message: 'This fetches about $count map tiles (zoom $_minZoom–$_maxZoom, base map + piste overlay) '
          'for Courchevel, Méribel, Les Menuires, Val Thorens and Orelle.\n\n'
          'Expect roughly 80–150 MB and 15–25 minutes. Use Wi-Fi and keep the app open. '
          'Downloads are throttled to be polite to the free tile servers; '
          'tiles you already have are skipped, so you can stop and resume.',
      action: 'Download',
    );
    if (!ok) return;
    // Piste and lift names come along too (one small request).
    if (app.pistes.index == null) _downloadPistes(silent: true);
    await app.downloader.download(threeValleysBounds, _minZoom, _maxZoom, layers);
    await _refreshUsage();
    if (!mounted) return;
    final p = app.downloader.progress;
    showSnack(
      context,
      p.failed == 0 && !p.cancelled
          ? 'Offline map ready (${p.downloaded} downloaded, ${p.skipped} already stored)'
          : 'Stopped: ${p.downloaded} downloaded, ${p.failed} failed. Run it again to fetch the rest.',
    );
  }

  Future<void> _downloadPistes({bool silent = false}) async {
    try {
      await App.instance.pistes.download();
      if (mounted && !silent) showSnack(context, 'Piste and lift names updated');
    } catch (e) {
      if (mounted && !silent) showSnack(context, 'Could not fetch piste data: $e');
    }
  }

  Future<void> _clearTiles() async {
    final ok = await confirm(context,
        title: 'Delete offline map?', message: 'All stored map tiles will be removed.', action: 'Delete', destructive: true);
    if (!ok) return;
    await App.instance.tiles.clear();
    await _refreshUsage();
  }

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([app.settings, app.downloader, app.pistes]),
      builder: (context, _) {
        final s = app.settings;
        final dl = app.downloader;
        final usage = _usage;
        final stored = (usage?.files ?? 0) > 0;
        return SettingsGroup(
          title: 'MAP',
          children: [
            SwitchRow(
              icon: Icons.layers_outlined,
              title: 'Piste overlay',
              subtitle: 'Pistes and lifts drawn on the map',
              value: s.showPisteOverlay,
              onChanged: s.setShowPisteOverlay,
            ),
            if (dl.isRunning)
              _DownloadProgress(downloader: dl)
            else
              ListRow(
                leading: const Icon(Icons.download_for_offline_outlined),
                title: 'Download Three Valleys for offline',
                subtitle: usage == null || !stored
                    ? 'The map is also stored as you look at it'
                    : 'Stored: ${usage.files} tiles, ${(usage.bytes / 1048576).toStringAsFixed(1)} MB',
                onTap: _downloadArea,
              ),
            ListRow(
              leading: app.pistes.busy ? const RowSpinner() : const Icon(Icons.signpost_outlined),
              title: 'Piste and lift names',
              subtitle: app.pistes.index == null
                  ? 'Not downloaded yet. They put a name to each of your runs.'
                  : '${app.pistes.pisteCount} pistes, ${app.pistes.liftCount} lifts'
                      '${app.pistes.downloadedAt == null ? '' : ' · ${DateFormat('d MMM').format(app.pistes.downloadedAt!)}'}'
                      ' · tap to update',
              chevron: false,
              onTap: app.pistes.busy ? null : _downloadPistes,
            ),
            ListRow(
              leading: const Icon(Icons.delete_outline),
              title: 'Delete offline map',
              subtitle: stored ? 'Frees the space; the map loads again as you look at it' : 'Nothing stored',
              enabled: !dl.isRunning && stored,
              chevron: false,
              onTap: _clearTiles,
            ),
          ],
        );
      },
    );
  }
}

class _DownloadProgress extends StatelessWidget {
  final AreaDownloader downloader;
  const _DownloadProgress({required this.downloader});

  @override
  Widget build(BuildContext context) {
    final p = downloader.progress;
    final base = DefaultTextStyle.of(context).style;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Downloading Three Valleys… ${p.done} / ${p.total}',
              style: base.merge(AppType.heading).copyWith(fontSize: 16)),
          const SizedBox(height: Space.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: p.total == 0 ? null : p.done / p.total, minHeight: 8),
          ),
          const SizedBox(height: Space.xs),
          Row(
            children: [
              Expanded(
                child: Text('${p.downloaded} new · ${p.skipped} stored · ${p.failed} failed',
                    style: base.merge(AppType.caption).copyWith(fontSize: 13)),
              ),
              TextButton(onPressed: downloader.cancel, child: const Text('Stop')),
            ],
          ),
        ],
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
      await _share(f, mimeType: 'application/zip', subject: 'Ski Tracker: ${f.days} recorded ${f.days == 1 ? 'day' : 'days'}');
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
      await _share(f, mimeType: 'text/plain', subject: 'Ski Tracker diagnostics');
    } catch (e) {
      if (mounted) showSnack(context, 'Could not share diagnostics: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsGroup(
      title: 'YOUR DATA',
      children: [
        ListRow(
          leading: _busy == 'export' ? const RowSpinner() : const Icon(Icons.archive_outlined),
          title: 'Export all days',
          subtitle: _exportProgress ?? 'One zip file with a GPX track for every recorded day, to keep or send',
          chevron: false,
          enabled: _busy == null || _busy == 'export',
          onTap: _busy == null ? _exportAll : null,
        ),
        ListRow(
          leading: _busy == 'diagnostics' ? const RowSpinner() : const Icon(Icons.bug_report_outlined),
          title: 'Share diagnostics',
          subtitle: 'A text log of what the recorder did, to find out why a recording went wrong',
          chevron: false,
          enabled: _busy == null || _busy == 'diagnostics',
          onTap: _busy == null ? _shareDiagnostics : null,
        ),
      ],
    );
  }
}
