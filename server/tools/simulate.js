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
    return { status: res.status, json, text };
  }

  adopt(json) {
    this.code = json.code;
    this.groupToken = json.groupToken;
    this.memberId = json.memberId;
    this.memberSecret = json.memberSecret;
  }

  async post(step, steps) {
    const p = { t: Date.now(), ...trackPoint(this.idx, step, steps), accuracy: 5, battery: 90 - step };
    const r = await this.request('POST', `/api/groups/${this.code}/members/${this.memberId}/positions`, {
      body: { positions: [p] }, memberAuth: true,
    });
    assert.equal(r.status, 200, `${this.name}: position post failed: ${r.status} ${r.text}`);
    this.sent = p;
    return r.json;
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
