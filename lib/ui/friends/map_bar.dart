import 'package:material_ui/material_ui.dart';

import '../../core/friends/models.dart';
import '../map/chrome.dart';
import '../theme.dart';
import '../widgets.dart';
import 'distance.dart';
import 'friend_map_layers.dart';
import 'friend_view.dart';
import 'kit.dart';

/// What the group's connection has to say on the map, when it is not simply
/// live.
enum MapGroupState { connecting, offline, removed }

/// The row across the top of the map: the group's state when it needs
/// saying, the meet-up point, and one chip per friend to jump to them. The
/// markers on the map carry names and state; the chips are the way to find
/// someone who is off screen, so they use the same disc as the marker and
/// the same order as the Friends tab.
class MapFriendsBar extends StatefulWidget {
  /// Friends in list order, without me.
  final List<FriendView> friends;
  final String? selectedId;
  final MeetPoint? meetup;
  final bool meetupSelected;

  /// Null while the group is live.
  final MapGroupState? state;

  /// Since the last successful sync, for [MapGroupState.offline].
  final int? sinceSyncMs;
  final void Function(FriendView friend) onFriend;
  final VoidCallback? onMeetup;

  const MapFriendsBar({
    super.key,
    required this.friends,
    required this.onFriend,
    this.selectedId,
    this.meetup,
    this.meetupSelected = false,
    this.state,
    this.sinceSyncMs,
    this.onMeetup,
  });

  static const double height = MapPill.height;

  /// Whether there is anything to show.
  static bool hasContent({required int friends, MeetPoint? meetup, MapGroupState? state}) =>
      friends > 0 || meetup != null || state != null;

  @override
  State<MapFriendsBar> createState() => _MapFriendsBarState();
}

class _MapFriendsBarState extends State<MapFriendsBar> {
  final _chips = <String, GlobalKey>{};
  final _meetupChip = GlobalKey();
  late final ScrollController _scroll = ScrollController()..addListener(_checkMore);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// More chips off the right edge?
  void _checkMore() {
    if (!mounted || !_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final more = _scroll.position.extentAfter > 1;
    if (more != _moreRight) setState(() => _moreRight = more);
  }

  @override
  void didUpdateWidget(MapFriendsBar old) {
    super.didUpdateWidget(old);
    // Picked on the map or from the Friends tab: bring that chip into view.
    final id = widget.selectedId;
    final GlobalKey? key;
    if (id != null && id != old.selectedId) {
      key = _chips[id];
    } else if (widget.meetupSelected && !old.meetupSelected) {
      key = _meetupChip;
    } else {
      key = null;
    }
    if (key == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = key!.currentContext;
      if (chip == null || !mounted) return;
      Scrollable.ensureVisible(chip, alignment: 0.5, duration: Motion.of(context, Motion.base), curve: Motion.standard);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ids = {for (final f in widget.friends) f.id};
    _chips.removeWhere((id, _) => !ids.contains(id));
    final state = widget.state;
    final meetup = widget.meetup;
    final items = <Widget>[
      if (state != null) _statePill(state),
      if (meetup != null)
        _MeetupChip(key: _meetupChip, meetup: meetup, selected: widget.meetupSelected, onTap: widget.onMeetup),
      for (final f in widget.friends)
        _FriendChip(
          key: _chips.putIfAbsent(f.id, GlobalKey.new),
          friend: f,
          selected: f.id == widget.selectedId,
          onTap: () => widget.onFriend(f),
        ),
    ];
    // A row in a scroll view rather than a lazy list: every chip exists, so
    // the selected one can be scrolled to wherever it is.
    final row = SingleChildScrollView(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Space.sm),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            items[i],
          ],
        ],
      ),
    );
    // Chips come and go: look again once they are laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkMore());
    return SizedBox(
      height: MapFriendsBar.height,
      // More chips off the right edge: the row fades out there, so a cut
      // chip reads as "more this way".
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => LinearGradient(
          colors: [Colors.white, Colors.white, _moreRight ? Colors.transparent : Colors.white],
          stops: [0, r.width <= _fade ? 0 : (r.width - _fade) / r.width, 1],
        ).createShader(r),
        child: row,
      ),
    );
  }

  static const double _fade = 24;
  bool _moreRight = false;

  Widget _statePill(MapGroupState state) {
    final since = widget.sinceSyncMs;
    return switch (state) {
      MapGroupState.connecting =>
        const MapPill(icon: Icons.sync, iconColor: AppColors.textDim, label: 'Connecting…'),
      MapGroupState.removed =>
        const MapPill(icon: Icons.group_off_outlined, iconColor: AppColors.warning, label: 'Not in the group', maxLabelWidth: 140),
      MapGroupState.offline => MapPill(
          icon: Icons.cloud_off_outlined,
          iconColor: AppColors.warning,
          label: 'Offline',
          // How old the picture is, once it is worth saying.
          detail: since == null || since < 60000 ? null : _short(since),
        ),
    };
  }
}

/// "7 min", "3 h", "2 d": a chip has no room for "ago".
String _short(int ms) {
  final min = ms ~/ 60000;
  if (min < 1) return 'now';
  if (min < 60) return '$min min';
  final h = min ~/ 60;
  return h < 48 ? '$h h' : '${h ~/ 24} d';
}

TextStyle _detailStyle(Color color, FontWeight weight) => factText(size: 13, color: color, weight: weight).copyWith(height: 1.15);

/// "370 m" as the list shows a distance: the figure in the text colour, the
/// unit smaller and dim.
class _Figure extends StatelessWidget {
  final String text;
  const _Figure(this.text);

  @override
  Widget build(BuildContext context) {
    final cut = text.indexOf(' ');
    return Text.rich(
      TextSpan(
        text: cut < 0 ? text : text.substring(0, cut),
        children: [
          if (cut >= 0)
            TextSpan(text: ' ${text.substring(cut + 1)}', style: _detailStyle(AppColors.textDim, FontWeight.w600).copyWith(fontSize: 11.5)),
        ],
      ),
      maxLines: 1,
      softWrap: false,
      style: _detailStyle(AppColors.text, FontWeight.w700),
    );
  }
}

String _firstName(String name) {
  final first = name.trim().split(RegExp(r'\s+')).first;
  return first.isEmpty ? name : first;
}

/// The body all chips share: a dark pill that holds on any map style, lit
/// when it is the thing selected.
class _Chip extends StatelessWidget {
  final Widget child;
  final Color? tint;
  final bool selected;
  final VoidCallback? onTap;
  final String semanticLabel;
  final String? semanticHint;
  final EdgeInsets padding;
  const _Chip({
    required this.child,
    required this.semanticLabel,
    this.semanticHint,
    this.tint,
    this.selected = false,
    this.onTap,
    this.padding = const EdgeInsets.fromLTRB(5, 5, 12, 5),
  });

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    return Semantics(
      container: true,
      button: onTap != null,
      selected: selected,
      label: semanticLabel,
      hint: semanticHint,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap == null
            ? null
            : () {
                Haptics.tick();
                onTap();
              },
        child: SizedBox(
          height: MapFriendsBar.height,
          child: Center(
            widthFactor: 1,
            child: ReadoutScale(
              child: MapPanel(
                radius: Radii.pill,
                padding: padding,
                tint: selected ? (tint ?? AppColors.accent) : tint,
                glow: selected,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FriendChip extends StatelessWidget {
  final FriendView friend;
  final bool selected;
  final VoidCallback onTap;
  const _FriendChip({super.key, required this.friend, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final f = friend;
    // Live: how far away (the thing to know before going there). Old: how
    // old, as in the Friends tab. Never shared: nothing to add.
    // An age says "ago": a bare "12 min" in the distance's slot reads as a
    // time to get there.
    final rel = f.relative;
    final String? detail = switch (f.freshness) {
      Freshness.live => rel == null ? null : (rel.distanceM < 15 ? 'here' : rel.away),
      Freshness.stale => '${_short(f.ageMs ?? 0)} ago',
      Freshness.never => null,
    };
    return _Chip(
      selected: selected,
      onTap: onTap,
      semanticLabel: f.spoken,
      semanticHint: f.hasPosition ? 'Shows them on the map' : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Opacity(
            opacity: f.freshness == Freshness.never ? 0.6 : 1,
            child: FriendDisc(friend: f, size: 26),
          ),
          const SizedBox(width: 7),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 92),
            child: Text(
              _firstName(f.name),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.caption.copyWith(
                fontWeight: FontWeight.w700,
                color: f.isLive ? AppColors.text : AppColors.textDim,
                height: 1.15,
              ),
            ),
          ),
          if (detail != null) ...[
            const SizedBox(width: 6),
            f.isLive
                ? _Figure(detail)
                : Text(keepTogether(detail), style: _detailStyle(AppColors.textDim, FontWeight.w600)),
          ],
        ],
      ),
    );
  }
}

class _MeetupChip extends StatelessWidget {
  final MeetPoint meetup;
  final bool selected;
  final VoidCallback? onTap;
  const _MeetupChip({super.key, required this.meetup, required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) {
    final time = meetup.timeLocal;
    final now = DateTime.now();
    final label = meetup.label ?? 'Meet-up';
    return _Chip(
      tint: meetupColor,
      selected: selected,
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(10, 7, 13, 7),
      semanticLabel: [
        'Meet-up point: $label',
        if (time != null) 'at ${formatTimeOfDay(time)}, ${formatUntil(time, now)}',
      ].join(', '),
      semanticHint: 'Shows it on the map',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.flag_rounded, size: Sizes.iconSm + 2, color: meetupColor),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: time == null ? 130 : 84),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.caption.copyWith(fontWeight: FontWeight.w700, color: AppColors.text, height: 1.15),
            ),
          ),
          if (time != null) ...[
            const SizedBox(width: 6),
            // The countdown is the point of the chip: never cut.
            Text(
              keepTogether(_countdown(time, now)),
              style: _detailStyle(meetupColor, FontWeight.w700),
            ),
          ],
        ],
      ),
    );
  }
}

/// "in 25 min", "in 1 h 10", "now", "10 min ago": "in" kept, as a bare "25
/// min" beside a place reads as how far it is.
String _countdown(DateTime time, DateTime now) {
  final text = formatUntil(time, now);
  return text.endsWith(' min') && text.contains(' h ') ? text.substring(0, text.length - 4) : text;
}
