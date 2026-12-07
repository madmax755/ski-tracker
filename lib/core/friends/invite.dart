import 'models.dart';

/// Inviting people to a group: the link and text to share, and reading a code
/// back out of whatever somebody pastes into "Join". Pure Dart.

// Crockford base32 without I, L, O, U: the alphabet of group codes.
const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

// Spaces, hyphens, underscores and the dashes a keyboard or a messenger may
// turn a hyphen into.
final _separators = RegExp(r'[\s\-_\u2010-\u2015\u2212]');

/// A group code as the server understands it, from however it was typed:
/// case, spaces and dashes do not matter and look-alikes are mapped (O to 0,
/// I and L to 1, U to V). Returns it as `XXXX-XXXX`, or null if [input] is
/// not a code.
String? normaliseGroupCode(String input) {
  var s = input.toUpperCase().replaceAll(_separators, '');
  s = s.replaceAll('O', '0').replaceAll('I', '1').replaceAll('L', '1').replaceAll('U', 'V');
  if (s.length != 8) return null;
  for (var i = 0; i < s.length; i++) {
    if (!_alphabet.contains(s[i])) return null;
  }
  return '${s.substring(0, 4)}-${s.substring(4)}';
}

String _base(String serverUrl) {
  var u = serverUrl.trim();
  if (u.isNotEmpty && !u.contains('://')) u = 'https://$u';
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  return u;
}

/// The link that opens the group's invite page: `https://server/j/XXXX-XXXX`.
///
/// Only servers that list [ServerFeature.invite] serve that page; for an older
/// one share [inviteShareText] with `withLink: false` instead.
String inviteUrl(GroupCredentials c) => '${_base(c.serverUrl)}/j/${normaliseGroupCode(c.code) ?? c.code}';

/// A message to send to friends through the share sheet.
///
/// [withLink] false leaves the link out (for a server without the invite
/// page): the text then carries just the code.
String inviteShareText(GroupCredentials c, {bool withLink = true}) {
  final code = normaliseGroupCode(c.code) ?? c.code;
  final name = c.groupName.trim();
  final group = name.isEmpty ? 'my ski group' : 'my ski group "$name"';
  if (!withLink) {
    return 'Join $group on Fall Line: Ski Tracker: open Friends, tap "Join with a code" and enter the code $code';
  }
  return 'Join $group on Fall Line: Ski Tracker: ${inviteUrl(c)}\n'
      'Or open Friends, tap "Join with a code" and enter the code $code';
}

/// What was found in pasted text: the group code and, when it came as a link,
/// the server the link points at.
class Invite {
  /// Always in the form `XXXX-XXXX`.
  final String code;

  /// The server of the invite link (`https://host`), or null when only a code
  /// was found. Do not switch servers on this alone without asking the user:
  /// a link can point anywhere.
  final String? serverUrl;

  const Invite(this.code, {this.serverUrl});

  @override
  String toString() => serverUrl == null ? code : '$code @ $serverUrl';
}

final _linkPattern = RegExp(
  r'((?:https?://)?[a-z0-9][a-z0-9.\-]*(?::\d{1,5})?(?:/[^\s?#]*?)?)/j/([a-z0-9%\-_]{8,24})',
  caseSensitive: false,
);
final _afterCodeWord = RegExp(
  r'\bcode\b\s*(?:is|:|=)?\s*([a-z0-9]{4}[\s\-_\u2010-\u2015\u2212]{0,3}[a-z0-9]{4})(?![a-z0-9])',
  caseSensitive: false,
);
// Not glued to anything that makes it part of a web address or an e-mail.
final _token = RegExp(
  r'(?<![A-Za-z0-9/=.@#&?%])[A-Za-z0-9]{4}[ \-_\u2010-\u2015\u2212]?[A-Za-z0-9]{4}(?![A-Za-z0-9/=@])',
);
final _hasDigit = RegExp(r'[0-9]');
final _hasLower = RegExp(r'[a-z]');
final _hasLetter = RegExp(r'[A-Za-z]');

/// Find a group invite in [text]: a whole invite link, a message containing
/// one, or just a code, however it is written. Returns null when there is
/// nothing that looks like a code.
///
/// So that ordinary words and numbers are not mistaken for codes, a code
/// buried in a sentence is only recognised when it follows the word "code",
/// or has letters and is written in capitals or contains a digit. A code on
/// its own is always recognised.
Invite? parseInvite(String text) {
  final input = text.trim();
  if (input.isEmpty) return null;

  // 1. An invite link, alone or inside a message.
  for (final m in _linkPattern.allMatches(input)) {
    String raw = m.group(2)!;
    try {
      raw = Uri.decodeComponent(raw);
    } catch (_) {
      // Not valid escaping: try it as it is.
    }
    final code = normaliseGroupCode(raw);
    if (code != null) return Invite(code, serverUrl: _base(m.group(1)!));
  }

  // 2. Nothing but a code.
  final whole = normaliseGroupCode(input);
  if (whole != null) return Invite(whole);

  // 3. "... the code 7KQ2-M4XD".
  for (final m in _afterCodeWord.allMatches(input)) {
    final code = normaliseGroupCode(m.group(1)!);
    if (code != null) return Invite(code);
  }

  // 4. Something code-shaped that cannot be an ordinary word.
  for (final m in _token.allMatches(input)) {
    final raw = m.group(0)!;
    if (!_hasLetter.hasMatch(raw)) continue; // a date, a phone number, a price
    if (!_hasDigit.hasMatch(raw) && _hasLower.hasMatch(raw)) continue;
    if (!_hasDigit.hasMatch(raw) && raw.contains(' ')) continue; // "JOIN WITH"
    final code = normaliseGroupCode(raw);
    if (code != null) return Invite(code);
  }
  return null;
}

/// The group code in pasted text or a link, as `XXXX-XXXX`, or null.
String? extractInviteCode(String text) => parseInvite(text)?.code;
