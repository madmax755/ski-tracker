import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/tile_math.dart';
import '../data/settings.dart';
import '../services/app.dart';
import '../services/export.dart';
import '../services/tile_cache.dart';
import 'setup_screen.dart';
import 'theme.dart';
import 'widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  ({int files, int bytes})? _usage;

  /// The data action in progress ('export' or 'diagnostics') and its progress text.
  String? _busy;
  String? _exportProgress;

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

  static const _spinner = SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3));

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([app.settings, app.downloader, app.pistes]),
      builder: (context, _) {
        final s = app.settings;
        final dl = app.downloader;
        final usage = _usage;
        return SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(6, 8, 6, 24),
            children: [
              _header('Recording'),
              ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: const Text('Background recording checklist'),
                subtitle: const Text('Permissions, battery optimisation, OnePlus tips'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.terrain),
                title: const Text('Altitude correction'),
                subtitle: Text(s.geoidOffsetIsManual
                    ? 'Fixed: ${s.geoidOffsetM.toStringAsFixed(0)} m subtracted from GPS altitude. '
                        'Clear the value to make it automatic again.'
                    : defaultTargetPlatform == TargetPlatform.android
                        ? 'Automatic: GPS height is converted to height above sea level for where you are '
                            '(about 52 m less in the Alps). Tap to set a fixed value instead.'
                        : 'Not needed: this phone already reports height above sea level. '
                            'Tap to set a fixed value anyway.'),
                onTap: () async {
                  final v = await promptText(context,
                      title: 'Metres to subtract',
                      initial: s.geoidOffsetIsManual ? s.geoidOffsetM.toStringAsFixed(0) : '',
                      hint: 'Empty = automatic',
                      maxLength: 5);
                  if (v == null) return;
                  final d = double.tryParse(v.replaceAll(',', '.'));
                  if (v.isEmpty) {
                    await s.setGeoidOffset(null);
                  } else if (d != null && d.abs() <= 200) {
                    await s.setGeoidOffset(d);
                  } else {
                    return;
                  }
                  // The recorder keeps one correction per recording.
                  if (context.mounted && app.tracking.isRecording) {
                    showSnack(context, 'Used from your next recording on.');
                  }
                },
              ),
              _header('Friends'),
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text('Display name'),
                subtitle: Text(s.displayName.isEmpty ? 'Not set' : s.displayName),
                onTap: () async {
                  final v = await promptText(context, title: 'Your name', initial: s.displayName, maxLength: 32);
                  if (v != null && v.isNotEmpty) await app.friends.renameSelf(v);
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.share_location),
                title: const Text('Share my position'),
                subtitle: const Text('Only while recording and in a group'),
                value: s.sharingEnabled,
                onChanged: (v) => app.friends.setSharing(v),
              ),
              ListTile(
                leading: const Icon(Icons.dns_outlined),
                title: const Text('Server'),
                subtitle: Text(s.serverUrl),
                onTap: () async {
                  if (app.friends.inGroup) {
                    showSnack(context, 'Leave the group before changing the server.');
                    return;
                  }
                  final v = await promptText(context, title: 'Server URL', initial: s.serverUrl, maxLength: 120);
                  if (v != null) await s.setServerUrl(v);
                },
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('Create, join or leave a group in the Friends tab.',
                    style: TextStyle(fontSize: 13, color: AppColors.textDim)),
              ),
              _header('Map'),
              SwitchListTile(
                secondary: const Icon(Icons.layers_outlined),
                title: const Text('Piste overlay'),
                subtitle: const Text('OpenSnowMap pistes and lifts'),
                value: s.showPisteOverlay,
                onChanged: s.setShowPisteOverlay,
              ),
              if (dl.isRunning)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Downloading Three Valleys… ${dl.progress.done} / ${dl.progress.total}',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: dl.progress.total == 0 ? null : dl.progress.done / dl.progress.total,
                        minHeight: 8,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${dl.progress.downloaded} new · ${dl.progress.skipped} stored · ${dl.progress.failed} failed',
                              style: const TextStyle(fontSize: 13, color: AppColors.textDim),
                            ),
                          ),
                          TextButton(onPressed: dl.cancel, child: const Text('Stop')),
                        ],
                      ),
                    ],
                  ),
                )
              else
                ListTile(
                  leading: const Icon(Icons.download_for_offline_outlined),
                  title: const Text('Download Three Valleys for offline'),
                  subtitle: Text(usage == null
                      ? 'Map tiles are also stored as you view them'
                      : 'Stored: ${usage.files} tiles, ${(usage.bytes / 1048576).toStringAsFixed(1)} MB'),
                  onTap: _downloadArea,
                ),
              ListTile(
                leading: app.pistes.busy
                    ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3))
                    : const Icon(Icons.signpost_outlined),
                title: const Text('Piste and lift names'),
                subtitle: Text(app.pistes.index == null
                    ? 'Not downloaded. Used to name your runs.'
                    : '${app.pistes.pisteCount} pistes, ${app.pistes.liftCount} lifts'
                        '${app.pistes.downloadedAt == null ? '' : ' · ${DateFormat('d MMM').format(app.pistes.downloadedAt!)}'}'
                        ' · tap to update'),
                onTap: app.pistes.busy ? null : _downloadPistes,
              ),
              ListTile(
                leading: const Icon(Icons.map_outlined),
                title: const Text('Base map tile URL'),
                subtitle: Text(s.baseTileUrl, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () async {
                  final v = await promptText(context,
                      title: 'Tile URL ({z}/{x}/{y})', initial: s.baseTileUrl, maxLength: 200);
                  if (v != null) await s.setBaseTileUrl(v);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Delete offline map'),
                enabled: !dl.isRunning && (usage?.files ?? 0) > 0,
                onTap: _clearTiles,
              ),
              _header('Your data'),
              ListTile(
                leading: _busy == 'export' ? _spinner : const Icon(Icons.archive_outlined),
                title: const Text('Export all days'),
                subtitle: Text(_exportProgress ?? 'One zip file with a GPX track for every recorded day, to keep or send'),
                onTap: _busy == null ? _exportAll : null,
              ),
              ListTile(
                leading: _busy == 'diagnostics' ? _spinner : const Icon(Icons.bug_report_outlined),
                title: const Text('Share diagnostics'),
                subtitle: const Text('A text log of what the recorder did, to find out why a recording went wrong'),
                onTap: _busy == null ? _shareDiagnostics : null,
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Text(
                  'Ski Tracker 1.0 · Map data © OpenStreetMap contributors, piste overlay © OpenSnowMap.org. '
                  'Your tracks stay on this phone; only your live position is sent to your group while sharing.',
                  style: TextStyle(fontSize: 13, color: AppColors.textDim),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _header(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text.toUpperCase(),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: AppColors.accent)),
      );
}
