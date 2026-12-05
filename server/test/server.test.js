'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const http = require('node:http');

const { createApp, normaliseCode, formatCode } = require('../server.js');

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;

function tmpDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'ski-server-test-'));
}

/** Start an app on a random port with a controllable clock. */
async function startApp(overrides = {}) {
  const clock = { now: 1_800_000_000_000 };
  const dataDir = overrides.dataDir || tmpDir();
  const app = createApp({
    port: 0,
    dataDir,
    now: () => clock.now,
    log: () => {},
    snapshotIntervalMs: 0,
    purgeIntervalMs: 0,
    ...overrides,
  });
  const port = await app.start();
  const base = `http://127.0.0.1:${port}`;

  async function call(method, urlPath, { body, token, secret, ip, raw } = {}) {
    const headers = {};
    if (body !== undefined || raw !== undefined) headers['content-type'] = 'application/json';
    if (token) headers.authorization = `Bearer ${token}`;
    if (secret) headers['x-member-secret'] = secret;
    if (ip) headers['x-real-ip'] = ip;
    const res = await fetch(base + urlPath, {
      method,
      headers,
      body: raw !== undefined ? raw : body !== undefined ? JSON.stringify(body) : undefined,
    });
    let json = null;
    try { json = await res.json(); } catch (_) { /* empty */ }
    return { status: res.status, json };
  }

  return { app, clock, base, call, dataDir };
}

function pos(t, extra = {}) {
  return { t, lat: 45.325, lon: 6.54, alt: 2100, speed: 12.5, heading: 180, accuracy: 6, state: 'skiing', battery: 80, ...extra };
}

async function createAndJoin(ctx) {
  const created = await ctx.call('POST', '/api/groups', { body: { name: 'Max', groupName: 'Menuires crew' } });
  assert.equal(created.status, 201);
  const joined = await ctx.call('POST', '/api/groups/join', { body: { code: created.json.code, name: 'Sam' } });
  assert.equal(joined.status, 200);
  return { created: created.json, joined: joined.json, code: created.json.code, token: created.json.groupToken };
}

test('code helpers normalise look-alike characters', () => {
  assert.equal(normaliseCode('abcd-efgh'), 'ABCDEFGH');
  assert.equal(normaliseCode(' o0il-1234 '), '00111234');
  assert.equal(normaliseCode('ABCD'), null);
  assert.equal(normaliseCode('ABCD-EFG!'), null);
  assert.equal(normaliseCode(12345678), null);
  assert.equal(formatCode('ABCDEFGH'), 'ABCD-EFGH');
});

test('GET /health', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const r = await ctx.call('GET', '/health');
  assert.equal(r.status, 200);
  assert.deepEqual(r.json, { ok: true });
  assert.equal((await ctx.call('GET', '/nope')).status, 404);
  assert.equal((await ctx.call('GET', '/api/groups')).status, 405);
});

test('create group returns code, token and creator membership', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const r = await ctx.call('POST', '/api/groups', { body: { name: '  Max \n K ', groupName: 'Crew' } });
  assert.equal(r.status, 201);
  assert.match(r.json.code, /^[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}$/);
  assert.ok(r.json.groupToken.length >= 24);
  assert.ok(r.json.memberId);
  assert.ok(r.json.memberSecret);

  const members = await ctx.call('GET', `/api/groups/${r.json.code}/members`, { token: r.json.groupToken });
  assert.equal(members.status, 200);
  assert.equal(members.json.members.length, 1);
  assert.equal(members.json.members[0].name, 'Max K');
  assert.equal(members.json.members[0].position, null);
  assert.equal(members.json.group.name, 'Crew');
  assert.equal(members.json.serverTime, ctx.clock.now);
  // No secrets leak in the member list.
  assert.equal(JSON.stringify(members.json).includes('ecret'), false);

  // Without a name only the group is created.
  const bare = await ctx.call('POST', '/api/groups', { body: {} });
  assert.equal(bare.status, 201);
  assert.equal(bare.json.memberId, undefined);
});

test('join by code (tolerant of formatting) and validation', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const { created, joined } = await createAndJoin(ctx);
  assert.equal(joined.groupToken, created.groupToken);
  assert.notEqual(joined.memberId, created.memberId);
  assert.equal(joined.groupName, 'Menuires crew');

  const lower = await ctx.call('POST', '/api/groups/join', {
    body: { code: created.code.toLowerCase().replace('-', ' '), name: 'Alex' },
  });
  assert.equal(lower.status, 200);

  assert.equal((await ctx.call('POST', '/api/groups/join', { body: { code: 'ZZZZ-ZZZZ', name: 'X' } })).status, 404);
  assert.equal((await ctx.call('POST', '/api/groups/join', { body: { code: 'short', name: 'X' } })).status, 400);
  assert.equal((await ctx.call('POST', '/api/groups/join', { body: { code: created.code } })).status, 400);
  assert.equal((await ctx.call('POST', '/api/groups/join', { body: { code: created.code, name: '   ' } })).status, 400);
  assert.equal((await ctx.call('POST', '/api/groups/join', { raw: '{not json' })).status, 400);

  const long = await ctx.call('POST', '/api/groups/join', { body: { code: created.code, name: 'x'.repeat(200) } });
  assert.equal(long.status, 200);
  const members = await ctx.call('GET', `/api/groups/${created.code}/members`, { token: created.groupToken });
  assert.equal(members.json.members.length, 4);
  assert.equal(members.json.members[3].name.length, 32);
});

test('group is capped at maxMembersPerGroup', async (t) => {
  const ctx = await startApp({ maxMembersPerGroup: 2 });
  t.after(() => ctx.app.stop());
  const { code } = await createAndJoin(ctx);
  const r = await ctx.call('POST', '/api/groups/join', { body: { code, name: 'Third' } });
  assert.equal(r.status, 409);
  assert.equal(r.json.error, 'group_full');
});

test('auth failures', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const { created, joined, code, token } = await createAndJoin(ctx);
  const other = await ctx.call('POST', '/api/groups', { body: { name: 'Eve' } });

  // Reads need the group token.
  assert.equal((await ctx.call('GET', `/api/groups/${code}/members`)).status, 401);
  assert.equal((await ctx.call('GET', `/api/groups/${code}/members`, { token: 'wrong' })).status, 403);
  // Another group's token does not work, and unknown groups look the same as a bad token.
  assert.equal((await ctx.call('GET', `/api/groups/${code}/members`, { token: other.json.groupToken })).status, 403);
  assert.equal((await ctx.call('GET', '/api/groups/ZZZZ-ZZZZ/members', { token })).status, 403);

  const url = `/api/groups/${code}/members/${created.memberId}/positions`;
  const body = { positions: [pos(ctx.clock.now)] };
  // Writes need group token AND the member's own secret.
  assert.equal((await ctx.call('POST', url, { body, secret: created.memberSecret })).status, 401);
  assert.equal((await ctx.call('POST', url, { body, token })).status, 401);
  assert.equal((await ctx.call('POST', url, { body, token, secret: 'nope' })).status, 403);
  assert.equal((await ctx.call('POST', url, { body, token, secret: joined.memberSecret })).status, 403);
  const gone = await ctx.call('POST', `/api/groups/${code}/members/doesnotexist/positions`, {
    body, token, secret: created.memberSecret,
  });
  assert.equal(gone.status, 403);
  assert.equal(gone.json.error, 'member_gone');
  assert.equal((await ctx.call('DELETE', `/api/groups/${code}/members/${created.memberId}`, {
    token, secret: joined.memberSecret,
  })).status, 403);

  // Nothing was written by any of the failed attempts.
  const members = await ctx.call('GET', `/api/groups/${code}/members`, { token });
  assert.equal(members.json.members.every((m) => m.position === null), true);
  // And the right credentials work.
  assert.equal((await ctx.call('POST', url, { body, token, secret: created.memberSecret })).status, 200);
});

test('repeated auth failures from one address are blocked', async (t) => {
  const ctx = await startApp({ rateAuthFail: [3, 10 * MIN] });
  t.after(() => ctx.app.stop());
  const { code, token } = await createAndJoin(ctx);
  const ip = '203.0.113.9';
  for (let i = 0; i < 3; i++) {
    assert.equal((await ctx.call('GET', `/api/groups/${code}/members`, { token: 'bad', ip })).status, 403);
  }
  // Even the right token is refused while blocked...
  assert.equal((await ctx.call('GET', `/api/groups/${code}/members`, { token, ip })).status, 429);
  // ...but other addresses are unaffected, and the block expires.
  assert.equal((await ctx.call('GET', `/api/groups/${code}/members`, { token, ip: '203.0.113.10' })).status, 200);
  ctx.clock.now += 11 * MIN;
  assert.equal((await ctx.call('GET', `/api/groups/${code}/members`, { token, ip })).status, 200);
});

test('post positions and list members', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const { created, joined, code, token } = await createAndJoin(ctx);
  const now = ctx.clock.now;
  const url = `/api/groups/${code}/members/${created.memberId}/positions`;

  const r = await ctx.call('POST', url, {
    token,
    secret: created.memberSecret,
    body: {
      positions: [
        pos(now - 40_000, { lat: 45.33, state: 'lift' }),
        pos(now - 1_000, { lat: 45.3212345678, lon: 6.5412345678, state: 'skiing', battery: 55 }),
        pos(now - 20_000, { lat: 45.325, state: 'skiing' }),
      ],
    },
  });
  assert.equal(r.status, 200);
  assert.equal(r.json.accepted, 3);
  // The reply includes the member list (saves a poll).
  assert.equal(r.json.members.length, 2);

  ctx.clock.now += 5_000;
  const list = await ctx.call('GET', `/api/groups/${code}/members?trail=1`, { token });
  assert.equal(list.status, 200);
  const max = list.json.members.find((m) => m.id === created.memberId);
  const sam = list.json.members.find((m) => m.id === joined.memberId);
  assert.equal(max.name, 'Max');
  assert.equal(max.state, 'skiing');
  assert.equal(max.battery, 55);
  assert.equal(max.lastSeen, now);
  assert.equal(max.position.t, now - 1_000);
  assert.equal(max.position.lat, 45.321235); // rounded to 6 dp
  assert.equal(max.position.lon, 6.541235);
  assert.equal(max.position.speed, 12.5);
  assert.deepEqual(max.trail.map((p) => p.t), [now - 40_000, now - 20_000, now - 1_000]);
  assert.equal(max.trail[0].state, 'lift');
  assert.equal(sam.position, null);
  assert.equal(sam.state, 'unknown');
  assert.equal(list.json.serverTime, now + 5_000);

  // Without ?trail=1 the trail is omitted.
  const plain = await ctx.call('GET', `/api/groups/${code}/members`, { token });
  assert.equal(plain.json.members[0].trail, undefined);

  // An older fix does not replace the latest position, but state/lastSeen update (heartbeat).
  const hb = await ctx.call('POST', url, {
    token, secret: created.memberSecret, body: { position: pos(now - 1_000, { state: 'idle', battery: 54 }) },
  });
  assert.equal(hb.status, 200);
  const after = hb.json.members.find((m) => m.id === created.memberId);
  assert.equal(after.state, 'idle');
  assert.equal(after.battery, 54);
  assert.equal(after.lastSeen, now + 5_000);
  assert.equal(after.position.t, now - 1_000);

  // Timestamps from the future are clamped to server time.
  const future = await ctx.call('POST', url, {
    token, secret: created.memberSecret, body: { positions: [pos(ctx.clock.now + HOUR)] },
  });
  assert.equal(future.json.members.find((m) => m.id === created.memberId).position.t, ctx.clock.now);
});

test('position validation and caps', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const { created, code, token } = await createAndJoin(ctx);
  const now = ctx.clock.now;
  const url = `/api/groups/${code}/members/${created.memberId}/positions`;
  const post = (body, raw) => ctx.call('POST', url, { token, secret: created.memberSecret, body, raw });

  assert.equal((await post({})).status, 400);
  assert.equal((await post({ positions: [] })).status, 400);
  assert.equal((await post({ positions: 'x' })).status, 400);
  assert.equal((await post({ positions: [pos(now, { lat: 91 })] })).status, 400);
  assert.equal((await post({ positions: [pos(now, { lon: -181 })] })).status, 400);
  assert.equal((await post({ positions: [pos(now, { lat: '45' })] })).status, 400);
  assert.equal((await post({ positions: [pos(now, { state: 'flying' })] })).status, 400);
  assert.equal((await post({ positions: [pos(now, { speed: -1 })] })).status, 400);
  assert.equal((await post({ positions: [pos(now, { battery: 101 })] })).status, 400);
  assert.equal((await post({ positions: [{ lat: 45, lon: 6 }] })).status, 400);
  assert.equal((await post({ positions: [null] })).status, 400);

  const tooMany = Array.from({ length: 21 }, (_, i) => pos(now - i * 1000));
  const r = await post({ positions: tooMany });
  assert.equal(r.status, 400);
  assert.equal(r.json.error, 'batch_too_large');
  assert.equal((await post({ positions: tooMany.slice(0, 20) })).status, 200);

  // Optional fields may be null or missing.
  const minimal = await post({ positions: [{ t: now, lat: 45.3, lon: 6.5, alt: null }] });
  assert.equal(minimal.status, 200);

  // Body larger than 64 KB is rejected.
  const big = await post(undefined, JSON.stringify({ positions: [pos(now)], pad: 'x'.repeat(70 * 1024) }));
  assert.equal(big.status, 413);
});

test('oversized chunked body without content-length is rejected', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const status = await new Promise((resolve, reject) => {
    const req = http.request(`${ctx.base}/api/groups`, { method: 'POST', headers: { 'content-type': 'application/json' } }, (res) => {
      res.resume();
      resolve(res.statusCode);
    });
    req.on('error', reject);
    req.write('{"name":"');
    req.write('x'.repeat(40 * 1024));
    req.write('x'.repeat(40 * 1024));
    req.end('"}');
  });
  assert.equal(status, 413);
});

test('trail keeps only the last 15 minutes and is capped', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const { created, code, token } = await createAndJoin(ctx);
  const url = `/api/groups/${code}/members/${created.memberId}/positions`;
  for (let i = 0; i < 100; i++) {
    ctx.clock.now += 20_000;
    const r = await ctx.call('POST', url, { token, secret: created.memberSecret, body: { positions: [pos(ctx.clock.now)] } });
    assert.equal(r.status, 200);
  }
  const list = await ctx.call('GET', `/api/groups/${code}/members?trail=1`, { token });
  const trail = list.json.members[0].trail;
  assert.ok(trail.length <= 60);
  assert.ok(trail.length >= 40);
  assert.ok(trail.every((p) => ctx.clock.now - p.t <= 15 * MIN));
  assert.equal(trail[trail.length - 1].t, ctx.clock.now);
});

test('rename and leave', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const { created, joined, code, token } = await createAndJoin(ctx);
  const r = await ctx.call('PATCH', `/api/groups/${code}/members/${joined.memberId}`, {
    token, secret: joined.memberSecret, body: { name: 'Samantha' },
  });
  assert.equal(r.status, 200);
  let list = await ctx.call('GET', `/api/groups/${code}/members`, { token });
  assert.equal(list.json.members[1].name, 'Samantha');

  const left = await ctx.call('DELETE', `/api/groups/${code}/members/${joined.memberId}`, {
    token, secret: joined.memberSecret,
  });
  assert.equal(left.status, 200);
  list = await ctx.call('GET', `/api/groups/${code}/members`, { token });
  assert.deepEqual(list.json.members.map((m) => m.id), [created.memberId]);
});

test('create and join are rate limited per X-Real-IP', async (t) => {
  const ctx = await startApp({ rateCreate: [2, HOUR], rateJoin: [3, 10 * MIN] });
  t.after(() => ctx.app.stop());
  const a = '198.51.100.1';
  const b = '198.51.100.2';
  const first = await ctx.call('POST', '/api/groups', { body: { name: 'A' }, ip: a });
  assert.equal(first.status, 201);
  assert.equal((await ctx.call('POST', '/api/groups', { body: { name: 'A' }, ip: a })).status, 201);
  const limited = await ctx.call('POST', '/api/groups', { body: { name: 'A' }, ip: a });
  assert.equal(limited.status, 429);
  assert.equal(limited.json.error, 'rate_limited');
  // A different client address has its own budget.
  assert.equal((await ctx.call('POST', '/api/groups', { body: { name: 'B' }, ip: b })).status, 201);

  for (let i = 0; i < 3; i++) {
    assert.equal((await ctx.call('POST', '/api/groups/join', { body: { code: first.json.code, name: `J${i}` }, ip: a })).status, 200);
  }
  assert.equal((await ctx.call('POST', '/api/groups/join', { body: { code: first.json.code, name: 'J4' }, ip: a })).status, 429);
  // Windows expire.
  ctx.clock.now += 11 * MIN;
  assert.equal((await ctx.call('POST', '/api/groups/join', { body: { code: first.json.code, name: 'J5' }, ip: a })).status, 200);
  ctx.clock.now += HOUR;
  assert.equal((await ctx.call('POST', '/api/groups', { body: { name: 'A' }, ip: a })).status, 201);
});

test('X-Real-IP is ignored when trustProxy is off', async (t) => {
  const ctx = await startApp({ trustProxy: false, rateCreate: [1, HOUR] });
  t.after(() => ctx.app.stop());
  assert.equal((await ctx.call('POST', '/api/groups', { body: {}, ip: '1.1.1.1' })).status, 201);
  assert.equal((await ctx.call('POST', '/api/groups', { body: {}, ip: '2.2.2.2' })).status, 429);
});

test('purge: positions after 2 h, members after 3 days, groups after 14 days', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const { created, joined, code, token } = await createAndJoin(ctx);
  const post = (m) => ctx.call('POST', `/api/groups/${code}/members/${m.memberId}/positions`, {
    token, secret: m.memberSecret, body: { positions: [pos(ctx.clock.now)] },
  });
  assert.equal((await post(created)).status, 200);
  assert.equal((await post(joined)).status, 200);

  // 1 h 59 min later: still there.
  ctx.clock.now += 2 * HOUR - MIN;
  ctx.app.purge();
  let list = await ctx.call('GET', `/api/groups/${code}/members?trail=1`, { token });
  assert.ok(list.json.members[0].position);
  assert.deepEqual(list.json.members[0].trail, []); // trail is only 15 min

  // Past 2 h: position dropped, member kept with its name and last-seen.
  ctx.clock.now += 2 * MIN;
  const removed = ctx.app.purge();
  assert.equal(removed.positions, 2);
  list = await ctx.call('GET', `/api/groups/${code}/members`, { token });
  assert.equal(list.json.members.length, 2);
  assert.equal(list.json.members[0].position, null);
  assert.equal(list.json.members[0].name, 'Max');
  assert.ok(list.json.members[0].lastSeen);

  // Max keeps posting; Sam goes quiet for 3 days and is removed.
  ctx.clock.now += 2 * DAY;
  assert.equal((await post(created)).status, 200);
  ctx.clock.now += DAY + HOUR;
  assert.equal(ctx.app.purge().members, 1);
  list = await ctx.call('GET', `/api/groups/${code}/members`, { token });
  assert.deepEqual(list.json.members.map((m) => m.name), ['Max']);
  // Sam's credentials are now dead and the client is told to re-join.
  const dead = await post(joined);
  assert.equal(dead.status, 403);
  assert.equal(dead.json.error, 'member_gone');

  // Group idle (no writes; reads do not count) for 14 days: gone.
  for (let i = 0; i < 12; i++) {
    ctx.clock.now += DAY;
    ctx.app.purge();
    await ctx.call('GET', `/api/groups/${code}/members`, { token });
  }
  assert.equal(ctx.app.store.groups.size, 1);
  ctx.clock.now += DAY;
  assert.equal(ctx.app.purge().groups, 1);
  assert.equal(ctx.app.store.groups.size, 0);
  assert.equal((await ctx.call('GET', `/api/groups/${code}/members`, { token })).status, 403);
  assert.equal((await ctx.call('POST', '/api/groups/join', { body: { code, name: 'Late' } })).status, 404);
});

test('snapshot is atomic JSON and survives a restart', async (t) => {
  const dataDir = tmpDir();
  const ctx = await startApp({ dataDir });
  const { created, joined, code, token } = await createAndJoin(ctx);
  const url = `/api/groups/${code}/members/${created.memberId}/positions`;
  await ctx.call('POST', url, { token, secret: created.memberSecret, body: { positions: [pos(ctx.clock.now, { state: 'lift' })] } });
  assert.equal(ctx.app.snapshot(), true);
  assert.equal(ctx.app.snapshot(), false); // nothing changed since
  const files = fs.readdirSync(dataDir);
  assert.deepEqual(files, ['state.json']); // no temp files left behind
  const saved = JSON.parse(fs.readFileSync(path.join(dataDir, 'state.json'), 'utf8'));
  assert.equal(saved.groups.length, 1);
  // Member secrets are stored only as hashes.
  assert.equal(JSON.stringify(saved).includes(created.memberSecret), false);
  assert.equal(JSON.stringify(saved).includes(joined.memberSecret), false);
  await ctx.app.stop();

  const ctx2 = await startApp({ dataDir });
  t.after(() => ctx2.app.stop());
  const list = await ctx2.call('GET', `/api/groups/${code}/members`, { token });
  assert.equal(list.status, 200);
  assert.equal(list.json.members.length, 2);
  assert.equal(list.json.members[0].state, 'lift');
  assert.ok(list.json.members[0].position);
  // Old credentials still work after the restart, including joining.
  const again = await ctx2.call('POST', url, {
    token, secret: created.memberSecret, body: { positions: [pos(ctx2.clock.now)] },
  });
  assert.equal(again.status, 200);
  const j = await ctx2.call('POST', '/api/groups/join', { body: { code, name: 'New' } });
  assert.equal(j.status, 200);
  assert.equal(j.json.groupToken, token);
});

test('stop() writes a final snapshot; corrupt state file does not crash startup', async (t) => {
  const dataDir = tmpDir();
  const ctx = await startApp({ dataDir });
  await createAndJoin(ctx);
  await ctx.app.stop();
  assert.ok(fs.existsSync(path.join(dataDir, 'state.json')));

  fs.writeFileSync(path.join(dataDir, 'state.json'), '{"groups": [tru');
  const ctx2 = await startApp({ dataDir });
  t.after(() => ctx2.app.stop());
  assert.equal(ctx2.app.store.groups.size, 0);
  assert.equal((await ctx2.call('GET', '/health')).status, 200);
  assert.ok(fs.readdirSync(dataDir).some((f) => f.startsWith('state.json.corrupt-')));
});
