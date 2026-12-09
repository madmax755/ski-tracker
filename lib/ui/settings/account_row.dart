import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/account_service.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'account_screen.dart';
import 'setting_rows.dart';

/// "today 16:04", "yesterday 18:30", "3 Dec": when something happened, as
/// short as it can be said. [now] is for tests.
String backupTimeText(DateTime at, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final days = DateTime(today.year, today.month, today.day).difference(DateTime(at.year, at.month, at.day)).inDays;
  final clock = DateFormat('HH:mm').format(at);
  if (days <= 0) return 'today $clock';
  if (days == 1) return 'yesterday $clock';
  return DateFormat(at.year == today.year ? 'd MMM' : 'd MMM yyyy').format(at);
}

/// "12 of 12 days backed up · today 16:04": how the backup stands. [stored]
/// is null until the days have been counted.
String backupSummary({required int? stored, required int? backedUp, DateTime? lastBackupAt, DateTime? now}) {
  final String count;
  if (stored == null || backedUp == null) {
    count = 'Signed in';
  } else if (stored == 0) {
    count = 'No days recorded yet';
  } else {
    count = '$backedUp of $stored ${stored == 1 ? 'day' : 'days'} backed up';
  }
  return lastBackupAt == null ? count : '$count · ${backupTimeText(lastBackupAt, now: now)}';
}

/// "Restoring 14 days…": what a run is doing, or null when none is running.
String? backupActivityText(AccountService a) {
  String days(int n) => n == 1 ? '1 day' : '$n days';
  return switch (a.activity) {
    AccountActivity.idle => null,
    AccountActivity.checking => 'Checking the backup…',
    AccountActivity.backingUp => 'Backing up ${days(a.stepTotal)}…',
    AccountActivity.restoring => 'Restoring ${days(a.stepTotal)}…',
  };
}

/// What Settings says about the account, and the way to [AccountScreen].
/// Only put it on screen while [AccountService.available]: a server without
/// accounts shows nothing of them.
class AccountRow extends StatelessWidget {
  const AccountRow({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final account = app.account;
    return ListenableBuilder(
      listenable: Listenable.merge([account, app.settings]),
      builder: (context, _) {
        final signedIn = account.account;
        final doing = backupActivityText(account);
        final String subtitle;
        if (signedIn == null) {
          subtitle = account.notice ?? 'Back up your days';
        } else {
          final state = doing ??
              (account.waitingForRecording
                  ? 'Backs up when the recording is stopped'
                  : backupSummary(
                      stored: account.daysStored, backedUp: account.daysBackedUp, lastBackupAt: account.lastBackupAt));
          subtitle = [if (signedIn.email.isNotEmpty) signedIn.email, state, if (doing == null) ?account.problem].join('\n');
        }
        return ListRow(
          subtitleLines: 6,
          leading: doing != null
              ? const RowSpinner()
              : Icon(signedIn == null ? Icons.cloud_upload_outlined : Icons.cloud_done_outlined,
                  color: signedIn == null ? null : AppColors.start),
          title: 'Account',
          subtitle: subtitle,
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AccountScreen())),
        );
      },
    );
  }
}
