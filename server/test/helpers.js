'use strict';
// Shared by the test files: start a server on a random port with a clock the
// test controls.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const current = require('../server.js');

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;

function tmpDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'ski-server-test-'));
}

/**
 * Start an app. [createApp] defaults to the current server; pass the frozen
 * one from fixtures/server-v1.js to get the previous version.
 */
async function startApp(overrides = {}, createApp = current.createApp) {
  const clock = overrides.clock || { now: 1_800_000_000_000 };
  const dataDir = overrides.dataDir || tmpDir();
  const options = { ...overrides };
  delete options.clock;
  const app = createApp({
    port: 0,
    dataDir,
    now: () => clock.now,
    log: () => {},
    snapshotIntervalMs: 0,
    purgeIntervalMs: 0,
    ...options,
  });
  const port = await app.start();
  const base = `http://127.0.0.1:${port}`;

  /** JSON request. Returns {status, json, headers}. */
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
    const text = await res.text();
    let json = null;
    try { json = JSON.parse(text); } catch (_) { /* not JSON */ }
    return { status: res.status, json, text, headers: res.headers };
  }

  /**
   * A request whose body, answer or both are bytes rather than JSON (a
   * backed-up day). [bytes] is sent as it is. Returns {status, json, body
   * (a Buffer), headers}.
   */
  async function callBytes(method, urlPath, { bytes, token, ip, type = 'application/gzip' } = {}) {
    const headers = {};
    if (bytes !== undefined) headers['content-type'] = type;
    if (token) headers.authorization = `Bearer ${token}`;
    if (ip) headers['x-real-ip'] = ip;
    const res = await fetch(base + urlPath, { method, headers, body: bytes });
    const body = Buffer.from(await res.arrayBuffer());
    let json = null;
    try { json = JSON.parse(body.toString('utf8')); } catch (_) { /* not JSON */ }
    return { status: res.status, json, body, headers: res.headers };
  }

  return { app, clock, base, call, callBytes, dataDir };
}

function pos(t, extra = {}) {
  return { t, lat: 45.325, lon: 6.54, alt: 2100, speed: 12.5, heading: 180, accuracy: 6, state: 'skiing', battery: 80, ...extra };
}

/** A group with two members, Max (creator) and Sam. */
async function createAndJoin(ctx) {
  const created = await ctx.call('POST', '/api/groups', { body: { name: 'Max', groupName: 'Menuires crew' } });
  assert.equal(created.status, 201);
  const joined = await ctx.call('POST', '/api/groups/join', { body: { code: created.json.code, name: 'Sam' } });
  assert.equal(joined.status, 200);
  const code = created.json.code;
  const token = created.json.groupToken;
  const memberUrl = (m, tail = '') => `/api/groups/${code}/members/${m.memberId}${tail}`;
  /** A request as member [m] (group token + member secret). */
  const as = (m, method, tail, body) => ctx.call(method, memberUrl(m, tail), { token, secret: m.memberSecret, body });
  const members = (query = '') => ctx.call('GET', `/api/groups/${code}/members${query}`, { token });
  return { created: created.json, joined: joined.json, code, token, as, members };
}

module.exports = { MIN, HOUR, DAY, tmpDir, startApp, pos, createAndJoin };
