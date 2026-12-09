'use strict';
// Trails since, day stats, meet-up point, quick status and the invite page.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const { buildInvitePage, cleanStats, FEATURES } = require('../server.js');
const { MIN, HOUR, DAY, tmpDir, startApp, pos, createAndJoin } = require('./helpers.js');

const stats = (extra = {}) => ({ day: 20270115, runs: 7, vertical: 4210, distance: 23850, topSpeed: 21.37, ...extra });

test('member lists say what the server can do', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  const list = await g.members();
  assert.deepEqual(list.json.features, ['trail', 'stats', 'meetup', 'status', 'invite', 'groupname', 'statsalone', 'liftspeeds', 'pistes']);
  assert.deepEqual(list.json.features, FEATURES);
  assert.equal(list.json.meetup, null);
  assert.equal(list.json.members[0].stats, null);
  assert.equal(list.json.members[0].status, null);
});

test('trailSince returns only the trail points that arrived since the previous answer', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  const t0 = ctx.clock.now;
  const post = (times) => g.as(g.created, 'POST', '/positions', { positions: times.map((x) => pos(x)) });
  const poll = async (query) => {
    const json = (await g.members(query)).json;
    return { serverTime: json.serverTime, trail: json.members.find((m) => m.id === g.created.memberId).trail };
  };

  await post([t0 - 2 * MIN, t0 - MIN]);
  ctx.clock.now = t0 + 10_000;
  const first = await poll('?trail=1');
  assert.deepEqual(first.trail.map((p) => p.t), [t0 - 2 * MIN, t0 - MIN]);
  // Trail points look exactly as they always did.
  assert.deepEqual(first.trail[0], { t: t0 - 2 * MIN, lat: 45.325, lon: 6.54, state: 'skiing' });

  // Nothing new since: nothing sent.
  ctx.clock.now = t0 + 20_000;
  assert.deepEqual((await poll(`?trail=1&trailSince=${first.serverTime}`)).trail, []);

  // A phone coming out of a dead zone uploads a backlog: the fixes are older than our
  // last poll, but they are new to us and must not be missed.
  await post([t0 - 30_000, t0 + 5_000, t0 + 19_000]);
  ctx.clock.now = t0 + 30_000;
  const second = await poll(`?trail=1&trailSince=${first.serverTime}`);
  assert.deepEqual(second.trail.map((p) => p.t), [t0 - 30_000, t0 + 5_000, t0 + 19_000]);
  // A point that arrives in the very millisecond of an answer is sent again rather than lost.
  await post([t0 + 29_000]);
  assert.deepEqual((await poll(`?trail=1&trailSince=${ctx.clock.now}`)).trail.map((p) => p.t), [t0 + 29_000]);
  // The whole trail is still time-ordered.
  assert.deepEqual((await poll('?trail=1')).trail.map((p) => p.t),
    [t0 - 2 * MIN, t0 - MIN, t0 - 30_000, t0 + 5_000, t0 + 19_000, t0 + 29_000]);

  // Nonsense values mean "everything"; without trail=1 there is still no trail.
  assert.equal((await poll('?trail=1&trailSince=abc')).trail.length, 6);
  assert.equal((await poll('?trail=1&trailSince=-5')).trail.length, 6);
  assert.equal((await poll(`?trailSince=${t0}`)).trail, undefined);
  // A member without a trail gets an empty list, not a missing field.
  const sam = (await g.members(`?trail=1&trailSince=${t0}`)).json.members.find((m) => m.id === g.joined.memberId);
  assert.deepEqual(sam.trail, []);
});

test('day stats ride along with position posts and come back in the member list', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  const now = ctx.clock.now;

  const r = await g.as(g.created, 'POST', '/positions', { positions: [pos(now)], stats: stats({ topSpeed: 21.37159 }) });
  assert.equal(r.status, 200);
  const mine = (res) => res.json.members.find((m) => m.id === g.created.memberId);
  assert.deepEqual(mine(r).stats, { day: 20270115, runs: 7, vertical: 4210, distance: 23850, topSpeed: 21.37, at: now });
  assert.equal(r.json.members.find((m) => m.id === g.joined.memberId).stats, null);

  // A post without stats (an older app, or nothing new) keeps what was stored.
  ctx.clock.now += 20_000;
  const hb = await g.as(g.created, 'POST', '/positions', { position: pos(ctx.clock.now) });
  assert.equal(mine(hb).stats.runs, 7);
  assert.equal(mine(hb).stats.at, now);
  assert.equal(mine(await g.as(g.created, 'POST', '/positions', { position: pos(ctx.clock.now), stats: null })).stats.runs, 7);

  // The latest summary replaces the previous one, whichever day it is for.
  ctx.clock.now += 20_000;
  const next = await g.as(g.created, 'POST', '/positions', {
    positions: [pos(ctx.clock.now)], stats: { day: 20270116, runs: 1, vertical: 512.4, distance: 2100.6 },
  });
  assert.deepEqual(mine(next).stats, {
    day: 20270116, runs: 1, vertical: 512, distance: 2101, topSpeed: null, at: ctx.clock.now,
  });
  assert.deepEqual(mine(await g.members()).stats, mine(next).stats);
});

test('day stats validation: a bad summary rejects the post and changes nothing', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  const now = ctx.clock.now;
  await g.as(g.created, 'POST', '/positions', { positions: [pos(now - 60_000, { state: 'lift' })], stats: stats() });

  const bad = [
    'seven', [], 7,
    {}, { runs: 3 },
    stats({ day: '20270115' }), stats({ day: 2027011 }), stats({ day: 20271301 }), stats({ day: 20270230 }),
    stats({ day: 20270100 }), stats({ day: 19991231 }), stats({ day: 20270115.5 }),
    stats({ runs: -1 }), stats({ runs: 1000 }), stats({ runs: '7' }),
    stats({ vertical: -1 }), stats({ vertical: 200001 }),
    stats({ distance: -0.1 }), stats({ distance: 2000001 }),
    stats({ topSpeed: -1 }), stats({ topSpeed: 201 }), stats({ topSpeed: true }),
  ];
  for (const s of bad) {
    const r = await g.as(g.created, 'POST', '/positions', { positions: [pos(now, { state: 'idle' })], stats: s });
    assert.equal(r.status, 400, `accepted ${JSON.stringify(s)}`);
    assert.equal(r.json.error, 'bad_stats');
  }
  // Neither the position nor the state nor the stats moved.
  const me = (await g.members()).json.members.find((m) => m.id === g.created.memberId);
  assert.equal(me.position.t, now - 60_000);
  assert.equal(me.state, 'lift');
  assert.equal(me.stats.runs, 7);

  // Leap days are real days; zeros and nulls are fine.
  assert.equal(cleanStats({ day: 20280229 }, 5).day, 20280229);
  assert.throws(() => cleanStats({ day: 20270229 }, 5), { code: 'bad_stats' });
  assert.deepEqual(cleanStats({ day: 20270115, runs: 0, vertical: 0, distance: null }, 5), {
    day: 20270115, runs: 0, vertical: 0, distance: null, topSpeed: null, at: 5,
  });
  // A bad position still wins over good stats.
  const r = await g.as(g.created, 'POST', '/positions', { positions: [{ t: now, lat: 95, lon: 0 }], stats: stats() });
  assert.equal(r.json.error, 'bad_position');
});

test('day stats outlive the position into the evening, then go; and when the member leaves', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  for (const m of [g.created, g.joined]) {
    await g.as(m, 'POST', '/positions', { positions: [pos(ctx.clock.now)], stats: stats() });
  }
  // Three hours after the last lift: the position is gone, the day's numbers are not.
  ctx.clock.now += 3 * HOUR;
  ctx.app.purge();
  const evening = (await g.members()).json.members;
  assert.deepEqual(evening.map((m) => [m.position, m.stats && m.stats.runs]), [[null, 7], [null, 7]]);

  ctx.clock.now += 33 * HOUR + MIN;
  // Even before the purge timer runs, an expired summary is not handed out.
  assert.equal((await g.members()).json.members[0].stats, null);
  ctx.app.purge();
  const list = await g.members();
  assert.deepEqual(list.json.members.map((m) => [m.position, m.stats]), [[null, null], [null, null]]);
  assert.equal(ctx.app.store.serialise().includes('20270115'), false);

  await g.as(g.joined, 'POST', '/positions', { positions: [pos(ctx.clock.now)], stats: stats() });
  assert.equal((await g.as(g.joined, 'DELETE', '')).status, 200);
  assert.equal(ctx.app.store.serialise().includes('20270115'), false);
});

test('meet-up point: any member sets it, everyone sees it, any member clears it', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  const now = ctx.clock.now;

  const set = await g.as(g.joined, 'PUT', '/meetup', {
    lat: 45.29361234567, lon: 6.51061234567, label: '  Masse 1 \n top ', time: now + 30 * MIN + 0.4,
  });
  assert.equal(set.status, 200);
  const expected = {
    lat: 45.293612, lon: 6.510612, label: 'Masse 1 top', time: now + 30 * MIN,
    by: g.joined.memberId, byName: 'Sam', at: now, expiresAt: now + 3 * HOUR,
  };
  // The reply is a member list, so the screen is up to date without another request.
  assert.equal(set.json.ok, true);
  assert.deepEqual(set.json.meetup, expected);
  assert.equal(set.json.members.length, 2);
  assert.deepEqual((await g.members()).json.meetup, expected);
  // It also rides on the reply to a position post.
  const posted = await g.as(g.created, 'POST', '/positions', { positions: [pos(now)] });
  assert.deepEqual(posted.json.meetup, expected);

  // Setting again replaces it (one per group). Label and time are optional.
  ctx.clock.now += MIN;
  const second = await g.as(g.created, 'POST', '/meetup', { lat: 45.3, lon: 6.5 });
  assert.deepEqual(second.json.meetup, {
    lat: 45.3, lon: 6.5, label: null, time: null, by: g.created.memberId, byName: 'Max',
    at: now + MIN, expiresAt: now + MIN + 3 * HOUR,
  });
  for (const blank of ['', '   ', null]) {
    assert.equal((await g.as(g.created, 'PUT', '/meetup', { lat: 45.3, lon: 6.5, label: blank })).json.meetup.label, null);
  }
  const long = await g.as(g.created, 'PUT', '/meetup', { lat: 45.3, lon: 6.5, label: 'x'.repeat(100) });
  assert.equal(long.json.meetup.label.length, 40);

  // The name shown follows a rename, and survives the setter leaving.
  await g.as(g.created, 'PATCH', '', { name: 'Maximilian' });
  assert.equal((await g.members()).json.meetup.byName, 'Maximilian');
  await g.as(g.created, 'DELETE', '');
  const orphan = (await g.members()).json.meetup;
  assert.equal(orphan.byName, 'Max');
  assert.equal(orphan.by, g.created.memberId);

  // Someone else clears it. Clearing twice is fine.
  const cleared = await g.as(g.joined, 'DELETE', '/meetup');
  assert.equal(cleared.status, 200);
  assert.equal(cleared.json.meetup, null);
  assert.equal((await g.as(g.joined, 'DELETE', '/meetup')).status, 200);
  assert.equal((await g.members()).json.meetup, null);
});

test('meet-up point expires by itself: 3 h after setting, or 1 h after its time', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  const start = ctx.clock.now;

  await g.as(g.created, 'PUT', '/meetup', { lat: 45.3, lon: 6.5, label: 'Lunch' });
  ctx.clock.now = start + 3 * HOUR - 1;
  assert.equal((await g.members()).json.meetup.label, 'Lunch');
  ctx.clock.now = start + 3 * HOUR;
  // Gone from the answers at once, and from memory at the next purge.
  assert.equal((await g.members()).json.meetup, null);
  assert.ok(ctx.app.store.groups.values().next().value.meetup);
  ctx.app.purge();
  assert.equal(ctx.app.store.groups.values().next().value.meetup, null);

  // With a time further ahead it stays until an hour after that time.
  const t0 = ctx.clock.now;
  const later = await g.as(g.created, 'PUT', '/meetup', { lat: 45.3, lon: 6.5, time: t0 + 5 * HOUR });
  assert.equal(later.json.meetup.expiresAt, t0 + 6 * HOUR);
  ctx.clock.now = t0 + 6 * HOUR - 1;
  ctx.app.purge();
  assert.ok((await g.members()).json.meetup);
  ctx.clock.now = t0 + 6 * HOUR;
  assert.equal((await g.members()).json.meetup, null);
  // A time that is nearly now does not shorten the 3 hours.
  const soon = await g.as(g.created, 'PUT', '/meetup', { lat: 45.3, lon: 6.5, time: ctx.clock.now + 10 * MIN });
  assert.equal(soon.json.meetup.expiresAt, ctx.clock.now + 3 * HOUR);
});

test('meet-up point validation, auth and per-member rate limit', async (t) => {
  const ctx = await startApp({ rateMeetup: [4, 10 * MIN] });
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  const now = ctx.clock.now;
  const url = `/api/groups/${g.code}/members/${g.created.memberId}/meetup`;

  // Auth comes first, exactly as for positions.
  assert.equal((await ctx.call('PUT', url, { body: { lat: 45, lon: 6 } })).status, 401);
  assert.equal((await ctx.call('PUT', url, { token: 'wrong', secret: g.created.memberSecret, body: { lat: 45, lon: 6 } })).status, 403);
  assert.equal((await ctx.call('PUT', url, { token: g.token, body: { lat: 45, lon: 6 } })).status, 401);
  const forged = await ctx.call('PUT', url, { token: g.token, secret: g.joined.memberSecret, body: { lat: 45, lon: 6 } });
  assert.equal(forged.status, 403);
  assert.equal((await ctx.call('DELETE', url, { token: g.token })).status, 401);
  assert.equal((await ctx.call('GET', url, { token: g.token, secret: g.created.memberSecret })).status, 405);
  assert.equal((await ctx.call('PATCH', url, { token: g.token, secret: g.created.memberSecret, body: {} })).status, 405);
  assert.equal((await g.members()).json.meetup, null);

  const bad = [
    {}, { lat: 45 }, { lat: '45', lon: 6 }, { lat: 91, lon: 6 }, { lat: 45, lon: 181 }, { lat: NaN, lon: 6 },
    { lat: 45, lon: 6, label: 42 }, { lat: 45, lon: 6, label: ['Masse'] },
    { lat: 45, lon: 6, time: 'noon' }, { lat: 45, lon: 6, time: now - 16 * MIN }, { lat: 45, lon: 6, time: now + 12 * HOUR + 1 },
  ];
  // Sam has his own budget, so use him for the bad ones.
  const ctx2 = await startApp();
  t.after(() => ctx2.app.stop());
  const g2 = await createAndJoin(ctx2);
  for (const body of bad) {
    const r = await g2.as(g2.joined, 'PUT', '/meetup', body);
    assert.equal(r.status, 400, `accepted ${JSON.stringify(body)}`);
    assert.equal(r.json.error, 'bad_meetup');
  }
  assert.equal((await g2.members()).json.meetup, null);
  // Slack for a phone clock that runs a little slow; the far limit is inclusive.
  assert.equal((await g2.as(g2.joined, 'PUT', '/meetup', { lat: 45, lon: 6, time: ctx2.clock.now - 10 * MIN })).status, 200);
  assert.equal((await g2.as(g2.joined, 'PUT', '/meetup', { lat: 45, lon: 6, time: ctx2.clock.now + 12 * HOUR })).status, 200);

  // Rate limit: per member, not per address. Failed auth above did not count.
  for (let i = 0; i < 4; i++) {
    assert.equal((await g.as(g.created, i % 2 ? 'DELETE' : 'PUT', '/meetup', { lat: 45, lon: 6 })).status, 200);
  }
  const limited = await g.as(g.created, 'PUT', '/meetup', { lat: 45, lon: 6, label: 'too many' });
  assert.equal(limited.status, 429);
  assert.equal(limited.json.error, 'rate_limited');
  assert.equal((await g.as(g.joined, 'PUT', '/meetup', { lat: 45, lon: 6, label: 'Sam can' })).status, 200);
  ctx.clock.now += 10 * MIN;
  assert.equal((await g.as(g.created, 'PUT', '/meetup', { lat: 45, lon: 6 })).status, 200);

  // The usual body rules apply.
  const huge = await g.as(g.joined, 'PUT', '/meetup', { lat: 45, lon: 6, label: 'x'.repeat(70 * 1024) });
  assert.equal(huge.status, 413);
  const notJson = await ctx.call('PUT', `/api/groups/${g.code}/members/${g.joined.memberId}/meetup`, {
    token: g.token, secret: g.joined.memberSecret, raw: '{"lat":',
  });
  assert.equal(notJson.json.error, 'bad_json');
});

test('quick status: set, expiry, clear, validation and rate limit', async (t) => {
  const ctx = await startApp({ rateStatus: [7, 10 * MIN] });
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  const now = ctx.clock.now;
  const sam = (res) => res.json.members.find((m) => m.id === g.joined.memberId);

  await g.as(g.joined, 'POST', '/positions', { positions: [pos(now - 5 * MIN)] });
  ctx.clock.now += MIN;
  const set = await g.as(g.joined, 'PUT', '/status', { text: ' Lunch at \t Chalet 2000 ' });
  assert.equal(set.status, 200);
  assert.deepEqual(sam(set).status, { text: 'Lunch at Chalet 2000', at: now + MIN, expiresAt: now + 31 * MIN });
  // It says nothing about where the member is: last-seen and position are untouched.
  assert.equal(sam(set).lastSeen, now);
  assert.equal(sam(set).position.t, now - 5 * MIN);
  assert.equal(set.json.members.find((m) => m.id === g.created.memberId).status, null);

  ctx.clock.now = now + 31 * MIN - 1;
  assert.equal(sam(await g.members()).status.text, 'Lunch at Chalet 2000');
  ctx.clock.now = now + 31 * MIN;
  assert.equal(sam(await g.members()).status, null);
  ctx.app.purge();
  assert.equal(ctx.app.store.serialise().includes('Chalet 2000'), false);

  // A custom lifetime, a replacement and a clear.
  const custom = await g.as(g.joined, 'POST', '/status', { text: 'Heading down', ttlMin: 5 });
  assert.equal(sam(custom).status.expiresAt, ctx.clock.now + 5 * MIN);
  assert.equal(sam(await g.as(g.joined, 'PUT', '/status', { text: 'x'.repeat(200), ttlMin: 240 })).status.text.length, 60);
  const cleared = await g.as(g.joined, 'DELETE', '/status');
  assert.equal(cleared.status, 200);
  assert.equal(sam(cleared).status, null);

  for (const body of [{}, { text: '' }, { text: '  \n ' }, { text: 7 }, { text: 'ok', ttlMin: 0 }, { text: 'ok', ttlMin: 241 }, { text: 'ok', ttlMin: '5' }]) {
    const r = await g.as(g.created, 'PUT', '/status', body);
    assert.equal(r.status, 400, `accepted ${JSON.stringify(body)}`);
    assert.equal(r.json.error, 'bad_status');
  }
  assert.equal((await g.as(g.created, 'PUT', '/status', { text: 'one too many' })).status, 429);

  // Only the member itself, with its secret.
  const url = `/api/groups/${g.code}/members/${g.joined.memberId}/status`;
  assert.equal((await ctx.call('PUT', url, { token: g.token, body: { text: 'hi' } })).status, 401);
  assert.equal((await ctx.call('PUT', url, { token: g.token, secret: g.created.memberSecret, body: { text: 'hi' } })).status, 403);
  assert.equal((await ctx.call('GET', url, { token: g.token, secret: g.joined.memberSecret })).status, 405);
});

test('meet-up, stats and status survive a restart; expired ones are dropped on load', async (t) => {
  const dataDir = tmpDir();
  const ctx = await startApp({ dataDir });
  const g = await createAndJoin(ctx);
  await g.as(g.created, 'POST', '/positions', { positions: [pos(ctx.clock.now)], stats: stats() });
  await g.as(g.created, 'PUT', '/meetup', { lat: 45.3, lon: 6.5, label: 'Masse 1' });
  await g.as(g.joined, 'PUT', '/status', { text: 'Coffee' });
  const before = (await g.members()).json;
  await ctx.app.stop();

  const ctx2 = await startApp({ dataDir, clock: ctx.clock });
  const after = (await ctx2.call('GET', `/api/groups/${g.code}/members`, { token: g.token })).json;
  assert.deepEqual(after, before);
  assert.equal(after.meetup.label, 'Masse 1');
  assert.equal(after.members[0].stats.vertical, 4210);
  assert.equal(after.members[1].status.text, 'Coffee');
  await ctx2.app.stop();

  // A day and a half later everything short-lived is gone as soon as the server starts.
  const ctx3 = await startApp({ dataDir, clock: { now: ctx.clock.now + 37 * HOUR } });
  t.after(() => ctx3.app.stop());
  const late = (await ctx3.call('GET', `/api/groups/${g.code}/members`, { token: g.token })).json;
  assert.equal(late.meetup, null);
  assert.deepEqual(late.members.map((m) => [m.stats, m.status, m.position]), [[null, null, null], [null, null, null]]);
  const group = ctx3.app.store.groups.values().next().value;
  assert.equal(group.meetup, null);
});

test('a damaged snapshot entry for the new fields is ignored, not fatal', async (t) => {
  const dataDir = tmpDir();
  const ctx = await startApp({ dataDir });
  const g = await createAndJoin(ctx);
  await ctx.app.stop();
  const file = path.join(dataDir, 'state.json');
  const state = JSON.parse(fs.readFileSync(file, 'utf8'));
  state.groups[0].meetup = { lat: 'north', lon: 6.5, expiresAt: ctx.clock.now + HOUR };
  state.groups[0].members[0].stats = { day: 'today', runs: 3 };
  state.groups[0].members[0].status = { text: 42, expiresAt: 'never' };
  state.groups[0].members[1].stats = 'lots';
  state.groups[0].members[1].status = [];
  fs.writeFileSync(file, JSON.stringify(state));

  const ctx2 = await startApp({ dataDir, clock: ctx.clock });
  t.after(() => ctx2.app.stop());
  const list = await ctx2.call('GET', `/api/groups/${g.code}/members`, { token: g.token });
  assert.equal(list.status, 200);
  assert.equal(list.json.meetup, null);
  assert.deepEqual(list.json.members.map((m) => [m.name, m.stats, m.status]), [['Max', null, null], ['Sam', null, null]]);
});

test('group name: any member renames it, everyone sees it, a restart keeps it', async (t) => {
  const dataDir = tmpDir();
  const ctx = await startApp({ dataDir });
  const g = await createAndJoin(ctx);
  assert.equal((await g.members()).json.group.name, 'Menuires crew');
  ctx.clock.now += MIN;

  // Sam joined rather than created it, and may rename it all the same.
  const r = await g.as(g.joined, 'PUT', '/groupname', { groupName: '  Val \t Thorens\n 2027 ' });
  assert.equal(r.status, 200);
  assert.equal(r.json.ok, true);
  assert.equal(r.json.groupName, 'Val Thorens 2027');
  // The answer is a member list like every other write.
  assert.deepEqual(r.json.group, { code: g.code, name: 'Val Thorens 2027' });
  assert.equal(r.json.members.length, 2);
  // Nobody else has to do anything: the next poll and the next post carry it.
  assert.equal((await g.members()).json.group.name, 'Val Thorens 2027');
  const post = await g.as(g.created, 'POST', '/positions', { positions: [pos(ctx.clock.now)] });
  assert.equal(post.json.group.name, 'Val Thorens 2027');
  // PATCH works too; and someone joining now is told the new name.
  assert.equal((await g.as(g.created, 'PATCH', '/groupname', { groupName: 'Les Menuires' })).json.groupName, 'Les Menuires');
  const third = await ctx.call('POST', '/api/groups/join', { body: { code: g.code, name: 'Jo' } });
  assert.equal(third.json.groupName, 'Les Menuires');
  // Renaming the group is not renaming oneself, and says nothing about where one is.
  const list = (await g.members()).json;
  assert.deepEqual(list.members.map((m) => m.name), ['Max', 'Sam', 'Jo']);
  assert.equal(list.members[1].lastSeen, ctx.clock.now - MIN);
  assert.equal(ctx.app.store.groups.get(g.code.replace('-', '')).lastActive, ctx.clock.now);
  await ctx.app.stop();

  const ctx2 = await startApp({ dataDir, clock: ctx.clock });
  t.after(() => ctx2.app.stop());
  const after = await ctx2.call('GET', `/api/groups/${g.code}/members`, { token: g.token });
  assert.equal(after.json.group.name, 'Les Menuires');
  const onDisk = JSON.parse(fs.readFileSync(path.join(dataDir, 'state.json'), 'utf8'));
  assert.equal(onDisk.version, 1);
  assert.equal(onDisk.groups[0].name, 'Les Menuires');
});

test('group name: validation, auth and per-member rate limit', async (t) => {
  const ctx = await startApp({ rateGroupName: [10, 10 * MIN] });
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);

  // Same rules as at creation: cleaned, cut at 40 characters, never empty.
  const long = await g.as(g.created, 'PUT', '/groupname', { groupName: 'x'.repeat(100) });
  assert.equal(long.json.groupName.length, 40);
  for (const body of [{}, { groupName: '' }, { groupName: ' \n\t ' }, { groupName: 7 }, { groupName: null }, { name: 'Crew' }]) {
    const r = await g.as(g.created, 'PUT', '/groupname', body);
    assert.equal(r.status, 400, `accepted ${JSON.stringify(body)}`);
    assert.equal(r.json.error, 'bad_group_name');
  }
  assert.equal((await g.members()).json.group.name, 'x'.repeat(40));

  // Only a member, with its own secret and the group token.
  const url = `/api/groups/${g.code}/members/${g.joined.memberId}/groupname`;
  const body = { groupName: 'Hijacked' };
  assert.equal((await ctx.call('PUT', url, { token: g.token, body })).status, 401);
  assert.equal((await ctx.call('PUT', url, { token: g.token, secret: g.created.memberSecret, body })).status, 403);
  assert.equal((await ctx.call('PUT', url, { token: 'wrong', secret: g.joined.memberSecret, body })).status, 403);
  assert.equal((await ctx.call('PUT', url, { secret: g.joined.memberSecret, body })).status, 401);
  const gone = await ctx.call('PUT', `/api/groups/${g.code}/members/000000000000/groupname`, { token: g.token, secret: 'x', body });
  assert.deepEqual([gone.status, gone.json.error], [403, 'member_gone']);
  assert.equal((await ctx.call('GET', url, { token: g.token, secret: g.joined.memberSecret })).status, 405);
  assert.equal((await ctx.call('POST', url, { token: g.token, secret: g.joined.memberSecret, body })).status, 405);
  assert.equal((await g.members()).json.group.name, 'x'.repeat(40));

  // Per member (the refused ones above count too): one busy phone does not lock the others out.
  for (let i = 0; i < 3; i++) assert.equal((await g.as(g.created, 'PUT', '/groupname', { groupName: `Crew ${i}` })).status, 200);
  const limited = await g.as(g.created, 'PUT', '/groupname', { groupName: 'One too many' });
  assert.deepEqual([limited.status, limited.json.error], [429, 'rate_limited']);
  assert.equal((await g.as(g.joined, 'PUT', '/groupname', { groupName: 'Crew' })).status, 200);
  assert.equal((await g.members()).json.group.name, 'Crew');
});

function sha256Base64(s) {
  return crypto.createHash('sha256').update(s, 'utf8').digest('base64');
}

test('invite page: shows the code, reveals nothing, creates nothing', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  ctx.app.snapshot();
  const membersBefore = (await g.members()).json;

  const r = await ctx.call('GET', `/j/${g.code}`);
  assert.equal(r.status, 200);
  assert.match(r.headers.get('content-type'), /^text\/html; charset=utf-8$/);
  assert.equal(r.json, null);
  const [a, b] = g.code.split('-');
  assert.ok(r.text.includes(`id="code" aria-labelledby="code-label">${a}<i>-</i>${b}</div>`));
  assert.ok(r.text.includes('Join with a code'));
  assert.ok(r.text.includes('id="copy"'));
  // Nothing about the group or its members is on the page.
  for (const secret of ['Menuires', 'Max', 'Sam', g.token, g.created.memberId, g.joined.memberId]) {
    assert.equal(r.text.includes(secret), false, `page leaks ${secret}`);
  }
  // A code nobody uses gets the very same page: the page is no oracle for codes.
  const other = await ctx.call('GET', '/j/0000-0000');
  assert.equal(other.status, 200);
  assert.equal(other.text.replaceAll('0000', 'X'), r.text.replaceAll(a, 'X').replaceAll(b, 'X'));

  // However the code is typed, the page shows it the canonical way.
  for (const typed of [g.code.toLowerCase(), g.code.replace('-', ''), `${a}%20${b}`, `${a}_${b}/`]) {
    const v = await ctx.call('GET', `/j/${typed}`);
    assert.equal(v.status, 200, typed);
    assert.ok(v.text.includes(`${a}<i>-</i>${b}`), typed);
  }
  assert.ok((await ctx.call('GET', '/j/o0il-1234')).text.includes('0011<i>-</i>1234'));

  // Visiting changed nothing: same members, nothing to save.
  assert.deepEqual((await g.members()).json, membersBefore);
  assert.equal(ctx.app.store.dirty, false);
  assert.equal(ctx.app.store.groups.size, 1);

  // HEAD works (link checkers), other methods do not.
  const head = await ctx.call('HEAD', `/j/${g.code}`);
  assert.equal(head.status, 200);
  assert.equal(head.text, '');
  assert.equal(Number(head.headers.get('content-length')), Buffer.byteLength(r.text));
  assert.equal((await ctx.call('POST', `/j/${g.code}`, { body: {} })).status, 405);
  assert.equal((await ctx.call('DELETE', `/j/${g.code}`)).status, 405);
  // Only /j/{code}: nothing else is served as a page.
  assert.equal((await ctx.call('GET', '/j')).status, 404);
  assert.equal((await ctx.call('GET', `/j/${g.code}/members`)).status, 404);
});

test('invite page: security headers, and a policy that matches the page', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const r = await ctx.call('GET', '/j/7KQ2-M4XD');
  const h = r.headers;
  assert.equal(h.get('cache-control'), 'no-store');
  assert.equal(h.get('x-content-type-options'), 'nosniff');
  assert.equal(h.get('x-frame-options'), 'DENY');
  assert.equal(h.get('referrer-policy'), 'no-referrer');
  assert.equal(h.get('x-robots-tag'), 'noindex, nofollow');
  assert.equal(h.get('cross-origin-opener-policy'), 'same-origin');
  assert.match(h.get('permissions-policy'), /geolocation=\(\)/);

  const csp = h.get('content-security-policy');
  for (const part of ["default-src 'none'", "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'", 'img-src data:']) {
    assert.ok(csp.includes(part), `policy lacks ${part}`);
  }
  assert.equal(/unsafe-inline|unsafe-eval|https?:|\*/.test(csp), false);
  // The only style and script on the page are the ones the policy allows by hash.
  const styles = [...r.text.matchAll(/<style>([\s\S]*?)<\/style>/g)].map((m) => m[1]);
  const scripts = [...r.text.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]);
  assert.equal(styles.length, 1);
  assert.equal(scripts.length, 1);
  assert.ok(csp.includes(`style-src 'sha256-${sha256Base64(styles[0])}'`));
  assert.ok(csp.includes(`script-src 'sha256-${sha256Base64(scripts[0])}'`));
  // Nothing the policy would block, and nothing fetched from anywhere else.
  assert.equal(/<script[^>]+src=|<link[^>]+stylesheet|\sstyle="|\son[a-z]+="|javascript:/i.test(r.text), false);
  assert.equal(/(?:src|href)="https?:/i.test(r.text), false);
  assert.ok(r.text.includes('<meta name="referrer" content="no-referrer">'));
  assert.ok(r.text.includes('<meta name="robots" content="noindex, nofollow">'));
  // The script does not contain the code (it reads it from the page), so one hash fits every invite.
  assert.equal(scripts[0].includes('7KQ2'), false);
  assert.equal((await ctx.call('GET', '/j/ABCD-EFGH')).headers.get('content-security-policy'), csp);

  // JSON answers are marked too.
  assert.equal((await ctx.call('GET', '/api/groups/ABCD-EFGH/members')).headers.get('x-content-type-options'), 'nosniff');
});

test('invite page: a malformed code gets a helpful 404 page and no reflection', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const attempts = ['nope', 'ABCD', 'ABCD-EFGH-JKMN', '%3Cscript%3Ealert(1)%3C%2Fscript%3E', '%E0%A4%A', '"><img src=x>', 'ABCD-EFG!'];
  for (const a of attempts) {
    const r = await ctx.call('GET', `/j/${a}`);
    assert.equal(r.status, 404, a);
    assert.match(r.headers.get('content-type'), /^text\/html/);
    assert.ok(r.text.includes('This invite link is incomplete'));
    assert.equal(/alert|<img|EFG!/.test(r.text), false);
    assert.equal(r.text.includes('id="copy"'), false);
    assert.ok(r.headers.get('content-security-policy'));
  }
});

test('invite page is rate limited per address', async (t) => {
  const ctx = await startApp({ rateInvite: [3, 10 * MIN] });
  t.after(() => ctx.app.stop());
  const ip = '203.0.113.9';
  for (let i = 0; i < 3; i++) assert.equal((await ctx.call('GET', '/j/7KQ2-M4XD', { ip })).status, 200);
  const limited = await ctx.call('GET', '/j/7KQ2-M4XD', { ip });
  assert.equal(limited.status, 429);
  assert.equal(limited.headers.get('retry-after'), '600');
  assert.match(limited.headers.get('content-type'), /^text\/html/);
  assert.equal(limited.text.includes('7KQ2'), false);
  // Malformed links count as well; another address is unaffected; the window ends.
  assert.equal((await ctx.call('GET', '/j/nope', { ip })).status, 429);
  assert.equal((await ctx.call('GET', '/j/7KQ2-M4XD', { ip: '203.0.113.10' })).status, 200);
  ctx.clock.now += 10 * MIN;
  assert.equal((await ctx.call('GET', '/j/7KQ2-M4XD', { ip })).status, 200);
  // The API is not affected by page views, and the overall limit covers the page too.
  const ctx2 = await startApp({ rateGeneral: [2, MIN] });
  t.after(() => ctx2.app.stop());
  await ctx2.call('GET', '/j/7KQ2-M4XD');
  await ctx2.call('GET', '/j/7KQ2-M4XD');
  assert.equal((await ctx2.call('GET', '/j/7KQ2-M4XD')).status, 429);
});

test('invite page: optional "Get the app" link, https only and escaped', () => {
  assert.equal(buildInvitePage().forCode('7KQ2-M4XD').includes('class="app"'), false);
  const withLink = buildInvitePage('https://example.com/get?a=1&b="2"').forCode('7KQ2-M4XD');
  assert.ok(withLink.includes('<a class="app" href="https://example.com/get?a=1&#38;b=%222%22" rel="noopener noreferrer">Get the app</a>'));
  for (const bad of ['http://example.com/app', 'javascript:alert(1)', 'not a url', 'data:text/html,x']) {
    assert.equal(buildInvitePage(bad).forCode('7KQ2-M4XD').includes('class="app"'), false, bad);
  }
});

test('short-lived data does not keep an idle group alive for ever', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  ctx.clock.now += 13 * DAY;
  // A meet-up is a write by a member, so it does count as activity...
  assert.equal((await g.as(g.created, 'PUT', '/meetup', { lat: 45, lon: 6 })).status, 200);
  ctx.clock.now += 2 * DAY;
  ctx.app.purge();
  assert.equal(ctx.app.store.groups.size, 1);
  // ...but looking at the invite page or the member list does not.
  for (let i = 0; i < 13; i++) {
    ctx.clock.now += DAY;
    await ctx.call('GET', `/j/${g.code}`);
    await g.members('?trail=1');
    ctx.app.purge();
  }
  assert.equal(ctx.app.store.groups.size, 0);
});

test('the day summary on its own: stored without a position, validated, for members only', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  const put = await g.as(g.created, 'PUT', '/stats', { stats: stats() });
  assert.equal(put.status, 200);
  const me = put.json.members.find((m) => m.id === g.created.memberId);
  assert.deepEqual([me.position, me.stats.runs], [null, 7]);
  assert.equal((await g.members()).json.members.find((m) => m.id === g.created.memberId).stats.runs, 7);
  assert.equal((await g.as(g.created, 'PUT', '/stats', {})).status, 400);
  assert.equal((await g.as(g.created, 'PUT', '/stats', { stats: { day: 'today' } })).status, 400);
  assert.equal((await g.as(g.created, 'GET', '/stats')).status, 405);
  assert.ok((await g.members()).json.features.includes('statsalone'));
});

test('lift speeds: rides are added per lift and read back as the median, by any group', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const a = await createAndJoin(ctx);
  const b = await createAndJoin(ctx);
  const add = (g, rides) => g.as(g.created, 'POST', '/liftspeeds', { rides });
  const read = (g, q = '') => ctx.call('GET', `/api/groups/${g.code}/liftspeeds${q}`, { token: g.token });

  assert.deepEqual((await read(a)).json.lifts, []);
  const first = await add(a, [{ id: 101, v: 4.9 }, { id: 101, v: 5.1 }, { id: 202, v: 2.44 }]);
  assert.equal(first.status, 200);
  assert.equal(first.json.accepted, 3);
  // Nonsense is left out, not an error: a speed no lift runs at, no id.
  assert.equal((await add(b, [{ id: 101, v: 5.6 }, { id: 101, v: 40 }, { id: 'x', v: 3 }, { v: 3 }, null])).json.accepted, 1);
  const all = await read(b);
  assert.deepEqual(all.json.lifts.sort((x, y) => x[0] - y[0]), [[101, 5.1, 3], [202, 2.44, 1]]);

  // Only what changed since.
  ctx.clock.now += 60_000;
  await add(a, [{ id: 202, v: 2.5 }]);
  assert.deepEqual((await read(a, `?since=${all.json.serverTime}`)).json.lifts, [[202, 2.47, 2]]);

  // No more than the newest 30 are kept for a lift.
  ctx.clock.now += 11 * MIN;
  await add(a, Array.from({ length: 40 }, () => ({ id: 303, v: 6 })));
  assert.equal((await read(a)).json.lifts.find((l) => l[0] === 303)[2], 30);

  assert.equal((await add(a, { id: 1, v: 3 })).status, 400);
  assert.equal((await ctx.call('GET', `/api/groups/${a.code}/liftspeeds`, { token: 'wrong' })).status, 403);
  assert.equal((await a.as(a.created, 'GET', '/liftspeeds')).status, 405);
});

test('lift speeds survive a restart', async (t) => {
  const ctx = await startApp();
  const g = await createAndJoin(ctx);
  await g.as(g.created, 'POST', '/liftspeeds', { rides: [{ id: 7, v: 3.2 }] });
  await ctx.app.stop();
  const again = await startApp({ dataDir: ctx.dataDir });
  t.after(() => again.app.stop());
  const r = await again.call('GET', `/api/groups/${g.code}/liftspeeds`, { token: g.token });
  assert.deepEqual(r.json.lifts, [[7, 3.2, 1]]);
});
