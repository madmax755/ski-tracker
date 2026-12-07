import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/friends/invite.dart';
import 'package:skitracker/core/friends/models.dart';

GroupCredentials creds({String serverUrl = 'https://ski-tracker.maxkendall.com', String name = 'Menuires crew', String code = '7KQ2-M4XD'}) =>
    GroupCredentials(serverUrl: serverUrl, code: code, groupName: name, groupToken: 't', memberId: 'm', memberSecret: 's');

void main() {
  test('codes are normalised exactly as the server does it', () {
    expect(normaliseGroupCode('7KQ2-M4XD'), '7KQ2-M4XD');
    expect(normaliseGroupCode('7kq2m4xd'), '7KQ2-M4XD');
    expect(normaliseGroupCode('  7kq2 m4xd \n'), '7KQ2-M4XD');
    expect(normaliseGroupCode('7KQ2_M4XD'), '7KQ2-M4XD');
    expect(normaliseGroupCode('7 K Q 2 - M 4 X D'), '7KQ2-M4XD');
    // Look-alikes: O is 0, I and L are 1, U is V (same cases as server/test).
    expect(normaliseGroupCode('o0il-1234'), '0011-1234');
    expect(normaliseGroupCode('abcd-efgh'), 'ABCD-EFGH');
    expect(normaliseGroupCode('UUUU-uuuu'), 'VVVV-VVVV');
    // Dashes a phone keyboard or a messenger substitutes for a hyphen.
    expect(normaliseGroupCode('7KQ2\u2013M4XD'), '7KQ2-M4XD');
    expect(normaliseGroupCode('7KQ2\u2014M4XD'), '7KQ2-M4XD');
    expect(normaliseGroupCode('7KQ2\u2011M4XD'), '7KQ2-M4XD');

    expect(normaliseGroupCode(''), isNull);
    expect(normaliseGroupCode('ABCD'), isNull);
    expect(normaliseGroupCode('ABCD-EFG!'), isNull);
    expect(normaliseGroupCode('ABCD-EFGH-J'), isNull);
    expect(normaliseGroupCode('ÄBCD-EFGH'), isNull);
  });

  test('invite link and share text', () {
    expect(inviteUrl(creds()), 'https://ski-tracker.maxkendall.com/j/7KQ2-M4XD');
    expect(inviteUrl(creds(serverUrl: 'http://127.0.0.1:3077/')), 'http://127.0.0.1:3077/j/7KQ2-M4XD');
    expect(inviteUrl(creds(serverUrl: 'ski.example', code: '7kq2m4xd')), 'https://ski.example/j/7KQ2-M4XD');

    final text = inviteShareText(creds());
    expect(
        text,
        'Join my ski group "Menuires crew" on Fall Line: Ski Tracker: https://ski-tracker.maxkendall.com/j/7KQ2-M4XD\n'
        'Or open Friends, tap "Join with a code" and enter the code 7KQ2-M4XD');
    // For a server without the invite page: the code only, no link to a 404.
    final plain = inviteShareText(creds(), withLink: false);
    expect(plain, 'Join my ski group "Menuires crew" on Fall Line: Ski Tracker: open Friends, tap "Join with a code" and enter the code 7KQ2-M4XD');
    expect(plain.contains('http'), isFalse);
    expect(inviteShareText(creds(name: '  ')), startsWith('Join my ski group on Fall Line: Ski Tracker: https://'));
  });

  test('what we share can be pasted back, whole, into Join', () {
    for (final c in [
      creds(),
      creds(name: ''),
      creds(name: 'ABCD-1234'), // a group named like a code
      creds(name: 'Well-made plan, code RED9-9999'),
      creds(serverUrl: 'http://192.168.1.20:3077', code: 'ZZZZ-0000'),
      creds(code: 'ABCD-EFGH'), // a code without any digit
    ]) {
      final expected = normaliseGroupCode(c.code);
      expect(extractInviteCode(inviteUrl(c)), expected);
      expect(extractInviteCode(inviteShareText(c)), expected, reason: inviteShareText(c));
      final link = parseInvite(inviteShareText(c))!;
      expect(link.serverUrl, c.serverUrl);
    }
    // Without the link the code follows the word "code", which wins over look-alikes in the name.
    expect(extractInviteCode(inviteShareText(creds(), withLink: false)), '7KQ2-M4XD');
    expect(extractInviteCode(inviteShareText(creds(name: 'ABCD-1234'), withLink: false)), isNotNull);
    expect(parseInvite(inviteShareText(creds(), withLink: false))!.serverUrl, isNull);
  });

  test('a code or a link, however it arrives', () {
    const expected = '7KQ2-M4XD';
    for (final text in [
      '7KQ2-M4XD',
      '7kq2m4xd',
      ' 7kq2 m4xd ',
      'https://ski-tracker.maxkendall.com/j/7KQ2-M4XD',
      'https://ski-tracker.maxkendall.com/j/7kq2m4xd',
      'https://ski-tracker.maxkendall.com/j/7KQ2-M4XD/',
      'https://ski-tracker.maxkendall.com/j/7KQ2-M4XD?utm_source=whatsapp#top',
      'HTTPS://SKI-TRACKER.MAXKENDALL.COM/J/7KQ2-M4XD',
      'ski-tracker.maxkendall.com/j/7KQ2-M4XD',
      'https://ski-tracker.maxkendall.com/j/7KQ2%2DM4XD',
      'https://ski-tracker.maxkendall.com/j/7KQ2%20M4XD',
      'Come skiing! https://ski-tracker.maxkendall.com/j/7KQ2-M4XD.',
      '(https://ski-tracker.maxkendall.com/j/7KQ2-M4XD)',
      'Sam: "here you go https://ski-tracker.maxkendall.com/j/7KQ2-M4XD" see you at 9',
      'The code is 7KQ2-M4XD, see you there',
      'code: 7kq2 m4xd',
      'Code 7KQ2M4XD',
      'our group is 7KQ2-M4XD!',
      'try 7kq2-m4xd',
      'it is 7KQ2 M4XD ok?',
      'Use 7KQ2M4XD',
    ]) {
      expect(extractInviteCode(text), expected, reason: text);
    }
    // The server comes with a link, and only with a link.
    expect(parseInvite('https://ski-tracker.maxkendall.com/j/7KQ2-M4XD')!.serverUrl, 'https://ski-tracker.maxkendall.com');
    expect(parseInvite('ski.example/j/7KQ2-M4XD')!.serverUrl, 'https://ski.example');
    expect(parseInvite('http://10.0.0.5:3077/j/7KQ2-M4XD')!.serverUrl, 'http://10.0.0.5:3077');
    expect(parseInvite('https://example.org/ski/j/7KQ2-M4XD')!.serverUrl, 'https://example.org/ski');
    expect(parseInvite('7KQ2-M4XD')!.serverUrl, isNull);
    expect(parseInvite('7KQ2-M4XD').toString(), '7KQ2-M4XD');
    // Two codes: a link beats loose text, otherwise the first one.
    expect(extractInviteCode('old AAAA-1111, new https://ski.example/j/BBBB-2222'), 'BBBB-2222');
    expect(extractInviteCode('AAAA-1111 or BBBB-2222'), 'AAAA-1111');
  });

  test('ordinary text is not mistaken for a code', () {
    for (final text in [
      '',
      '   ',
      'hello',
      'see you at the lift',
      'a well-made plan', // 4-4 with a hyphen, but just words
      'JOIN WITH ME', // capitals, 4 + 4
      'meet at Masse 1 at 12:30',
      'https://ski-tracker.maxkendall.com/',
      'https://ski-tracker.maxkendall.com/j/',
      'https://ski-tracker.maxkendall.com/j/nope',
      'https://example.com/jobs/12345678',
      'https://youtu.be/dQw4w9Wg and more',
      'mail me at ski4ever@example.com',
      'my number is 0612345678',
      'on 20261207 at 0930-1200',
      'that is 12345678 euros',
      'ABCD-EFG',
      'the code is missing',
    ]) {
      expect(parseInvite(text), isNull, reason: text);
    }
  });
}
