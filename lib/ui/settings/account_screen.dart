import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/account_service.dart';
import '../app_scope.dart';
import '../friends/kit.dart';
import '../theme.dart';
import '../widgets.dart';
import 'account_row.dart';

String _host(String url) => Uri.tryParse(url)?.host ?? url;

/// The account: signed out, what one is for and the way in (an email
/// address, then the code sent to it); signed in, how the backup stands and
/// the ways out.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> with AppState<AccountScreen> {
  AccountService get _account => app.account;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _account.refreshCounts();
  }

  Future<void> _signOut() async {
    final ok = await confirm(context,
        title: 'Sign out?',
        message: 'Your days stay on this phone, and the copies on the server stay too. New days are not backed up '
            'until you sign in again.',
        action: 'Sign out');
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    await _account.signOut();
    if (!mounted) return;
    setState(() => _busy = false);
    showSnack(context, 'Signed out. Your days are still on this phone.');
  }

  Future<void> _delete() async {
    final ok = await confirm(context,
        title: 'Delete account?',
        message: 'The account and every day backed up on the server are deleted for good. The days on this phone '
            'stay.',
        action: 'Delete account',
        destructive: true);
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await _account.deleteAccount();
      Haptics.heavy();
      if (mounted) showSnack(context, 'Account deleted. Your days are still on this phone.');
    } catch (e) {
      Haptics.reject();
      if (mounted) showSnack(context, 'The account was not deleted. ${accountProblemText(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([_account, app.settings]),
          builder: (context, _) => ListView(
            padding: Space.screen,
            children: _account.signedIn ? _signedIn(context) : _signedOut(context),
          ),
        ),
      ),
    );
  }

  List<Widget> _signedOut(BuildContext context) {
    final host = _host(app.settings.serverUrl);
    final notice = _account.notice;
    return [
      if (notice != null) ...[
        InlineBanner(tone: BannerTone.warning, title: notice),
        const SizedBox(height: Space.lg),
      ],
      Semantics(header: true, child: const Text('Back up your days', style: AppType.title)),
      const SizedBox(height: Space.sm),
      Text(
        'With an account every finished day is copied to the app\'s server. A lost or new phone then takes '
        'nothing with it: sign in, and the days are back.',
        style: AppType.body.copyWith(color: AppColors.textDim),
      ),
      const SizedBox(height: Space.lg),
      const _Point(Icons.cloud_upload_outlined, AppColors.skiing, 'Each day goes up by itself when you stop recording'),
      const _Point(Icons.phone_android, AppColors.start, 'On another phone, signing in brings your days back'),
      const _Point(Icons.signal_cellular_off, AppColors.lift, 'Recording never waits for it: no account and no signal needed'),
      const SizedBox(height: Space.sm),
      const _SignInForm(key: ValueKey('sign-in')),
      const SizedBox(height: Space.lg),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.lock_outline, size: 18, color: AppColors.textDim),
          ),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Text(
              'Signing in sends your email address to $host. From then on the full track of every recorded day '
              'goes there too, the days already on this phone included: positions, times, heights, speeds, GPS '
              'accuracy and air pressure. No password, nothing for adverts, and you can delete it all again.',
              style: AppType.caption,
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _signedIn(BuildContext context) {
    final a = _account.account!;
    final doing = backupActivityText(_account);
    final problem = _account.problem;
    final total = _account.stepTotal;
    return [
      GlassPanel(
        tint: doing == null ? null : AppColors.accent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('SIGNED IN AS', style: AppType.label),
            const SizedBox(height: Space.xxs),
            Text(a.email.isEmpty ? 'Your account' : a.email, style: AppType.heading),
            const Padding(padding: EdgeInsets.symmetric(vertical: Space.md), child: Hairline()),
            if (doing != null) ...[
              Semantics(liveRegion: true, child: Text(doing, style: AppType.heading.copyWith(fontSize: 17))),
              const SizedBox(height: Space.md),
              ProgressBar(value: total > 0 ? _account.stepDone / total : null),
              if (total > 0) ...[
                const SizedBox(height: Space.sm),
                Text('${_account.stepDone} of $total', style: AppType.mono.copyWith(fontSize: 13)),
              ],
            ] else ...[
              Text(
                backupSummary(stored: _account.daysStored, backedUp: _account.daysBackedUp),
                key: const ValueKey('backup-count'),
                style: AppType.heading.copyWith(fontSize: 17),
              ),
              const SizedBox(height: Space.xxs),
              Text(
                _account.lastBackupAt == null
                    ? 'Not backed up yet'
                    : 'Last backed up ${backupTimeText(_account.lastBackupAt!)}',
                style: AppType.caption,
              ),
            ],
          ],
        ),
      ),
      if (_account.waitingForRecording) ...[
        const SizedBox(height: Space.md),
        const InlineBanner(
          title: 'Backs up when the recording is stopped',
          message: 'Nothing is read or sent while you record.',
        ),
      ] else if (problem != null && doing == null) ...[
        const SizedBox(height: Space.md),
        InlineBanner(tone: BannerTone.warning, title: problem),
      ],
      const SizedBox(height: Space.lg),
      PrimaryButton(
        label: 'Back up now',
        icon: Icons.cloud_upload_outlined,
        busy: doing != null,
        onPressed: _busy ? null : _account.syncNow,
      ),
      const SizedBox(height: Space.md),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.xs),
        child: Text(
          'Each finished day goes to ${_host(a.serverUrl)} when you stop recording and when you open the app. A day '
          'you delete here is deleted there too. Days this phone does not have are brought back from there.',
          style: AppType.caption,
        ),
      ),
      const SizedBox(height: Space.xl),
      SecondaryButton(label: 'Sign out', icon: Icons.logout, onPressed: _busy ? null : _signOut),
      const SizedBox(height: Space.xs),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.xs),
        child: Text('Your days stay on this phone and on the server.', style: AppType.caption),
      ),
      const SizedBox(height: Space.xl),
      // Once in a lifetime: in reach, but not the loudest thing on the page.
      Center(
        child: SecondaryButton(
          label: 'Delete account',
          icon: Icons.delete_outline,
          color: AppColors.stop,
          size: ButtonSize.compact,
          expand: false,
          onPressed: _busy ? null : _delete,
        ),
      ),
      const SizedBox(height: Space.sm),
      Text(
        'Deletes the account and the copies on the server. The days on this phone stay.',
        textAlign: TextAlign.center,
        style: AppType.caption,
      ),
    ];
  }
}

class _Point extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  const _Point(this.icon, this.color, this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: Row(
        children: [
          IconDisc(icon: icon, color: color, size: 38),
          const SizedBox(width: Space.md),
          Expanded(child: Text(text, style: AppType.body.copyWith(fontSize: 15, height: 1.3, fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }
}

/// The way in: an email address, then the code sent to it.
class _SignInForm extends StatefulWidget {
  const _SignInForm({super.key});

  @override
  State<_SignInForm> createState() => _SignInFormState();
}

class _SignInFormState extends State<_SignInForm> with AppState<_SignInForm> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _codeFocus = FocusNode();

  /// The address a code was sent to; null while the address is being asked.
  String? _sentTo;
  bool _busy = false;
  String? _error;

  AccountService get _account => app.account;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  bool get _emailLooksRight {
    final e = _email.text.trim();
    final at = e.indexOf('@');
    return at > 0 && e.indexOf('.', at) > at + 1 && !e.endsWith('.') && !e.contains(' ');
  }

  Future<void> _send() async {
    if (_busy) return;
    final email = _email.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _account.requestCode(email);
      Haptics.confirm();
      if (!mounted) return;
      setState(() {
        _sentTo = email;
        _code.clear();
      });
      _codeFocus.requestFocus();
    } catch (e) {
      Haptics.reject();
      if (mounted) setState(() => _error = accountProblemText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn() async {
    final email = _sentTo;
    if (_busy || email == null || _code.text.length < _account.codeLength) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // The screen moves on by itself: it shows the account once there is one.
      await _account.signIn(email, _code.text);
      Haptics.confirm();
    } catch (e) {
      Haptics.reject();
      if (mounted) setState(() => _error = accountProblemText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sentTo = _sentTo;
    final digits = _account.codeLength;
    if (sentTo == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _email,
            maxLength: 254,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _emailLooksRight ? _send() : null,
            style: AppType.body.copyWith(fontSize: 18),
            decoration: const InputDecoration(labelText: 'Email address', counterText: ''),
          ),
          ErrorLine(_error),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: 'Send me a code',
            icon: Icons.mail_outline,
            size: ButtonSize.glove,
            busy: _busy,
            onPressed: _emailLooksRight ? _send : null,
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('A $digits-digit code is on its way to $sentTo. Type or paste it here.',
            style: AppType.body.copyWith(fontSize: 15, height: 1.3)),
        const SizedBox(height: Space.md),
        TextField(
          controller: _code,
          focusNode: _codeFocus,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          // Pasted with spaces, or with the sentence around it: the digits count.
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(digits)],
          textInputAction: TextInputAction.done,
          textAlign: TextAlign.center,
          onChanged: (v) {
            setState(() => _error = null);
            if (v.length == digits) _signIn();
          },
          onSubmitted: (_) => _signIn(),
          style: AppType.mono.copyWith(fontSize: 28, letterSpacing: 8, color: AppColors.text),
          decoration: InputDecoration(labelText: 'Code', hintText: '0' * digits, counterText: ''),
        ),
        ErrorLine(_error),
        const SizedBox(height: Space.lg),
        PrimaryButton(
          label: 'Sign in',
          icon: Icons.login,
          size: ButtonSize.glove,
          busy: _busy,
          onPressed: _code.text.length == digits ? _signIn : null,
        ),
        const SizedBox(height: Space.sm),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: [
            TextButton(onPressed: _busy ? null : _send, child: const Text('Send a new code')),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _sentTo = null;
                        _error = null;
                      }),
              child: const Text('Another address'),
            ),
          ],
        ),
      ],
    );
  }
}
