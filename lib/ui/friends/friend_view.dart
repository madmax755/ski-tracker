import 'distance.dart';
import 'package:flutter/painting.dart';

import '../../core/format.dart';
import '../../core/friends/api.dart';
import '../../core/friends/models.dart';
import '../../core/friends/whereabouts.dart';
import '../../core/motion_classifier.dart';
import '../../core/pistes.dart';
import '../theme.dart';

/// What the friends list, the detail sheet and the map markers all need to
/// know about one member, worked out once.

/// A position older than this is shown as "last seen", not as where they are.
const int staleAfterMs = 5 * 60 * 1000;

/// A battery at or below this is worth showing.
const int lowBatteryPercent = 20;

/// The meet-up point's own colour: none of the piste colours, the speed scale
/// or the activity colours, so it cannot be mistaken for a person or a run.
const Color meetupColor = Color(0xFFC3A6FF);

enum Freshness {
  /// Heard from within [staleAfterMs]: the position is where they are.
  live,

  /// Has a position, but an old one.
  stale,

  /// Never shared a position (or the server has forgotten it).
  never,
}

/// Where I am, for "how far and which way".
class MyPosition {
  final double lat;
  final double lon;
  final double? alt;
  const MyPosition(this.lat, this.lon, [this.alt]);
}

class FriendView {
  final GroupMember member;
  final bool isMe;

  /// Milliseconds since they were last heard from; null when never.
  final int? ageMs;
  final Freshness freshness;
  final Whereabouts? where;

  /// Where they are seen from me; null for myself or when either is unknown.
  final RelativePosition? relative;

  /// Their quick status, when one is up.
  final MemberStatus? status;
  final String initials;

  const FriendView({
    required this.member,
    required this.isMe,
    required this.ageMs,
    required this.freshness,
    required this.initials,
    this.where,
    this.relative,
    this.status,
  });

  String get id => member.id;
  String get name => member.name;
  bool get isLive => freshness == Freshness.live;
  bool get hasPosition => member.position != null;
  Activity? get activity => activityFromWire(member.state);

  /// State colour while live; grey once the position is old or missing.
  Color get color {
    final a = activity;
    if (!isLive) return AppColors.idle;
    return a == null ? AppColors.accent : activityColor(a);
  }

  bool get lowBattery => isLive && member.battery != null && member.battery! <= lowBatteryPercent;

  /// "Skiing", "On a lift", "Stopped"; null when the state is unknown.
  String? get stateText => switch (activity) {
        Activity.skiing => 'Skiing',
        Activity.lift => 'On a lift',
        Activity.idle => 'Stopped',
        null => null,
      };

  /// What they are doing and where, in a few words: "Skiing Jerusalem (red)",
  /// "On Masse 1", or just "Skiing" when the piste map has no name for it.
  String get activityPhrase => where?.phrase(member.state) ?? stateText ?? 'Sharing a position';

  /// One sentence for a screen reader.
  String get spoken {
    final parts = <String>[
      isMe ? '$name, you' : name,
      switch (freshness) {
        Freshness.live => activityPhrase,
        Freshness.stale => 'last seen ${formatAgo(ageMs ?? 0)}${where == null ? '' : ', near ${where!.text}'}',
        Freshness.never => 'no position shared yet',
      },
      if (relative != null) relative!.sentence,
      if (isLive && ageMs != null && !isMe) 'updated ${formatAgo(ageMs!)}',
      if (status != null) 'says: ${status!.text}',
      if (lowBattery) 'battery ${member.battery} percent',
    ];
    return parts.join('. ');
  }
}

/// Build the views for a whole group. [ageOf] is the sync engine's
/// `lastSeenAgeMs`, [statusOf] its `statusOf`.
List<FriendView> buildFriendViews({
  required List<GroupMember> members,
  required int? Function(GroupMember) ageOf,
  MemberStatus? Function(GroupMember)? statusOf,
  String? myId,
  PisteIndex? pistes,
  MyPosition? me,
}) {
  final initials = initialsFor(members);
  return [
    for (final m in members)
      _view(m, m.id == myId, ageOf(m), statusOf?.call(m), initials[m.id] ?? '?', pistes, me),
  ];
}

FriendView _view(GroupMember m, bool isMe, int? age, MemberStatus? status, String initials, PisteIndex? pistes,
    MyPosition? me) {
  final freshness = m.position == null || age == null
      ? Freshness.never
      : age > staleAfterMs
          ? Freshness.stale
          : Freshness.live;
  return FriendView(
    member: m,
    isMe: isMe,
    ageMs: age,
    freshness: freshness,
    initials: initials,
    where: pistes == null ? null : whereIs(pistes, m),
    relative: isMe || me == null ? null : relativeToFriend(myLat: me.lat, myLon: me.lon, myAlt: me.alt, friend: m),
    status: status,
  );
}

/// The list order: friends I can act on first. Live ones nearest first (most
/// recently heard from first when I have no position), then the stale by how
/// recently they were seen, then those who never shared. I am not included.
List<FriendView> orderFriends(Iterable<FriendView> views) {
  final list = [
    for (final v in views)
      if (!v.isMe) v,
  ];
  int byAge(FriendView a, FriendView b) => (a.ageMs ?? 1 << 62).compareTo(b.ageMs ?? 1 << 62);
  int cmp(FriendView a, FriendView b) {
    final f = a.freshness.index.compareTo(b.freshness.index);
    if (f != 0) return f;
    if (a.isLive) {
      final da = a.relative?.distanceM, db = b.relative?.distanceM;
      if (da != null && db != null && da != db) return da.compareTo(db);
    }
    final c = byAge(a, b);
    return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  return list..sort(cmp);
}

/// One or two letters per member for the avatar and the map marker, unique
/// within the group: "Samantha", "Sara" and "Sam" become SA, SR and SM.
Map<String, String> initialsFor(Iterable<GroupMember> members) {
  final out = <String, String>{};
  final used = <String>{};
  // In joining order, so nobody's letters change when someone new joins.
  for (final m in members) {
    final first = _initials(m.name);
    if (used.add(first)) {
      out[m.id] = first;
      continue;
    }
    // Taken: the first letter with each later letter of the name in turn,
    // then with a number.
    final letters = _letters(m.name);
    String? pick;
    for (var i = 1; i < letters.length && pick == null; i++) {
      final c = '${letters.first}${letters[i]}'.toUpperCase();
      if (used.add(c)) pick = c;
    }
    for (var n = 2; pick == null; n++) {
      final c = '${first[0]}$n';
      if (used.add(c)) pick = c;
    }
    out[m.id] = pick;
  }
  return out;
}

List<String> _letters(String name) => [
      for (final r in name.runes)
        if (_isLetterOrDigit(r)) String.fromCharCode(r),
    ];

bool _isLetterOrDigit(int r) =>
    (r >= 0x30 && r <= 0x39) || (r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || r >= 0xC0;

String _initials(String name) {
  final words = [
    for (final w in name.trim().split(RegExp(r'[\s\-_.]+')))
      if (_letters(w).isNotEmpty) _letters(w),
  ];
  if (words.isEmpty) return '?';
  if (words.length == 1) {
    final w = words.first;
    return (w.length == 1 ? w.first : '${w[0]}${w[1]}').toUpperCase();
  }
  return '${words.first.first}${words[1].first}'.toUpperCase();
}

/// "24 min left", "1 h 10 min left", "under a minute left".
String formatTimeLeft(int ms) {
  if (ms < 60000) return 'under a minute left';
  final min = (ms / 60000).round();
  if (min < 60) return '$min min left';
  final h = min ~/ 60, m = min % 60;
  return m == 0 ? '$h h left' : '$h h $m min left';
}

/// "14:05" in the phone's local time.
String formatTimeOfDay(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// How far off a meeting time is: "in 25 min", "now", "10 min ago".
String formatUntil(DateTime time, DateTime now) {
  final min = (time.difference(now).inSeconds / 60).round();
  if (min == 0) return 'now';
  final abs = min.abs();
  final text = abs < 60 ? '$abs min' : (abs % 60 == 0 ? '${abs ~/ 60} h' : '${abs ~/ 60} h ${abs % 60} min');
  return min > 0 ? 'in $text' : '$text ago';
}

/// What to tell the user when something they did for the group failed.
String friendlyFriendsError(Object e) {
  if (e is! ApiException) return 'That did not work. Please try again.';
  return switch (e.code) {
    'no_such_group' => 'No group with that code. Check it and try again.',
    'bad_code' => 'That code does not look right. It is 8 characters, like ABCD-1234.',
    'group_full' => 'That group is full.',
    'rate_limited' => 'Too many changes in a short time. Wait a few minutes and try again.',
    'unsupported' => 'Your group\'s server does not offer this yet.',
    'bad_meetup' => 'That meet-up point was not accepted. The time has to be within the next 12 hours.',
    'bad_status' => 'That status was not accepted. Keep it short: 60 characters at most.',
    'bad_group_name' => 'That name was not accepted. Keep it short: 40 characters at most.',
    'member_gone' => 'You are no longer in this group. Join it again first.',
    'no_group' => 'You are not in a group.',
    _ => e.status == null ? 'No connection. Try again when you have signal.' : 'The server could not do that (${e.status}). Try again in a moment.',
  };
}
