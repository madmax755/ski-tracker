import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/friends/invite.dart';
import '../../core/friends/models.dart';
import '../../services/app.dart';
import '../../services/friends_service.dart';
import '../theme.dart';
import '../widgets.dart';
import 'friend_view.dart';
import 'kit.dart';

/// Create a group. Asks for my name too when the app does not have one yet.
/// Completes with true once the group exists.
Future<bool> showCreateGroupSheet(BuildContext context) async {
  final ok = await showAppSheet<bool>(
    context,
    title: 'Create a group',
    subtitle: 'You get a link and a code to send to your friends. Only people who have them can join.',
    builder: (_) => const _GroupForm(join: false),
  );
  return ok ?? false;
}

/// Join a group from a code, an invite link or a whole pasted invitation.
/// Completes with true once joined.
Future<bool> showJoinGroupSheet(BuildContext context) async {
  final ok = await showAppSheet<bool>(
    context,
    title: 'Join a group',
    subtitle: 'Paste the invitation a friend sent you, or type their code.',
    builder: (_) => const _GroupForm(join: true),
  );
  return ok ?? false;
}

String _host(String url) {
  var u = url.trim().toLowerCase();
  final i = u.indexOf('://');
  if (i >= 0) u = u.substring(i + 3);
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  return u;
}

class _GroupForm extends StatefulWidget {
  final bool join;
  const _GroupForm({required this.join});

  @override
  State<_GroupForm> createState() => _GroupFormState();
}

class _GroupFormState extends State<_GroupForm> {
  late final bool _askName = App.instance.settings.displayName.isEmpty;
  final _name = TextEditingController();
  final _group = TextEditingController(text: 'Ski group');
  final _invite = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _group.dispose();
    _invite.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      // No clipboard access: same as an empty one.
    }
    if (!mounted) return;
    if (text == null || text.trim().isEmpty) {
      setState(() => _error = 'Nothing to paste. Copy the invitation first, then come back.');
      return;
    }
    final t = text.trim();
    setState(() {
      _invite.text = t.length > 300 ? t.substring(0, 300) : t;
      _error = parseInvite(t) == null ? 'That does not contain a group code or invite link.' : null;
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    final app = App.instance;
    final name = _name.text.trim();
    if (_askName && name.isEmpty) {
      setState(() => _error = 'Enter your name first: it is how your friends see you.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_askName) await app.settings.setDisplayName(name);
      if (widget.join) {
        await app.friends.joinGroup(_invite.text);
      } else {
        final g = _group.text.trim();
        await app.friends.createGroup(g.isEmpty ? 'Ski group' : g);
      }
      Haptics.confirm();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      Haptics.reject();
      if (mounted) setState(() => _error = friendlyFriendsError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final invite = widget.join ? parseInvite(_invite.text) : null;
    final otherServer = invite?.serverUrl != null && _host(invite!.serverUrl!) != _host(App.instance.settings.serverUrl);
    final ready = widget.join ? invite != null : true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_askName) ...[
          TextField(
            controller: _name,
            maxLength: 32,
            textCapitalization: TextCapitalization.words,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            onChanged: (_) => setState(() => _error = null),
            decoration: const InputDecoration(labelText: 'Your name', hintText: 'Shown to your friends', counterText: ''),
          ),
          const SizedBox(height: Space.md),
        ],
        if (widget.join) ...[
          TextField(
            controller: _invite,
            maxLength: 300,
            minLines: 1,
            maxLines: 3,
            autofocus: !_askName,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.visiblePassword,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => ready ? _submit() : null,
            style: AppType.body.copyWith(fontSize: 18),
            decoration: const InputDecoration(hintText: 'Code or invite link', counterText: ''),
          ),
          const SizedBox(height: Space.sm + 2),
          SecondaryButton(label: 'Paste', icon: Icons.content_paste, onPressed: _busy ? null : _paste),
          SwapFade(
            child: invite == null
                ? const SizedBox(key: ValueKey('none'), width: double.infinity)
                : Padding(
                    key: ValueKey(invite.code),
                    padding: const EdgeInsets.only(top: Space.md),
                    child: Semantics(
                      liveRegion: true,
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle, size: 20, color: AppColors.start),
                          const SizedBox(width: Space.sm),
                          Text('Group code ', style: AppType.caption.copyWith(color: AppColors.text)),
                          Flexible(
                            child: Text(invite.code,
                                maxLines: 1,
                                style: AppType.mono.copyWith(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.accent)),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
          if (otherServer)
            Padding(
              padding: const EdgeInsets.only(top: Space.sm),
              child: Text(
                'This link points at ${_host(invite.serverUrl!)}, but the app is set to ${_host(App.instance.settings.serverUrl)}. '
                'If joining fails, change the server in Settings.',
                style: AppType.caption,
              ),
            ),
        ] else
          TextField(
            controller: _group,
            maxLength: 40,
            autofocus: !_askName,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(labelText: 'Group name', counterText: ''),
          ),
        ErrorLine(_error),
        const SizedBox(height: Space.lg),
        PrimaryButton(
          label: _busy ? (widget.join ? 'Joining…' : 'Creating…') : (widget.join ? 'Join group' : 'Create group'),
          icon: widget.join ? Icons.login : Icons.add,
          size: ButtonSize.glove,
          onPressed: !ready || _busy ? null : _submit,
        ),
      ],
    );
  }
}

/// Type a status of my own and say how long it should stay up. Completes
/// with true once the group has it.
Future<bool> showCustomStatusSheet(BuildContext context, {String? initial}) async {
  final ok = await showAppSheet<bool>(
    context,
    title: 'Tell the group',
    subtitle: 'A short note next to your name. It disappears by itself.',
    builder: (_) => _StatusForm(initial: initial),
  );
  return ok ?? false;
}

class _StatusForm extends StatefulWidget {
  final String? initial;
  const _StatusForm({this.initial});

  @override
  State<_StatusForm> createState() => _StatusFormState();
}

class _StatusFormState extends State<_StatusForm> {
  late final _text = TextEditingController(text: widget.initial ?? '');
  int _minutes = 30;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _text.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await App.instance.friends.setStatus(text, ttl: Duration(minutes: _minutes));
      Haptics.confirm();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      Haptics.reject();
      if (mounted) setState(() => _error = friendlyFriendsError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _text,
          maxLength: 60,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => _submit(),
          style: AppType.body.copyWith(fontSize: 18),
          decoration: const InputDecoration(hintText: 'For example: Coffee at Chalet 2000'),
        ),
        const SizedBox(height: Space.xs),
        const Text('SHOW IT FOR', style: AppType.monoLabel),
        const SizedBox(height: Space.sm),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            for (final (min, label) in const [(15, '15 min'), (30, '30 min'), (60, '1 hour'), (120, '2 hours'), (240, '4 hours')])
              ChoicePill(label: label, selected: _minutes == min, onTap: () => setState(() => _minutes = min)),
          ],
        ),
        ErrorLine(_error),
        const SizedBox(height: Space.lg),
        PrimaryButton(
          label: _busy ? 'Telling the group…' : 'Post status',
          icon: Icons.chat_bubble_outline,
          size: ButtonSize.glove,
          onPressed: _text.text.trim().isEmpty || _busy ? null : _submit,
        ),
      ],
    );
  }
}

/// Rename the group for everyone in it. Completes with true once the server
/// has the new name.
Future<bool> showRenameGroupSheet(BuildContext context) async {
  final ok = await showAppSheet<bool>(
    context,
    title: 'Group name',
    subtitle: 'Everyone in the group sees the new name the next time their app updates.',
    builder: (_) => const _GroupNameForm(),
  );
  return ok ?? false;
}

class _GroupNameForm extends StatefulWidget {
  const _GroupNameForm();

  @override
  State<_GroupNameForm> createState() => _GroupNameFormState();
}

class _GroupNameFormState extends State<_GroupNameForm> {
  late final String _current = currentGroupName(App.instance.friends);
  late final _name = TextEditingController(text: _current);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a name first: it is what everyone in the group sees.');
      return;
    }
    if (name == _current) {
      Navigator.pop(context, false);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await App.instance.friends.renameGroup(name);
      Haptics.confirm();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      Haptics.reject();
      if (mounted) setState(() => _error = friendlyFriendsError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final friends = App.instance.friends;
    // The connection can drop (or come back) while the sheet is up.
    return ListenableBuilder(
      listenable: friends,
      builder: (context, _) {
        final note = renameGroupNote(friends);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              maxLength: 40,
              autofocus: true,
              enabled: note == null,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => note == null ? _submit() : null,
              style: AppType.body.copyWith(fontSize: 18),
              decoration: const InputDecoration(labelText: 'Group name', counterText: ''),
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(top: Space.sm),
                child: Text(note, style: AppType.caption),
              ),
            ErrorLine(_error),
            const SizedBox(height: Space.lg),
            PrimaryButton(
              label: _busy ? 'Saving…' : 'Save',
              icon: Icons.check,
              size: ButtonSize.glove,
              onPressed: _busy || note != null ? null : _submit,
            ),
          ],
        );
      },
    );
  }
}

/// The group's name as last heard from the server, or as stored.
String currentGroupName(FriendsService friends) =>
    (friends.engine.groupName ?? friends.group?.groupName ?? '').trim();

/// Why the group cannot be renamed from here right now, or null when it can.
String? renameGroupNote(FriendsService friends) {
  final engine = friends.engine;
  if (!engine.inGroup) return 'You are not in a group.';
  if (engine.membershipLost) return 'You are no longer in this group. Join it again first.';
  if (!engine.online) return 'Needs a connection to the group. Try again when you have signal.';
  if (!engine.supports(ServerFeature.groupName)) return 'Your group\'s server cannot rename groups yet.';
  return null;
}
