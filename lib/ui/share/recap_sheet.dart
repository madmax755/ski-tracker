import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../../core/season.dart';
import '../../data/settings.dart';
import '../app_scope.dart';
import '../history/trip_panel.dart';
import '../theme.dart';
import '../widgets.dart';
import 'recap_cards.dart';
import 'recap_model.dart';

/// What the sheet's choices are, shared by the preview and the buttons.
class RecapChoice extends ChangeNotifier {
  RecapFormat format;
  RecapStyle style;
  RecapHero hero;
  bool place;

  final AppSettings _settings;

  RecapChoice._(this._settings,
      {required this.format, required this.style, required this.hero, required this.place});

  /// The choices made last time.
  factory RecapChoice.remembered(AppSettings s) {
    return RecapChoice._(
      s,
      format: RecapFormat.parse(s.recapFormat),
      style: RecapStyle.parse(s.recapStyle),
      hero: RecapHero.parse(s.recapHero),
      place: s.recapPlace,
    );
  }

  void set({RecapFormat? format, RecapStyle? style, RecapHero? hero, bool? place}) {
    this.format = format ?? this.format;
    this.style = style ?? this.style;
    this.hero = hero ?? this.hero;
    this.place = place ?? this.place;
    notifyListeners();
    _settings.setRecapChoice(format: format?.name, style: style?.name, hero: hero?.name, place: place);
  }
}

/// Rasterise the picture under [boundaryKey] to PNG bytes, at
/// [RecapCard.pixelRatio] times its layout size (1080 pixels wide).
Future<Uint8List> renderRecap(GlobalKey boundaryKey, {double pixelRatio = RecapCard.pixelRatio}) async {
  final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: pixelRatio);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// Gather what the day's picture says, then show it with its choices and
/// offer to send or save it.
Future<void> showDayRecapSheet(BuildContext context, {required int day, required DayProfile profile, required DayStats stats}) async {
  final recap = await DayRecap.gather(AppScope.of(context), day: day, profile: profile, stats: stats);
  if (!context.mounted) return;
  final s = recap.stats;
  await _showRecapSheet(
    context,
    title: 'Share your day',
    fileName: 'fall-line-${DateFormat('yyyy-MM-dd').format(recap.date)}.png',
    place: recap.place,
    spoken: 'Picture of your day${recap.place == null ? '' : ' at ${recap.place}'}: the shape of your track, '
        '${formatMetres(s.verticalDescentM)} metres vertical, ${s.runCount} runs, '
        'top speed ${formatSpeed(s.topSpeed)} $speedUnitSpoken',
    card: (c) => DayRecapCard(
      recap: c.place ? recap : recap.withoutPlace(),
      format: c.format,
      style: c.style,
      hero: c.hero,
    ),
  );
}

/// The same for a trip: its days are read first, which takes a moment.
Future<void> showTripRecapSheet(BuildContext context, {required Trip trip, required Iterable<DayEntry> history}) async {
  final recap = await TripRecap.gather(AppScope.of(context), trip, history);
  if (!context.mounted) return;
  final t = recap.totals;
  await _showRecapSheet(
    context,
    title: 'Share your trip',
    fileName: 'fall-line-trip-${DateFormat('yyyy-MM-dd').format(dayFromKey(trip.first))}.png',
    place: recap.place,
    spoken: 'Picture of your trip${recap.place == null ? '' : ' to ${recap.place}'}: ${t.days} days, '
        '${formatMetres(t.verticalM)} metres vertical, ${t.runs} runs, top speed ${formatSpeed(t.topSpeed)} $speedUnitSpoken',
    card: (c) => TripRecapCard(
      recap: c.place ? recap : recap.withoutPlace(),
      format: c.format,
      style: c.style,
      hero: c.hero,
    ),
  );
}

Future<void> _showRecapSheet(
  BuildContext context, {
  required String title,
  required String fileName,
  required String? place,
  required String spoken,
  required Widget Function(RecapChoice) card,
}) {
  // The buttons rasterise exactly what the preview shows.
  final cardKey = GlobalKey();
  final choice = RecapChoice.remembered(AppScope.of(context).settings);
  return showAppSheet<void>(
    context,
    title: title,
    builder: (context) => RecapControls(choice: choice, cardKey: cardKey, place: place, spoken: spoken, card: card),
    actions: [
      Row(
        children: [
          Expanded(child: _SaveButton(cardKey: cardKey, fileName: fileName)),
          const SizedBox(width: Space.sm + 2),
          Expanded(flex: 2, child: _ShareButton(cardKey: cardKey, fileName: fileName)),
        ],
      ),
    ],
  ).whenComplete(choice.dispose);
}

/// The live preview and the choices under it.
class RecapControls extends StatelessWidget {
  final RecapChoice choice;
  final GlobalKey cardKey;
  final String? place;
  final String spoken;
  final Widget Function(RecapChoice) card;
  const RecapControls({
    super.key,
    required this.choice,
    required this.cardKey,
    required this.place,
    required this.spoken,
    required this.card,
  });

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return ListenableBuilder(
      listenable: choice,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The picture as it will be sent: the card is vector, scaled to fit
          // here; it is only turned into pixels when sent.
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: (height * 0.4).clamp(220.0, 440.0)),
            child: Semantics(
              image: true,
              label: spoken,
              excludeSemantics: true,
              child: FittedBox(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(Radii.lg),
                    border: Border.all(color: AppColors.hairline),
                    boxShadow: Glow.overlay,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(Radii.lg - 1),
                    // The boundary is inside the rounding: the exported
                    // picture has square corners and no frame.
                    child: RepaintBoundary(key: cardKey, child: card(choice)),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: Space.lg),
          _Label('Format'),
          SegmentedControl<RecapFormat>(
            options: [for (final f in RecapFormat.values) SegmentOption(value: f, label: f.label)],
            value: choice.format,
            onChanged: (f) => choice.set(format: f),
          ),
          const SizedBox(height: Space.md),
          _Label('Look'),
          SegmentedControl<RecapStyle>(
            options: [
              for (final s in RecapStyle.values)
                SegmentOption(value: s, label: s.label, icon: s == RecapStyle.night ? Icons.dark_mode_outlined : Icons.light_mode_outlined),
            ],
            value: choice.style,
            onChanged: (s) => choice.set(style: s),
          ),
          const SizedBox(height: Space.md),
          _Label('Big number'),
          SegmentedControl<RecapHero>(
            options: [for (final h in RecapHero.values) SegmentOption(value: h, label: h.label)],
            value: choice.hero,
            onChanged: (h) => choice.set(hero: h),
          ),
          if (place != null) ...[
            const SizedBox(height: Space.md),
            Align(
              alignment: Alignment.centerLeft,
              child: ChoicePill(
                label: 'Name the place: $place',
                icon: choice.place ? Icons.place : Icons.location_off_outlined,
                selected: choice.place,
                round: true,
                semanticsHint: choice.place ? 'Leaves the name off the picture' : 'Puts the name on the picture',
                onTap: () => choice.set(place: !choice.place),
              ),
            ),
          ],
          const SizedBox(height: Space.sm),
          Text(
            'No map and no position: only the shape of your track.',
            style: AppType.caption.copyWith(fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  final String text;
  const _Label(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Space.xs + 2),
        child: Text(text.toUpperCase(), style: AppType.label.copyWith(fontSize: 12)),
      );
}

class _ShareButton extends StatefulWidget {
  final GlobalKey cardKey;
  final String fileName;
  const _ShareButton({required this.cardKey, required this.fileName});

  @override
  State<_ShareButton> createState() => _ShareButtonState();
}

class _ShareButtonState extends State<_ShareButton> {
  bool _busy = false;

  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final png = await renderRecap(widget.cardKey);
      final dir = await getTemporaryDirectory();
      final file = File(p.join(dir.path, widget.fileName));
      await file.writeAsBytes(png, flush: true);
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'image/png', name: widget.fileName)],
        // iPad needs an anchor for the share popover.
        sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (e) {
      if (mounted) showSnack(context, 'Could not share: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      PrimaryButton(label: 'Share picture', icon: Icons.ios_share, busy: _busy, onPressed: _share);
}

class _SaveButton extends StatefulWidget {
  final GlobalKey cardKey;
  final String fileName;
  const _SaveButton({required this.cardKey, required this.fileName});

  @override
  State<_SaveButton> createState() => _SaveButtonState();
}

class _SaveButtonState extends State<_SaveButton> {
  bool _busy = false;

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final png = await renderRecap(widget.cardKey);
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Save picture',
        fileName: widget.fileName,
        mimeType: 'image/png',
        bytes: png,
      );
      if (mounted && uri != null) showSnack(context, 'Saved ${widget.fileName}');
    } catch (e) {
      if (mounted) showSnack(context, 'Could not save: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SecondaryButton(label: 'Save', icon: Icons.download, busy: _busy, onPressed: _save);
}
