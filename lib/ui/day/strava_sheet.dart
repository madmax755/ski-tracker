import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/day_profile.dart';
import '../../core/heart_rate.dart';
import '../../core/motion_classifier.dart';
import '../../core/strava_file.dart';
import '../../services/app.dart';
import '../../services/strava.dart';
import '../settings/about.dart' show healthStoreName;
import '../settings/strava_row.dart';
import '../share/recap_model.dart' show placeOf;
import '../theme.dart';
import '../widgets.dart';

/// Send to Strava: the day as one Alpine Ski (or Snowboard) activity.
///
/// With a Strava account connected (Settings), one tap uploads it. Without,
/// the file is saved or shared for strava.com/upload/select: Strava's phone
/// app opens no files, and it does not take ski days from Health Connect or
/// Apple Health.
Future<void> showStravaSheet(BuildContext context,
    {required int day, required List<TrackAnalysis> sessions, required DayStats stats, required DayProfile profile}) {
  return showAppSheet<void>(
    context,
    title: 'Send to Strava',
    subtitle: 'The whole day as one activity. Nothing is sent until you tap Upload.',
    builder: (_) => StravaSheet(day: day, sessions: sessions, stats: stats, profile: profile),
  );
}

class StravaSheet extends StatefulWidget {
  final int day;
  final List<TrackAnalysis> sessions;
  final DayStats stats;
  final DayProfile profile;

  /// Where the day was skied; looked up when not given.
  final String? place;

  const StravaSheet(
      {super.key, required this.day, required this.sessions, required this.stats, required this.profile, this.place});

  @override
  State<StravaSheet> createState() => _StravaSheetState();
}

class _StravaSheetState extends State<StravaSheet> {
  final TextEditingController _name = TextEditingController();
  late StravaSport _sport = StravaSport.parse(App.instance.settings.stravaSport);
  String? _place;
  bool _nameEdited = false;

  /// Upload in progress: what it is doing, and how far.
  StravaStage? _stage;
  double _progress = 0;
  String? _error;
  int? _uploaded;
  bool _busy = false;

  StravaService get _strava => App.instance.strava;

  List<StravaTrack> get _tracks => [for (final s in widget.sessions) if (s.points.isNotEmpty) StravaTrack.of(s)];

  HeartSeries get _heart => App.instance.health.dayOf(widget.day);

  String get _description => stravaDescription(widget.stats);

  @override
  void initState() {
    super.initState();
    _place = widget.place;
    _name.text = _defaultName;
    _name.addListener(() => _nameEdited = _name.text != _defaultName);
    _strava.check();
    if (_place == null) {
      placeOf(widget.profile).then((v) {
        if (!mounted || v == null) return;
        setState(() {
          _place = v;
          if (!_nameEdited) _name.text = _defaultName;
        });
      }, onError: (_) {});
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String get _defaultName => stravaActivityName(widget.stats, place: _place, sport: _sport);

  String get _title => _name.text.trim().isEmpty ? _defaultName : _name.text.trim();

  ({String gpx, StravaFileFacts facts}) _build() =>
      buildStravaGpx(_tracks, name: _title, description: _description, heart: _heart);

  /// What the file carries: built again only when the heart rate changes.
  StravaFileFacts? _factsCache;
  HeartSeries? _factsHeart;

  StravaFileFacts _facts() {
    final heart = _heart;
    if (_factsCache == null || !identical(heart, _factsHeart)) {
      _factsHeart = heart;
      _factsCache = _build().facts;
    }
    return _factsCache!;
  }

  void _setSport(StravaSport s) {
    setState(() {
      final keep = _nameEdited;
      _sport = s;
      if (!keep) _name.text = _defaultName;
    });
    App.instance.settings.setStravaSport(s.name);
  }

  Future<void> _upload() async {
    if (_busy) return;
    final tracks = _tracks;
    if (tracks.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _stage = StravaStage.sending;
      _progress = 0;
    });
    try {
      final id = await _strava.upload(
        day: widget.day,
        gpx: _build().gpx,
        fileName: stravaFileName(widget.day),
        name: _title,
        description: _description,
        sportType: _sport.apiName,
        externalId: stravaExternalId(widget.day, tracks.first.points.first.t),
        onStage: (stage, v) {
          if (!mounted) return;
          setState(() {
            _stage = stage;
            _progress = v;
          });
        },
      );
      if (mounted) setState(() => _uploaded = id);
    } on StravaException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not upload: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _stage = null;
        });
      }
    }
  }

  Future<File> _writeFile() async {
    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, stravaFileName(widget.day)));
    await file.writeAsString(_build().gpx, flush: true);
    return file;
  }

  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await _writeFile();
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'application/gpx+xml', name: stravaFileName(widget.day))],
        subject: _title,
        sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (e) {
      if (mounted) showSnack(context, 'Could not share: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final name = stravaFileName(widget.day);
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Save the Strava file',
        fileName: name,
        mimeType: 'application/gpx+xml',
        bytes: utf8.encode(_build().gpx),
      );
      if (mounted && uri != null) showSnack(context, 'Saved $name');
    } catch (e) {
      if (mounted) showSnack(context, 'Could not save: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyText() async {
    await Clipboard.setData(ClipboardData(text: '$_title\n\n$_description'));
    if (mounted) showSnack(context, 'Title and description copied');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_strava, App.instance.health, App.instance.settings]),
      builder: (context, _) {
        final base = DefaultTextStyle.of(context).style;
        final facts = _facts();
        final link = _strava.link;
        final sent = _uploaded ?? App.instance.settings.stravaSent[widget.day];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              maxLength: 120,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Title on Strava', counterText: ''),
            ),
            const SizedBox(height: Space.md),
            SegmentedControl<StravaSport>(
              options: [for (final s in StravaSport.values) SegmentOption(value: s, label: s.label)],
              value: _sport,
              onChanged: _busy ? null : _setSport,
            ),
            const SizedBox(height: Space.md),
            _Fact(Icons.route_outlined, 'The track of the day, lifts included. Strava leaves lift time out of a '
                'ski day\'s totals itself.'),
            _Fact(
                Icons.terrain,
                facts.barometer
                    ? 'Heights from this phone\'s barometer, as the app shows them.'
                    : 'Heights from Strava\'s own map: this phone measured no air pressure, and GPS heights are rougher.'),
            if (facts.heartPoints > 0) _Fact(Icons.favorite_border, 'Heart rate from your watch.'),
            _Fact(Icons.notes, _description.replaceAll('\n', ' · ')),
            const SizedBox(height: Space.md),
            if (sent != null) ...[
              Row(
                children: [
                  const Icon(Icons.check_circle, color: AppColors.start, size: 20),
                  const SizedBox(width: Space.sm),
                  Expanded(child: Text(_uploaded != null ? 'On Strava now.' : 'This day is on Strava already.', style: base.merge(AppType.body))),
                  ViewOnStravaLink(activityId: sent),
                ],
              ),
              const SizedBox(height: Space.sm),
            ],
            if (_error != null) ...[
              InlineBanner(tone: BannerTone.error, title: 'Not uploaded', message: _error),
              const SizedBox(height: Space.sm),
            ],
            if (_stage != null) ...[
              Text(
                _stage == StravaStage.sending ? 'Sending to Strava…' : 'Strava is making the activity…',
                style: base.merge(AppType.caption),
              ),
              const SizedBox(height: Space.xs),
              ProgressBar(value: _stage == StravaStage.sending ? _progress : null),
              const SizedBox(height: Space.md),
            ],
            ..._direct(link, sent),
            const SizedBox(height: Space.lg),
            Text('AS A FILE', style: base.merge(AppType.label)),
            const SizedBox(height: Space.xs),
            Text(
              'Strava\'s phone app does not open files, and it does not pick up ski days saved to '
              '$healthStoreName by other apps. A file is uploaded at strava.com/upload/select, best from a '
              'computer: choose the file, check the sport says ${_sport.label}, and save.',
              style: base.merge(AppType.caption),
            ),
            const SizedBox(height: Space.md),
            SecondaryButton(label: 'Save the file', icon: Icons.save_alt, onPressed: _busy ? null : _save),
            const SizedBox(height: Space.sm),
            SecondaryButton(label: 'Share the file', icon: Icons.ios_share, onPressed: _busy ? null : _share),
            const SizedBox(height: Space.sm),
            Wrap(
              spacing: Space.sm,
              children: [
                TextButton(onPressed: _copyText, child: const Text('Copy title and description')),
                TextButton(
                  onPressed: () => _strava.launch(Uri.parse(stravaUploadPage)),
                  child: const Text('Open the upload page'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  /// The upload itself, or what stands in its way.
  List<Widget> _direct(StravaLink link, int? sent) {
    switch (link) {
      case StravaLink.connected:
        return [
          PrimaryButton(
            label: _busy && _stage != null ? 'Uploading…' : (sent == null ? 'Upload to Strava' : 'Upload again'),
            icon: Icons.upload,
            busy: _busy && _stage != null,
            onPressed: _busy ? null : _upload,
          ),
        ];
      case StravaLink.disconnected:
        return [
          Text('Connect your Strava account once, and a day goes up with one tap.',
              style: DefaultTextStyle.of(context).style.merge(AppType.caption)),
          const SizedBox(height: Space.sm),
          StravaConnectButton(onPressed: _strava.connect),
          if (_strava.problem != null) ...[
            const SizedBox(height: Space.xs),
            Text(_strava.problem!, style: AppType.caption.copyWith(color: AppColors.warning)),
          ],
        ];
      case StravaLink.connecting:
        return [
          Row(
            children: [
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Text('Waiting for Strava. Allow access there, then come back.',
                    style: DefaultTextStyle.of(context).style.merge(AppType.caption)),
              ),
              TextButton(onPressed: _strava.cancelConnect, child: const Text('Cancel')),
            ],
          ),
        ];
      case StravaLink.checking:
      case StravaLink.unavailable:
        return const [];
    }
  }
}

/// One thing the activity carries.
class _Fact extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Fact(this.icon, this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Space.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: Icon(icon, size: 18, color: AppColors.textDim)),
            const SizedBox(width: Space.sm),
            Expanded(child: Text(text, style: DefaultTextStyle.of(context).style.merge(AppType.caption))),
          ],
        ),
      );
}
