import 'dart:math' as math;

import 'distance.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/friends/models.dart';
import '../../core/pistes.dart';
import '../theme.dart';
import 'friend_view.dart';

/// Friends on the piste map, as layers to drop into a `FlutterMap`:
///
///  1. each friend's last 15 minutes as a trail that fades with age,
///  2. the group's meet-up point,
///  3. a disc per friend with their initials in a ring of their state colour.
///     Friends standing together are fanned out into a row with a thin line
///     back to where each one really is, so no disc hides another. The
///     selected friend gets a label saying where they are in words.
///
/// I am left out ([myId]): the map draws my own position and track itself.
/// [ages] is member id to milliseconds since last heard from (the sync
/// engine's `lastSeenAgeMs`). [myPosition] / [myAltitude] add "350 m
/// north-east, 120 m above you" to the selected friend's label, [statusOf]
/// (the engine's `statusOf`) their quick status. [nowMs] is the clock the
/// trails fade against (default: the phone's). [keepClear] is the room the
/// host's own controls take at the map's edges (a bar at the top, buttons on
/// the right, a legend at the bottom): the selected friend's label stays out
/// of it.
///
/// The discs are laid out on the screen, so they stay upright on a turned map.
List<Widget> friendMapLayers({
  required List<GroupMember> members,
  required Map<String, int?> ages,
  String? myId,
  PisteIndex? pistes,
  String? selectedId,
  MeetPoint? meetup,
  LatLng? myPosition,
  double? myAltitude,
  int? nowMs,
  bool showTrails = true,
  MemberStatus? Function(GroupMember member)? statusOf,
  void Function(GroupMember member)? onTap,
  void Function(List<GroupMember> members)? onGroupTap,
  VoidCallback? onMeetupTap,
  EdgeInsets keepClear = EdgeInsets.zero,
}) {
  final views = buildFriendViews(
    members: members,
    ageOf: (m) => ages[m.id],
    statusOf: statusOf,
    myId: myId,
    pistes: pistes,
    me: myPosition == null ? null : MyPosition(myPosition.latitude, myPosition.longitude, myAltitude),
  );
  final others = [
    for (final v in views)
      if (!v.isMe && v.hasPosition) v,
  ];
  return [
    if (showTrails) PolylineLayer(polylines: friendTrailPolylines(others, nowMs: nowMs)),
    if (meetup != null) meetupMarkerLayer(meetup, onTap: onMeetupTap),
    FriendMarkersLayer(
      friends: others,
      selectedId: selectedId,
      onTap: onTap,
      onGroupTap: onGroupTap,
      keepClear: keepClear,
    ),
  ];
}

/// Member id to age for [friendMapLayers], from the sync engine's
/// `lastSeenAgeMs`.
Map<String, int?> friendAges(Iterable<GroupMember> members, int? Function(GroupMember) ageOf) =>
    {for (final m in members) m.id: ageOf(m)};

// ---------------------------------------------------------------- trails

const int _trailWindowMs = 15 * 60 * 1000;

/// A gap this long in a trail is a tunnel or lost signal: not drawn through.
const int _trailGapMs = 3 * 60 * 1000;
const int _fadeSteps = 6;

/// The friends' recent tracks as breadcrumbs: newest part opaque, oldest
/// nearly gone. White dots with a dark rim, because every solid colour is
/// taken on a piste map (piste grades, lifts, my own speed-coloured track)
/// and a dotted line cannot be mistaken for any of them. A friend who has
/// gone quiet keeps a grey trail until it ages out.
List<Polyline> friendTrailPolylines(Iterable<FriendView> friends, {int? nowMs}) {
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final out = <Polyline>[];
  for (final f in friends) {
    final trail = f.member.trail;
    if (trail.length < 2) continue;
    int step(TrailPoint p) {
      final fresh = 1 - ((now - p.t) / _trailWindowMs).clamp(0.0, 1.0);
      return (fresh * (_fadeSteps - 1)).round();
    }

    var run = <LatLng>[LatLng(trail.first.lat, trail.first.lon)];
    var runStep = step(trail.first);
    void flush() {
      if (run.length >= 2) {
        final alpha = 0.22 + 0.73 * runStep / (_fadeSteps - 1);
        final color = f.isLive ? Colors.white : AppColors.idle;
        out.add(Polyline(
          points: run,
          strokeWidth: 4.5,
          color: color.withValues(alpha: alpha),
          borderStrokeWidth: 1.4,
          borderColor: Colors.black.withValues(alpha: alpha * 0.85),
          pattern: const StrokePattern.dotted(spacingFactor: 2.1),
        ));
      }
    }

    for (var i = 1; i < trail.length; i++) {
      final p = trail[i], prev = trail[i - 1];
      final here = LatLng(p.lat, p.lon);
      final gap = p.t - prev.t > _trailGapMs;
      final s = step(p);
      if (gap) {
        flush();
        run = [here];
      } else if (s != runStep) {
        run.add(here);
        flush();
        run = [here];
      } else {
        run.add(here);
      }
      runStep = s;
    }
    // Join the trail to the disc when the position is newer than its last point.
    final pos = f.member.position!;
    if (pos.t >= trail.last.t && pos.t - trail.last.t <= _trailGapMs) run.add(LatLng(pos.lat, pos.lon));
    flush();
  }
  return out;
}

// ---------------------------------------------------------------- meet-up

/// The meet-up point: a flag pin whose tip is on the spot, with its name and
/// time above it.
MarkerLayer meetupMarkerLayer(MeetPoint meetup, {VoidCallback? onTap}) {
  return MarkerLayer(
    markers: [
      Marker(
        point: LatLng(meetup.lat, meetup.lon),
        width: MeetupPin.width,
        height: MeetupPin.height,
        alignment: Alignment.topCenter,
        rotate: true,
        child: MeetupPin(meetup: meetup, onTap: onTap),
      ),
    ],
  );
}

/// "Masse 1 top · 12:30", "Meet-up · 12:30", "Meet-up".
String meetupCaption(MeetPoint m) {
  final t = m.timeLocal;
  return [m.label ?? 'Meet-up', if (t != null) formatTimeOfDay(t)].join(' · ');
}

class MeetupPin extends StatelessWidget {
  final MeetPoint meetup;
  final VoidCallback? onTap;
  const MeetupPin({super.key, required this.meetup, this.onTap});

  /// The box the pin is drawn in; the bottom middle is the spot itself.
  static const double width = 190;
  static const double height = 112;

  @override
  Widget build(BuildContext context) {
    final caption = meetupCaption(meetup);
    return Semantics(
      button: onTap != null,
      label: 'Meet-up point: $caption',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ExcludeSemantics(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _MapTag(text: caption, color: meetupColor, bold: true),
              const SizedBox(height: 3),
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: meetupColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black, width: 2),
                  boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 5, offset: Offset(0, 1))],
                ),
                child: const Icon(Icons.flag_rounded, size: 22, color: Colors.black),
              ),
              // A stem, so the flag stands clear of a friend's disc on the spot.
              Container(
                width: 5,
                height: 20,
                decoration: BoxDecoration(
                  color: meetupColor,
                  border: Border.symmetric(vertical: BorderSide(color: Colors.black, width: 1.4)),
                ),
              ),
              CustomPaint(size: const Size(14, 10), painter: _PinTip(meetupColor)),
            ],
          ),
        ),
      ),
    );
  }
}

class _PinTip extends CustomPainter {
  final Color color;
  const _PinTip(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, -1)
      ..lineTo(size.width, -1)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = Colors.black);
    final inner = Path()
      ..moveTo(2.4, -2)
      ..lineTo(size.width - 2.4, -2)
      ..lineTo(size.width / 2, size.height - 3)
      ..close();
    canvas.drawPath(inner, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PinTip old) => old.color != color;
}

/// A small dark label that stays readable on a white piste map.
class _MapTag extends StatelessWidget {
  final String text;
  final Color color;
  final bool bold;
  final double maxWidth;
  const _MapTag({required this.text, this.color = AppColors.text, this.bold = false, this.maxWidth = 180});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(8),
        border: bold ? Border.all(color: color.withValues(alpha: 0.9), width: 1.2) : null,
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        // Marker boxes have a fixed size on the map: keep the text inside.
        textScaler: TextScaler.noScaling,
        style: TextStyle(fontSize: bold ? 13 : 12, height: 1.2, fontWeight: bold ? FontWeight.w800 : FontWeight.w700, color: color),
      ),
    );
  }
}

// ---------------------------------------------------------------- friends

const double _disc = 38;
const double _discSelected = 46;
const double _calloutWidth = 250;

/// About as tall as the selected friend's label gets (name, where, how far,
/// how fresh), for deciding whether it fits above the disc.
const double _calloutHeight = 104;

/// Friends closer together than this on screen are fanned out.
const double _crowdPx = 42;

/// A row shows at most this many discs; the rest become "+3".
const int _maxInRow = 5;

/// Groups of indexes into [points] whose points are within [radius] of
/// another point of the same group (so a chain of neighbours is one group).
/// Groups and their members keep the order of [points].
List<List<int>> clusterOffsets(List<Offset> points, double radius) {
  final parent = List<int>.generate(points.length, (i) => i);
  int find(int i) {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  final r2 = radius * radius;
  for (var i = 0; i < points.length; i++) {
    for (var j = i + 1; j < points.length; j++) {
      if ((points[i] - points[j]).distanceSquared <= r2) {
        final a = find(i), b = find(j);
        if (a != b) parent[math.max(a, b)] = math.min(a, b);
      }
    }
  }
  final groups = <int, List<int>>{};
  for (var i = 0; i < points.length; i++) {
    (groups[find(i)] ??= []).add(i);
  }
  return groups.values.toList();
}

/// One disc per friend, kept apart from each other. A layer of its own (not a
/// `MarkerLayer`) because keeping discs apart needs their screen positions.
class FriendMarkersLayer extends StatelessWidget {
  /// Friends to draw: not me, and only those with a position.
  final List<FriendView> friends;
  final String? selectedId;
  final void Function(GroupMember member)? onTap;

  /// The "+3" disc of a crowd was tapped: these are all the friends in it.
  /// Zooming in on them is the obvious answer.
  final void Function(List<GroupMember> members)? onGroupTap;

  /// Room taken by the host's controls at the edges of the map: the selected
  /// friend's label keeps out of it.
  final EdgeInsets keepClear;

  const FriendMarkersLayer({
    super.key,
    required this.friends,
    this.selectedId,
    this.onTap,
    this.onGroupTap,
    this.keepClear = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    // In screen space, so discs and callouts stay upright on a turned map.
    final size = camera.nonRotatedSize;
    final shown = <FriendView>[];
    final at = <Offset>[];
    for (final f in friends) {
      final p = f.member.position;
      if (p == null || !p.lat.isFinite || !p.lon.isFinite) continue;
      final o = camera.latLngToScreenOffset(LatLng(p.lat, p.lon));
      // Off screen (with room for a label): nothing to draw.
      if (o.dx < -120 || o.dy < -120 || o.dx > size.width + 120 || o.dy > size.height + 120) continue;
      shown.add(f);
      at.add(o);
    }
    final lines = <(Offset, Offset, Color)>[];
    final dots = <(Offset, Color)>[];
    final children = <Widget>[];
    final selectedOnTop = <Widget>[];

    Widget place(Offset centre, Widget child, {Alignment anchor = Alignment.center}) => Positioned(
          left: centre.dx,
          top: centre.dy,
          child: FractionalTranslation(
            translation: Offset(-(anchor.x + 1) / 2, -(anchor.y + 1) / 2),
            child: child,
          ),
        );

    // The selected friend's label, kept between the map's edges and clear of
    // the host's controls there.
    final left = keepClear.left + 6, right = size.width - keepClear.right - 6;
    final calloutWidth = math.min(_calloutWidth, math.max(140.0, right - left));
    Widget callout(FriendView f, Offset tip, {required bool above}) {
      final half = calloutWidth / 2;
      final x = right - left > calloutWidth ? tip.dx.clamp(left + half, right - half) : (left + right) / 2;
      return place(
        Offset(x, tip.dy),
        IgnorePointer(child: _Callout(friend: f, maxWidth: calloutWidth)),
        anchor: above ? Alignment.bottomCenter : Alignment.topCenter,
      );
    }

    for (final group in clusterOffsets(at, _crowdPx)) {
      if (group.length == 1) {
        final f = shown[group.first];
        final selected = f.id == selectedId;
        final w = place(at[group.first], _SoloMarker(friend: f, selected: selected, onTap: onTap));
        if (selected) {
          selectedOnTop.add(w);
          final p = at[group.first];
          // Above the disc, unless that is under the host's top bar: then
          // below the name tag.
          final above = p.dy - _discSelected / 2 - 6 - _calloutHeight >= keepClear.top;
          selectedOnTop.add(callout(
            f,
            Offset(p.dx, above ? p.dy - _discSelected / 2 - 6 : p.dy + _discSelected / 2 + 30),
            above: above,
          ));
        } else {
          children.add(w);
        }
        continue;
      }
      // A crowd: selected first, then live, then by name, in a row below
      // them (the meet-up point's flag and name stand above its spot, and a
      // crowd is often at the meet-up point), each tied to its own spot by a
      // thin line.
      final order = [...group]..sort((a, b) {
          final fa = shown[a], fb = shown[b];
          if ((fa.id == selectedId) != (fb.id == selectedId)) return fa.id == selectedId ? -1 : 1;
          final c = fa.freshness.index.compareTo(fb.freshness.index);
          return c != 0 ? c : fa.name.toLowerCase().compareTo(fb.name.toLowerCase());
        });
      final visible = order.length > _maxInRow ? order.sublist(0, _maxInRow - 1) : order;
      final hidden = order.length - visible.length;
      final slots = visible.length + (hidden > 0 ? 1 : 0);
      var mid = Offset.zero;
      var bottom = double.negativeInfinity;
      for (final i in group) {
        mid += at[i];
        bottom = math.max(bottom, at[i].dy);
      }
      mid = mid / group.length.toDouble();
      const pitch = _disc + 6;
      final rowY = bottom + _disc * 0.5 + 22;
      final half = (slots - 1) * pitch / 2;
      // Keep the row on the map even when the crowd is at its edge.
      final rowX = size.width > 2 * (half + 30) ? mid.dx.clamp(half + 30, size.width - half - 30) : mid.dx;
      Offset slot(int k) => Offset(rowX - half + k * pitch, rowY);

      for (var k = 0; k < visible.length; k++) {
        final f = shown[visible[k]];
        lines.add((at[visible[k]], slot(k), f.color));
        dots.add((at[visible[k]], f.color));
        children.add(place(slot(k), _DiscButton(friend: f, selected: f.id == selectedId, onTap: onTap)));
      }
      if (hidden > 0) {
        for (final i in order.sublist(visible.length)) {
          dots.add((at[i], shown[i].color));
        }
        final all = [for (final i in order) shown[i].member];
        children.add(place(slot(slots - 1), _MoreDisc(count: hidden, onTap: onGroupTap == null ? null : () => onGroupTap!(all))));
      }
      final sel = order.where((i) => shown[i].id == selectedId).firstOrNull;
      if (sel != null) {
        // Below the row, unless the host's controls at the bottom are
        // there: then above the crowd, if that is clear of the top bar.
        final belowY = rowY + _discSelected / 2 + 6;
        var top = double.infinity;
        for (final i in group) {
          top = math.min(top, at[i].dy);
        }
        final aboveY = top - 12;
        final fitsBelow = belowY + _calloutHeight <= size.height - keepClear.bottom;
        final fitsAbove = aboveY - _calloutHeight >= keepClear.top;
        final above = !fitsBelow && fitsAbove;
        selectedOnTop.add(callout(shown[sel], Offset(rowX, above ? aboveY : belowY), above: above));
      }
    }

    return SizedBox.fromSize(
      size: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (lines.isNotEmpty || dots.isNotEmpty)
            Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _LeaderPainter(lines, dots)))),
          ...children,
          ...selectedOnTop,
        ],
      ),
    );
  }
}

/// The lines from a crowd's discs to where each friend really is.
class _LeaderPainter extends CustomPainter {
  final List<(Offset, Offset, Color)> lines;
  final List<(Offset, Color)> dots;
  const _LeaderPainter(this.lines, this.dots);

  @override
  void paint(Canvas canvas, Size size) {
    final shadow = Paint()
      ..color = Colors.black.withValues(alpha: 0.75)
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round;
    for (final (from, to, _) in lines) {
      canvas.drawLine(from, to, shadow);
    }
    for (final (from, to, color) in lines) {
      canvas.drawLine(
          from,
          to,
          Paint()
            ..color = color
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round);
    }
    for (final (at, color) in dots) {
      canvas.drawCircle(at, 5.5, Paint()..color = Colors.black);
      canvas.drawCircle(at, 4, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_LeaderPainter old) => true;
}

/// The disc alone, with a hit area a gloved finger can find.
class _DiscButton extends StatelessWidget {
  final FriendView friend;
  final bool selected;
  final void Function(GroupMember member)? onTap;
  const _DiscButton({required this.friend, required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: friend.spoken,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap == null ? null : () => onTap!(friend.member),
        child: ExcludeSemantics(
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(child: FriendDisc(friend: friend, size: selected ? _discSelected : _disc, selected: selected)),
          ),
        ),
      ),
    );
  }
}

/// The map marker itself: initials on a dark disc, ringed in the state colour
/// with a black edge so it holds on snow-white map tiles.
class FriendDisc extends StatelessWidget {
  final FriendView friend;
  final double size;
  final bool selected;
  const FriendDisc({super.key, required this.friend, this.size = _disc, this.selected = false});

  @override
  Widget build(BuildContext context) {
    final live = friend.isLive;
    final ring = friend.color;
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(selected ? 2 : 1.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? Colors.white : Colors.black,
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 5, offset: Offset(0, 1))],
      ),
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: live ? const Color(0xFF0B0E12) : const Color(0xFF2A3038),
          border: Border.all(color: ring, width: live ? 3.2 : 2),
        ),
        child: Text(
          friend.initials,
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: size * (friend.initials.length > 1 ? 0.34 : 0.42),
            height: 1,
            fontWeight: FontWeight.w900,
            color: live ? Colors.white : AppColors.textDim,
          ),
        ),
      ),
    );
  }
}

class _MoreDisc extends StatelessWidget {
  final int count;
  final VoidCallback? onTap;
  const _MoreDisc({required this.count, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      label: '$count more friends here',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ExcludeSemantics(
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Container(
                width: _disc,
                height: _disc,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.surfaceHigh,
                  border: Border.all(color: Colors.black, width: 1.5),
                  boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 5, offset: Offset(0, 1))],
                ),
                child: Text('+$count',
                    textScaler: TextScaler.noScaling,
                    style: const TextStyle(fontSize: 14, height: 1, fontWeight: FontWeight.w900, color: AppColors.text)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A friend on their own: the disc on the spot with their name under it.
class _SoloMarker extends StatelessWidget {
  final FriendView friend;
  final bool selected;
  final void Function(GroupMember member)? onTap;
  const _SoloMarker({required this.friend, required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) {
    final f = friend;
    final first = f.name.trim().split(RegExp(r'\s+')).first;
    final shortName = first.length > 10 ? '${first.substring(0, 9)}…' : first;
    // "ago", or "12 min" under a disc reads as how far away they are.
    final tag = f.isLive ? shortName : '$shortName · ${_shortAge(f.ageMs)} ago';
    // The disc must sit exactly on the position whatever hangs above and
    // below it, so the label and the tag are hung outside its box.
    return SizedBox(
      width: 48,
      height: 48,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          _DiscButton(friend: f, selected: selected, onTap: onTap),
          if (!selected)
            Positioned(
              top: 24 + _disc / 2 + 1,
              child: IgnorePointer(
                child: _MapTag(text: tag, color: f.isLive ? AppColors.text : AppColors.textDim, maxWidth: 130),
              ),
            ),
        ],
      ),
    );
  }
}

String _shortAge(int? ageMs) {
  if (ageMs == null) return '?';
  final min = ageMs ~/ 60000;
  if (min < 60) return '$min min';
  final h = min ~/ 60;
  return h < 48 ? '$h h' : '${h ~/ 24} d';
}

/// The selected friend's label: who, what they are doing where, how fresh,
/// and how far from me.
class _Callout extends StatelessWidget {
  final FriendView friend;
  final double maxWidth;
  const _Callout({required this.friend, this.maxWidth = _calloutWidth});

  @override
  Widget build(BuildContext context) {
    final f = friend;
    final age = f.ageMs;
    // What and where first, then where that is from me, then how fresh a
    // live position is (a stale one says it in its first line).
    final ago = age == null ? null : keepTogether(formatAgo(age));
    final where = f.isLive
        ? f.activityPhrase
        : [
            ago == null ? 'Last seen' : 'Last seen $ago',
            if (f.where != null) 'near ${f.where!.text}',
          ].join(' ');
    final lines = <String>[
      where,
      if (f.relative != null) f.relative!.sentence,
      if (f.isLive && ago != null) 'Updated $ago',
      if (f.status != null) '“${f.status!.text}”',
    ];
    return ExcludeSemantics(
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 7),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: f.color, width: 1.6),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 8, offset: Offset(0, 2))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (f.isLive && f.activity != null) ...[
                  Icon(activityIcon(f.activity!), size: 16, color: f.color),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(f.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(fontSize: 15, height: 1.2, fontWeight: FontWeight.w800, color: Colors.white)),
                ),
              ],
            ),
            for (var i = 0; i < lines.length; i++)
              Text(
                lines[i],
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: i == 0 ? Colors.white : AppColors.textDim,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
