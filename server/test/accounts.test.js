'use strict';
// The optional accounts: off without a mailer, and with one the sign-in by
// emailed code, the backup of ski days as files, the limits, and the SMTP
// client against a fake SMTP server.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const zlib = require('node:zlib');

const current = require('../server.js');
const v1 = require('./fixtures/server-v1.js');
const { MIN, HOUR, DAY, tmpDir, startApp, pos } = require('./helpers.js');
const { selfSigned, fakeSmtp } = require('./fake-smtp.js');

const EMAIL = 'max@example.com';

/** A mailer that sends nothing and remembers everything. */
function fakeMailer() {
  const sent = [];
  return {
    sent,
    send: async (mail) => { sent.push(mail); },
    /** The code in the newest mail. */
    code: () => /\b(\d{6})\b/.exec(sent.at(-1).text)[1],
  };
}

/** An app with accounts on. */
async function startAccounts(overrides = {}) {
  const mail = overrides.mail || fakeMailer();
  const options = { ...overrides };
  delete options.mail;
  const ctx = await startApp({ accountMail: mail.send, ...options });
  return { ...ctx, mail };
}

/** Ask for a code and sign in with it. Returns the session answer. */
async function signIn(ctx, email = EMAIL, { ip, device } = {}) {
  const asked = await ctx.call('POST', '/api/account/code', { body: { email }, ip });
  assert.equal(asked.status, 200);
  const r = await ctx.call('POST', '/api/account/session', { body: { email, code: ctx.mail.code(), device }, ip });
  assert.equal(r.status, 200);
  return r.json;
}

/** A code that is certainly not [code]. */
const wrong = (code) => String((Number(code) + 1) % 1000000).padStart(6, '0');

const sha256 = (buf) => crypto.createHash('sha256').update(buf).digest('hex');

/** A day as the app uploads it: a gzip-compressed GPX file. */
function gpxGz(seed = 1) {
  let points = '';
  for (let i = 0; i < 400; i++) {
    points += `<trkpt lat="${(45.3 + Math.sin(i * seed) / 100).toFixed(6)}" lon="${(6.54 + i / 1e5).toFixed(6)}"><ele>${2100 - i}</ele></trkpt>\n`;
  }
  return zlib.gzipSync(Buffer.from(`<?xml version="1.0"?>\n<gpx version="1.1"><trk><trkseg>\n${points}</trkseg></trk></gpx>\n`));
}

/** Every file under [dir], as paths relative to it. */
function filesUnder(dir, prefix = '') {
  let out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.isDirectory()) out = out.concat(filesUnder(path.join(dir, e.name), `${prefix}${e.name}/`));
    else out.push(prefix + e.name);
  }
  return out.sort();
}

const ALL_ROUTES = [
  ['GET', '/api/account/config'], ['POST', '/api/account/code'], ['POST', '/api/account/session'],
  ['DELETE', '/api/account/session'], ['GET', '/api/account'], ['DELETE', '/api/account'],
  ['PUT', '/api/account/days/20270115'], ['GET', '/api/account/days/20270115'], ['DELETE', '/api/account/days/20270115'],
];

test('without a mailer every /api/account path is a 404, as before', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  for (const [method, url] of ALL_ROUTES) {
    const r = method === 'PUT'
      ? await ctx.callBytes(method, url, { bytes: gpxGz(), token: 'x' })
      : await ctx.call(method, url, method === 'POST' ? { body: { email: EMAIL, code: '123456' } } : { token: 'x' });
    assert.equal(r.status, 404, `${method} ${url}`);
    assert.deepEqual(r.json, { error: 'not_found', message: 'no such endpoint' });
  }
  assert.equal(ctx.app.accounts, null);
  // Something that is not a function is no mailer.
  const odd = await startApp({ accountMail: 'yes' });
  t.after(() => odd.app.stop());
  assert.equal((await odd.call('GET', '/api/account/config')).status, 404);
  // The member list does not mention accounts either way: the app asks /api/account/config.
  assert.equal(current.FEATURES.some((f) => /account/.test(f)), false);

  // Accounts left by an earlier run with a mailer are neither read nor touched.
  const dataDir = tmpDir();
  fs.writeFileSync(path.join(dataDir, 'accounts.json'), 'left alone, whatever it holds');
  const off = await startApp({ dataDir });
  await off.call('POST', '/api/groups', { body: { name: 'Max' } });
  await off.app.stop();
  assert.equal(fs.readFileSync(path.join(dataDir, 'accounts.json'), 'utf8'), 'left alone, whatever it holds');
  assert.deepEqual(fs.readdirSync(dataDir).sort(), ['accounts.json', 'state.json']);
});

test('sign-in: a code by mail, a session for it, the account behind it', async (t) => {
  const logs = [];
  const ctx = await startAccounts({ log: (m) => logs.push(m) });
  t.after(() => ctx.app.stop());

  const config = await ctx.call('GET', '/api/account/config');
  assert.equal(config.status, 200);
  assert.deepEqual(config.json, { signIn: 'email-code', codeLength: 6, maxDayBytes: 1000000, maxDays: 2000 });

  const asked = await ctx.call('POST', '/api/account/code', { body: { email: '  Max@Example.COM ' } });
  assert.equal(asked.status, 200);
  assert.deepEqual(asked.json, { ok: true });
  assert.equal(ctx.mail.sent.length, 1);
  const mail = ctx.mail.sent[0];
  assert.equal(mail.to, EMAIL);
  const code = ctx.mail.code();
  assert.match(mail.subject, new RegExp(`^${code} `));
  assert.match(mail.text, /10 minutes/);

  // Spaces in a typed code do not matter, nor does the case of the address.
  const session = await ctx.call('POST', '/api/account/session', {
    body: { email: 'MAX@example.com', code: `${code.slice(0, 3)} ${code.slice(3)}`, device: '  Pixel\u0007 8  ' },
  });
  assert.equal(session.status, 200);
  const { accountId, token } = session.json;
  assert.deepEqual(session.json, { accountId, email: EMAIL, token, created: true });
  assert.match(accountId, /^[0-9a-f]{16}$/);
  assert.equal(Buffer.from(token, 'base64url').length, 32);

  const account = await ctx.call('GET', '/api/account', { token });
  assert.equal(account.status, 200);
  assert.deepEqual(account.json, {
    accountId, email: EMAIL, createdAt: ctx.clock.now, serverTime: ctx.clock.now, days: [], bytes: 0, maxDayBytes: 1000000, maxDays: 2000,
  });

  // Signing in again, from another phone, is the same account.
  ctx.clock.now += MIN;
  const again = await signIn(ctx, EMAIL, { device: 'iPhone' });
  assert.equal(again.created, false);
  assert.equal(again.accountId, accountId);
  assert.notEqual(again.token, token);
  assert.equal((await ctx.call('GET', '/api/account', { token: again.token })).json.createdAt, ctx.clock.now - MIN);

  // On disk, at once (no snapshot timer runs in tests): hashes only, readable by the service alone.
  const file = path.join(ctx.dataDir, 'accounts.json');
  const raw = fs.readFileSync(file, 'utf8');
  assert.equal(fs.statSync(file).mode & 0o777, 0o600);
  assert.equal(raw.includes(token), false);
  assert.equal(raw.includes(again.token), false);
  assert.equal(raw.includes(code), false);
  const stored = JSON.parse(raw);
  assert.equal(stored.version, 1);
  assert.equal(stored.accounts.length, 1);
  assert.deepEqual(stored.accounts[0], {
    id: accountId,
    email: EMAIL,
    createdAt: ctx.clock.now - MIN,
    lastSeen: ctx.clock.now,
    sessions: [
      { hash: sha256(token), createdAt: ctx.clock.now - MIN, lastUsed: ctx.clock.now - MIN, device: 'Pixel 8' },
      { hash: sha256(again.token), createdAt: ctx.clock.now, lastUsed: ctx.clock.now, device: 'iPhone' },
    ],
    days: [],
  });
  // Accounts are not in the groups' snapshot.
  ctx.app.snapshot();
  assert.equal(fs.existsSync(path.join(ctx.dataDir, 'state.json')), false);

  // The log has the sign-up, with the address masked, and never a code or a token.
  assert.ok(logs.some((l) => l.includes(`account: ${accountId} created for m***@example.com`)));
  for (const line of logs) {
    assert.equal(line.includes(EMAIL), false);
    assert.equal(line.includes(code) || line.includes(token), false);
  }

  // Wrong methods, and paths that are not there.
  assert.equal((await ctx.call('POST', '/api/account/config', { body: {} })).json.error, 'method_not_allowed');
  for (const [method, url] of [['GET', '/api/account/code'], ['GET', '/api/account/session'], ['PUT', '/api/account/session'],
    ['POST', '/api/account'], ['PATCH', '/api/account'], ['POST', '/api/account/days/20270115'], ['PATCH', '/api/account/days/20270115']]) {
    const r = await ctx.call(method, url, { token, body: method === 'GET' ? undefined : {} });
    assert.equal(r.status, 405, `${method} ${url}`);
    assert.equal(r.json.error, 'method_not_allowed');
  }
  for (const url of ['/api/account/days', '/api/account/other', '/api/account/days/20270115/x', '/api/accounts']) {
    const r = await ctx.call('GET', url, { token });
    assert.equal(r.status, 404, url);
    assert.equal(r.json.error, 'not_found');
  }
});

test('sign-in: what is not an email address gets no code', async (t) => {
  const ctx = await startAccounts();
  t.after(() => ctx.app.stop());
  for (const email of [undefined, null, 7, '', 'max', 'max@', '@example.com', 'max@example', 'max@@example.com', 'a b@example.com',
    'max@exa mple.com', 'max@example.com\r\nRCPT TO:<x@y.zz>', 'max@-example.com', '.max@example.com', 'ma..x@example.com',
    'max@example.c', '<max@example.com>', 'Max <max@example.com>', 'mäx@example.com', `${'a'.repeat(65)}@example.com`,
    `max@${'a'.repeat(250)}.com`, ['max@example.com']]) {
    const r = await ctx.call('POST', '/api/account/code', { body: { email }, ip: '10.0.0.1' });
    assert.equal(r.status, 400, String(email));
    assert.equal(r.json.error, 'bad_email');
    ctx.clock.now += HOUR; // not the rate limit's business here
  }
  assert.equal(ctx.mail.sent.length, 0);
  assert.equal((await ctx.call('POST', '/api/account/session', { body: { email: 'nope', code: '123456' } })).json.error, 'bad_email');
  // Unusual but real addresses are taken.
  for (const email of ["o'neil+ski@mail.example.co.uk", 'a@b.io', 'first.last@xn--bcher-kva.example']) {
    assert.equal((await ctx.call('POST', '/api/account/code', { body: { email }, ip: '10.0.0.2' })).status, 200, email);
  }
  // The other routes keep the 64 KB cap on bodies.
  const big = await ctx.call('POST', '/api/account/code', { body: { email: EMAIL, pad: 'x'.repeat(70 * 1024) } });
  assert.equal(big.status, 413);
});

test('sign-in: a code runs out after ten minutes', async (t) => {
  const ctx = await startAccounts();
  t.after(() => ctx.app.stop());
  await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  const late = ctx.mail.code();
  ctx.clock.now += 10 * MIN;
  const r = await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code: late } });
  assert.equal(r.status, 403);
  assert.deepEqual(r.json, { error: 'bad_code', message: 'wrong or expired code' });

  await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  ctx.clock.now += 10 * MIN - 1;
  const ok = await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code: ctx.mail.code() } });
  assert.equal(ok.status, 200);
  assert.equal(ok.json.created, true);

  // Codes that ran out are forgotten by the regular purge as well.
  await ctx.call('POST', '/api/account/code', { body: { email: 'sam@example.com' } });
  ctx.clock.now += 11 * MIN;
  ctx.app.purge();
  assert.equal((await ctx.call('POST', '/api/account/session', { body: { email: 'sam@example.com', code: ctx.mail.code() } })).status, 403);
});

test('sign-in: five wrong tries void a code', async (t) => {
  const ctx = await startAccounts();
  t.after(() => ctx.app.stop());
  const attempt = (code) => ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code } });

  // Four wrong tries leave it good.
  await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  let code = ctx.mail.code();
  for (const bad of [wrong(code), '', undefined, '12345']) assert.equal((await attempt(bad)).status, 403);
  assert.equal((await attempt(code)).status, 200);

  // The fifth is one too many: the right code no longer works.
  await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  code = ctx.mail.code();
  for (let i = 0; i < 5; i++) {
    const r = await attempt(wrong(code));
    assert.equal(r.status, 403);
    assert.equal(r.json.error, 'bad_code');
  }
  const r = await attempt(code);
  assert.equal(r.status, 403);
  assert.deepEqual(r.json, { error: 'bad_code', message: 'wrong or expired code' });
});

test('sign-in: a code works once, and a new one replaces the one before', async (t) => {
  const ctx = await startAccounts();
  t.after(() => ctx.app.stop());
  await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  const code = ctx.mail.code();
  assert.equal((await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code } })).status, 200);
  const second = await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code } });
  assert.equal(second.status, 403);
  assert.equal(second.json.error, 'bad_code');

  await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  const first = ctx.mail.code();
  await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  const newer = ctx.mail.code();
  if (first !== newer) {
    assert.equal((await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code: first } })).status, 403);
  }
  assert.equal((await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code: newer } })).status, 200);

  // A code is for the address it was sent to.
  await ctx.call('POST', '/api/account/code', { body: { email: 'sam@example.com' } });
  const sams = ctx.mail.code();
  assert.equal((await ctx.call('POST', '/api/account/session', { body: { email: 'eve@example.com', code: sams } })).status, 403);
  // A JSON number is taken as the digits it stands for.
  const asNumber = await ctx.call('POST', '/api/account/session', { body: { email: 'sam@example.com', code: Number(sams) } });
  assert.equal(asNumber.status, 200);
});

test('sign-in: nothing tells whether an address has an account', async (t) => {
  const ctx = await startAccounts();
  t.after(() => ctx.app.stop());
  await signIn(ctx, EMAIL);

  const known = await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  const unknown = await ctx.call('POST', '/api/account/code', { body: { email: 'nobody@example.com' } });
  assert.equal(known.status, unknown.status);
  assert.deepEqual(known.json, unknown.json);
  assert.deepEqual(known.json, { ok: true });
  // Both got a mail of the same shape.
  const [a, b] = ctx.mail.sent.slice(-2);
  assert.deepEqual([a.to, b.to], [EMAIL, 'nobody@example.com']);
  assert.equal(a.subject.replace(/\d{6}/, ''), b.subject.replace(/\d{6}/, ''));
  assert.equal(a.text.replace(/\d{6}/, ''), b.text.replace(/\d{6}/, ''));

  // A wrong code reads the same for an account, for no account, and for an address that never asked.
  const answers = [];
  for (const email of [EMAIL, 'nobody@example.com', 'never-asked@example.com']) {
    const r = await ctx.call('POST', '/api/account/session', { body: { email, code: '000000' } });
    answers.push([r.status, r.json]);
  }
  // (One time in a million 000000 is the code: then the first two are not wrong.)
  if (!ctx.mail.sent.slice(-2).some((m) => m.text.includes('000000'))) {
    assert.deepEqual(answers[0], [403, { error: 'bad_code', message: 'wrong or expired code' }]);
    assert.deepEqual(answers[1], answers[0]);
  }
  assert.deepEqual(answers[2], [403, { error: 'bad_code', message: 'wrong or expired code' }]);
});

test('sign-in: a mail that cannot be sent is a 503 and leaves the code before it good', async (t) => {
  const logs = [];
  const mail = fakeMailer();
  let down = false;
  const ctx = await startAccounts({
    mail,
    accountMail: async (m) => {
      if (down) throw new Error(`550 mailbox <${m.to}> unavailable, secret-detail`);
      return mail.send(m);
    },
    log: (m) => logs.push(m),
  });
  t.after(() => ctx.app.stop());

  await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  const code = mail.code();
  down = true;
  const r = await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  assert.equal(r.status, 503);
  assert.equal(r.json.error, 'mail_failed');
  assert.doesNotMatch(r.json.message, /550|secret-detail/);
  // The reason is in the log, with the address masked.
  const line = logs.find((l) => l.includes('mail to m***@example.com failed'));
  assert.ok(line && line.includes('550 mailbox <m***@example.com> unavailable'));
  assert.equal(logs.some((l) => l.includes(EMAIL)), false);
  // The code that did arrive still signs in.
  assert.equal((await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code } })).status, 200);

  // With no code before it there is nothing to sign in with.
  assert.equal((await ctx.call('POST', '/api/account/code', { body: { email: 'sam@example.com' } })).status, 503);
  assert.equal(ctx.app.accounts.accounts.size, 1);
});

test('days: upload, list, download byte for byte, replace, delete', async (t) => {
  const ctx = await startAccounts();
  t.after(() => ctx.app.stop());
  const { token, accountId } = await signIn(ctx);
  const t0 = ctx.clock.now;

  const file = gpxGz(1);
  const put = await ctx.callBytes('PUT', '/api/account/days/20270115', { bytes: file, token });
  assert.equal(put.status, 200);
  assert.deepEqual(put.json, { day: 20270115, size: file.length, sha256: sha256(file), at: t0 });

  // Not text: every byte value, behind the two bytes that say gzip.
  const odd = Buffer.concat([Buffer.from([0x1f, 0x8b]), Buffer.from(Array.from({ length: 256 }, (_, i) => i)), crypto.randomBytes(5000)]);
  ctx.clock.now += MIN;
  assert.equal((await ctx.callBytes('PUT', '/api/account/days/20261209', { bytes: odd, token })).status, 200);

  const list = await ctx.call('GET', '/api/account', { token });
  assert.deepEqual(list.json.days, [
    { day: 20261209, size: odd.length, sha256: sha256(odd), at: t0 + MIN },
    { day: 20270115, size: file.length, sha256: sha256(file), at: t0 },
  ]);
  assert.equal(list.json.bytes, file.length + odd.length);
  assert.equal(list.json.serverTime, t0 + MIN);

  for (const [day, bytes] of [[20270115, file], [20261209, odd]]) {
    const got = await ctx.callBytes('GET', `/api/account/days/${day}`, { token });
    assert.equal(got.status, 200);
    assert.ok(got.body.equals(bytes), `day ${day} came back changed`);
    assert.equal(got.headers.get('content-type'), 'application/gzip');
    assert.equal(got.headers.get('x-content-sha256'), sha256(bytes));
    assert.equal(got.headers.get('cache-control'), 'no-store');
    assert.equal(got.headers.get('content-length'), String(bytes.length));
    // Not Content-Encoding: the client would unpack it on the way and the hash would not match.
    assert.equal(got.headers.get('content-encoding'), null);
  }
  assert.match(zlib.gunzipSync((await ctx.callBytes('GET', '/api/account/days/20270115', { token })).body).toString(), /<gpx version="1.1">/);

  // On disk: one file per day under the account's own directory, readable by the service alone.
  const dir = path.join(ctx.dataDir, 'accounts', accountId);
  assert.deepEqual(fs.readdirSync(dir).sort(), ['20261209.gpx.gz', '20270115.gpx.gz']);
  assert.ok(fs.readFileSync(path.join(dir, '20270115.gpx.gz')).equals(file));
  assert.equal(fs.statSync(path.join(dir, '20270115.gpx.gz')).mode & 0o777, 0o600);
  assert.equal(fs.statSync(dir).mode & 0o777, 0o700);

  // A second upload of a day replaces it.
  ctx.clock.now += MIN;
  const longer = gpxGz(2);
  const replaced = await ctx.callBytes('PUT', '/api/account/days/20270115', { bytes: longer, token });
  assert.deepEqual(replaced.json, { day: 20270115, size: longer.length, sha256: sha256(longer), at: t0 + 2 * MIN });
  assert.ok((await ctx.callBytes('GET', '/api/account/days/20270115', { token })).body.equals(longer));
  const after = (await ctx.call('GET', '/api/account', { token })).json;
  assert.equal(after.days.length, 2);
  assert.equal(after.bytes, longer.length + odd.length);
  assert.deepEqual(fs.readdirSync(dir).sort(), ['20261209.gpx.gz', '20270115.gpx.gz']);

  // Delete: gone from the list and from the disk; deleting again is fine.
  const del = await ctx.call('DELETE', '/api/account/days/20270115', { token });
  assert.equal(del.status, 200);
  assert.deepEqual(del.json, { ok: true });
  assert.deepEqual((await ctx.call('DELETE', '/api/account/days/20270115', { token })).json, { ok: true });
  assert.deepEqual((await ctx.call('DELETE', '/api/account/days/20250101', { token })).json, { ok: true });
  const gone = await ctx.callBytes('GET', '/api/account/days/20270115', { token });
  assert.equal(gone.status, 404);
  assert.equal(gone.json.error, 'no_such_day');
  assert.deepEqual((await ctx.call('GET', '/api/account', { token })).json.days.map((d) => d.day), [20261209]);
  assert.deepEqual(fs.readdirSync(dir), ['20261209.gpx.gz']);

  // Another account sees none of it.
  const other = await signIn(ctx, 'sam@example.com');
  assert.deepEqual((await ctx.call('GET', '/api/account', { token: other.token })).json.days, []);
  assert.equal((await ctx.callBytes('GET', '/api/account/days/20261209', { token: other.token })).status, 404);
  assert.deepEqual((await ctx.call('DELETE', '/api/account/days/20261209', { token: other.token })).json, { ok: true });
  assert.equal((await ctx.callBytes('GET', '/api/account/days/20261209', { token })).status, 200);
});

test('days: what is refused (empty, not gzip, not a day, too large)', async (t) => {
  const ctx = await startAccounts();
  t.after(() => ctx.app.stop());
  const { token, accountId } = await signIn(ctx);
  const put = (day, bytes) => ctx.callBytes('PUT', `/api/account/days/${day}`, { bytes, token });

  const empty = await put(20270115, Buffer.alloc(0));
  assert.equal(empty.status, 400);
  assert.equal(empty.json.error, 'empty_body');
  assert.equal((await ctx.callBytes('PUT', '/api/account/days/20270115', { token })).json.error, 'empty_body');

  for (const bytes of [Buffer.from('<?xml version="1.0"?><gpx></gpx>'), Buffer.from([0x1f]), Buffer.from([0x8b, 0x1f, 0, 0]),
    Buffer.from('{"day":20270115}'), zlib.deflateSync(Buffer.from('not the gzip container'))]) {
    const r = await put(20270115, bytes);
    assert.equal(r.status, 400);
    assert.equal(r.json.error, 'not_gzip');
  }

  for (const day of ['20270230', '20271301', '20270100', '19991231', '22000101', '2027011', '202701150', 'today', '2027-01-15',
    '20270115.gpx.gz', '-20270115', '2.027e7', '0x1356E0B', '%32%30%32%37%30%31%31%35']) {
    for (const method of ['PUT', 'GET', 'DELETE']) {
      const r = await ctx.callBytes(method, `/api/account/days/${day}`, { token, bytes: method === 'PUT' ? gpxGz() : undefined });
      assert.equal(r.status, 400, `${method} ${day}`);
      assert.equal(r.json.error, 'bad_day');
    }
  }
  // A leap day is a day.
  assert.equal((await put(20280229, gpxGz())).status, 200);
  assert.equal((await put(20270229, gpxGz())).json.error, 'bad_day');

  // Exactly the cap goes through; nginx in front allows this much.
  const atCap = Buffer.concat([Buffer.from([0x1f, 0x8b]), crypto.randomBytes(1000000 - 2)]);
  const ok = await put(20270116, atCap);
  assert.equal(ok.status, 200);
  assert.equal(ok.json.size, 1000000);
  assert.ok((await ctx.callBytes('GET', '/api/account/days/20270116', { token })).body.equals(atCap));

  // One byte more is refused from the header alone: the answer comes before any of the body was sent.
  const refused = await new Promise((resolve, reject) => {
    const req = http.request(`${ctx.base}/api/account/days/20270117`, {
      method: 'PUT',
      headers: { authorization: `Bearer ${token}`, 'content-type': 'application/gzip', 'content-length': 1000001 },
    }, (res) => {
      let text = '';
      res.on('data', (c) => { text += c; });
      res.on('end', () => {
        resolve({ status: res.statusCode, connection: res.headers.connection, json: JSON.parse(text) });
        req.destroy();
      });
    });
    req.on('error', reject);
    req.flushHeaders();
  });
  assert.equal(refused.status, 413);
  assert.equal(refused.connection, 'close');
  assert.equal(refused.json.error, 'body_too_large');

  assert.deepEqual((await ctx.call('GET', '/api/account', { token })).json.days.map((d) => d.day), [20270116, 20280229]);
  assert.deepEqual(fs.readdirSync(path.join(ctx.dataDir, 'accounts', accountId)).sort(), ['20270116.gpx.gz', '20280229.gpx.gz']);
});

test('days: a body without a declared length is cut off as soon as it passes the cap', async (t) => {
  const ctx = await startAccounts({ maxDayBytes: 4096 });
  t.after(() => ctx.app.stop());
  const { token, accountId } = await signIn(ctx);
  assert.equal((await ctx.call('GET', '/api/account/config')).json.maxDayBytes, 4096);

  const result = await new Promise((resolve, reject) => {
    const req = http.request(`${ctx.base}/api/account/days/20270115`, {
      method: 'PUT', headers: { authorization: `Bearer ${token}`, 'content-type': 'application/gzip' },
    }, (res) => {
      res.resume();
      // The server hangs up rather than read the rest.
      req.socket.on('close', () => resolve({ status: res.statusCode, connection: res.headers.connection }));
    });
    req.on('error', (e) => { if (e.code !== 'ECONNRESET' && e.code !== 'EPIPE') reject(e); });
    // Chunked, and never ended: only the cap can stop it.
    req.write(Buffer.from([0x1f, 0x8b]));
    req.write(Buffer.alloc(3000, 1));
    req.write(Buffer.alloc(3000, 2));
  });
  assert.deepEqual(result, { status: 413, connection: 'close' });
  assert.deepEqual((await ctx.call('GET', '/api/account', { token })).json.days, []);
  assert.equal(fs.existsSync(path.join(ctx.dataDir, 'accounts', accountId)), false);

  // At the cap, chunked, it is taken.
  const ok = await new Promise((resolve, reject) => {
    const req = http.request(`${ctx.base}/api/account/days/20270115`, {
      method: 'PUT', headers: { authorization: `Bearer ${token}`, 'content-type': 'application/gzip' },
    }, (res) => {
      res.resume();
      res.on('end', () => resolve(res.statusCode));
    });
    req.on('error', reject);
    req.write(Buffer.from([0x1f, 0x8b]));
    req.end(Buffer.alloc(4094, 3));
  });
  assert.equal(ok, 200);
  assert.equal((await ctx.call('GET', '/api/account', { token })).json.bytes, 4096);
});

test('days: an account holds at most maxDays, replacing one still works', async (t) => {
  const ctx = await startAccounts({ maxDays: 3 });
  t.after(() => ctx.app.stop());
  const { token } = await signIn(ctx);
  assert.equal((await ctx.call('GET', '/api/account', { token })).json.maxDays, 3);
  const put = (day) => ctx.callBytes('PUT', `/api/account/days/${day}`, { bytes: gpxGz(day), token });
  for (const day of [20270115, 20270116, 20270117]) assert.equal((await put(day)).status, 200);
  const full = await put(20270118);
  assert.equal(full.status, 409);
  assert.equal(full.json.error, 'too_many_days');
  assert.equal((await put(20270116)).status, 200);
  await ctx.call('DELETE', '/api/account/days/20270115', { token });
  assert.equal((await put(20270118)).status, 200);
  assert.deepEqual((await ctx.call('GET', '/api/account', { token })).json.days.map((d) => d.day), [20270116, 20270117, 20270118]);
  // Someone else's account has its own count.
  const other = await signIn(ctx, 'sam@example.com');
  assert.equal((await ctx.callBytes('PUT', '/api/account/days/20270115', { bytes: gpxGz(), token: other.token })).status, 200);
});

test('every account request needs a session token, and a group token is not one', async (t) => {
  const ctx = await startAccounts();
  t.after(() => ctx.app.stop());
  const { token, accountId } = await signIn(ctx);
  await ctx.callBytes('PUT', '/api/account/days/20270115', { bytes: gpxGz(), token });
  const group = (await ctx.call('POST', '/api/groups', { body: { name: 'Max' } })).json;

  // All but the three that are how a token is got in the first place.
  const guarded = ALL_ROUTES.filter(([method, url]) => method !== 'POST' && !url.endsWith('/config'));
  assert.equal(guarded.length, 6);
  let ip = 0;
  for (const [method, url] of guarded) {
    for (const bad of [undefined, 'made-up', group.groupToken, group.memberSecret, accountId, token.slice(0, -1), `${token}x`]) {
      // (A fresh address each time: failures count against the caller's address.)
      const options = { token: bad, ip: `10.1.0.${++ip}` };
      const r = method === 'PUT' ? await ctx.callBytes(method, url, { ...options, bytes: gpxGz() }) : await ctx.call(method, url, options);
      assert.equal(r.status, 401, `${method} ${url} with ${bad}`);
      assert.equal(r.json.error, 'unauthorized');
    }
  }
  // Not a bearer token at all, and a day that is no day: still 401 first.
  const basic = await fetch(`${ctx.base}/api/account`, { headers: { authorization: `Basic ${token}` } });
  assert.equal(basic.status, 401);
  assert.equal((await ctx.call('GET', '/api/account/days/nonsense')).status, 401);
  // Nothing was touched by any of that.
  const account = await ctx.call('GET', '/api/account', { token });
  assert.equal(account.status, 200);
  assert.deepEqual(account.json.days.map((d) => d.day), [20270115]);
  // And the session token opens no group.
  assert.equal((await ctx.call('GET', `/api/groups/${group.code}/members`, { token })).status, 403);
});

test('signing out ends that session and no other', async (t) => {
  const ctx = await startAccounts();
  t.after(() => ctx.app.stop());
  const phone = await signIn(ctx, EMAIL, { device: 'Phone' });
  const tablet = await signIn(ctx, EMAIL, { device: 'Tablet' });
  await ctx.callBytes('PUT', '/api/account/days/20270115', { bytes: gpxGz(), token: phone.token });

  const out = await ctx.call('DELETE', '/api/account/session', { token: phone.token });
  assert.equal(out.status, 200);
  assert.deepEqual(out.json, { ok: true });
  for (const [method, url] of [['GET', '/api/account'], ['GET', '/api/account/days/20270115'], ['DELETE', '/api/account/session'], ['DELETE', '/api/account']]) {
    const r = await ctx.call(method, url, { token: phone.token });
    assert.equal(r.status, 401, `${method} ${url}`);
  }
  const still = await ctx.call('GET', '/api/account', { token: tablet.token });
  assert.equal(still.status, 200);
  assert.deepEqual(still.json.days.map((d) => d.day), [20270115]);
  const stored = JSON.parse(fs.readFileSync(path.join(ctx.dataDir, 'accounts.json'), 'utf8')).accounts[0];
  assert.deepEqual(stored.sessions.map((s) => s.device), ['Tablet']);
});

test('deleting the account removes its sessions and files and frees the address', async (t) => {
  const logs = [];
  const ctx = await startAccounts({ log: (m) => logs.push(m) });
  t.after(() => ctx.app.stop());
  const phone = await signIn(ctx);
  const tablet = await signIn(ctx);
  const sam = await signIn(ctx, 'sam@example.com');
  for (const day of [20270115, 20270116]) await ctx.callBytes('PUT', `/api/account/days/${day}`, { bytes: gpxGz(day), token: phone.token });
  await ctx.callBytes('PUT', '/api/account/days/20270115', { bytes: gpxGz(3), token: sam.token });
  const dir = path.join(ctx.dataDir, 'accounts', phone.accountId);
  assert.equal(fs.readdirSync(dir).length, 2);

  const del = await ctx.call('DELETE', '/api/account', { token: tablet.token });
  assert.equal(del.status, 200);
  assert.deepEqual(del.json, { ok: true });
  assert.equal(fs.existsSync(dir), false);
  for (const token of [phone.token, tablet.token]) assert.equal((await ctx.call('GET', '/api/account', { token })).status, 401);
  const raw = fs.readFileSync(path.join(ctx.dataDir, 'accounts.json'), 'utf8');
  assert.equal(raw.includes(EMAIL), false);
  assert.equal(raw.includes(phone.accountId), false);
  assert.ok(logs.some((l) => l.includes(`account: ${phone.accountId} deleted with its 2 days (m***@example.com)`)));
  assert.equal(logs.some((l) => l.includes(EMAIL)), false);

  // Nobody else lost anything.
  assert.deepEqual(filesUnder(path.join(ctx.dataDir, 'accounts')), [`${sam.accountId}/20270115.gpx.gz`]);
  assert.equal((await ctx.callBytes('GET', '/api/account/days/20270115', { token: sam.token })).status, 200);

  // The address can sign up afresh: a new account with nothing in it.
  const fresh = await signIn(ctx);
  assert.equal(fresh.created, true);
  assert.notEqual(fresh.accountId, phone.accountId);
  assert.deepEqual((await ctx.call('GET', '/api/account', { token: fresh.token })).json.days, []);
  assert.equal((await ctx.callBytes('GET', '/api/account/days/20270115', { token: fresh.token })).status, 404);
});

test('accounts and days survive a restart, and a crash right after the answer', async (t) => {
  const dataDir = tmpDir();
  const first = await startAccounts({ dataDir });
  const { token, accountId } = await signIn(first, EMAIL, { device: 'Pixel 8' });
  const file = gpxGz(1);
  const put = await first.callBytes('PUT', '/api/account/days/20270115', { bytes: file, token });
  assert.equal(put.status, 200);
  await first.call('POST', '/api/account/code', { body: { email: 'sam@example.com' } });
  const pending = first.mail.code();

  // A crash: a second server reads the directory while the first never got to shut down or snapshot.
  const crashed = await startAccounts({ dataDir, clock: first.clock });
  t.after(() => crashed.app.stop());
  const seen = await crashed.call('GET', '/api/account', { token });
  assert.equal(seen.status, 200);
  assert.equal(seen.json.accountId, accountId);
  assert.deepEqual(seen.json.days, [put.json]);
  assert.ok((await crashed.callBytes('GET', '/api/account/days/20270115', { token })).body.equals(file));
  // Codes are in memory only: the one that was out is void after a restart.
  assert.equal((await crashed.call('POST', '/api/account/session', { body: { email: 'sam@example.com', code: pending } })).status, 403);
  assert.equal(fs.readFileSync(path.join(dataDir, 'accounts.json'), 'utf8').includes(pending), false);

  // An orderly restart, with the groups' snapshot beside it.
  const group = (await first.call('POST', '/api/groups', { body: { name: 'Max' } })).json;
  await first.callBytes('PUT', '/api/account/days/20270116', { bytes: gpxGz(2), token });
  first.clock.now += 2 * HOUR; // long enough for "last used" to be noted again
  await first.call('GET', '/api/account', { token });
  await first.app.stop();
  const stored = JSON.parse(fs.readFileSync(path.join(dataDir, 'accounts.json'), 'utf8')).accounts[0];
  assert.equal(stored.sessions[0].lastUsed, first.clock.now);
  assert.equal(stored.lastSeen, first.clock.now);

  const second = await startAccounts({ dataDir, clock: first.clock });
  t.after(() => second.app.stop());
  const account = await second.call('GET', '/api/account', { token });
  assert.equal(account.status, 200);
  assert.deepEqual(account.json.days.map((d) => d.day), [20270115, 20270116]);
  assert.ok((await second.callBytes('GET', '/api/account/days/20270115', { token })).body.equals(file));
  assert.equal((await second.call('GET', `/api/groups/${group.code}/members`, { token: group.groupToken })).status, 200);
  // Signing in again finds the account, it does not make a second one.
  const again = await signIn(second);
  assert.equal(again.created, false);
  assert.equal(again.accountId, accountId);
});

test('compat: a data directory with accounts loads in the previous server and comes back whole', async (t) => {
  const dataDir = tmpDir();
  const ctx = await startAccounts({ dataDir });
  const group = (await ctx.call('POST', '/api/groups', { body: { name: 'Max', groupName: 'Menuires crew' } })).json;
  const auth = { token: group.groupToken, secret: group.memberSecret };
  const postUrl = `/api/groups/${group.code}/members/${group.memberId}/positions`;
  await ctx.call('POST', postUrl, { ...auth, body: { positions: [pos(ctx.clock.now)] } });
  const { token } = await signIn(ctx);
  const file = gpxGz(1);
  await ctx.callBytes('PUT', '/api/account/days/20270115', { bytes: file, token });
  await ctx.app.stop();

  // Accounts live beside state.json, not in it.
  const state = JSON.parse(fs.readFileSync(path.join(dataDir, 'state.json'), 'utf8'));
  assert.deepEqual(Object.keys(state).sort(), ['groups', 'lifts', 'savedAt', 'version']);
  assert.equal(state.version, 1);
  assert.equal(JSON.stringify(state).includes(EMAIL), false);
  const accountsBefore = fs.readFileSync(path.join(dataDir, 'accounts.json'));
  const filesBefore = filesUnder(dataDir);
  assert.equal(filesBefore.length, 3);

  // A rollback: the previous server runs on the same directory.
  const old = await startApp({ dataDir, clock: ctx.clock }, v1.createApp);
  const list = await old.call('GET', `/api/groups/${group.code}/members`, { token: group.groupToken });
  assert.equal(list.status, 200);
  assert.deepEqual(list.json.members.map((m) => [m.name, m.position.t]), [['Max', ctx.clock.now]]);
  assert.equal((await old.call('POST', postUrl, { ...auth, body: { positions: [pos(ctx.clock.now)] } })).status, 200);
  // It knows no accounts: a plain 404, which the app reads as "not offered here".
  const none = await old.call('GET', '/api/account/config');
  assert.equal(none.status, 404);
  assert.equal(none.json.error, 'not_found');
  assert.equal((await old.call('GET', '/api/account', { token })).status, 404);
  await old.app.stop();
  // And it left the accounts exactly as they were.
  assert.ok(fs.readFileSync(path.join(dataDir, 'accounts.json')).equals(accountsBefore));
  assert.deepEqual(filesUnder(dataDir), filesBefore);

  // Forward again: everything is still there.
  const back = await startAccounts({ dataDir, clock: ctx.clock });
  t.after(() => back.app.stop());
  assert.deepEqual((await back.call('GET', '/api/account', { token })).json.days.map((d) => d.day), [20270115]);
  assert.ok((await back.callBytes('GET', '/api/account/days/20270115', { token })).body.equals(file));
  assert.equal((await back.call('GET', `/api/groups/${group.code}/members`, { token: group.groupToken })).status, 200);
});

test('paths: nothing a client sends ends up in a file name', async (t) => {
  const dataDir = tmpDir();
  const ctx = await startAccounts({ dataDir });
  t.after(() => ctx.app.stop());
  // An address full of path characters is a valid address; the directory is named by a random id.
  const { token, accountId } = await signIn(ctx, '~/a/b+%2e%2e%2fstate@example.com');
  assert.match(accountId, /^[0-9a-f]{16}$/);
  assert.equal((await ctx.callBytes('PUT', '/api/account/days/20270115', { bytes: gpxGz(), token })).status, 200);

  const outside = path.join(dataDir, 'state.json');
  fs.writeFileSync(outside, 'guarded');
  for (const day of ['..%2F..%2Fstate.json', '%2e%2e%2f%2e%2e%2fstate.json', '..%5C..%5Cstate.json', '20270115%2F..%2F..%2Fstate.json',
    '20270115%00', '20270115;x', '20270115%20', `..%2F${accountId}%2F20270115`]) {
    for (const method of ['PUT', 'GET', 'DELETE']) {
      const r = await ctx.callBytes(method, `/api/account/days/${day}`, { token, bytes: method === 'PUT' ? gpxGz(9) : undefined });
      assert.equal(r.status, 400, `${method} ${day}`);
      assert.equal(r.json.error, 'bad_day');
    }
  }
  // Dot segments, sent as they are (fetch would resolve them itself): the
  // server resolves them before routing, to another route or none, never to a file.
  const rawGet = (urlPath) => new Promise((resolve, reject) => {
    http.get({ host: '127.0.0.1', port: new URL(ctx.base).port, path: urlPath, headers: { authorization: `Bearer ${token}` } }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve({ status: res.statusCode, text: Buffer.concat(chunks).toString('utf8') }));
    }).on('error', reject);
  });
  for (const url of ['/api/account/days/../../state.json', '/api/account/days/20270115/../../../state.json',
    '/api/account/days/%2e%2e/%2e%2e/state.json', '/api/account/days/.', '/api/account/days/20270115/..']) {
    const r = await rawGet(url);
    assert.equal(r.status, 404, url);
    assert.equal(JSON.parse(r.text).error, 'not_found');
  }
  assert.equal((await rawGet('/api/account/days/..%2F..%2Fstate.json')).status, 400);
  assert.equal(fs.readFileSync(outside, 'utf8'), 'guarded');
  assert.deepEqual(filesUnder(dataDir), ['accounts.json', `accounts/${accountId}/20270115.gpx.gz`, 'state.json']);
  await ctx.app.stop();

  // An accounts.json edited by hand cannot point outside either: such an entry is not loaded.
  const file = path.join(dataDir, 'accounts.json');
  const data = JSON.parse(fs.readFileSync(file, 'utf8'));
  const evilToken = 'evil-token';
  data.accounts.push({
    id: '../../elsewhere', email: 'eve@example.com', createdAt: 1, lastSeen: 1,
    sessions: [{ hash: sha256(Buffer.from(evilToken)), createdAt: 1, lastUsed: ctx.clock.now, device: null }],
    days: [{ day: 20270115, size: 10, sha256: sha256(Buffer.from('x')), at: 1 }],
  });
  fs.writeFileSync(file, JSON.stringify(data));
  const logs = [];
  const again = await startAccounts({ dataDir, clock: ctx.clock, log: (m) => logs.push(m) });
  t.after(() => again.app.stop());
  assert.ok(logs.some((l) => l.includes('accounts file: 1 entries could not be read and were skipped')));
  assert.equal((await again.call('GET', '/api/account', { token: evilToken })).status, 401);
  assert.equal((await again.call('GET', '/api/account', { token })).status, 200);
  assert.equal(again.app.accounts.accounts.size, 1);
});

test('rate limits: codes per address and per caller, uploads per account, wrong codes, and the overall limit', async (t) => {
  const ctx = await startAccounts({ rateAccountUpload: [3, 10 * MIN] });
  t.after(() => ctx.app.stop());
  const ask = (email, ip) => ctx.call('POST', '/api/account/code', { body: { email }, ip });

  // Five codes an hour for one address, whoever asks and however it is written.
  for (let i = 0; i < 5; i++) assert.equal((await ask(i % 2 ? EMAIL : ' MAX@Example.com', `10.0.1.${i}`)).status, 200);
  const sixth = await ask(EMAIL, '10.0.1.99');
  assert.equal(sixth.status, 429);
  assert.equal(sixth.json.error, 'rate_limited');
  assert.equal(ctx.mail.sent.length, 5);
  // The newest code still signs in, and another address is not held up.
  assert.equal((await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code: ctx.mail.code() } })).status, 200);
  assert.equal((await ask('sam@example.com', '10.0.1.99')).status, 200);

  // Ten an hour from one caller, whatever the addresses.
  for (let i = 0; i < 10; i++) assert.equal((await ask(`skier${i}@example.com`, '10.0.2.1')).status, 200);
  const eleventh = await ask('skier10@example.com', '10.0.2.1');
  assert.equal(eleventh.status, 429);
  assert.equal(eleventh.json.error, 'rate_limited');
  assert.equal((await ask('skier10@example.com', '10.0.2.2')).status, 200);

  // Both windows pass.
  ctx.clock.now += HOUR;
  assert.equal((await ask(EMAIL, '10.0.2.1')).status, 200);
  const { token } = (await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code: ctx.mail.code() } })).json;

  // Uploads count per account, not per address.
  const put = (tok, day, ip) => ctx.callBytes('PUT', `/api/account/days/${day}`, { bytes: gpxGz(day), token: tok, ip });
  for (const day of [20270115, 20270116, 20270117]) assert.equal((await put(token, day, `10.0.3.${day % 100}`)).status, 200);
  const fourth = await put(token, 20270118, '10.0.3.99');
  assert.equal(fourth.status, 429);
  assert.equal(fourth.json.error, 'rate_limited');
  const sam = await signIn(ctx, 'sam@example.com', { ip: '10.0.3.50' });
  assert.equal((await put(sam.token, 20270115, '10.0.3.99')).status, 200);
  // Reading and deleting are not uploads.
  assert.equal((await ctx.callBytes('GET', '/api/account/days/20270115', { token })).status, 200);
  assert.equal((await ctx.call('DELETE', '/api/account/days/20270115', { token })).status, 200);
  ctx.clock.now += 10 * MIN;
  assert.equal((await put(token, 20270118, '10.0.3.99')).status, 200);

  // Wrong codes and unknown tokens count as failed logins for the caller's address.
  const strict = await startAccounts({ rateAuthFail: [4, 10 * MIN] });
  t.after(() => strict.app.stop());
  const good = await signIn(strict, EMAIL, { ip: '10.0.4.1' });
  await strict.call('POST', '/api/account/code', { body: { email: 'sam@example.com' }, ip: '10.0.4.2' });
  const code = strict.mail.code();
  const guess = (c) => strict.call('POST', '/api/account/session', { body: { email: 'sam@example.com', code: c }, ip: '10.0.4.2' });
  for (let i = 0; i < 2; i++) assert.equal((await guess(wrong(code))).status, 403);
  for (let i = 0; i < 2; i++) assert.equal((await strict.call('GET', '/api/account', { token: 'guess', ip: '10.0.4.2' })).status, 401);
  // Shut out now, even with the right code or a good token...
  const shut = await guess(code);
  assert.equal(shut.status, 429);
  assert.equal(shut.json.error, 'rate_limited');
  assert.equal((await strict.call('GET', '/api/account', { token: good.token, ip: '10.0.4.2' })).status, 429);
  // ...while others carry on, and the code is still good once the window has passed.
  assert.equal((await strict.call('GET', '/api/account', { token: good.token, ip: '10.0.4.1' })).status, 200);
  strict.clock.now += 5 * MIN;
  assert.equal((await guess(code)).status, 429);
  strict.clock.now += 5 * MIN;
  assert.equal((await guess(code)).status, 403); // ten minutes on, the code itself has run out
  await strict.call('POST', '/api/account/code', { body: { email: 'sam@example.com' }, ip: '10.0.4.2' });
  assert.equal((await guess(strict.mail.code())).status, 200);

  // The overall per-address limit covers account requests like all others.
  const tight = await startAccounts({ rateGeneral: [5, MIN] });
  t.after(() => tight.app.stop());
  for (let i = 0; i < 5; i++) assert.equal((await tight.call('GET', '/api/account/config', { ip: '10.0.5.1' })).status, 200);
  const over = await tight.call('GET', '/api/account/config', { ip: '10.0.5.1' });
  assert.equal(over.status, 429);
  assert.equal(over.json.error, 'rate_limited');
  assert.equal((await tight.call('GET', '/api/account/config', { ip: '10.0.5.2' })).status, 200);
});

test('limits: ten sessions per account, sessions unused for 400 days go, the server takes only so many accounts', async (t) => {
  const many = { rateAccountCode: [1000, HOUR], rateAccountCodeEmail: [1000, HOUR] };
  const ctx = await startAccounts({ ...many });
  t.after(() => ctx.app.stop());
  const tokens = [];
  for (let i = 0; i < 10; i++) {
    ctx.clock.now += MIN;
    tokens.push((await signIn(ctx, EMAIL, { device: `Phone ${i}` })).token);
  }
  for (const token of tokens) assert.equal((await ctx.call('GET', '/api/account', { token })).status, 200);
  // The first one is used again much later; the eleventh sign-in then drops the one unused the longest.
  ctx.clock.now += 3 * HOUR;
  assert.equal((await ctx.call('GET', '/api/account', { token: tokens[0] })).status, 200);
  const eleventh = (await signIn(ctx, EMAIL, { device: 'Phone 10' })).token;
  const alive = [];
  for (const token of [...tokens, eleventh]) alive.push((await ctx.call('GET', '/api/account', { token, ip: '10.0.6.1' })).status);
  assert.deepEqual(alive, [200, 401, 200, 200, 200, 200, 200, 200, 200, 200, 200]);
  assert.equal(ctx.app.accounts.accounts.values().next().value.sessions.length, 10);

  // 400 days without a request ends a session; one in use stays, and so do the days.
  await ctx.callBytes('PUT', '/api/account/days/20270115', { bytes: gpxGz(), token: eleventh });
  ctx.clock.now += 300 * DAY;
  assert.equal((await ctx.call('GET', '/api/account', { token: eleventh })).status, 200);
  ctx.clock.now += 101 * DAY;
  ctx.app.purge();
  assert.equal((await ctx.call('GET', '/api/account', { token: tokens[0], ip: '10.0.6.2' })).status, 401);
  const kept = await ctx.call('GET', '/api/account', { token: eleventh });
  assert.equal(kept.status, 200);
  assert.deepEqual(kept.json.days.map((d) => d.day), [20270115]);
  // The purge reaches the file with the next snapshot.
  ctx.app.snapshot();
  assert.equal(JSON.parse(fs.readFileSync(path.join(ctx.dataDir, 'accounts.json'), 'utf8')).accounts[0].sessions.length, 1);
  // With every session gone the account is still there to sign in to.
  ctx.clock.now += 401 * DAY;
  ctx.app.purge();
  assert.equal((await ctx.call('GET', '/api/account', { token: eleventh })).status, 401);
  const back = await signIn(ctx);
  assert.equal(back.created, false);
  assert.deepEqual((await ctx.call('GET', '/api/account', { token: back.token })).json.days.map((d) => d.day), [20270115]);

  // A full server takes no new account; those who have one still sign in.
  const small = await startAccounts({ ...many, maxAccounts: 2 });
  t.after(() => small.app.stop());
  await signIn(small, 'a@example.com');
  await signIn(small, 'b@example.com');
  assert.equal((await small.call('POST', '/api/account/code', { body: { email: 'c@example.com' } })).status, 200);
  const full = await small.call('POST', '/api/account/session', { body: { email: 'c@example.com', code: small.mail.code() } });
  assert.equal(full.status, 503);
  assert.equal(full.json.error, 'server_full');
  assert.equal((await signIn(small, 'a@example.com')).created, false);
});

test('a corrupt accounts.json is moved aside and logged; a listed day whose file is gone is a 404', async (t) => {
  const dataDir = tmpDir();
  const first = await startAccounts({ dataDir });
  const { token, accountId } = await signIn(first);
  await first.callBytes('PUT', '/api/account/days/20270115', { bytes: gpxGz(1), token });
  await first.callBytes('PUT', '/api/account/days/20270116', { bytes: gpxGz(2), token });

  // The file of a listed day vanishes (removed by hand, or accounts.json put back from a backup).
  fs.unlinkSync(path.join(dataDir, 'accounts', accountId, '20270115.gpx.gz'));
  const gone = await first.callBytes('GET', '/api/account/days/20270115', { token });
  assert.equal(gone.status, 404);
  assert.equal(gone.json.error, 'no_such_day');
  // It is no longer listed, so the app uploads it again.
  assert.deepEqual((await first.call('GET', '/api/account', { token })).json.days.map((d) => d.day), [20270116]);
  assert.equal((await first.callBytes('PUT', '/api/account/days/20270115', { bytes: gpxGz(1), token })).status, 200);
  // A half-written upload left by a crash is cleared away at the next start.
  const leftover = path.join(dataDir, 'accounts', accountId, '20270117.gpx.gz.tmp-4242');
  fs.writeFileSync(leftover, 'half');
  await first.app.stop();

  fs.writeFileSync(path.join(dataDir, 'accounts.json'), '{"version":1,"accounts":[{"id":"abc');
  const logs = [];
  const ctx = await startAccounts({ dataDir, clock: first.clock, log: (m) => logs.push(m) });
  t.after(() => ctx.app.stop());
  assert.ok(logs.some((l) => /accounts file was corrupt, moved to .*accounts\.json\.corrupt-\d+/.test(l)));
  const aside = fs.readdirSync(dataDir).filter((n) => n.startsWith('accounts.json.corrupt-'));
  assert.equal(aside.length, 1);
  assert.equal(fs.readFileSync(path.join(dataDir, aside[0]), 'utf8'), '{"version":1,"accounts":[{"id":"abc');
  // It starts without accounts and works; the day files are still on the disk for the operator.
  assert.equal((await ctx.call('GET', '/health')).status, 200);
  assert.equal((await ctx.call('GET', '/api/account', { token })).status, 401);
  assert.deepEqual(fs.readdirSync(path.join(dataDir, 'accounts', accountId)).sort(),
    ['20270115.gpx.gz', '20270116.gpx.gz', '20270117.gpx.gz.tmp-4242']);
  const fresh = await signIn(ctx);
  assert.equal(fresh.created, true);

  // The same for a file that is JSON but not an accounts file: never silently written over.
  await ctx.app.stop();
  const good = fs.readFileSync(path.join(dataDir, 'accounts.json'), 'utf8');
  fs.writeFileSync(path.join(dataDir, 'accounts.json'), '{"accounts":"none"}');
  ctx.clock.now += 1;
  const shape = await startAccounts({ dataDir, clock: ctx.clock });
  await shape.app.stop();
  assert.equal(fs.readdirSync(dataDir).filter((n) => n.startsWith('accounts.json.corrupt-')).length, 2);
  fs.writeFileSync(path.join(dataDir, 'accounts.json'), good);

  // With a readable file the leftover goes at start.
  const data = JSON.parse(fs.readFileSync(path.join(dataDir, 'accounts.json'), 'utf8'));
  data.accounts[0].id = accountId;
  fs.writeFileSync(path.join(dataDir, 'accounts.json'), JSON.stringify(data));
  const third = await startAccounts({ dataDir, clock: first.clock });
  t.after(() => third.app.stop());
  assert.equal(fs.existsSync(leftover), false);
  assert.equal(fs.readdirSync(path.join(dataDir, 'accounts', accountId)).length, 2);
});

// ---- mail ----

const CERT = selfSigned();

/** Wait, briefly, for something that happens on the other end of a socket. */
async function until(condition) {
  for (let i = 0; i < 400 && !condition(); i++) await new Promise((resolve) => setTimeout(resolve, 5));
  assert.ok(condition(), 'did not happen within two seconds');
}
const MAIL = { from: 'Fall Line <codes@fallline.example>', to: 'max@example.com', subject: '123456 is your code', text: 'Your code is\n\n    123456\n' };

test('smtp: STARTTLS on a submission port, with AUTH PLAIN', async (t) => {
  const smtp = await fakeSmtp({ mode: 'starttls', ...CERT, auth: { user: 'mailer', pass: 'p4ss word' } });
  t.after(() => smtp.close());
  await current.smtpSend({
    ...MAIL, host: 'localhost', port: smtp.port, user: 'mailer', pass: 'p4ss word', tls: { ca: CERT.cert },
    text: 'Your code is\n\n    123456\n.\n..two dots\nlast line',
  });
  assert.equal(smtp.mails.length, 1);
  const mail = smtp.mails[0];
  assert.equal(mail.secure, true);
  assert.equal(mail.user, 'mailer');
  assert.equal(mail.from, 'codes@fallline.example');
  assert.deepEqual(mail.to, ['max@example.com']);
  const [head, body] = mail.data.split('\r\n\r\n');
  assert.match(head, /^From: "Fall Line" <codes@fallline\.example>$/m);
  assert.match(head, /^To: <max@example\.com>$/m);
  assert.match(head, /^Subject: 123456 is your code$/m);
  assert.match(head, /^Date: \w{3}, \d{2} \w{3} \d{4} \d{2}:\d{2}:\d{2} \+0000$/m);
  assert.match(head, /^Message-ID: <[0-9a-f]{24}@fallline\.example>$/m);
  assert.match(head, /^Content-Type: text\/plain; charset=utf-8$/m);
  // Lines that start with a dot arrive as they were written.
  assert.equal(mail.data.slice(head.length + 4), 'Your code is\r\n\r\n    123456\r\n.\r\n..two dots\r\nlast line');
  assert.ok(body);
  // Before TLS only the greeting and STARTTLS: the password and the mail went encrypted.
  assert.deepEqual(smtp.seen.filter((s) => !s.secure).map((s) => s.line), ['EHLO fallline.example', 'STARTTLS']);
  assert.ok(smtp.seen.some((s) => s.secure && s.line.startsWith('AUTH PLAIN ')));
  // It says goodbye, without making the caller wait for it.
  await until(() => smtp.seen.at(-1).line === 'QUIT');
});

test('smtp: TLS from the first byte, AUTH LOGIN where that is all there is, and text that is not ASCII', async (t) => {
  const smtp = await fakeSmtp({ mode: 'tls', ...CERT, auth: { user: 'mailer', pass: 'secret' }, loginOnly: true });
  t.after(() => smtp.close());
  await current.smtpSend({
    ...MAIL, host: 'localhost', port: smtp.port, secure: 'tls', user: 'mailer', pass: 'secret', tls: { ca: CERT.cert },
    from: 'codes@fallline.example', subject: 'Ton code : 123456 – à bientôt sur les pistes enneigées de la vallée', text: 'Voilà : 123456\n',
  });
  const mail = smtp.mails[0];
  assert.equal(mail.secure, true);
  assert.equal(mail.user, 'mailer');
  assert.match(mail.data, /^From: codes@fallline\.example$/m);
  assert.match(mail.data, /^Content-Transfer-Encoding: base64$/m);
  assert.equal(Buffer.from(mail.data.split('\r\n\r\n')[1], 'base64').toString('utf8'), 'Voilà : 123456\n');
  const subject = /^Subject: ((?:.|\r\n )*)$/m.exec(mail.data)[1];
  assert.doesNotMatch(subject, /[^\x20-\x7e\r\n]/);
  const decoded = subject.split('\r\n ').map((w) => Buffer.from(/^=\?UTF-8\?B\?(.*)\?=$/.exec(w)[1], 'base64').toString('utf8')).join('');
  assert.equal(decoded, 'Ton code : 123456 – à bientôt sur les pistes enneigées de la vallée');
});

test('smtp: a relay on localhost may go without TLS, any other host may not', async (t) => {
  const smtp = await fakeSmtp({ mode: 'plain' });
  t.after(() => smtp.close());
  await current.smtpSend({ ...MAIL, host: '127.0.0.1', port: smtp.port, secure: 'plain' });
  assert.equal(smtp.mails.length, 1);
  assert.equal(smtp.mails[0].secure, false);
  assert.equal(smtp.mails[0].user, null);
  assert.match(smtp.mails[0].data, /\r\n\r\nYour code is\r\n\r\n {4}123456\r\n$/);

  // Elsewhere: refused before a connection is even made.
  for (const host of ['mail.example.com', '192.0.2.10', 'localhost.example.com']) {
    await assert.rejects(current.smtpSend({ ...MAIL, host, port: 25, secure: 'plain' }), /refusing to send without TLS/);
    assert.throws(() => current.smtpMailer({ ...MAIL, host, port: 25, secure: 'plain' }), /refusing to send without TLS/);
  }
  // Without the explicit setting a server that offers no STARTTLS gets nothing: no password, no mail.
  await until(() => smtp.seen.at(-1).line === 'QUIT');
  const before = smtp.seen.length;
  await assert.rejects(
    current.smtpSend({ ...MAIL, host: '127.0.0.1', port: smtp.port, user: 'mailer', pass: 'hunter2' }),
    /does not offer STARTTLS/,
  );
  assert.equal(smtp.mails.length, 1);
  assert.deepEqual(smtp.seen.slice(before).map((s) => s.line), ['EHLO fallline.example']);
});

test('smtp: failures are errors that name the step and never the password', async (t) => {
  // A certificate nobody vouches for: the handshake fails and nothing is sent.
  const untrusted = await fakeSmtp({ mode: 'starttls', ...CERT, auth: { user: 'mailer', pass: 'hunter2' } });
  t.after(() => untrusted.close());
  await assert.rejects(
    current.smtpSend({ ...MAIL, host: 'localhost', port: untrusted.port, user: 'mailer', pass: 'hunter2' }),
    (e) => /^smtp: /.test(e.message) && /self.signed/i.test(e.message) && !e.message.includes('hunter2'),
  );
  assert.equal(untrusted.mails.length, 0);
  assert.equal(untrusted.seen.some((s) => s.line.startsWith('AUTH')), false);

  // The wrong password.
  await assert.rejects(
    current.smtpSend({ ...MAIL, host: 'localhost', port: untrusted.port, user: 'mailer', pass: 'hunter3', tls: { ca: CERT.cert } }),
    (e) => /^smtp: AUTH answered 535/.test(e.message) && !e.message.includes('hunter3')
      && !e.message.includes(Buffer.from('\u0000mailer\u0000hunter3').toString('base64')),
  );
  assert.equal(untrusted.mails.length, 0);

  // The server will not take the recipient.
  const picky = await fakeSmtp({ mode: 'plain', rcpt: 550 });
  t.after(() => picky.close());
  await assert.rejects(
    current.smtpSend({ ...MAIL, host: '127.0.0.1', port: picky.port, secure: 'plain' }),
    /^Error: smtp: RCPT TO answered 550 /,
  );
  assert.equal(picky.mails.length, 0);

  // A server that never answers, and one that is not there.
  const mute = await fakeSmtp({ mode: 'plain', silent: true });
  t.after(() => mute.close());
  const started = Date.now();
  await assert.rejects(
    current.smtpSend({ ...MAIL, host: '127.0.0.1', port: mute.port, secure: 'plain', timeoutMs: 150 }),
    /took longer than 150 ms/,
  );
  assert.ok(Date.now() - started < 5000);
  const closed = await fakeSmtp({ mode: 'plain' });
  await closed.close();
  await assert.rejects(current.smtpSend({ ...MAIL, host: '127.0.0.1', port: closed.port, secure: 'plain' }), /^Error: smtp: /);

  // Settings that cannot work are refused up front.
  await assert.rejects(current.smtpSend({ ...MAIL, host: '127.0.0.1', port: 25, secure: 'plain', to: 'max@example.com\r\nDATA' }), /recipient/);
  await assert.rejects(current.smtpSend({ ...MAIL, host: '127.0.0.1', port: 25, secure: 'plain', from: 'nobody' }), /sender/);
  await assert.rejects(current.smtpSend({ ...MAIL, host: '', port: 25 }), /no host/);
  assert.throws(() => current.smtpMailer({ ...MAIL, host: 'localhost', secure: 'sometimes' }), /secure must be/);
});

test('smtp: the server mails its sign-in codes through it', async (t) => {
  const smtp = await fakeSmtp({ mode: 'starttls', ...CERT, auth: { user: 'mailer', pass: 'secret' } });
  t.after(() => smtp.close());
  const logs = [];
  const accountMail = current.smtpMailer({
    host: 'localhost', port: smtp.port, user: 'mailer', pass: 'secret', from: 'Fall Line <codes@fallline.example>', tls: { ca: CERT.cert },
  });
  const ctx = await startApp({ accountMail, log: (m) => logs.push(m) });
  t.after(() => ctx.app.stop());

  assert.equal((await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } })).status, 200);
  assert.equal(smtp.mails.length, 1);
  assert.deepEqual(smtp.mails[0].to, [EMAIL]);
  const code = /^ {4}(\d{6})$/m.exec(smtp.mails[0].data)[1];
  assert.match(smtp.mails[0].data, new RegExp(`^Subject: ${code} is your Fall Line sign-in code$`, 'm'));
  const session = await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code } });
  assert.equal(session.status, 200);
  assert.equal(session.json.created, true);
  // Mailed, so not logged.
  assert.equal(logs.some((l) => l.includes(code)), false);

  // The mail server goes away: the app is told to try later, the log says why without the address.
  await smtp.close();
  const failed = await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } });
  assert.equal(failed.status, 503);
  assert.equal(failed.json.error, 'mail_failed');
  assert.ok(logs.some((l) => /account: mail to m\*\*\*@example\.com failed \(smtp: /.test(l)));
  assert.equal(logs.some((l) => l.includes(EMAIL) || l.includes('secret')), false);
});

test('the mailer comes from the environment: SMTP, the log, or none', async (t) => {
  const logs = [];
  const log = (m) => logs.push(m);
  const fromEnv = (env) => current.accountMailFromEnv(env, log);

  // Nothing set: off, and nothing to say about it.
  assert.equal(fromEnv({}), null);
  assert.equal(fromEnv({ SMTP_PORT: '587', SMTP_USER: 'u', SMTP_PASS: 'p' }), null);
  assert.deepEqual(logs, []);
  // Half the settings: off, with a hint.
  assert.equal(fromEnv({ SMTP_HOST: 'smtp.example.com' }), null);
  assert.equal(fromEnv({ MAIL_FROM: 'codes@example.com' }), null);
  assert.equal(logs.filter((l) => /SMTP_HOST and MAIL_FROM are both needed/.test(l)).length, 2);
  // Settings that cannot work switch accounts off; they never stop the server from starting.
  assert.equal(fromEnv({ SMTP_HOST: 'smtp.example.com', MAIL_FROM: 'not an address' }), null);
  assert.equal(fromEnv({ SMTP_HOST: 'smtp.example.com', MAIL_FROM: 'codes@example.com', SMTP_SECURE: 'plain' }), null);
  assert.equal(logs.filter((l) => /accounts are off, the mail settings cannot work/.test(l)).length, 2);
  // Complete: a mailer. ACCOUNT_MAIL=off overrides it.
  const smtpEnv = { SMTP_HOST: 'smtp.example.com', MAIL_FROM: 'Fall Line <codes@example.com>', SMTP_USER: 'u', SMTP_PASS: 'top-secret' };
  assert.equal(typeof fromEnv(smtpEnv), 'function');
  assert.ok(logs.at(-1).includes('smtp.example.com:465'));
  assert.equal(typeof fromEnv({ ...smtpEnv, SMTP_PORT: '587' }), 'function');
  assert.ok(logs.at(-1).includes('smtp.example.com:587'));
  assert.equal(fromEnv({ ...smtpEnv, ACCOUNT_MAIL: 'off' }), null);
  assert.equal(logs.some((l) => l.includes('top-secret')), false);

  // It really is those settings that are used: a relay on localhost, end to end.
  const smtp = await fakeSmtp({ mode: 'plain' });
  t.after(() => smtp.close());
  const relay = fromEnv({ SMTP_HOST: '127.0.0.1', SMTP_PORT: String(smtp.port), SMTP_SECURE: 'plain', MAIL_FROM: 'codes@example.com' });
  await relay({ to: EMAIL, subject: 'Hello', text: 'There' });
  assert.equal(smtp.mails[0].from, 'codes@example.com');

  // ACCOUNT_MAIL=log: the code goes to the log, for the operator to read out. Only then is a code ever logged.
  logs.length = 0;
  const ctx = await startApp({ accountMail: fromEnv({ ACCOUNT_MAIL: 'log' }), log });
  t.after(() => ctx.app.stop());
  assert.ok(logs.some((l) => /written to this log, not mailed/.test(l)));
  assert.equal((await ctx.call('POST', '/api/account/code', { body: { email: EMAIL } })).status, 200);
  const line = logs.find((l) => /account: mail to m\*\*\*@example\.com not sent/.test(l));
  assert.ok(line);
  const session = await ctx.call('POST', '/api/account/session', { body: { email: EMAIL, code: /\b(\d{6})\b/.exec(line)[1] } });
  assert.equal(session.status, 200);
  assert.equal(logs.some((l) => l.includes(EMAIL)), false);
});
