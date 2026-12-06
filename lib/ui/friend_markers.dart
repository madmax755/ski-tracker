import '../core/friends/models.dart';

/// A group member with how long ago they were last heard from.
class FriendMarkerData {
  final GroupMember member;
  final int? ageMs;
  const FriendMarkerData(this.member, this.ageMs);
}
