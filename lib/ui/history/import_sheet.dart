
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day_import.dart';
import '../../core/format.dart';
import '../../data/database.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';

/// A file the user chose, not read yet.
class PickedImport {
  final String name;
  final Future<Uint8List> Function() read;
  const PickedImport(this.name, this.read);
}

/// Lets the user choose files. An empty list: nothing chosen.
typedef PickImports = Future<List<PickedImport>> Function();

/// The system's file browser. Any file can be chosen: phones do not know
/// what a `.gpx` is, and a filter would grey them all out.
Future<List<PickedImport>> pickImportsWithSystemPicker() async {
  List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(dialogTitle: 'Choose GPX files');
  } catch (_) {
    // Android may put the app aside while its file browser is open; the
    // choice then comes back by another door, which the plugin keeps.
    final lost = await _lostPick();
    if (lost == null || lost.isEmpty) rethrow;
    files = lost;
  }
  return [for (final f in files) PickedImport(f.name, f.readAsBytes)];
}

/// What was chosen in a file browser whose answer did not reach
/// [FilePicker.pickFiles] (Android only); null when there is nothing.
Future<List<PlatformFile>?> _lostPick() async {
  try {
    // Only the Android implementation has it, and its class is not exported.
    final dynamic lost = await (FilePickerPlatform.instance as dynamic).retrieveLostData();
    final files = lost?.files;
    return files is List ? files.whereType<PlatformFile>().toList() : null;
  } catch (_) {
    return null;
  }
}

/// A picker failure in a few words for the sheet: the plugin's code where it
/// gave one, so that a report of it says something.
String pickProblemDetail(Object e) {
  if (e is PlatformException) {
    return switch (e.code) {
      'already_active' => 'The file browser is still open from before. Close Fall Line fully and open it again.',
      'unknown_path' => 'Android did not hand the file over. Copy it to Downloads on this phone, then choose it there.',
      'out_of_memory' => 'The file is too large to read.',
      _ => 'Try again, or copy the file to Downloads on this phone first. (${e.code})',
    };
  }
  return 'Try again, or copy the file to Downloads on this phone first. (${e.runtimeType})';
}

/// Open the import sheet. [onImported] is called once files have been
/// stored (also when the sheet was closed while that was running). Completes
/// with the days that were added when the sheet is closed with "Done".
Future<List<int>> showImportSheet(BuildContext context, {PickImports? pick, VoidCallback? onImported}) async {
  final days = await showModalBottomSheet<List<int>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (context) => ImportSheet(pick: pick ?? pickImportsWithSystemPicker, onImported: onImported),
  );
  return days ?? const [];
}

enum _Stage { intro, reading, preview, writing, done }

/// What became of one file when it was stored.
sealed class _Written {
  const _Written();
}

final class _Stored extends _Written {
  final ImportWrite write;
  const _Stored(this.write);
}

final class _NotStored extends _Written {
  final String why;
  const _NotStored(this.why);
}

/// Bring in days recorded elsewhere: explain, choose files, show what is in
/// them and what would be added, and only then write.
class ImportSheet extends StatefulWidget {
  final PickImports pick;
  final VoidCallback? onImported;
  const ImportSheet({super.key, required this.pick, this.onImported});

  @override
  State<ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends State<ImportSheet> with AppState<ImportSheet> {
  _Stage _stage = _Stage.intro;
  String? _problem;
  String? _problemDetail;
  int _step = 0, _steps = 0;
  List<ImportFile> _files = const [];
  final Map<ImportFile, _Written> _written = {};

  List<int> get _addedDays => {
        for (final w in _written.values.whereType<_Stored>()) ...w.write.imported,
      }.toList()
        ..sort();

  int get _toAdd => {
        for (final f in _files)
          for (final d in f.importable) d.day,
      }.length;

  Future<void> _choose() async {
    final List<PickedImport> picked;
    try {
      picked = await widget.pick();
    } catch (e) {
      if (mounted) {
        setState(() {
          _problem = 'Could not get the file from the file browser';
          _problemDetail = pickProblemDetail(e);
        });
      }
      return;
    }
    if (!mounted || picked.isEmpty) return;
    setState(() {
      _stage = _Stage.reading;
      _problem = null;
      _step = 0;
      _steps = picked.length;
      _written.clear();
    });
    final files = <ImportFile>[];
    for (final file in picked) {
      // Reading and classifying a day takes a moment: let the progress show.
      await Future<void>.delayed(Duration.zero);
      try {
        files.addAll(readImport(file.name, await file.read(), classifier: app.tracking.classifier));
      } catch (_) {
        files.add(ImportFile.rejected(file.name, 'Could not be read'));
      }
      if (!mounted) return;
      setState(() => _step++);
    }
    try {
      await planImport(
        files,
        storedOn: app.db.recordingSpans,
        activeStarts: await app.db.activeSessionStarts(),
        liveDay: app.tracking.isRecording ? app.tracking.today : null,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _stage = _Stage.intro;
          _problem = 'Could not read what is already stored: $e';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _files = files;
      _stage = _Stage.preview;
    });
  }

  Future<void> _import() async {
    final todo = [
      for (final f in _files)
        if (f.importable.isNotEmpty) f,
    ];
    setState(() {
      _stage = _Stage.writing;
      _step = 0;
      _steps = todo.length;
    });
    // Runs to the end even if the sheet is swiped away meanwhile: the user
    // asked for all of these files.
    for (final file in todo) {
      await Future<void>.delayed(Duration.zero);
      if (app.tracking.isRecording && file.days.any((d) => d.day == app.tracking.today)) {
        // A recording was started while this sheet was open.
        _written[file] = const _NotStored('A recording is running on this day now. Nothing of this file was added.');
      } else {
        try {
          // One transaction per file; the database decides again, day by
          // day, against what is stored at this moment.
          _written[file] = _Stored(await app.db.importRecordings(file.recordings));
        } catch (e) {
          _written[file] = _NotStored('Could not be stored, so nothing of this file was added ($e)');
        }
      }
      if (mounted) setState(() => _step++);
    }
    final days = _addedDays;
    try {
      final points = _written.values.whereType<_Stored>().fold<int>(0, (n, w) => n + w.write.points);
      await app.db.insertEvent(DateTime.now().millisecondsSinceEpoch, 'app', 'import',
          'Imported ${days.length} days, $points points from ${todo.length} files');
      // Today's numbers on the Track tab, if today was among them.
      if (days.contains(app.tracking.today)) await app.tracking.reloadToday();
    } catch (_) {
      // The days are stored; the log line and the refresh are extras.
    }
    // Signed in to an account, the new days are backed up like any other.
    unawaited(app.account.daysChanged());
    widget.onImported?.call();
    if (mounted) setState(() => _stage = _Stage.done);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _stage != _Stage.writing,
      child: switch (_stage) {
        _Stage.intro => _intro(),
        _Stage.reading => _busy('Reading files', 'Reading $_step of $_steps…'),
        _Stage.preview => _preview(),
        _Stage.writing => _busy('Importing', 'Storing $_step of $_steps…'),
        _Stage.done => _done(),
      },
    );
  }

  Widget _intro() {
    return SheetScaffold(
      title: 'Import days',
      subtitle: 'Bring in days recorded elsewhere, so your season and personal bests are complete.',
      actions: [
        PrimaryButton(label: 'Choose files', icon: Icons.folder_open, onPressed: _choose),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_problem != null) ...[
            InlineBanner(
                tone: BannerTone.error,
                title: _problem!,
                message: _problemDetail ?? 'Try again, or copy the file to Downloads on this phone first.'),
            const SizedBox(height: Space.md),
          ],
          const _Fact(Icons.route_outlined, 'GPX files', 'From another ski app, a watch or a GPS logger. Several at once is fine.'),
          const _Fact(Icons.inventory_2_outlined, 'This app\'s own export',
              'The zip from "Export all days" in Settings, for example after reinstalling.'),
          const _Fact(Icons.verified_user_outlined, 'Nothing you have is changed',
              'You see what is in each file before anything is added. Days that overlap a recording already stored are skipped.'),
        ],
      ),
    );
  }

  Widget _busy(String title, String line) {
    return SheetScaffold(
      title: title,
      child: Semantics(
        liveRegion: true,
        label: line,
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(line, style: AppType.body),
            const SizedBox(height: Space.md),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: _steps == 0 ? 0 : _step / _steps,
                minHeight: 4,
                color: AppColors.accent,
                backgroundColor: AppColors.textFaint.withValues(alpha: 0.25),
              ),
            ),
            const SizedBox(height: Space.lg),
          ],
        ),
      ),
    );
  }

  Widget _preview() {
    final add = _toAdd;
    final skipped = _files.fold<int>(0, (n, f) => n + f.days.where((d) => d.status != ImportDayStatus.ok).length);
    final unusable = _files.where((f) => f.isRejected).length;
    final summary = [
      if (skipped > 0) '$skipped ${skipped == 1 ? 'day' : 'days'} skipped',
      if (unusable > 0) '$unusable ${unusable == 1 ? 'file' : 'files'} cannot be used',
    ].join(' · ');
    return SheetScaffold(
      title: add == 0 ? 'Nothing to add' : '$add ${add == 1 ? 'day' : 'days'} to add',
      subtitle: summary.isEmpty ? 'Nothing has been stored yet.' : '$summary. Nothing has been stored yet.',
      actions: [
        if (add > 0)
          PrimaryButton(label: 'Import $add ${add == 1 ? 'day' : 'days'}', icon: Icons.file_download_outlined, onPressed: _import),
        SecondaryButton(label: add > 0 ? 'Choose other files' : 'Choose files', icon: Icons.folder_open, onPressed: _choose),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_problem != null) ...[
            InlineBanner(tone: BannerTone.error, title: _problem!),
            const SizedBox(height: Space.md),
          ],
          for (final f in _files) _FileCard(file: f),
        ],
      ),
    );
  }

  Widget _done() {
    final days = _addedDays;
    final failed = _written.values.whereType<_NotStored>().length;
    return SheetScaffold(
      title: days.isEmpty ? 'Nothing was added' : '${days.length} ${days.length == 1 ? 'day' : 'days'} added',
      subtitle: days.isEmpty
          ? null
          : 'They are in History now; their runs, vertical and records are worked out as the list fills in.',
      actions: [
        PrimaryButton(label: 'Done', icon: Icons.check, onPressed: () => Navigator.of(context).pop(days)),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (failed > 0) ...[
            InlineBanner(
              tone: BannerTone.error,
              title: '$failed ${failed == 1 ? 'file' : 'files'} could not be stored',
              message: 'Nothing of ${failed == 1 ? 'it was' : 'them was'} added. Your other days are untouched.',
            ),
            const SizedBox(height: Space.md),
          ],
          for (final f in _files)
            if (_written.containsKey(f)) _FileCard(file: f, written: _written[f]),
        ],
      ),
    );
  }
}

/// One line of the explanation: what can be imported, what happens.
class _Fact extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  const _Fact(this.icon, this.title, this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.lg),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconDisc(icon: icon, size: 40),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppType.body.copyWith(fontWeight: FontWeight.w700, color: AppColors.text)),
                  const SizedBox(height: Space.xxs),
                  Text(text, style: AppType.caption),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A file and what is in it: its days with their numbers and whether they
/// will be (or, with [written], were) added, or why the file cannot be used.
class _FileCard extends StatelessWidget {
  final ImportFile file;
  final _Written? written;
  const _FileCard({required this.file, this.written});

  @override
  Widget build(BuildContext context) {
    final (stored, refused) = switch (written) {
      _Stored(:final write) => (write, null),
      _NotStored(:final why) => (null, why),
      null => (null, null),
    };
    final rejected = file.rejection ?? refused;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      child: SurfaceCard(
        tint: rejected != null ? AppColors.stop : null,
        padding: const EdgeInsets.fromLTRB(14, Space.md, 14, Space.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(rejected != null ? Icons.error_outline : Icons.description_outlined,
                    size: Sizes.iconSm, color: rejected != null ? AppColors.stop : AppColors.textDim),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Text(file.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.caption.copyWith(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            if (rejected != null) ...[
              const SizedBox(height: Space.xs),
              Text(rejected, style: AppType.body.copyWith(color: AppColors.text)),
            ] else ...[
              for (final d in file.days) ...[
                const SizedBox(height: Space.sm),
                _DayLine(day: d, written: stored?.days[d.day]),
              ],
              for (final note in file.notes) ...[
                const SizedBox(height: Space.sm),
                Text(note, style: AppType.caption),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// One day of a file: the date and what the app makes of it.
class _DayLine extends StatelessWidget {
  final ImportDay day;

  /// What the database did with it, once the import has run.
  final ImportDayStatus? written;
  const _DayLine({required this.day, this.written});

  @override
  Widget build(BuildContext context) {
    final clock = DateFormat('HH:mm');
    String hm(int ms) => clock.format(DateTime.fromMillisecondsSinceEpoch(ms));
    final status = written ?? day.status;
    final ok = status == ImportDayStatus.ok;
    final s = day.stats;
    final clash = day.clash;
    final reason = switch (status) {
      ImportDayStatus.ok => null,
      ImportDayStatus.recordingNow => 'This day is being recorded right now',
      ImportDayStatus.alreadyStored => day.isDuplicate || (written != null && clash == null)
          ? 'Already in your history'
          : clash == null
              ? 'Overlaps a recording already stored'
              : 'Overlaps a recording already stored (${hm(clash.firstTime)}–${hm(clash.lastTime)})',
    };
    final date = DateFormat('EEE d MMM yyyy').format(dayFromKey(day.day));
    final numbers = '${s.runCount} ${s.runCount == 1 ? 'run' : 'runs'} · ${formatMetres(s.verticalDescentM)} m · '
        '${formatSpeed(s.topSpeed)} $speedUnit';
    final recorded = '${hm(day.firstTime)}–${hm(day.lastTime)} · ${formatDuration(day.durationMs)} · '
        '${NumberFormat.decimalPattern().format(day.points)} points';
    return Semantics(
      label: '$date. ${ok ? (written != null ? 'Added' : 'Will be added') : 'Skipped: $reason'}. $numbers. $recorded',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Hairline(),
          const SizedBox(height: Space.sm),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(date, style: AppType.heading.copyWith(color: ok ? AppColors.text : AppColors.textDim)),
              ok
                  ? Pill(
                      label: written != null ? 'ADDED' : 'NEW',
                      icon: written != null ? Icons.check : Icons.add,
                      color: AppColors.start)
                  : const Pill(label: 'SKIPPED', icon: Icons.block, color: AppColors.warning),
            ],
          ),
          const SizedBox(height: Space.xs),
          if (reason != null) ...[
            Text(reason, style: AppType.body.copyWith(color: AppColors.warning)),
            const SizedBox(height: Space.xxs),
          ],
          Text(numbers,
              style: AppType.body.copyWith(
                  fontWeight: FontWeight.w700, fontFeatures: AppType.tabular, color: ok ? AppColors.text : AppColors.textDim)),
          const SizedBox(height: Space.xxs),
          Text(recorded, style: AppType.caption.copyWith(fontFeatures: AppType.tabular)),
        ],
      ),
    );
  }
}
