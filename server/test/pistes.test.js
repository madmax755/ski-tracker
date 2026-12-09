'use strict';
// Piste tiles: GET /api/pistes/9/{x}/{y}, the Overpass worker behind it and
// seeding. Overpass is always a fake here: nothing leaves the machine.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const zlib = require('node:zlib');

const { encodePisteTile, pisteSeedTiles, pisteTileBounds, pisteQuery, FEATURES } = require('../server.js');
const { DAY, startApp, createAndJoin } = require('./helpers.js');

// Les Menuires is in zoom 9 tile 265/183.
const X = 265;
const Y = 183;

/** Two pistes, a lift and some places around Les Menuires, as Overpass answers. */
function menuires() {
  return [
    { type: 'way', id: 1, tags: { 'piste:type': 'downhill', name: 'Jérusalem', 'piste:difficulty': 'intermediate' },
      geometry: [{ lat: 45.3250001, lon: 6.5400004 }, { lat: 45.322, lon: 6.539 }] },
    { type: 'way', id: 2, tags: { 'piste:type': 'downhill', 'piste:name': 'Biolley', name: 'other', 'piste:difficulty': 'easy' },
      geometry: [{ lat: 45.322, lon: 6.539 }, { lat: 45.322, lon: 6.539 }, { lat: 45.32, lon: 6.538 }] },
    { type: 'way', id: 3, tags: { aerialway: 'chair_lift', ref: 'Roc 1' },
      geometry: [{ lat: 45.32, lon: 6.538 }, { lat: 45.325, lon: 6.54 }] },
    { type: 'way', id: 4, tags: { railway: 'funicular', name: 'Funiculaire' },
      geometry: [{ lat: 45.31, lon: 6.53 }, { lat: 45.315, lon: 6.535 }] },
    // Not something the app draws: left out.
    { type: 'way', id: 5, tags: { aerialway: 'pylon' }, geometry: [{ lat: 45.31, lon: 6.53 }, { lat: 45.311, lon: 6.531 }] },
    { type: 'way', id: 6, tags: { 'piste:type': 'nordic', name: 'Fond' }, geometry: [{ lat: 45.31, lon: 6.53 }, { lat: 45.311, lon: 6.531 }] },
    { type: 'node', id: 10, lat: 45.3215, lon: 6.5395, tags: { amenity: 'restaurant', name: 'Chalet 2000' } },
    { type: 'way', id: 11, center: { lat: 45.3236, lon: 6.5401 }, tags: { tourism: 'alpine_hut', name: 'Refuge' } },
    { type: 'node', id: 12, lat: 45.3216, lon: 6.5396, tags: { amenity: 'restaurant', name: 'chalet 2000' } },
    { type: 'node', id: 13, lat: 45.318, lon: 6.537, tags: { place: 'village', name: 'Les Menuires' } },
    // A café in a town 20 km from any lift: no use on a ski map.
    { type: 'node', id: 14, lat: 45.5, lon: 6.4, tags: { amenity: 'cafe', name: 'Café de la Gare' } },
  ];
}

/** A fake Overpass: answers from [answer(bbox)] and records every request. */
function fakeOverpass(answer = () => ({ elements: menuires() })) {
  const calls = [];
  let gate = null;
  const fn = async (url, init) => {
    const query = new URLSearchParams(init.body).get('data');
    const bbox = /\(([-\d.]+),([-\d.]+),([-\d.]+),([-\d.]+)\)/.exec(query).slice(1).map(Number);
    calls.push({ url, query, bbox, headers: init.headers });
    if (gate) await gate.promise;
    const a = answer(bbox, calls.length);
    if (a instanceof Response) return a;
    return new Response(typeof a === 'string' ? a : JSON.stringify(a), { status: 200 });
  };
  fn.calls = calls;
  /** Hold every answer until [release] is called. */
  fn.hold = () => {
    let release;
    const promise = new Promise((r) => { release = r; });
    gate = { promise };
    return () => { gate = null; release(); };
  };
  return fn;
}

/** A raw GET, so that headers and the bytes on the wire can be checked. */
function rawGet(base, urlPath, headers = {}) {
  return new Promise((resolve, reject) => {
    const req = http.get(base + urlPath, { headers }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, body: Buffer.concat(chunks) }));
    });
    req.on('error', reject);
  });
}

function tileFile(dataDir, x, y) {
  return path.join(dataDir, 'pistes', '9', String(x), `${y}.json.gz`);
}

function putTile(dataDir, x, y, body, mtimeMs) {
  const file = tileFile(dataDir, x, y);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, zlib.gzipSync(JSON.stringify(body)));
  if (mtimeMs !== undefined) fs.utimesSync(file, mtimeMs / 1000, mtimeMs / 1000);
}

// The look at the disk made at start is over before a test puts tiles there.
const pistesApp = async (overrides = {}) => {
  const ctx = await startApp({ pisteSpacingMs: 0, ...overrides });
  await ctx.app.pistes.ready;
  return ctx;
};

test('Overpass elements become the app\'s own piste format', () => {
  const bounds = pisteTileBounds(X, Y);
  const tile = encodePisteTile(menuires(), bounds);
  assert.equal(tile.v, 1);
  assert.equal(tile.bounds.length, 4);
  assert.ok(tile.bounds[0] < 45.32 && tile.bounds[2] > 45.32 && tile.bounds[1] < 6.54 && tile.bounds[3] > 6.54);
  assert.deepEqual(tile.ways, [
    // Rounded to 6 decimals.
    { id: 1, k: 'p', n: 'Jérusalem', d: 'intermediate', c: [45.325, 6.54, 45.322, 6.539] },
    // piste:name before name; a point repeated is dropped.
    { id: 2, k: 'p', n: 'Biolley', d: 'easy', c: [45.322, 6.539, 45.32, 6.538] },
    // A lift without a name goes by its ref.
    { id: 3, k: 'l', n: 'Roc 1', d: 'chair_lift', c: [45.32, 6.538, 45.325, 6.54] },
    // Funiculars are railways in OpenStreetMap.
    { id: 4, k: 'l', n: 'Funiculaire', d: 'funicular', c: [45.31, 6.53, 45.315, 6.535] },
  ]);
  // One "Chalet 2000" (the same name in other case, a few metres away), the
  // hut by its centre, the village; not the town café far from any lift.
  assert.deepEqual(tile.places, [
    { n: 'Chalet 2000', t: 'food', la: 45.3215, lo: 6.5395 },
    { n: 'Refuge', t: 'hut', la: 45.3236, lo: 6.5401 },
    { n: 'Les Menuires', t: 'village', la: 45.318, lo: 6.537 },
  ]);
  assert.deepEqual(encodePisteTile([], bounds).ways, []);
});

test('the query asks for what the app asks for, inside the tile', () => {
  const b = pisteTileBounds(X, Y);
  const q = pisteQuery(b);
  for (const part of ['way["piste:type"="downhill"]', 'way["aerialway"]', 'way["railway"="funicular"]', 'out tags geom',
    'node["place"', 'nwr["amenity"', 'nwr["tourism"', 'out tags center']) {
    assert.ok(q.includes(part), part);
  }
  assert.ok(q.includes(`(${b.join(',')})`));
  // Zoom 9: about 50 km.
  assert.ok(b[2] - b[0] > 0.45 && b[2] - b[0] < 0.55);
  assert.ok(Math.abs(b[3] - b[1] - 360 / 512) < 1e-9);
});

test('a tile not held yet: 202 with Retry-After, fetched once, then 200 in the app format', async (t) => {
  const overpass = fakeOverpass();
  const ctx = await pistesApp({ pisteFetch: overpass });
  t.after(() => ctx.app.stop());
  const release = overpass.hold();
  const first = await ctx.call('GET', `/api/pistes/9/${X}/${Y}`);
  assert.equal(first.status, 202);
  assert.equal(first.json.status, 'queued');
  assert.ok(Number(first.headers.get('retry-after')) >= 2);
  assert.equal(first.headers.get('cache-control'), 'no-store');
  // Asked again while it is being fetched: still one request to Overpass.
  assert.equal((await ctx.call('GET', `/api/pistes/9/${X}/${Y}`)).status, 202);
  release();
  await ctx.app.pistes.idle();
  assert.equal(overpass.calls.length, 1);
  assert.deepEqual(overpass.calls[0].bbox, pisteTileBounds(X, Y));
  assert.equal(overpass.calls[0].url, 'https://overpass-api.de/api/interpreter');
  assert.match(overpass.calls[0].headers['user-agent'], /FallLine/);

  const second = await ctx.call('GET', `/api/pistes/9/${X}/${Y}`);
  assert.equal(second.status, 200);
  assert.deepEqual(second.json.ways.map((w) => w.n), ['Jérusalem', 'Biolley', 'Roc 1', 'Funiculaire']);
  assert.equal(second.json.places.length, 3);
  assert.ok(fs.existsSync(tileFile(ctx.dataDir, X, Y)));
  // Kept on disk, not in state.json.
  ctx.app.snapshot();
  const state = fs.existsSync(path.join(ctx.dataDir, 'state.json')) ? fs.readFileSync(path.join(ctx.dataDir, 'state.json'), 'utf8') : '';
  assert.equal(state.includes('Jérusalem'), false);
  assert.equal(overpass.calls.length, 1);
});

test('gzip on the wire when asked for, ETag and 304, plain JSON otherwise', async (t) => {
  const ctx = await pistesApp({ pisteFetch: fakeOverpass() });
  t.after(() => ctx.app.stop());
  const body = encodePisteTile(menuires(), pisteTileBounds(X, Y));
  putTile(ctx.dataDir, X, Y, body, ctx.clock.now - DAY);
  const url = `/api/pistes/9/${X}/${Y}`;

  const gz = await rawGet(ctx.base, url, { 'accept-encoding': 'gzip, deflate' });
  assert.equal(gz.status, 200);
  assert.equal(gz.headers['content-encoding'], 'gzip');
  assert.equal(gz.headers['content-type'], 'application/json; charset=utf-8');
  assert.equal(gz.headers.vary, 'Accept-Encoding');
  assert.match(gz.headers['cache-control'], /^public, max-age=\d{5,}$/);
  assert.deepEqual(JSON.parse(zlib.gunzipSync(gz.body)), body);
  const etag = gz.headers.etag;
  assert.match(etag, /^"[\w-]+"$/);

  const plain = await rawGet(ctx.base, url);
  assert.equal(plain.status, 200);
  assert.equal(plain.headers['content-encoding'], undefined);
  assert.deepEqual(JSON.parse(plain.body.toString('utf8')), body);
  assert.equal(plain.headers.etag, etag);

  const same = await rawGet(ctx.base, url, { 'if-none-match': etag, 'accept-encoding': 'gzip' });
  assert.equal(same.status, 304);
  assert.equal(same.body.length, 0);
  assert.equal(same.headers.etag, etag);
  // Cloudflare hands the ETag back weak once it has recompressed the body.
  assert.equal((await rawGet(ctx.base, url, { 'if-none-match': `W/${etag}` })).status, 304);
  assert.equal((await rawGet(ctx.base, url, { 'if-none-match': '"something-else"' })).status, 200);
});

test('an empty tile is a valid 200 with no ways; a failed query is not stored as one', async (t) => {
  let fail = true;
  const overpass = fakeOverpass(() => (fail
    // Overpass gave up: 200, no elements, and a remark after them.
    ? '{"version":0.6,"elements":[],"remark":"runtime error: Query timed out in \\"query\\" at line 1 after 181 seconds."}'
    : { elements: [] }));
  const clock = { now: 1_800_000_000_000 };
  const ctx = await pistesApp({
    clock, pisteFetch: overpass, pisteBackoffMs: 20, overpassEndpoints: ['https://a.example/api', 'https://b.example/api'],
  });
  t.after(() => ctx.app.stop());
  const url = '/api/pistes/9/100/100';
  assert.equal((await ctx.call('GET', url)).status, 202);
  await ctx.app.pistes.idle();
  // Both servers tried, nothing stored, and the server is still fine.
  assert.equal(overpass.calls.length, 2);
  assert.equal(fs.existsSync(tileFile(ctx.dataDir, 100, 100)), false);
  const again = await ctx.call('GET', url);
  assert.equal(again.status, 202);
  assert.ok(Number(again.headers.get('retry-after')) > 60, 'waits before asking Overpass again');
  assert.equal(overpass.calls.length, 2);
  assert.equal((await ctx.call('GET', '/health')).status, 200);

  // Later, a clean empty answer.
  fail = false;
  clock.now += 31 * 60 * 1000;
  assert.equal((await ctx.call('GET', url)).status, 202);
  await ctx.app.pistes.idle();
  const empty = await ctx.call('GET', url);
  assert.equal(empty.status, 200);
  assert.deepEqual(empty.json.ways, []);
  assert.deepEqual(empty.json.places, []);
  assert.equal(empty.json.v, 1);
});

test('Overpass refusing (429, errors, garbage) never crashes the server and backs off', async (t) => {
  const overpass = fakeOverpass((_, n) => (n === 1 ? new Response('rate limited', { status: 429 })
    : n === 2 ? new Response('<html>busy</html>', { status: 200 }) : (() => { throw new Error('socket hang up'); })()));
  const logs = [];
  const ctx = await pistesApp({ pisteFetch: overpass, log: (m) => logs.push(m), pisteBackoffMs: 50 });
  t.after(() => ctx.app.stop());
  assert.equal((await ctx.call('GET', '/api/pistes/9/1/1')).status, 202);
  await ctx.app.pistes.idle();
  assert.equal(overpass.calls.length, 3);
  assert.equal(ctx.app.pistes.stats.failed, 1);
  assert.ok(logs.some((m) => /tile 1\/1 failed .*429.*next request in/.test(m)), logs.join('\n'));
  assert.equal((await ctx.call('GET', '/health')).status, 200);
});

test('coordinates out of range, other zooms and other methods are refused', async (t) => {
  const overpass = fakeOverpass();
  const ctx = await pistesApp({ pisteFetch: overpass });
  t.after(() => ctx.app.stop());
  for (const p of ['/api/pistes/9/512/0', '/api/pistes/9/0/512', '/api/pistes/9/-1/2', '/api/pistes/10/1/1', '/api/pistes/8/1/1',
    '/api/pistes/9/1', '/api/pistes/9/1/2/3', '/api/pistes/9/1a/2', '/api/pistes/9/1.5/2', '/api/pistes/9/1000/2', '/api/pistes']) {
    const r = await ctx.call('GET', p);
    assert.equal(r.status, 404, p);
    assert.equal(r.json.error, 'not_found', p);
  }
  assert.equal((await ctx.call('POST', '/api/pistes/9/1/1', { body: {} })).status, 405);
  assert.equal((await ctx.call('DELETE', '/api/pistes/9/1/1')).status, 405);
  // The edges of the grid are fine.
  assert.equal((await ctx.call('GET', '/api/pistes/9/0/0')).status, 202);
  assert.equal((await ctx.call('GET', '/api/pistes/9/511/511')).status, 202);
  await ctx.app.pistes.idle();
  assert.equal(overpass.calls.length, 2);
});

test('the queue is bounded: past it the server says busy, with Retry-After', async (t) => {
  const overpass = fakeOverpass();
  const ctx = await pistesApp({ pisteFetch: overpass, pisteMaxQueue: 2 });
  t.after(() => ctx.app.stop());
  const release = overpass.hold();
  // The first is being fetched at once; two wait; the fourth does not fit.
  for (const x of [1, 2, 3]) assert.equal((await ctx.call('GET', `/api/pistes/9/${x}/1`)).status, 202);
  assert.equal(ctx.app.pistes.queued, 2);
  const full = await ctx.call('GET', '/api/pistes/9/4/1');
  assert.equal(full.status, 503);
  assert.equal(full.json.status, 'busy');
  assert.ok(Number(full.headers.get('retry-after')) > 0);
  // One already waiting is still answered 202, with its place in the queue.
  const waiting = await ctx.call('GET', '/api/pistes/9/3/1');
  assert.equal(waiting.status, 202);
  release();
  await ctx.app.pistes.idle();
  assert.deepEqual(overpass.calls.map((c) => c.bbox), [1, 2, 3].map((x) => pisteTileBounds(x, 1)));
});

test('one address cannot queue the whole world', async (t) => {
  const overpass = fakeOverpass();
  const ctx = await pistesApp({ pisteFetch: overpass, ratePisteAsk: [3, 60 * 1000] });
  t.after(() => ctx.app.stop());
  const release = overpass.hold();
  for (const x of [1, 2, 3]) assert.equal((await ctx.call('GET', `/api/pistes/9/${x}/1`, { ip: '203.0.113.9' })).status, 202);
  const r = await ctx.call('GET', '/api/pistes/9/4/1', { ip: '203.0.113.9' });
  assert.equal(r.status, 429);
  assert.ok(Number(r.headers.get('retry-after')) > 0);
  // Someone else still can.
  assert.equal((await ctx.call('GET', '/api/pistes/9/4/1', { ip: '198.51.100.1' })).status, 202);
  release();
  await ctx.app.pistes.idle();
});

test('a tile older than the refresh age is served as it is and fetched again', async (t) => {
  const overpass = fakeOverpass();
  const ctx = await pistesApp({ pisteFetch: overpass });
  t.after(() => ctx.app.stop());
  const old = { v: 1, bounds: pisteTileBounds(X, Y), ways: [{ id: 99, k: 'p', n: 'Old', d: 'easy', c: [45.3, 6.5, 45.31, 6.51] }], places: [] };
  putTile(ctx.dataDir, X, Y, old, ctx.clock.now - 40 * DAY);
  const r = await ctx.call('GET', `/api/pistes/9/${X}/${Y}`);
  assert.equal(r.status, 200);
  assert.equal(r.json.ways[0].n, 'Old');
  await ctx.app.pistes.idle();
  assert.equal(overpass.calls.length, 1);
  const fresh = await ctx.call('GET', `/api/pistes/9/${X}/${Y}`);
  assert.equal(fresh.json.ways[0].n, 'Jérusalem');
  assert.notEqual(fresh.headers.get('etag'), r.headers.get('etag'));
  assert.ok(Math.abs(fs.statSync(tileFile(ctx.dataDir, X, Y)).mtimeMs - ctx.clock.now) < 2000);
  // A fresh tile is not fetched again.
  await ctx.call('GET', `/api/pistes/9/${X}/${Y}`);
  await ctx.app.pistes.idle();
  assert.equal(overpass.calls.length, 1);
});

test('old tiles found on disk at start are refreshed after everything else', async (t) => {
  const overpass = fakeOverpass();
  const ctx = await pistesApp({ pisteFetch: overpass });
  const body = { v: 1, bounds: pisteTileBounds(7, 7), ways: [], places: [] };
  putTile(ctx.dataDir, 7, 7, body, ctx.clock.now - 31 * DAY);
  putTile(ctx.dataDir, 8, 7, body, ctx.clock.now - 2 * DAY);
  await ctx.app.stop();
  const again = await pistesApp({ pisteFetch: overpass, dataDir: ctx.dataDir });
  t.after(() => again.app.stop());
  await again.app.pistes.idle();
  await again.app.pistes.rescan();
  await again.app.pistes.idle();
  assert.deepEqual(overpass.calls.map((c) => c.bbox), [pisteTileBounds(7, 7)]);
});

test('seeding is off unless switched on; on, it fills the boxes, skips what is held and puts asked-for tiles first', async (t) => {
  const quiet = fakeOverpass();
  const off = await startApp({ pisteFetch: quiet });
  await new Promise((r) => setTimeout(r, 50));
  await off.app.pistes.idle();
  assert.equal(quiet.calls.length, 0, 'no Overpass request from a test server by default');
  await off.app.stop();

  const area = [['Les Menuires', 45.2, 6.4, 45.4, 6.7]];
  const seeded = pisteSeedTiles(area);
  assert.ok(seeded.length >= 1 && seeded.length <= 4);
  assert.ok(pisteSeedTiles().length > 300, 'the Europe list covers hundreds of tiles');
  const overpass = fakeOverpass(() => ({ elements: [] }));
  const release = overpass.hold();
  const ctx = await pistesApp({ pisteFetch: overpass, pisteSeed: true, pisteSeedAreas: [...area, ['Far', 60, 10, 60.1, 10.1]] });
  t.after(() => ctx.app.stop());
  const held = pisteSeedTiles([['Far', 60, 10, 60.1, 10.1]])[0];
  putTile(ctx.dataDir, held.x, held.y, { v: 1, bounds: pisteTileBounds(held.x, held.y), ways: [], places: [] });
  // Wait for the first seed request, then ask for a tile of our own.
  while (overpass.calls.length === 0) await new Promise((r) => setTimeout(r, 5));
  assert.equal((await ctx.call('GET', '/api/pistes/9/1/1')).status, 202);
  release();
  await ctx.app.pistes.idle();
  const order = overpass.calls.map((c) => c.bbox.join());
  assert.equal(order[0], pisteTileBounds(seeded[0].x, seeded[0].y).join());
  assert.equal(order[1], pisteTileBounds(1, 1).join(), 'the tile asked for goes before the rest of the seeding');
  assert.equal(order.length, seeded.length + 1, 'the tile already held is not fetched');
  for (const s of seeded) assert.ok(fs.existsSync(tileFile(ctx.dataDir, s.x, s.y)));
});

test('the rest of the server is unchanged; switched off, piste tiles are a plain 404', async (t) => {
  const ctx = await pistesApp({ pisteFetch: fakeOverpass() });
  t.after(() => ctx.app.stop());
  const g = await createAndJoin(ctx);
  const list = await g.members();
  assert.equal(list.status, 200);
  assert.deepEqual(list.json.features, FEATURES);
  assert.ok(FEATURES.includes('pistes'));
  assert.equal((await ctx.call('GET', '/health')).text, '{"ok":true}');
  assert.equal((await ctx.call('GET', '/api/nothing')).status, 404);

  const off = await startApp({ pistes: false });
  t.after(() => off.app.stop());
  const r = await off.call('GET', `/api/pistes/9/${X}/${Y}`);
  assert.equal(r.status, 404);
  assert.equal(r.json.error, 'not_found');
  const g2 = await createAndJoin(off);
  assert.equal((await g2.members()).json.features.includes('pistes'), false);
});
