import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/friends/models.dart';
import '../services/app.dart';
import 'ski_map.dart';
import 'theme.dart';
import 'widgets.dart';

/// Live piste map: today's track, my position and friends.
class MapScreen extends StatefulWidget {
  /// Set to a member id to centre on that friend (from the friends list).
  final ValueNotifier<String?> focusMember;
  const MapScreen({super.key, required this.focusMember});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final MapController _controller = MapController();
  bool _ready = false;
  bool _followMe = true;

  @override
  void initState() {
    super.initState();
    widget.focusMember.addListener(_onFocus);
    App.instance.tracking.addListener(_onTracking);
  }

  @override
  void dispose() {
    widget.focusMember.removeListener(_onFocus);
    App.instance.tracking.removeListener(_onTracking);
    _controller.dispose();
    super.dispose();
  }

  LatLng? get _me {
    final fix = App.instance.tracking.lastFix;
    return fix == null ? null : LatLng(fix.lat, fix.lon);
  }

  void _onTracking() {
    if (!_ready || !_followMe || !mounted) return;
    final me = _me;
    if (me != null && App.instance.tracking.isRecording) {
      _controller.move(me, _controller.camera.zoom);
    }
  }

  void _onFocus() {
    final id = widget.focusMember.value;
    if (id == null) return;
    widget.focusMember.value = null;
    for (final m in App.instance.friends.engine.members) {
      if (m.id == id) {
        _centreOn(m);
        return;
      }
    }
  }

  void _centreOn(GroupMember m) {
    final p = m.position;
    if (p == null) {
      showSnack(context, '${m.name} has not shared a position yet');
      return;
    }
    if (!_ready) return;
    setState(() => _followMe = false);
    _controller.move(LatLng(p.lat, p.lon), _controller.camera.zoom < 15 ? 15 : _controller.camera.zoom);
  }

  void _centreOnMe() {
    final me = _me;
    if (me == null) {
      showSnack(context, 'No GPS position yet. Start recording to see yourself on the map.');
      return;
    }
    setState(() => _followMe = true);
    if (_ready) _controller.move(me, _controller.camera.zoom < 15 ? 15 : _controller.camera.zoom);
  }

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([app.tracking, app.friends, app.settings, app.pistes]),
      builder: (context, _) {
        final engine = app.friends.engine;
        final myId = engine.credentials?.memberId;
        final others = [
          for (final m in engine.members)
            if (m.id != myId) FriendMarkerData(m, engine.lastSeenAgeMs(m)),
        ];
        return Stack(
          children: [
            SkiMap(
              controller: _controller,
              analyses: app.tracking.todayAnalysis.sessions,
              friends: others,
              myPosition: app.tracking.isRecording ? _me : null,
              initialCenter: _me,
              showLegend: app.tracking.todayAnalysis.sessions.isNotEmpty,
              onFriendTap: _centreOn,
              onUserGesture: () {
                if (_followMe) setState(() => _followMe = false);
              },
            ),
            // MapController can only be used once the map has been laid out.
            _ReadyProbe(onReady: () => _ready = true),
            SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (engine.inGroup) _syncChip(),
                    if (others.isNotEmpty)
                      SizedBox(
                        height: 52,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          children: [
                            for (final f in others)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ActionChip(
                                  backgroundColor: Colors.black.withValues(alpha: 0.85),
                                  avatar: Icon(
                                    activityFromWire(f.member.state) == null
                                        ? Icons.person
                                        : activityIcon(activityFromWire(f.member.state)!),
                                    size: 18,
                                    color: AppColors.text,
                                  ),
                                  label: Text(
                                    '${f.member.name} · ${f.ageMs == null ? '–' : formatAgo(f.ageMs!)}',
                                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                                  ),
                                  onPressed: () => _centreOn(f.member),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Positioned(
              right: 14,
              bottom: 26,
              child: FloatingActionButton(
                heroTag: 'centre-me',
                backgroundColor: _followMe ? AppColors.accent : AppColors.surfaceHigh,
                foregroundColor: _followMe ? Colors.black : AppColors.text,
                onPressed: _centreOnMe,
                child: const Icon(Icons.my_location, size: 28),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _syncChip() {
    final engine = App.instance.friends.engine;
    final online = engine.online;
    final last = engine.lastSyncAt;
    final text = engine.membershipLost
        ? 'Removed from group – re-join in Friends'
        : online
            ? 'Friends: live'
            : last == null
                ? 'Friends: offline'
                : 'Friends: offline · synced ${formatAgo(DateTime.now().difference(last).inMilliseconds)}';
    final color = online ? AppColors.start : AppColors.warning;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(online ? Icons.cloud_done : Icons.cloud_off, size: 16, color: color),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }
}

class _ReadyProbe extends StatefulWidget {
  final VoidCallback onReady;
  const _ReadyProbe({required this.onReady});

  @override
  State<_ReadyProbe> createState() => _ReadyProbeState();
}

class _ReadyProbeState extends State<_ReadyProbe> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onReady());
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
