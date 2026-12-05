#!/usr/bin/env node
'use strict';
// Simulates N phones sharing positions through the friend server and checks that
// every client sees every other client with the right state and a fresh last-seen.
//
//   node server/tools/simulate.js [baseUrl] [--clients N] [--rounds R] [--interval SECONDS] [--keep]
//
//   baseUrl     default http://127.0.0.1:3077 (e.g. https://ski-tracker.maxkendall.com)
//   --clients   number of simulated phones (default 2)
//   --rounds    position rounds per client (default 6)
//   --interval  seconds between rounds (default 2)
//   --keep      do not leave the group at the end (it is purged by the server after 14 days)
//
// Besides positions it exercises whatever the server lists in "features": day stats,
// incremental trails, the meet-up point, quick statuses and the invite page. Against a
// server from before those existed it reports them as skipped and still passes.
//
// Exit code 0 = all assertions passed. Zero dependencies; needs Node 18+ (global fetch).

const assert = require('node:assert/strict');

function parseArgs(argv) {
  const out = { base: 'http://127.0.0.1:3077', clients: 2, rounds: 6, interval: 2, keep: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--clients') out.clients = Number(argv[++i]);
    else if (a === '--rounds') out.rounds = Number(argv[++i]);
    else if (a === '--interval') out.interval = Number(argv[++i]);
    else if (a === '--keep') out.keep = true;
    else if (a === '-h' || a === '--help') out.help = true;
    else if (!a.startsWith('-')) out.base = a;
    else throw new Error(`unknown option ${a}`);
  }
  out.base = out.base.replace(/\/+$/, '');
  if (!Number.isInteger(out.clients) || out.clients < 2 || out.clients > 25) throw new Error('--clients must be 2..25');
  if (!Number.isInteger(out.rounds) || out.rounds < 2) throw new Error('--rounds must be >= 2');
  if (!(out.interval >= 0)) throw new Error('--interval must be >= 0');
  return out;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// A rough line down from Pointe de la Masse towards Les Menuires, then back up a lift.
const TOP = { lat: 45.2936, lon: 6.5106, alt: 2804 };
const BOTTOM = { lat: 45.3232, lon: 6.5377, alt: 1815 };

/** Position of client `idx` at simulation step `step` of `steps`. Even steps ski down, the last third rides up. */
function trackPoint(idx, step, steps) {
  const f = steps <= 1 ? 0 : step / (steps - 1);
  const skiing = f < 0.67;
  const along = skiing ? f / 0.67 : 1 - (f - 0.67) / 0.33; // 0 = top, 1 = bottom
  const offset = idx * 0.0012; // keep clients apart sideways
  return {
    lat: TOP.lat + (BOTTOM.lat - TOP.lat) * along,
    lon: TOP.lon + (BOTTOM.lon - TOP.lon) * along + offset,
    alt: TOP.alt + (BOTTOM.alt - TOP.alt) * along,
    speed: skiing ? 14 + idx : 5,
    heading: skiing ? 33 : 213,
    state: skiing ? 'skiing' : 'lift',
  };
}

function distanceM(a, b) {
  const R = 6371000;
  const toRad = (d) => (d * Math.PI) / 180;
  const dLat = toRad(b.lat - a.lat);
  const dLon = toRad(b.lon - a.lon);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(toRad(a.lat)) * Math.cos(toRad(b.lat)) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(h));
}

class Client {
  constructor(base, idx) {
    this.base = base;
    this.idx = idx;
    this.name = `Sim ${idx + 1}`;
    this.sent = null; // last position sent
  }

  async request(method, path, { body, auth = true, memberAuth = false } = {}) {
    const headers = { 'user-agent': 'ski-tracker-simulate/1.0' };
    if (body !== undefined) headers['content-type'] = 'application/json';
    if (auth && this.groupToken) headers.authorization = `Bearer ${this.groupToken}`;
    if (memberAuth) headers['x-member-secret'] = this.memberSecret;
    const res = await fetch(this.base + path, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(15000),
    });
    const text = await res.text();
    let json;
    try { json = JSON.parse(text); } catch (_) { json = null; }
    return { status: res.status, json, text, headers: res.headers };
  }

  adopt(json) {
    this.code = json.code;
    this.groupToken = json.groupToken;
    this.memberId = json.memberId;
    this.memberSecret = json.memberSecret;
  }

  async post(step, steps) {
    const p = { t: Date.now(), ...trackPoint(this.idx, step, steps), accuracy: 5, battery: 90 - step };
    // The day so far, as the app attaches it. A server that does not know stats ignores it.
    const now = new Date();
    const stats = {
      day: now.getFullYear() * 10000 + (now.getMonth() + 1) * 100 + now.getDate(),
      runs: step,
      vertical: step * 400 + this.idx,
      distance: step * 2500,
      topSpeed: 14 + this.idx,
    };
    const r = await this.request('POST', `/api/groups/${this.code}/members/${this.memberId}/positions`, {
      body: { positions: [p], stats }, memberAuth: true,
    });
    assert.equal(r.status, 200, `${this.name}: position post failed: ${r.status} ${r.text}`);
    this.sent = p;
    this.sentStats = stats;
    return r.json;
  }

  /** A write on this member's own sub-resource (meetup, status). */
  write(method, what, body) {
    return this.request(method, `/api/groups/${this.code}/members/${this.memberId}/${what}`, { body, memberAuth: true });
  }

  async members() {
    const r = await this.request('GET', `/api/groups/${this.code}/members`);
    assert.equal(r.status, 200, `${this.name}: members failed: ${r.status} ${r.text}`);
    return r.json;
  }
}

async function main() {
  const opt = parseArgs(process.argv.slice(2));
  if (opt.help) {
    console.log('usage: node simulate.js [baseUrl] [--clients N] [--rounds R] [--interval SECONDS] [--keep]');
    return;
  }
  console.log(`Simulating ${opt.clients} clients against ${opt.base} (${opt.rounds} rounds, ${opt.interval}s apart)`);
  let checks = 0;
  const ok = (cond, msg) => { assert.ok(cond, msg); checks++; };

  const probe = new Client(opt.base, 0);
  const health = await probe.request('GET', '/health', { auth: false });
  ok(health.status === 200 && health.json && health.json.ok === true, `health check failed: ${health.status} ${health.text}`);
  console.log('  health ok');

  const clients = Array.from({ length: opt.clients }, (_, i) => new Client(opt.base, i));

  // Client 1 creates the group, the rest join with the code.
  const created = await clients[0].request('POST', '/api/groups', {
    body: { name: clients[0].name, groupName: `Simulation ${new Date().toISOString().slice(0, 16)}` }, auth: false,
  });
  ok(created.status === 201, `create failed: ${created.status} ${created.text}`);
  clients[0].adopt(created.json);
  ok(/^[0-9A-Z]{4}-[0-9A-Z]{4}$/.test(clients[0].code), `unexpected code format: ${clients[0].code}`);
  console.log(`  ${clients[0].name} created group ${clients[0].code}`);

  for (const c of clients.slice(1)) {
    // Type the code the way a human might: lower case, no dash.
    const typed = clients[0].code.toLowerCase().replace('-', '');
    const joined = await c.request('POST', '/api/groups/join', { body: { code: typed, name: c.name }, auth: false });
    ok(joined.status === 200, `${c.name}: join failed: ${joined.status} ${joined.text}`);
    c.adopt(joined.json);
    ok(c.groupToken === clients[0].groupToken, `${c.name}: got a different group token`);
    console.log(`  ${c.name} joined as ${c.memberId}`);
  }

  // Auth sanity: wrong group token and wrong member secret must be refused.
  const stranger = new Client(opt.base, 99);
  stranger.adopt({ ...created.json, groupToken: 'not-the-token' });
  ok((await stranger.request('GET', `/api/groups/${clients[0].code}/members`)).status === 403, 'wrong group token was accepted');
  const imposter = new Client(opt.base, 98);
  imposter.adopt({ ...created.json, memberSecret: clients[1].memberSecret });
  const forged = await imposter.request('POST', `/api/groups/${imposter.code}/members/${imposter.memberId}/positions`, {
    body: { positions: [{ t: Date.now(), lat: 0, lon: 0 }] }, memberAuth: true,
  });
  ok(forged.status === 403, "another member's secret was accepted");
  console.log('  auth checks ok');

  // What this server can do beyond positions (an older one lists nothing).
  const features = new Set((await clients[0].members()).features || []);
  const skipped = [];
  console.log(`  server features: ${features.size ? [...features].join(', ') : 'none listed (older server)'}`);

  for (let step = 0; step < opt.rounds; step++) {
    await Promise.all(clients.map((c) => c.post(step, opt.rounds)));
    // Every client polls and must see everybody with what they just sent.
    for (const viewer of clients) {
      const list = await viewer.members();
      ok(list.members.length === clients.length, `${viewer.name} sees ${list.members.length} members, expected ${clients.length}`);
      ok(Math.abs(list.serverTime - Date.now()) < 5 * 60 * 1000, `server clock differs from ours by ${list.serverTime - Date.now()} ms`);
      for (const other of clients) {
        const m = list.members.find((x) => x.id === other.memberId);
        ok(m, `${viewer.name} does not see ${other.name}`);
        ok(m.name === other.name, `${viewer.name} sees wrong name for ${other.name}: ${m.name}`);
        ok(m.state === other.sent.state, `${viewer.name} sees ${other.name} as ${m.state}, expected ${other.sent.state}`);
        ok(m.position, `${viewer.name} sees no position for ${other.name}`);
        const d = distanceM(m.position, other.sent);
        ok(d < 1, `${viewer.name} sees ${other.name} ${d.toFixed(1)} m from where it reported`);
        ok(Math.abs(m.position.alt - other.sent.alt) < 0.2, `${other.name} altitude mismatch`);
        ok(m.battery === other.sent.battery, `${other.name} battery mismatch: ${m.battery}`);
        const age = list.serverTime - m.lastSeen;
        ok(age >= 0 && age < 15000, `${viewer.name} sees ${other.name} last-seen ${age} ms ago (expected fresh)`);
        if (features.has('stats')) {
          const want = other.sentStats;
          ok(m.stats && m.stats.day === want.day && m.stats.runs === want.runs && m.stats.vertical === want.vertical
            && m.stats.distance === want.distance && m.stats.topSpeed === want.topSpeed,
          `${viewer.name} sees wrong day stats for ${other.name}: ${JSON.stringify(m.stats)}`);
        }
      }
    }
    const s = clients[0].sent;
    console.log(`  round ${step + 1}/${opt.rounds}: ${s.state.padEnd(6)} alt ${s.alt.toFixed(0)} m — all ${clients.length} clients see each other`);
    if (step < opt.rounds - 1) await sleep(opt.interval * 1000);
  }

  // Last-seen must age for a client that stops posting while others carry on.
  const quiet = clients[clients.length - 1];
  const waitMs = Math.max(2000, opt.interval * 1000);
  await sleep(waitMs);
  await clients[0].post(opt.rounds - 1, opt.rounds);
  const list = await clients[0].members();
  const q = list.members.find((m) => m.id === quiet.memberId);
  const me = list.members.find((m) => m.id === clients[0].memberId);
  ok(list.serverTime - q.lastSeen >= waitMs - 500, `${quiet.name} stopped posting but last-seen did not age`);
  ok(list.serverTime - me.lastSeen < 5000, `${clients[0].name} is posting but last-seen is stale`);
  console.log(`  last-seen ages correctly (${quiet.name}: ${((list.serverTime - q.lastSeen) / 1000).toFixed(1)} s ago)`);

  // Trail is returned on request and ordered oldest-first.
  const withTrail = await clients[1].request('GET', `/api/groups/${clients[1].code}/members?trail=1`);
  const trail = withTrail.json.members.find((m) => m.id === clients[0].memberId).trail;
  ok(Array.isArray(trail) && trail.length >= 2, 'trail missing');
  ok(trail.every((p, i) => i === 0 || p.t >= trail[i - 1].t), 'trail is not time-ordered');

  if (features.has('stats')) console.log('  day stats: everyone sees everyone\'s summary');
  else skipped.push('day stats');

  // Incremental trail: after one more post, "since my last answer" is exactly that one point.
  if (features.has('trail')) {
    await sleep(50);
    await clients[0].post(opt.rounds - 1, opt.rounds);
    const since = await clients[1].request('GET', `/api/groups/${clients[1].code}/members?trail=1&trailSince=${withTrail.json.serverTime}`);
    const fresh = since.json.members.find((m) => m.id === clients[0].memberId).trail;
    ok(fresh.length === 1 && fresh[0].t === clients[0].sent.t, `trailSince returned ${fresh.length} points, expected the 1 new one`);
    const others = since.json.members.filter((m) => m.id !== clients[0].memberId);
    ok(others.every((m) => Array.isArray(m.trail) && m.trail.length === 0), 'trailSince returned old points of members who sent nothing new');
    console.log(`  incremental trail: 1 new point instead of ${trail.length + 1}`);
  } else skipped.push('incremental trail');

  // Meet-up point: one member sets it, everyone sees it, another member clears it.
  if (features.has('meetup')) {
    const setter = clients[1];
    const meetTime = Date.now() + 30 * 60 * 1000;
    const set = await setter.write('PUT', 'meetup', { lat: BOTTOM.lat, lon: BOTTOM.lon, label: '  Bottom of  the lift ', time: meetTime });
    ok(set.status === 200, `set meet-up failed: ${set.status} ${set.text}`);
    for (const viewer of clients) {
      const m = (await viewer.members()).meetup;
      ok(m && m.label === 'Bottom of the lift' && m.by === setter.memberId && m.byName === setter.name && m.time === meetTime,
        `${viewer.name} sees wrong meet-up: ${JSON.stringify(m)}`);
      ok(distanceM(m, BOTTOM) < 1, 'meet-up is not where it was put');
      ok(m.expiresAt > m.at, 'meet-up has no expiry');
    }
    ok((await clients[0].write('PUT', 'meetup', { lat: 99, lon: 0 })).status === 400, 'meet-up with a bad latitude was accepted');
    const cleared = await clients[0].write('DELETE', 'meetup');
    ok(cleared.status === 200 && cleared.json.meetup === null, 'clearing the meet-up failed');
    ok((await setter.members()).meetup === null, 'meet-up still there after clearing');
    console.log('  meet-up point: set, seen by all, cleared by another member');
  } else skipped.push('meet-up point');

  // Quick status: visible to all on the member that set it, then cleared.
  if (features.has('status')) {
    const who = clients[0];
    const set = await who.write('PUT', 'status', { text: 'Lunch at the bottom', ttlMin: 5 });
    ok(set.status === 200, `set status failed: ${set.status} ${set.text}`);
    for (const viewer of clients) {
      const listNow = await viewer.members();
      const m = listNow.members.find((x) => x.id === who.memberId);
      ok(m.status && m.status.text === 'Lunch at the bottom', `${viewer.name} does not see the status`);
      ok(Math.abs(m.status.expiresAt - m.status.at - 5 * 60 * 1000) < 1000, 'status lifetime is not the 5 minutes asked for');
      ok(listNow.members.filter((x) => x.id !== who.memberId).every((x) => x.status === null), 'status leaked to another member');
    }
    const gone = await who.write('DELETE', 'status');
    ok(gone.status === 200 && gone.json.members.find((x) => x.id === who.memberId).status === null, 'clearing the status failed');
    console.log('  quick status: set, seen by all, cleared');
  } else skipped.push('quick status');

  // Invite page: shows the code, needs no login, tells nothing about the group, creates nobody.
  if (features.has('invite')) {
    const before = (await clients[0].members()).members.length;
    const page = await probe.request('GET', `/j/${clients[0].code.toLowerCase().replace('-', '')}`, { auth: false });
    ok(page.status === 200 && /^text\/html/.test(page.headers.get('content-type') || ''), `invite page failed: ${page.status}`);
    ok(page.text.includes(clients[0].code.slice(0, 4)) && page.text.includes(clients[0].code.slice(5)), 'invite page does not show the code');
    ok(!clients.some((c) => page.text.includes(c.name)) && !page.text.includes('Simulation'), 'invite page reveals group data');
    ok(/default-src 'none'/.test(page.headers.get('content-security-policy') || ''), 'invite page has no content security policy');
    ok(page.headers.get('referrer-policy') === 'no-referrer', 'invite page may leak the code through the referrer');
    ok((await probe.request('GET', '/j/nope', { auth: false })).status === 404, 'a malformed invite link was accepted');
    ok((await clients[0].members()).members.length === before, 'visiting the invite page changed the group');
    console.log(`  invite page ok: ${opt.base}/j/${clients[0].code}`);
  } else skipped.push('invite page');
  if (skipped.length) console.log(`  skipped (not offered by this server): ${skipped.join(', ')}`);

  if (!opt.keep) {
    for (const c of clients) {
      const r = await c.request('DELETE', `/api/groups/${c.code}/members/${c.memberId}`, { memberAuth: true });
      ok(r.status === 200, `${c.name}: leave failed: ${r.status} ${r.text}`);
    }
    const after = await clients[0].members();
    ok(after.members.length === 0, 'members remain after everyone left');
    console.log('  everyone left the group (the empty group is purged by the server later)');
  }
  console.log(`PASS: ${checks} checks`);
}

main().catch((e) => {
  console.error(`FAIL: ${e.message}`);
  process.exit(1);
});
