/// An account this phone is signed in to, on one server. The token is what
/// every request for the account is made with.
class AccountCredentials {
  final String serverUrl;
  final String accountId;
  final String email;
  final String token;

  const AccountCredentials({required this.serverUrl, required this.accountId, required this.email, required this.token});

  Map<String, dynamic> toJson() => {'serverUrl': serverUrl, 'accountId': accountId, 'email': email, 'token': token};

  /// Null when anything is missing: half a sign-in is no sign-in.
  static AccountCredentials? fromJson(Object? j) {
    if (j is! Map) return null;
    final server = j['serverUrl'], id = j['accountId'], email = j['email'], token = j['token'];
    if (server is! String || server.isEmpty || id is! String || id.isEmpty || token is! String || token.isEmpty) return null;
    return AccountCredentials(serverUrl: server, accountId: id, email: email is String ? email : '', token: token);
  }
}

int _int(Object? v) => v is num ? v.toInt() : 0;

/// What a server says about its accounts (`GET /api/account/config`).
class AccountConfig {
  /// How signing in works; this app knows `email-code`.
  final String signIn;

  /// Digits of the code sent by email.
  final int codeLength;

  /// The largest day file the server stores, in bytes (0: not said).
  final int maxDayBytes;

  /// How many days an account may hold (0: not said).
  final int maxDays;

  const AccountConfig({this.signIn = 'email-code', this.codeLength = 6, this.maxDayBytes = 0, this.maxDays = 0});

  factory AccountConfig.fromJson(Map<String, dynamic> j) => AccountConfig(
        signIn: j['signIn'] is String ? j['signIn'] as String : 'email-code',
        codeLength: _int(j['codeLength']) > 0 ? _int(j['codeLength']) : 6,
        maxDayBytes: _int(j['maxDayBytes']),
        maxDays: _int(j['maxDays']),
      );
}

/// A day local dates are written as: yyyymmdd, as the database keys them.
bool isDayKey(int day) {
  final month = (day ~/ 100) % 100, d = day % 100;
  return day >= 19700101 && day <= 99991231 && month >= 1 && month <= 12 && d >= 1 && d <= 31;
}

/// One day the server holds for the account.
class RemoteDay {
  final int day;

  /// Bytes of the stored (gzip) file.
  final int size;
  final String sha256;

  /// When it was stored, on the server's clock (epoch ms).
  final int at;

  const RemoteDay({required this.day, this.size = 0, this.sha256 = '', this.at = 0});

  static RemoteDay? fromJson(Object? j) {
    if (j is! Map) return null;
    final day = j['day'];
    if (day is! num || !isDayKey(day.toInt())) return null;
    return RemoteDay(
      day: day.toInt(),
      size: _int(j['size']),
      sha256: j['sha256'] is String ? j['sha256'] as String : '',
      at: _int(j['at']),
    );
  }
}

/// The account as the server has it now (`GET /api/account`).
class AccountSnapshot {
  final String accountId;
  final String email;
  final int serverTime;

  /// By day.
  final Map<int, RemoteDay> days;
  final int maxDayBytes;
  final int maxDays;

  const AccountSnapshot({
    required this.accountId,
    this.email = '',
    this.serverTime = 0,
    this.days = const {},
    this.maxDayBytes = 0,
    this.maxDays = 0,
  });

  factory AccountSnapshot.fromJson(Map<String, dynamic> j) {
    final days = <int, RemoteDay>{};
    final list = j['days'];
    if (list is List) {
      for (final x in list) {
        final d = RemoteDay.fromJson(x);
        if (d != null) days[d.day] = d;
      }
    }
    return AccountSnapshot(
      accountId: j['accountId'] is String ? j['accountId'] as String : '',
      email: j['email'] is String ? j['email'] as String : '',
      serverTime: _int(j['serverTime']),
      days: days,
      maxDayBytes: _int(j['maxDayBytes']),
      maxDays: _int(j['maxDays']),
    );
  }
}

/// What tells one state of a stored day from another without reading its
/// points: how many there are, and the times of the first and the last. A
/// recording added to the day or deleted from it changes it.
String dayFingerprint({required int points, required int firstTime, required int lastTime}) =>
    '$points:$firstTime:$lastTime';

/// What this phone remembers of its backup between runs. It belongs to one
/// account ([accountId]): signing in to another starts from nothing.
class AccountSyncState {
  final String accountId;

  /// Day → the fingerprint this phone last uploaded (or restored) it with.
  final Map<int, String> uploaded;

  /// Days deleted here whose copy on the server is still to be deleted.
  final Set<int> deletes;

  /// Day → the fingerprint it had when it turned out too large for the
  /// server; not tried again until the day changes or [tooLargeCap] does.
  final Map<int, String> tooLarge;

  /// The server's limit the days in [tooLarge] were over.
  final int tooLargeCap;

  /// Day → the sha256 of a server copy that could not be read here; not
  /// downloaded again until the server holds another.
  final Map<int, String> unreadable;

  /// When a run last ended with everything backed up (epoch ms).
  final int? lastBackupAt;

  const AccountSyncState({
    this.accountId = '',
    this.uploaded = const {},
    this.deletes = const {},
    this.tooLarge = const {},
    this.tooLargeCap = 0,
    this.unreadable = const {},
    this.lastBackupAt,
  });

  AccountSyncState copyWith({
    Map<int, String>? uploaded,
    Set<int>? deletes,
    Map<int, String>? tooLarge,
    int? tooLargeCap,
    Map<int, String>? unreadable,
    int? lastBackupAt,
  }) =>
      AccountSyncState(
        accountId: accountId,
        uploaded: uploaded ?? this.uploaded,
        deletes: deletes ?? this.deletes,
        tooLarge: tooLarge ?? this.tooLarge,
        tooLargeCap: tooLargeCap ?? this.tooLargeCap,
        unreadable: unreadable ?? this.unreadable,
        lastBackupAt: lastBackupAt ?? this.lastBackupAt,
      );

  static Map<String, String> _encode(Map<int, String> m) => {for (final e in m.entries) '${e.key}': e.value};

  static Map<int, String> _decode(Object? j) => {
        if (j is Map)
          for (final e in j.entries)
            if (int.tryParse('${e.key}') case final day? when e.value is String && isDayKey(day)) day: e.value as String,
      };

  Map<String, dynamic> toJson() => {
        'accountId': accountId,
        'uploaded': _encode(uploaded),
        'deletes': deletes.toList()..sort(),
        'tooLarge': _encode(tooLarge),
        'tooLargeCap': tooLargeCap,
        'unreadable': _encode(unreadable),
        'lastBackupAt': ?lastBackupAt,
      };

  /// Never throws: what cannot be read is an empty state.
  static AccountSyncState fromJson(Object? j) {
    if (j is! Map) return const AccountSyncState();
    final deletes = j['deletes'];
    return AccountSyncState(
      accountId: j['accountId'] is String ? j['accountId'] as String : '',
      uploaded: _decode(j['uploaded']),
      deletes: {
        if (deletes is List)
          for (final d in deletes)
            if (d is num && isDayKey(d.toInt())) d.toInt(),
      },
      tooLarge: _decode(j['tooLarge']),
      tooLargeCap: _int(j['tooLargeCap']),
      unreadable: _decode(j['unreadable']),
      lastBackupAt: j['lastBackupAt'] is num ? (j['lastBackupAt'] as num).toInt() : null,
    );
  }
}
