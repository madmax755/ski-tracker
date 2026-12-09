import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../../core/friends/models.dart';
import '../../core/friends/whereabouts.dart';
import '../../core/motion_classifier.dart';
import '../../services/app.dart';
import '../ski_map.dart';
import '../theme.dart';
import '../widgets.dart';
import 'distance.dart';
import 'friend_map_layers.dart';
import 'friend_view.dart';

/// A point chosen on the map, with the lift or piste it is on when the piste
/// map knows one.
class PickedPoint {
  final double lat;
  final double lon;
  final Whereabouts? where;
  const PickedPoint(this.lat, this.lon, [this.where]);
}

/// The piste map with a pin, used two ways:
///
///  * to pick ([MapPointPickerScreen.pick]): the pin stays in the middle and
///    the map is moved under it; confirming pops with a [PickedPoint];
///  * to look ([MapPointPickerScreen.show]): the pin stays on a place (the
///    meet-up point) while the map is moved around.
///
/// It embeds the app's own map widget read-only, so tiles, the piste overlay,
/// friends and my position look as they do on the Map tab.
class MapPointPickerScreen extends StatefulWidget {
  final LatLng initial;
  final String title;

  /// Null: look only.
  final String? confirmLabel;

  /// Shown above the pin when looking ("Roc 1 top · 12:30").
  final String? caption;
  final double zoom;

  const MapPointPickerScreen.pick({
    super.key,
    required this.initial,
    this.title = 'Where to meet',
    String this.confirmLabel = 'Meet here',
    this.zoom = 15,
  }) : caption = null;

  const MapPointPickerScreen.show({
    super.key,
    required this.initial,
    required this.title,
    this.caption,
    this.zoom = 15,
  }) : confirmLabel = null;

  @override
  State<MapPointPickerScreen> createState() => _MapPointPickerScreenState();
}

class _MapPointPickerScreenState extends State<MapPointPickerScreen> {
  final _controller = MapController();
  StreamSubscription<MapEvent>? _events;
  late LatLng _centre = widget.initial;

  /// Where the looked-at place is on screen; null until the map has moved
  /// (it starts in the middle).
  Offset? _pinAt;

  /// The card at the bottom, measured so the map keeps its attribution line
  /// above it instead of under it.
  final _cardKey = GlobalKey();
  double _cardHeight = 0;

  bool get _picking => widget.confirmLabel != null;

  void _measureCard() {
    final h = _cardKey.currentContext?.size?.height;
    if (h != null && (h - _cardHeight).abs() > 0.5) setState(() => _cardHeight = h);
  }

  @override
  void initState() {
    super.initState();
    _events = _controller.mapEventStream.listen((e) {
      if (!mounted) return;
      setState(() {
        _centre = e.camera.center;
        if (!_picking) _pinAt = e.camera.latLngToScreenOffset(widget.initial);
      });
    });
    // The embedded map opens zoomed out for an overview; a meeting place
    // needs a closer look. The controller is usable once the map is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controller.move(widget.initial, widget.zoom);
    });
  }

  @override
  void dispose() {
    _events?.cancel();
    _controller.dispose();
    super.dispose();
  }

  MyPosition? get _me {
    final fix = App.instance.tracking.lastFix;
    return fix == null ? null : MyPosition(fix.lat, fix.lon, fix.alt);
  }

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    final engine = app.friends.engine;
    final myId = engine.credentials?.memberId;
    final me = _me;
    final index = app.pistes.index;
    final target = _picking ? _centre : widget.initial;
    final where = index == null
        ? null
        : describeWhereabouts(index, lat: target.latitude, lon: target.longitude, activity: Activity.idle, pisteRangeM: 80);
    final rel = me == null
        ? null
        : relativePosition(
            fromLat: me.lat, fromLon: me.lon, toLat: target.latitude, toLon: target.longitude);
    final headline = _picking
        ? (where == null ? 'Move the map under the pin' : where.kind == WhereKind.piste ? 'On ${where.text}' : 'At ${where.text}')
        : (widget.caption ?? 'Meet-up point');

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measureCard();
    });
    return Scaffold(
      body: Stack(
        children: [
          SkiMap(
            controller: _controller,
            initialCenter: widget.initial,
            overlayPadding: EdgeInsets.only(bottom: _cardHeight),
            myPosition: me == null ? null : LatLng(me.lat, me.lon),
            layers: friendMapLayers(
              members: engine.members,
              ages: friendAges(engine.members, engine.lastSeenAgeMs),
              myId: myId,
              pistes: App.instance.pistes.index,
              myPosition: me == null ? null : LatLng(me.lat, me.lon),
              showTrails: false,
              statusOf: engine.statusOf,
            ),
          ),
          if (_picking)
            const IgnorePointer(child: Center(child: _CentrePin()))
          else
            LayoutBuilder(builder: (context, box) {
              final at = _pinAt ?? Offset(box.maxWidth / 2, box.maxHeight / 2);
              return IgnorePointer(
                child: Stack(
                  children: [
                    Positioned(
                      left: at.dx - MeetupPin.width / 2,
                      top: at.dy - MeetupPin.height,
                      width: MeetupPin.width,
                      height: MeetupPin.height,
                      child: MeetupPin(
                        meetup: MeetPoint(
                          lat: widget.initial.latitude,
                          lon: widget.initial.longitude,
                          label: widget.caption,
                          expiresAt: 0,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(Space.sm + 2),
                child: Row(
                  children: [
                    _RoundButton(icon: Icons.arrow_back, tooltip: 'Back', onPressed: () => Navigator.pop(context)),
                    const SizedBox(width: Space.sm),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceLow.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(Radii.md),
                          border: Border.all(color: AppColors.hairline),
                          boxShadow: Glow.overlay,
                        ),
                        child: Semantics(
                          header: true,
                          child: Text(widget.title,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.heading.copyWith(fontSize: 17)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              key: _cardKey,
              minimum: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.md),
              child: DecoratedBox(
                // Rounded like the panel, or the shadow shows as a grey box.
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.xl), boxShadow: Glow.overlay),
                child: GlassPanel(
                  tint: meetupColor,
                  padding: const EdgeInsets.fromLTRB(14, Space.md, 14, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        liveRegion: true,
                        child: Text(headline, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.heading),
                      ),
                      if (rel != null)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xxs),
                          child: Text(
                            rel.distanceM < 15 ? 'Where you are' : '${rel.away} ${rel.compassWord} of you',
                            style: AppType.mono,
                          ),
                        ),
                      if (_picking) ...[
                        const SizedBox(height: Space.md),
                        PrimaryButton(
                          label: widget.confirmLabel!,
                          icon: Icons.flag_rounded,
                          color: meetupColor,
                          size: ButtonSize.glove,
                          onPressed: () =>
                              Navigator.pop(context, PickedPoint(_centre.latitude, _centre.longitude, where)),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The pin that marks the middle of the map: its tip is the chosen point.
class _CentrePin extends StatelessWidget {
  const _CentrePin();

  @override
  Widget build(BuildContext context) {
    // Twice the pin's height with the pin in the upper half, so the tip (not
    // the middle of the pin) sits on the centre of the map.
    return SizedBox(
      width: 60,
      height: 112,
      child: Column(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: meetupColor,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.black, width: 2),
              boxShadow: Glow.overlay,
            ),
            child: const Icon(Icons.flag_rounded, size: 26, color: Colors.black),
          ),
          Container(width: 4, height: 12, color: Colors.black),
          // A small ring on the ground where the tip touches.
          Transform.translate(
            offset: const Offset(0, -5),
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: meetupColor,
                border: Border.all(color: Colors.black, width: 2),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  const _RoundButton({required this.icon, required this.tooltip, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surfaceLow.withValues(alpha: 0.92),
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.hairline),
        boxShadow: Glow.overlay,
      ),
      child: IconButton(
        tooltip: tooltip,
        constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
        icon: Icon(icon, color: AppColors.text),
        onPressed: onPressed,
      ),
    );
  }
}
