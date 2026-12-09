'use strict';
// Backwards compatibility, both ways, against a frozen copy of the server as it
// was deployed before trails-since, stats, meet-up, status and the invite page
// (fixtures/server-v1.js):
//
//  * an old app (the request shapes in OLD_CLIENT) talking to the new server
//    must get everything it got before, unchanged;
//  * a new app talking to the old server must get answers it can recognise as
//    "this server does not do that", never something it would retry for ever;
//  * a snapshot written by either version must load in the other.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const v1 = require('./fixtures/server-v1.js');
const { MIN, HOUR, tmpDir, startApp, pos } = require('./helpers.js');

const startV1 = (overrides = {}) => startApp(overrides, v1.createApp);

/** Values that are random per run and so cannot be compared between two servers. */
const RANDOM = new Set(['code', 'groupToken', 'memberId', 'memberSecret', 'id']);

/**
 * Every key the old server sent must still be there with the same value (or,
 * for random ones, the same type). Extra keys in [now] are fine.
 */
function assertSuperset(now, old, where) {
  if (old === null || typeof old !== 'object') {
    assert.equal(typeof now, typeof old, `${where}: type changed`);
    return;
  }
  if (Array.isArray(old)) {
    assert.ok(Array.isArray(now), `${where}: no longer an array`);
    assert.equal(now.length, old.length, `${where}: length changed`);
    old.forEach((item, i) => assertSuperset(now[i], item, `${where}[${i}]`));
    return;
  }
  assert.ok(now && typeof now === 'object' && !Array.isArray(now), `${where}: no longer an object`);
  for (const [k, v] of Object.entries(old)) {
    assert.ok(k in now, `${where}.${k}: missing`);
    if (RANDOM.has(k) || v === null || typeof v === 'object') assertSuperset(now[k], v, `${where}.${k}`);
    else assert.deepEqual(now[k], v, `${where}.${k}: value changed`);
    if (v === null) assert.equal(now[k], null, `${where}.${k}: was null`);
  }
}

/**
 * What the app in the field does, request for request: create, join, post
 * (single and batch, heartbeat), poll, rename, the errors it handles, leave.
 * Returns every response in order.
 */
async function oldClientSession(ctx) {
  const out = [];
  const step = async (name, promise) => {
    const r = await promise;
    out.push({ name, status: r.status, json: r.json });
    return r;
  };
  const created = (await step('create', ctx.call('POST', '/api/groups', { body: { name: 'Max', groupName: 'Menuires crew' } }))).json;
  const joined = (await step('join', ctx.call('POST', '/api/groups/join', { body: { code: created.code, name: 'Sam' } }))).json;
  const token = created.groupToken;
  const group = `/api/groups/${encodeURIComponent(created.code)}`;
  const mine = (m) => `${group}/members/${encodeURIComponent(m.memberId)}`;
  const t0 = ctx.clock.now;

  await step('poll before any position', ctx.call('GET', `${group}/members`, { token }));
  await step('post one', ctx.call('POST', `${mine(created)}/positions`, {
    token, secret: created.memberSecret, body: { positions: [pos(t0, { state: 'lift' })] },
  }));
  ctx.clock.now += 20_000;
  await step('post backlog of five', ctx.call('POST', `${mine(joined)}/positions`, {
    token,
    secret: joined.memberSecret,
    body: { positions: [1, 2, 3, 4, 5].map((i) => pos(t0 + i * 3000, { lat: 45.3 + i / 1000, battery: 15 })) },
  }));
  ctx.clock.now += 20_000;
  await step('heartbeat with the same fix', ctx.call('POST', `${mine(created)}/positions`, {
    token, secret: created.memberSecret, body: { positions: [pos(t0, { state: 'idle', battery: 79 })] },
  }));
  await step('poll', ctx.call('GET', `${group}/members`, { token }));
  await step('poll with trail', ctx.call('GET', `${group}/members?trail=1`, { token }));
  await step('rename', ctx.call('PATCH', mine(joined), { token, secret: joined.memberSecret, body: { name: 'Samantha' } }));
  await step('bad position', ctx.call('POST', `${mine(created)}/positions`, {
    token, secret: created.memberSecret, body: { positions: [{ t: t0, lat: 99, lon: 6 }] },
  }));
  await step('wrong token', ctx.call('GET', `${group}/members`, { token: 'nope' }));
  await step('no token', ctx.call('GET', `${group}/members`));
  await step('wrong secret', ctx.call('POST', `${mine(created)}/positions`, {
    token, secret: joined.memberSecret, body: { positions: [pos(t0)] },
  }));
  await step('unknown group on join', ctx.call('POST', '/api/groups/join', { body: { code: '0000-0000', name: 'X' } }));
  await step('bad code on join', ctx.call('POST', '/api/groups/join', { body: { code: 'short', name: 'X' } }));
  await step('leave', ctx.call('DELETE', mine(joined), { token, secret: joined.memberSecret }));
  await step('post after leaving', ctx.call('POST', `${mine(joined)}/positions`, {
    token, secret: joined.memberSecret, body: { positions: [pos(t0)] },
  }));
  await step('poll after leave', ctx.call('GET', `${group}/members`, { token }));
  await step('health', ctx.call('GET', '/health'));
  return out;
}

test('old app -> new server: every answer still holds everything the old server sent', async (t) => {
  const oldCtx = await startV1();
  const newCtx = await startApp();
  t.after(() => Promise.all([oldCtx.app.stop(), newCtx.app.stop()]));
  const before = await oldClientSession(oldCtx);
  const after = await oldClientSession(newCtx);
  assert.equal(after.length, before.length);
  for (let i = 0; i < before.length; i++) {
    assert.equal(after[i].status, before[i].status, `${before[i].name}: status changed`);
    assertSuperset(after[i].json, before[i].json, before[i].name);
  }
  // The comparison is not vacuous.
  const poll = after.find((s) => s.name === 'poll with trail').json;
  assert.equal(poll.members.length, 2);
  assert.equal(poll.members[1].trail.length, 5);
  assert.equal(after.find((s) => s.name === 'post after leaving').json.error, 'member_gone');
  // What is new is strictly additive: new top-level keys and new member keys only.
  const oldPoll = before.find((s) => s.name === 'poll with trail').json;
  assert.deepEqual(Object.keys(poll).filter((k) => !(k in oldPoll)).sort(), ['features', 'meetup']);
  assert.deepEqual(Object.keys(poll.members[0]).filter((k) => !(k in oldPoll.members[0])).sort(), ['stats', 'status']);
  assert.deepEqual(Object.keys(poll.members[0].position), Object.keys(oldPoll.members[0].position));
  assert.deepEqual(Object.keys(poll.members[1].trail[0]), Object.keys(oldPoll.members[1].trail[0]));
});

test('old app -> new server: other members using the new features do not disturb it', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  const created = (await ctx.call('POST', '/api/groups', { body: { name: 'Old phone' } })).json;
  const joined = (await ctx.call('POST', '/api/groups/join', { body: { code: created.code, name: 'New phone' } })).json;
  const token = created.groupToken;
  const url = (m, tail) => `/api/groups/${created.code}/members/${m.memberId}${tail}`;
  // The new phone uses everything.
  await ctx.call('POST', url(joined, '/positions'), {
    token, secret: joined.memberSecret,
    body: { positions: [pos(ctx.clock.now)], stats: { day: 20270115, runs: 3, vertical: 1500, distance: 9000, topSpeed: 19 } },
  });
  await ctx.call('PUT', url(joined, '/meetup'), { token, secret: joined.memberSecret, body: { lat: 45.3, lon: 6.5, label: 'Masse 1' } });
  await ctx.call('PUT', url(joined, '/status'), { token, secret: joined.memberSecret, body: { text: 'Lunch' } });
  await ctx.call('PUT', url(joined, '/groupname'), { token, secret: joined.memberSecret, body: { groupName: 'Renamed' } });

  // The old phone posts and polls exactly as before and reads only what it knows.
  const r = await ctx.call('POST', url(created, '/positions'), {
    token, secret: created.memberSecret, body: { positions: [pos(ctx.clock.now, { state: 'lift' })] },
  });
  assert.equal(r.status, 200);
  const readAsOldClient = (json) => ({
    serverTime: json.serverTime,
    groupName: json.group.name,
    members: json.members.map((m) => ({
      id: m.id, name: m.name, lastSeen: m.lastSeen, state: m.state, battery: m.battery,
      position: m.position && { t: m.position.t, lat: m.position.lat, lon: m.position.lon, state: m.position.state },
    })),
  });
  const seen = readAsOldClient(r.json);
  assert.equal(seen.serverTime, ctx.clock.now);
  // A rename by someone else reaches it where it always read the name.
  assert.equal(seen.groupName, 'Renamed');
  assert.deepEqual(seen.members.map((m) => [m.name, m.state, m.position.t]), [
    ['Old phone', 'lift', ctx.clock.now], ['New phone', 'skiing', ctx.clock.now],
  ]);
  // Its own stats stay empty and nothing it does removes what the others set.
  const list = (await ctx.call('GET', `/api/groups/${created.code}/members`, { token })).json;
  assert.equal(list.members[0].stats, null);
  assert.equal(list.members[1].stats.runs, 3);
  assert.equal(list.members[1].status.text, 'Lunch');
  assert.equal(list.meetup.label, 'Masse 1');
});

test('new app -> old server: new request shapes are harmless, new routes say not_found', async (t) => {
  const ctx = await startV1();
  t.after(() => ctx.app.stop());
  const created = (await ctx.call('POST', '/api/groups', { body: { name: 'Max' } })).json;
  const token = created.groupToken;
  const url = (tail) => `/api/groups/${created.code}/members/${created.memberId}${tail}`;
  const auth = { token, secret: created.memberSecret };
  const now = ctx.clock.now;

  // Stats in the body are ignored; the position is taken as usual.
  const post = await ctx.call('POST', url('/positions'), {
    ...auth, body: { positions: [pos(now - MIN), pos(now)], stats: { day: 20270115, runs: 3, vertical: 1500 } },
  });
  assert.equal(post.status, 200);
  assert.equal(post.json.accepted, 2);
  assert.equal(post.json.members[0].position.t, now);
  // The answer simply lacks what the old server does not know: that is how the app tells.
  for (const k of ['features', 'meetup']) assert.equal(k in post.json, false);
  for (const k of ['stats', 'status']) assert.equal(k in post.json.members[0], false);

  // trailSince is ignored: the whole trail comes back, which the app merges by fix time.
  const trail = await ctx.call('GET', `/api/groups/${created.code}/members?trail=1&trailSince=${now - 1000}`, { token });
  assert.equal(trail.status, 200);
  assert.deepEqual(trail.json.members[0].trail.map((p) => p.t), [now - MIN, now]);

  // Meet-up and status do not exist: a clean JSON 404 (a permanent answer, nothing to retry),
  // which is told apart from "wrong group" (403) and "member gone" (403 member_gone).
  for (const [method, tail, body] of [
    ['PUT', '/meetup', { lat: 45.3, lon: 6.5 }], ['DELETE', '/meetup'], ['PUT', '/status', { text: 'Lunch' }], ['DELETE', '/status'],
    ['PUT', '/groupname', { groupName: 'Crew' }],
  ]) {
    const r = await ctx.call(method, url(tail), { ...auth, body });
    assert.equal(r.status, 404, `${method} ${tail}`);
    assert.equal(r.json.error, 'not_found');
  }
  // The invite page does not exist either, which is why the app only offers the link
  // when the member list advertised "invite".
  const invite = await ctx.call('GET', `/j/${created.code}`);
  assert.equal(invite.status, 404);
  assert.equal(invite.json.error, 'not_found');
  // Nor piste tiles: the app keeps to Overpass, as before.
  const tile = await ctx.call('GET', '/api/pistes/9/266/181');
  assert.equal(tile.status, 404);
  assert.equal(tile.json.error, 'not_found');
  // None of that counted as a failed login or damaged the session.
  assert.equal((await ctx.call('GET', `/api/groups/${created.code}/members`, { token })).status, 200);
});

test('snapshot from the old server loads in the new one', async (t) => {
  const dataDir = tmpDir();
  const oldCtx = await startV1({ dataDir });
  const created = (await oldCtx.call('POST', '/api/groups', { body: { name: 'Max', groupName: 'Menuires crew' } })).json;
  const joined = (await oldCtx.call('POST', '/api/groups/join', { body: { code: created.code, name: 'Sam' } })).json;
  const token = created.groupToken;
  const postUrl = `/api/groups/${created.code}/members/${created.memberId}/positions`;
  const now = oldCtx.clock.now;
  await oldCtx.call('POST', postUrl, {
    token, secret: created.memberSecret, body: { positions: [pos(now - MIN, { state: 'lift' }), pos(now, { battery: 61 })] },
  });
  const before = (await oldCtx.call('GET', `/api/groups/${created.code}/members?trail=1`, { token })).json;
  await oldCtx.app.stop();
  const onDisk = JSON.parse(fs.readFileSync(path.join(dataDir, 'state.json'), 'utf8'));
  assert.equal(onDisk.version, 1);
  assert.equal('meetup' in onDisk.groups[0], false);

  const ctx = await startApp({ dataDir, clock: oldCtx.clock });
  t.after(() => ctx.app.stop());
  const after = (await ctx.call('GET', `/api/groups/${created.code}/members?trail=1`, { token })).json;
  assertSuperset(after, before, 'members');
  assert.equal(after.members[0].position.battery, 61);
  assert.equal(after.members[0].trail.length, 2);
  assert.equal(after.meetup, null);
  assert.deepEqual(after.members.map((m) => [m.stats, m.status]), [[null, null], [null, null]]);
  // Credentials issued by the old server keep working, for old and new routes, and so does joining.
  const auth = { token, secret: joined.memberSecret };
  const samUrl = `/api/groups/${created.code}/members/${joined.memberId}`;
  assert.equal((await ctx.call('POST', `${samUrl}/positions`, { ...auth, body: { positions: [pos(now)], stats: { day: 20270115, runs: 1 } } })).status, 200);
  assert.equal((await ctx.call('PUT', `${samUrl}/meetup`, { ...auth, body: { lat: 45.3, lon: 6.5 } })).status, 200);
  const late = await ctx.call('POST', '/api/groups/join', { body: { code: created.code, name: 'Late' } });
  assert.equal(late.status, 200);
  assert.equal(late.json.groupToken, token);
});

test('a hand-written snapshot in the old format loads (no new keys anywhere)', async (t) => {
  const dataDir = tmpDir();
  const now = 1_800_000_000_000;
  // sha256('group-token') and sha256('member-secret').
  const crypto = require('node:crypto');
  const hash = (s) => crypto.createHash('sha256').update(s).digest('hex');
  fs.writeFileSync(path.join(dataDir, 'state.json'), JSON.stringify({
    version: 1,
    savedAt: now - 5000,
    groups: [{
      code: '7KQ2M4XD',
      name: 'Menuires crew',
      tokenHash: hash('group-token'),
      token: 'group-token',
      createdAt: now - HOUR,
      lastActive: now - MIN,
      members: [{
        id: 'a1b2c3d4e5f6',
        name: 'Max',
        secretHash: hash('member-secret'),
        joinedAt: now - HOUR,
        lastSeen: now - MIN,
        state: 'skiing',
        battery: 71,
        position: { t: now - MIN, lat: 45.3212, lon: 6.5412, alt: 2104.5, speed: 13.2, heading: 181, accuracy: 6, battery: 71, state: 'skiing' },
        trail: [{ t: now - 2 * MIN, lat: 45.33, lon: 6.54, state: 'lift' }, { t: now - MIN, lat: 45.3212, lon: 6.5412, state: 'skiing' }],
      }],
    }],
  }));
  const ctx = await startApp({ dataDir, clock: { now } });
  t.after(() => ctx.app.stop());
  const list = await ctx.call('GET', '/api/groups/7KQ2-M4XD/members?trail=1', { token: 'group-token' });
  assert.equal(list.status, 200);
  assert.deepEqual(list.json, {
    serverTime: now,
    features: ['trail', 'stats', 'meetup', 'status', 'invite', 'groupname', 'statsalone', 'liftspeeds', 'pistes'],
    group: { code: '7KQ2-M4XD', name: 'Menuires crew' },
    meetup: null,
    members: [{
      id: 'a1b2c3d4e5f6', name: 'Max', lastSeen: now - MIN, state: 'skiing', battery: 71,
      position: { t: now - MIN, lat: 45.3212, lon: 6.5412, alt: 2104.5, speed: 13.2, heading: 181, accuracy: 6, battery: 71, state: 'skiing' },
      stats: null,
      status: null,
      trail: [{ t: now - 2 * MIN, lat: 45.33, lon: 6.54, state: 'lift' }, { t: now - MIN, lat: 45.3212, lon: 6.5412, state: 'skiing' }],
    }],
  });
  const post = await ctx.call('POST', '/api/groups/7KQ2-M4XD/members/a1b2c3d4e5f6/positions', {
    token: 'group-token', secret: 'member-secret', body: { positions: [pos(now)] },
  });
  assert.equal(post.status, 200);
});

test('rollback: a snapshot written by the new server loads in the old one', async (t) => {
  const dataDir = tmpDir();
  const ctx = await startApp({ dataDir });
  const created = (await ctx.call('POST', '/api/groups', { body: { name: 'Max', groupName: 'Menuires crew' } })).json;
  const token = created.groupToken;
  const auth = { token, secret: created.memberSecret };
  const url = (tail) => `/api/groups/${created.code}/members/${created.memberId}${tail}`;
  await ctx.call('POST', url('/positions'), {
    ...auth, body: { positions: [pos(ctx.clock.now)], stats: { day: 20270115, runs: 3, vertical: 1500, distance: 9000, topSpeed: 19 } },
  });
  await ctx.call('PUT', url('/meetup'), { ...auth, body: { lat: 45.3, lon: 6.5, label: 'Masse 1' } });
  await ctx.call('PUT', url('/status'), { ...auth, body: { text: 'Lunch' } });
  await ctx.call('PUT', url('/groupname'), { ...auth, body: { groupName: 'Les Menuires' } });
  await ctx.app.stop();
  assert.equal(JSON.parse(fs.readFileSync(path.join(dataDir, 'state.json'), 'utf8')).version, 1);

  const oldCtx = await startV1({ dataDir, clock: ctx.clock });
  t.after(() => oldCtx.app.stop());
  const list = await oldCtx.call('GET', `/api/groups/${created.code}/members`, { token });
  assert.equal(list.status, 200);
  assert.deepEqual(list.json.members.map((m) => [m.name, m.state, m.position.t]), [['Max', 'skiing', ctx.clock.now]]);
  // A rename is kept by the old server too: it is the same field it always had.
  assert.equal(list.json.group.name, 'Les Menuires');
  assert.equal((await oldCtx.call('POST', url('/positions'), { ...auth, body: { positions: [pos(ctx.clock.now)] } })).status, 200);
});
