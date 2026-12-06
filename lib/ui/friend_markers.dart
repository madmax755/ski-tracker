import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/friends/models.dart';
import 'theme.dart';

/// A friend to draw on the map.
class FriendMarkerData {
  final GroupMember member;
  final int? ageMs;
  const FriendMarkerData(this.member, this.ageMs);
}

/// Map markers for the friends who have shared a position.
List<Marker> friendMarkers(List<FriendMarkerData> friends, {void Function(GroupMember member)? onTap}) => [
      for (final f in friends)
        if (f.member.position != null)
          Marker(
            point: LatLng(f.member.position!.lat, f.member.position!.lon),
            width: 150,
            height: 74,
            alignment: Alignment.topCenter,
            child: GestureDetector(
              onTap: () => onTap?.call(f.member),
              child: FriendMarker(data: f),
            ),
          ),
    ];

/// Name, state and "2 min ago" above a dot at the friend's position.
class FriendMarker extends StatelessWidget {
  final FriendMarkerData data;
  const FriendMarker({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final activity = activityFromWire(data.member.state);
    final age = data.ageMs;
    final stale = age == null || age > 5 * 60 * 1000;
    final color = stale ? AppColors.idle : (activity == null ? AppColors.accent : activityColor(activity));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color, width: 2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (activity != null) ...[
                    Icon(activityIcon(activity), size: 15, color: color),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(
                      data.member.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ],
              ),
              Text(
                age == null ? 'no signal yet' : formatAgo(age),
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textDim),
              ),
            ],
          ),
        ),
        Container(width: 3, height: 8, color: color),
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
        ),
      ],
    );
  }
}
