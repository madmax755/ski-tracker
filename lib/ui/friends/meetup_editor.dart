import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/friends/models.dart';
import '../../core/friends/whereabouts.dart';
import '../../core/motion_classifier.dart';
import '../../core/map_way.dart';
import '../../services/app.dart';
import '../ski_map.dart' show fallbackMapCenter;
import '../theme.dart';
import '../widgets.dart';
import 'distance.dart';
import 'friend_view.dart';
import 'kit.dart';
import 'map_point_picker.dart';
import 'place_search.dart';
import 'places.dart';

/// A place to meet, before it is sent.
class MeetupPlace {
  final double lat;
  final double lon;

  /// A name for it when there is an obvious one ("Masse 1").
  final String? name;

  /// How it was chosen, in a few words ("Where you are now").
  final String how;
  const MeetupPlace({required this.lat, required this.lon, this.name, required this.how});
}

enum _When { none, in15, in30, in60, at }

/// Set or change the group's meet-up point: a place (here, a named lift or
/// piste, or a point on the map), an optional name and an optional time.
/// Pops with true once the group has it.
class MeetupEditorScreen extends StatefulWidget {
  /// A place to start from (a friend's position).
  final MeetupPlace? initialPlace;

  /// The meet-up being changed, if any.
  final MeetPoint? current;

  /// For tests: the zoom the map picker opens at.
  final double pickerZoom;

  const MeetupEditorScreen({super.key, this.initialPlace, this.current, this.pickerZoom = 15});

  @override
  State<MeetupEditorScreen> createState() => _MeetupEditorScreenState();
}

class _MeetupEditorScreenState extends State<MeetupEditorScreen> {
  MeetupPlace? _place;
  final _label = TextEditingController();

  /// True once the user typed a name: a newly picked place no longer renames it.
  bool _labelEdited = false;
  _When _when = _When.none;
  TimeOfDay? _at;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final c = widget.current;
    if (widget.initialPlace != null) {
      _setPlace(widget.initialPlace!);
    } else if (c != null) {
      _place = MeetupPlace(lat: c.lat, lon: c.lon, name: c.label, how: 'The current meet-up point');
      _label.text = c.label ?? '';
      _labelEdited = c.label != null;
      final t = c.timeLocal;
      if (t != null && t.isAfter(DateTime.now())) {
        _when = _When.at;
        _at = TimeOfDay.fromDateTime(t);
      }
    }
  }

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  MyPosition? get _me {
    final fix = App.instance.tracking.lastFix;
    return fix == null ? null : MyPosition(fix.lat, fix.lon, fix.alt);
  }

  void _setPlace(MeetupPlace p) {
    _place = p;
    _error = null;
    if (!_labelEdited) _label.text = p.name ?? '';
  }

  Whereabouts? _whereAt(double lat, double lon, {Activity activity = Activity.idle}) {
    final index = App.instance.pistes.index;
    return index == null ? null : describeWhereabouts(index, lat: lat, lon: lon, activity: activity, pisteRangeM: 80);
  }

  void _useHere() {
    final me = _me;
    if (me == null) return;
    final where = _whereAt(me.lat, me.lon);
    setState(() => _setPlace(MeetupPlace(lat: me.lat, lon: me.lon, name: where?.name, how: 'Where you are now')));
  }

  Future<void> _search() async {
    final index = App.instance.pistes.index;
    if (index == null) return;
    final picked = await Navigator.of(context)
        .push<NamedPlace>(MaterialPageRoute(builder: (_) => PlaceSearchScreen(index: index, me: _me)));
    if (picked == null || !mounted) return;
    // A lift has two ends and a piste is long: show the suggested point on
    // the map so what gets sent is the spot the user means.
    final point = await _pickOnMap(LatLng(picked.lat, picked.lon), title: picked.name);
    if (point == null || !mounted) return;
    setState(() => _setPlace(MeetupPlace(
          lat: point.lat,
          lon: point.lon,
          name: picked.name,
          how: switch (picked.way) { Lift(:final type) => type.label, Piste() => 'Piste' },
        )));
  }

  Future<PickedPoint?> _pickOnMap(LatLng start, {String title = 'Where to meet'}) {
    return Navigator.of(context).push<PickedPoint>(MaterialPageRoute(
      builder: (_) => MapPointPickerScreen.pick(initial: start, title: title, zoom: widget.pickerZoom),
    ));
  }

  Future<void> _map() async {
    final p = _place;
    final me = _me;
    final start = p != null
        ? LatLng(p.lat, p.lon)
        : me != null
            ? LatLng(me.lat, me.lon)
            : fallbackMapCenter;
    final point = await _pickOnMap(start);
    if (point == null || !mounted) return;
    setState(() => _setPlace(MeetupPlace(lat: point.lat, lon: point.lon, name: point.where?.name, how: 'Picked on the map')));
  }

  /// The chosen time as a moment: minutes from now land on the next round
  /// five minutes ("12:25", not "12:22"); a clock time that has just passed
  /// means today, one long past means it was meant for after midnight.
  DateTime? _time(DateTime now) {
    DateTime round(DateTime t) {
      final m = (t.minute / 5).ceil() * 5;
      return DateTime(t.year, t.month, t.day, t.hour).add(Duration(minutes: m));
    }

    switch (_when) {
      case _When.none:
        return null;
      case _When.in15:
        return round(now.add(const Duration(minutes: 15)));
      case _When.in30:
        return round(now.add(const Duration(minutes: 30)));
      case _When.in60:
        return round(now.add(const Duration(minutes: 60)));
      case _When.at:
        final at = _at;
        if (at == null) return null;
        var t = DateTime(now.year, now.month, now.day, at.hour, at.minute);
        if (t.isBefore(now.subtract(const Duration(minutes: 10)))) t = t.add(const Duration(days: 1));
        return t;
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _at ?? TimeOfDay.fromDateTime(DateTime.now().add(const Duration(minutes: 30))),
      helpText: 'Meet at',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _at = picked;
      _when = _When.at;
      _error = null;
    });
  }

  Future<void> _send() async {
    final p = _place;
    if (p == null || _sending) return;
    final now = DateTime.now();
    final time = _time(now);
    if (time != null && time.difference(now) > const Duration(hours: 12)) {
      setState(() => _error = 'That time is more than 12 hours away. Pick one later today.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final label = _label.text.trim();
      await App.instance.friends.setMeetup(lat: p.lat, lon: p.lon, label: label.isEmpty ? null : label, time: time);
      Haptics.confirm();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      Haptics.reject();
      if (mounted) setState(() => _error = friendlyFriendsError(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    final me = _me;
    final p = _place;
    final hereWhere = me == null
        ? null
        : _whereAt(me.lat, me.lon, activity: app.tracking.isRecording ? app.tracking.activity : Activity.idle);
    final now = DateTime.now();
    final time = _time(now);
    final rel = p == null || me == null
        ? null
        : relativePosition(fromLat: me.lat, fromLon: me.lon, toLat: p.lat, toLon: p.lon);

    return Scaffold(
      appBar: AppBar(title: Text(widget.current == null ? 'Set a meet-up point' : 'Change the meet-up point')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: Space.screen,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  const SectionHeader('WHERE'),
                  SwapFade(
                    child: p == null
                        ? const SizedBox(key: ValueKey('no place'), width: double.infinity)
                        : Padding(
                            key: ValueKey('${p.lat},${p.lon}'),
                            padding: const EdgeInsets.only(bottom: Space.sm + 2),
                            child: SurfaceCard(
                              tint: meetupColor,
                              child: Semantics(
                                container: true,
                                liveRegion: true,
                                child: Row(
                                  children: [
                                    const IconDisc(icon: Icons.flag_rounded, color: meetupColor),
                                    const SizedBox(width: Space.md),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(p.name ?? p.how, style: AppType.heading),
                                          Text(
                                            [
                                              if (p.name != null) p.how,
                                              if (rel != null && rel.distanceM >= 15) '${rel.away} ${rel.compassWord} of you',
                                            ].join(' · '),
                                            style: AppType.caption,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                  ),
                  ListRow(
                    card: true,
                    leading: const Icon(Icons.my_location, color: AppColors.accent),
                    title: 'Where I am now',
                    subtitle: me == null
                        ? 'Finding your position… Open the Map tab if this stays.'
                        : hereWhere == null
                            ? 'Your last GPS position'
                            : hereWhere.kind == WhereKind.piste
                                ? 'On ${hereWhere.text}'
                                : 'At ${hereWhere.text}',
                    enabled: me != null,
                    chevron: false,
                    onTap: _useHere,
                  ),
                  const SizedBox(height: Space.sm),
                  ListRow(
                    card: true,
                    leading: const Icon(Icons.search, color: AppColors.accent),
                    title: 'A lift or piste',
                    subtitle: app.pistes.index == null
                        ? 'Piste names are not on this phone yet. Get them in Settings.'
                        : me == null
                            ? 'Search by name'
                            : 'Search by name, nearest first',
                    enabled: app.pistes.index != null,
                    onTap: _search,
                  ),
                  const SizedBox(height: Space.sm),
                  ListRow(
                    card: true,
                    leading: const Icon(Icons.map_outlined, color: AppColors.accent),
                    title: p == null ? 'Pick on the map' : 'Adjust on the map',
                    subtitle: 'Move the map under a pin',
                    onTap: _map,
                  ),
                  const SizedBox(height: Space.xl),
                  const SectionHeader('NAME', trailing: 'OPTIONAL'),
                  TextField(
                    controller: _label,
                    maxLength: 40,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => _labelEdited = true,
                    decoration: const InputDecoration(hintText: 'For example: Chalet 2000, bottom of Masse 1', counterText: ''),
                  ),
                  const SizedBox(height: Space.md),
                  SectionHeader('WHEN', trailing: time == null ? 'OPTIONAL' : 'AT ${formatTimeOfDay(time)}'),
                  Wrap(
                    spacing: Space.sm,
                    runSpacing: Space.sm,
                    children: [
                      for (final (w, text) in const [
                        (_When.none, 'No time'),
                        (_When.in15, 'In 15 min'),
                        (_When.in30, 'In 30 min'),
                        (_When.in60, 'In 1 hour'),
                      ])
                        ChoicePill(
                          label: text,
                          color: meetupColor,
                          selected: _when == w,
                          onTap: () => setState(() {
                            _when = w;
                            _error = null;
                          }),
                        ),
                      ChoicePill(
                        label: _when == _When.at && _at != null ? 'At ${formatTimeOfDay(_time(now)!)}' : 'Pick a time',
                        icon: Icons.schedule,
                        color: meetupColor,
                        selected: _when == _When.at,
                        onTap: _pickTime,
                      ),
                    ],
                  ),
                  ErrorLine(_error),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.gutter, Space.sm, Space.gutter, Space.md),
              child: PrimaryButton(
                label: _sending
                    ? 'Telling the group…'
                    : p == null
                        ? 'Choose a place first'
                        : 'Set meet-up',
                icon: Icons.flag_rounded,
                color: meetupColor,
                size: ButtonSize.glove,
                onPressed: p == null || _sending ? null : _send,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
