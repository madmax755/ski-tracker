import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/friends/api.dart';
import '../core/friends/models.dart';
import '../services/app.dart';
import 'theme.dart';
import 'widgets.dart';

/// Group membership and the list of friends with their state and last-seen.
class FriendsScreen extends StatefulWidget {
  final void Function(String memberId) onShowOnMap;
  const FriendsScreen({super.key, required this.onShowOnMap});

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  bool _busy = false;

  Future<bool> _ensureName() async {
    final app = App.instance;
    if (app.settings.displayName.isNotEmpty) return true;
    final name = await promptText(context, title: 'Your name', hint: 'Shown to your friends', maxLength: 32);
    if (name == null || name.isEmpty) return false;
    await app.settings.setDisplayName(name);
    return true;
  }

  Future<void> _run(Future<void> Function() action, String okMessage) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) showSnack(context, okMessage);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, _friendly(e));
    } catch (e) {
      if (mounted) showSnack(context, 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _friendly(ApiException e) => switch (e.code) {
        'no_such_group' => 'No group with that code. Check it and try again.',
        'bad_code' => 'That code does not look right (8 characters, like ABCD-1234).',
        'group_full' => 'That group is full.',
        'rate_limited' => 'Too many attempts. Wait a few minutes and try again.',
        _ => e.status == null ? 'No connection to the server. Try again when you have signal.' : e.toString(),
      };

  Future<void> _create() async {
    if (!await _ensureName() || !mounted) return;
    final name = await promptText(context, title: 'Group name', initial: 'Ski group', action: 'Create');
    if (name == null) return;
    await _run(() => App.instance.friends.createGroup(name), 'Group created. Share the code with your friends.');
  }

  Future<void> _join() async {
    if (!await _ensureName() || !mounted) return;
    final code = await promptText(context,
        title: 'Join code', hint: 'ABCD-1234', action: 'Join', maxLength: 12, capitals: true);
    if (code == null || code.isEmpty) return;
    await _run(() => App.instance.friends.joinGroup(code), 'Joined the group.');
  }

  Future<void> _leave() async {
    final ok = await confirm(context,
        title: 'Leave group?', message: 'Your friends will no longer see you, and you will not see them.', action: 'Leave', destructive: true);
    if (!ok) return;
    await _run(App.instance.friends.leaveGroup, 'You left the group.');
  }

  /// The server forgot us (idle for 3 days): join the same group again.
  Future<void> _rejoin(String code) async {
    await _run(() => App.instance.friends.joinGroup(code), 'Re-joined the group.');
  }

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([app.friends, app.settings, app.tracking]),
      builder: (context, _) {
        final engine = app.friends.engine;
        final creds = engine.credentials;
        return SafeArea(
          child: creds == null ? _noGroup() : _group(creds),
        );
      },
    );
  }

  Widget _noGroup() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 24),
        const Icon(Icons.groups, size: 72, color: AppColors.accent),
        const SizedBox(height: 12),
        const Text('See your friends on the piste map',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Text(
          'Create a group and share its code, or join with a code from a friend. '
          'Your position is only shared while you are recording, and only with the group.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 16, color: AppColors.textDim),
        ),
        const SizedBox(height: 24),
        SizedBox(
          height: 60,
          child: FilledButton.icon(
            onPressed: _busy ? null : _create,
            icon: const Icon(Icons.add),
            label: const Text('Create a group', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 60,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _join,
            icon: const Icon(Icons.login),
            label: const Text('Join with a code', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }

  Widget _group(GroupCredentials creds) {
    final app = App.instance;
    final engine = app.friends.engine;
    final members = engine.members;
    return RefreshIndicator(
      onRefresh: app.friends.refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        children: [
          _statusCard(),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(engine.groupName ?? creds.groupName,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          creds.code,
                          style: const TextStyle(
                            fontSize: 38,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 3,
                            color: AppColors.accent,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy code',
                      icon: const Icon(Icons.copy, size: 28),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: creds.code));
                        if (mounted) showSnack(context, 'Join code copied');
                      },
                    ),
                  ],
                ),
                const Text('Friends join with this code in their Friends tab.',
                    style: TextStyle(fontSize: 14, color: AppColors.textDim)),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Material(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: SwitchListTile(
              value: app.settings.sharingEnabled,
              onChanged: (v) => app.friends.setSharing(v),
              title: const Text('Share my position', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              subtitle: Text(
                !app.settings.sharingEnabled
                    ? 'Paused: friends see your last known position'
                    : app.tracking.isRecording
                        ? 'Sharing every ${engine.currentShareInterval.inSeconds} s while recording'
                        : 'Only while recording (not recording now)',
                style: const TextStyle(fontSize: 14, color: AppColors.textDim),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('MEMBERS (${members.length})',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 1.0, color: AppColors.textDim)),
          const SizedBox(height: 8),
          if (members.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                engine.lastSyncAt == null ? 'Waiting for the first sync…' : 'Nobody here yet.',
                style: const TextStyle(fontSize: 16, color: AppColors.textDim),
              ),
            ),
          for (final m in members) _memberRow(m, m.id == creds.memberId),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: AppColors.stop),
            onPressed: _busy ? null : _leave,
            icon: const Icon(Icons.logout),
            label: const Text('Leave group'),
          ),
        ],
      ),
    );
  }

  Widget _statusCard() {
    final engine = App.instance.friends.engine;
    final last = engine.lastSyncAt;
    final String title;
    final String detail;
    final Color color;
    final IconData icon;
    if (engine.membershipLost) {
      title = 'Not in the group any more';
      detail = 'The server removed you after 3 days without contact.';
      color = AppColors.stop;
      icon = Icons.person_off;
    } else if (engine.online) {
      title = 'Online';
      detail = 'Last synced ${formatAgo(DateTime.now().difference(last!).inMilliseconds)}';
      color = AppColors.start;
      icon = Icons.cloud_done;
    } else {
      title = 'Offline';
      final pending = App.instance.friends.pendingCount;
      detail = (last == null ? 'Not synced yet' : 'Last synced ${formatAgo(DateTime.now().difference(last).inMilliseconds)}') +
          (pending > 0 ? ' · $pending position${pending == 1 ? '' : 's'} waiting to send' : '');
      color = AppColors.warning;
      icon = Icons.cloud_off;
    }
    final creds = engine.credentials;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color, width: 1.5),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
                Text(detail, style: const TextStyle(fontSize: 14, color: AppColors.text)),
              ],
            ),
          ),
          if (engine.membershipLost && creds != null)
            FilledButton(onPressed: _busy ? null : () => _rejoin(creds.code), child: const Text('Re-join'))
          else
            IconButton(
              tooltip: 'Sync now',
              icon: const Icon(Icons.refresh, size: 28),
              onPressed: App.instance.friends.refresh,
            ),
        ],
      ),
    );
  }

  Widget _memberRow(GroupMember m, bool isMe) {
    final engine = App.instance.friends.engine;
    final age = engine.lastSeenAgeMs(m);
    final activity = activityFromWire(m.state);
    final stale = age == null || age > 5 * 60 * 1000;
    final color = stale || activity == null ? AppColors.idle : activityColor(activity);
    final stateText = activity == null
        ? 'No position yet'
        : switch (m.state) { 'lift' => 'On a lift', 'skiing' => 'Skiing', _ => 'Idle' };
    final parts = <String>[
      if (m.position == null) 'No position shared' else stateText,
      if (age != null) formatAgo(age),
      if (m.position?.alt != null) '${formatMetres(m.position!.alt!)} m',
      if (m.battery != null) '🔋 ${m.battery}%',
    ];
    return GestureDetector(
      onTap: isMe || m.position == null ? null : () => widget.onShowOnMap(m.id),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.2), shape: BoxShape.circle),
              child: Icon(activity == null ? Icons.person : activityIcon(activity), color: color, size: 26),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(isMe ? '${m.name} (you)' : m.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                  Text(parts.join(' · '), style: const TextStyle(fontSize: 14, color: AppColors.textDim)),
                ],
              ),
            ),
            if (!isMe && m.position != null) const Icon(Icons.map_outlined, color: AppColors.accent, size: 28),
          ],
        ),
      ),
    );
  }
}
