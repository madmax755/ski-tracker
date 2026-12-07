'use strict';
// FROZEN COPY, FOR COMPATIBILITY TESTS ONLY. Do not edit and do not deploy.
//
// This is the server exactly as it was deployed before trails-since, day stats,
// meet-up points, quick statuses and the invite page were added. The tests run
// it to prove that a current client behaves against an old server and that
// snapshots move between the two versions in both directions.
//
// Fall Line: Ski Tracker friend-location server.
// Zero npm dependencies: node:http, node:crypto, node:fs, node:path only. Node 20+.
//
// See README.md for the HTTP API.

const http = require('node:http');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;

const DEFAULTS = {
  host: '127.0.0.1',
  port: 3077,
  dataDir: './data',
  trustProxy: true, // use X-Real-IP (set by nginx) for rate limiting
  maxBodyBytes: 64 * 1024,
  maxBatch: 20, // positions per POST
  maxNameLen: 32,
  maxGroupNameLen: 40,
  maxMembersPerGroup: 30,
  maxGroups: 5000,
  trailMs: 15 * MIN,
  maxTrailPoints: 60,
  positionTtlMs: 2 * HOUR,
  memberIdleMs: 3 * DAY,
  groupIdleMs: 14 * DAY,
  snapshotIntervalMs: 30 * 1000,
  purgeIntervalMs: 60 * 1000,
  // Rate limits: [max events, window ms] per client IP.
  rateCreate: [10, HOUR],
  rateJoin: [30, 10 * MIN],
  rateAuthFail: [60, 10 * MIN],
  rateGeneral: [600, MIN],
  now: () => Date.now(),
  log: (msg) => console.log(`${new Date().toISOString()} ${msg}`),
};

// Crockford base32 without I, L, O, U.
const CODE_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const STATES = new Set(['idle', 'skiing', 'lift', 'unknown']);

function randomCode(len = 8) {
  const bytes = crypto.randomBytes(len);
  let out = '';
  for (let i = 0; i < len; i++) out += CODE_ALPHABET[bytes[i] & 31];
  return out;
}

/** Normalise user-typed code: upper-case, strip separators, map look-alikes. */
function normaliseCode(input) {
  if (typeof input !== 'string') return null;
  let s = input.toUpperCase().replace(/[\s\-_]/g, '');
  s = s.replace(/O/g, '0').replace(/[IL]/g, '1').replace(/U/g, 'V');
  if (s.length !== 8) return null;
  for (const ch of s) if (!CODE_ALPHABET.includes(ch)) return null;
  return s;
}

function formatCode(code) {
  return `${code.slice(0, 4)}-${code.slice(4)}`;
}

function randomToken(bytes = 24) {
  return crypto.randomBytes(bytes).toString('base64url');
}

function sha256(s) {
  return crypto.createHash('sha256').update(String(s)).digest('hex');
}

function safeEqualHex(a, b) {
  const ba = Buffer.from(String(a), 'hex');
  const bb = Buffer.from(String(b), 'hex');
  if (ba.length !== bb.length || ba.length === 0) return false;
  return crypto.timingSafeEqual(ba, bb);
}

class HttpError extends Error {
  constructor(status, code, message) {
    super(message || code);
    this.status = status;
    this.code = code;
  }
}

function cleanName(value, maxLen) {
  if (typeof value !== 'string') return null;
  // Strip control characters, collapse whitespace.
  const s = value.replace(/[\u0000-\u001f\u007f-\u009f]/g, ' ').replace(/\s+/g, ' ').trim();
  if (s.length === 0) return null;
  return Array.from(s).slice(0, maxLen).join('');
}

function num(v, min, max) {
  return typeof v === 'number' && Number.isFinite(v) && v >= min && v <= max;
}

function optNum(v, min, max, decimals) {
  if (v === null || v === undefined) return null;
  if (!num(v, min, max)) return undefined; // invalid
  const f = 10 ** decimals;
  return Math.round(v * f) / f;
}

/** Validate one position. Returns a clean object or throws HttpError. */
function cleanPosition(p, now) {
  if (!p || typeof p !== 'object' || Array.isArray(p)) {
    throw new HttpError(400, 'bad_position', 'position must be an object');
  }
  if (!num(p.lat, -90, 90) || !num(p.lon, -180, 180)) {
    throw new HttpError(400, 'bad_position', 'lat/lon out of range');
  }
  if (!num(p.t, 0, 8.64e15)) throw new HttpError(400, 'bad_position', 't must be epoch ms');
  const out = {
    // Never accept timestamps from the future (bad phone clocks).
    t: Math.min(Math.round(p.t), now),
    lat: Math.round(p.lat * 1e6) / 1e6,
    lon: Math.round(p.lon * 1e6) / 1e6,
    alt: optNum(p.alt, -1000, 10000, 1),
    speed: optNum(p.speed, 0, 200, 2),
    heading: optNum(p.heading, 0, 360, 1),
    accuracy: optNum(p.accuracy, 0, 100000, 1),
    battery: optNum(p.battery, 0, 100, 0),
    state: 'unknown',
  };
  for (const k of ['alt', 'speed', 'heading', 'accuracy', 'battery']) {
    if (out[k] === undefined) throw new HttpError(400, 'bad_position', `${k} out of range`);
  }
  if (p.state !== undefined && p.state !== null) {
    if (typeof p.state !== 'string' || !STATES.has(p.state)) {
      throw new HttpError(400, 'bad_position', 'state must be idle|skiing|lift|unknown');
    }
    out.state = p.state;
  }
  return out;
}

class RateLimiter {
  constructor(now) {
    this.now = now;
    this.buckets = new Map(); // key -> {count, resetAt}
  }

  /** Count one event. Returns true if allowed. */
  hit(kind, ip, [max, windowMs]) {
    const key = `${kind}|${ip}`;
    const now = this.now();
    let b = this.buckets.get(key);
    if (!b || b.resetAt <= now) {
      b = { count: 0, resetAt: now + windowMs };
      this.buckets.set(key, b);
    }
    b.count++;
    return b.count <= max;
  }

  /** True if the bucket is already exhausted (does not count an event). */
  blocked(kind, ip, [max]) {
    const b = this.buckets.get(`${kind}|${ip}`);
    return !!b && b.resetAt > this.now() && b.count >= max;
  }

  sweep() {
    const now = this.now();
    for (const [k, b] of this.buckets) if (b.resetAt <= now) this.buckets.delete(k);
  }
}

class Store {
  constructor(cfg) {
    this.cfg = cfg;
    this.groups = new Map(); // code -> group
    this.dirty = false;
  }

  get file() {
    return path.join(this.cfg.dataDir, 'state.json');
  }

  load() {
    let raw;
    try {
      raw = fs.readFileSync(this.file, 'utf8');
    } catch (e) {
      if (e.code === 'ENOENT') return 0;
      throw e;
    }
    let data;
    try {
      data = JSON.parse(raw);
    } catch (e) {
      // Keep the corrupt file for inspection and start empty rather than crash-looping.
      const bad = `${this.file}.corrupt-${this.cfg.now()}`;
      try { fs.renameSync(this.file, bad); } catch (_) { /* ignore */ }
      this.cfg.log(`state file was corrupt, moved to ${bad}`);
      return 0;
    }
    if (!data || !Array.isArray(data.groups)) return 0;
    for (const g of data.groups) {
      if (!g || typeof g.code !== 'string' || typeof g.tokenHash !== 'string') continue;
      const group = {
        code: g.code,
        name: typeof g.name === 'string' ? g.name : '',
        tokenHash: g.tokenHash,
        token: typeof g.token === 'string' ? g.token : null,
        createdAt: g.createdAt || 0,
        lastActive: g.lastActive || 0,
        members: new Map(),
      };
      for (const m of Array.isArray(g.members) ? g.members : []) {
        if (!m || typeof m.id !== 'string' || typeof m.secretHash !== 'string') continue;
        group.members.set(m.id, {
          id: m.id,
          name: typeof m.name === 'string' ? m.name : '?',
          secretHash: m.secretHash,
          joinedAt: m.joinedAt || 0,
          lastSeen: m.lastSeen || 0,
          state: STATES.has(m.state) ? m.state : 'unknown',
          battery: typeof m.battery === 'number' ? m.battery : null,
          position: m.position && typeof m.position === 'object' ? m.position : null,
          trail: Array.isArray(m.trail) ? m.trail : [],
        });
      }
      this.groups.set(group.code, group);
    }
    return this.groups.size;
  }

  serialise() {
    const groups = [];
    for (const g of this.groups.values()) {
      groups.push({
        code: g.code,
        name: g.name,
        tokenHash: g.tokenHash,
        token: g.token,
        createdAt: g.createdAt,
        lastActive: g.lastActive,
        members: Array.from(g.members.values()),
      });
    }
    return JSON.stringify({ version: 1, savedAt: this.cfg.now(), groups });
  }

  /** Atomic snapshot: write temp file, fsync, rename over the old one. */
  saveSync() {
    fs.mkdirSync(this.cfg.dataDir, { recursive: true });
    const tmp = `${this.file}.tmp-${process.pid}`;
    const fd = fs.openSync(tmp, 'w', 0o600);
    try {
      fs.writeSync(fd, this.serialise());
      fs.fsyncSync(fd);
    } finally {
      fs.closeSync(fd);
    }
    fs.renameSync(tmp, this.file);
    this.dirty = false;
  }

  /** Drop stale data. Returns counts of what was removed. */
  purge() {
    const now = this.cfg.now();
    const { positionTtlMs, memberIdleMs, groupIdleMs, trailMs } = this.cfg;
    const removed = { positions: 0, members: 0, groups: 0 };
    for (const [code, g] of this.groups) {
      if (now - g.lastActive > groupIdleMs) {
        this.groups.delete(code);
        removed.groups++;
        continue;
      }
      for (const [id, m] of g.members) {
        if (now - Math.max(m.lastSeen, m.joinedAt) > memberIdleMs) {
          g.members.delete(id);
          removed.members++;
          continue;
        }
        if (m.position && now - m.position.t > positionTtlMs) {
          m.position = null;
          m.trail = [];
          removed.positions++;
        } else if (m.trail.length) {
          const before = m.trail.length;
          m.trail = m.trail.filter((p) => now - p.t <= trailMs);
          if (m.trail.length !== before) this.dirty = true;
        }
      }
    }
    if (removed.positions || removed.members || removed.groups) this.dirty = true;
    return removed;
  }
}

function createApp(options = {}) {
  const cfg = { ...DEFAULTS, ...options };
  const store = new Store(cfg);
  const limiter = new RateLimiter(cfg.now);

  function clientIp(req) {
    if (cfg.trustProxy) {
      const real = req.headers['x-real-ip'];
      if (typeof real === 'string' && real.length > 0 && real.length <= 64) return real.trim();
    }
    return req.socket.remoteAddress || 'unknown';
  }

  function readBody(req) {
    return new Promise((resolve, reject) => {
      const declared = Number(req.headers['content-length']);
      if (Number.isFinite(declared) && declared > cfg.maxBodyBytes) {
        reject(new HttpError(413, 'body_too_large', `body larger than ${cfg.maxBodyBytes} bytes`));
        return;
      }
      const chunks = [];
      let size = 0;
      let failed = false;
      req.on('data', (c) => {
        if (failed) return;
        size += c.length;
        if (size > cfg.maxBodyBytes) {
          failed = true;
          reject(new HttpError(413, 'body_too_large', `body larger than ${cfg.maxBodyBytes} bytes`));
          return;
        }
        chunks.push(c);
      });
      req.on('end', () => {
        if (failed) return;
        if (size === 0) return resolve({});
        try {
          const v = JSON.parse(Buffer.concat(chunks).toString('utf8'));
          if (!v || typeof v !== 'object' || Array.isArray(v)) {
            return reject(new HttpError(400, 'bad_json', 'body must be a JSON object'));
          }
          resolve(v);
        } catch (_) {
          reject(new HttpError(400, 'bad_json', 'body is not valid JSON'));
        }
      });
      req.on('error', (e) => { if (!failed) reject(e); });
    });
  }

  function bearer(req) {
    const h = req.headers.authorization;
    if (typeof h !== 'string') return null;
    const m = /^Bearer\s+(\S+)$/i.exec(h);
    return m ? m[1] : null;
  }

  function authFail(ip, status, code, message) {
    limiter.hit('authfail', ip, cfg.rateAuthFail);
    return new HttpError(status, code, message);
  }

  /** Look up the group and check the group token. Same error for unknown group and bad token. */
  function requireGroup(req, ip, rawCode) {
    if (limiter.blocked('authfail', ip, cfg.rateAuthFail)) {
      throw new HttpError(429, 'rate_limited', 'too many failed attempts, try later');
    }
    const code = normaliseCode(rawCode);
    const token = bearer(req);
    const group = code ? store.groups.get(code) : null;
    if (!token) throw authFail(ip, 401, 'unauthorized', 'missing group token');
    if (!group || !safeEqualHex(sha256(token), group.tokenHash)) {
      throw authFail(ip, 403, 'forbidden', 'unknown group or wrong group token');
    }
    return group;
  }

  function requireMember(req, ip, group, memberId) {
    const secret = req.headers['x-member-secret'];
    const member = group.members.get(memberId);
    if (typeof secret !== 'string' || secret.length === 0) {
      throw authFail(ip, 401, 'unauthorized', 'missing member secret');
    }
    if (!member || !safeEqualHex(sha256(secret), member.secretHash)) {
      // 403 + member_gone lets a client that was purged know it must re-join.
      throw authFail(ip, 403, member ? 'forbidden' : 'member_gone', 'unknown member or wrong member secret');
    }
    return member;
  }

  function publicMember(m, withTrail) {
    const out = {
      id: m.id,
      name: m.name,
      lastSeen: m.lastSeen || null,
      state: m.state,
      battery: m.battery,
      position: m.position,
    };
    if (withTrail) out.trail = m.trail;
    return out;
  }

  function membersPayload(group, withTrail) {
    return {
      serverTime: cfg.now(),
      group: { code: formatCode(group.code), name: group.name },
      members: Array.from(group.members.values())
        .sort((a, b) => a.joinedAt - b.joinedAt)
        .map((m) => publicMember(m, withTrail)),
    };
  }

  function addMember(group, name) {
    if (group.members.size >= cfg.maxMembersPerGroup) {
      throw new HttpError(409, 'group_full', `group already has ${cfg.maxMembersPerGroup} members`);
    }
    const now = cfg.now();
    const secret = randomToken(18);
    let id;
    do { id = crypto.randomBytes(6).toString('hex'); } while (group.members.has(id));
    const member = {
      id,
      name,
      secretHash: sha256(secret),
      joinedAt: now,
      lastSeen: now,
      state: 'unknown',
      battery: null,
      position: null,
      trail: [],
    };
    group.members.set(id, member);
    group.lastActive = now;
    store.dirty = true;
    return { member, secret };
  }

  // ---- handlers ----

  async function handleCreate(req, ip) {
    if (!limiter.hit('create', ip, cfg.rateCreate)) {
      throw new HttpError(429, 'rate_limited', 'too many groups created from this address');
    }
    const body = await readBody(req);
    const groupName = body.groupName === undefined ? 'Ski group' : cleanName(body.groupName, cfg.maxGroupNameLen);
    if (!groupName) throw new HttpError(400, 'bad_group_name', 'groupName must be a non-empty string');
    let name = null;
    if (body.name !== undefined) {
      name = cleanName(body.name, cfg.maxNameLen);
      if (!name) throw new HttpError(400, 'bad_name', 'name must be a non-empty string');
    }
    if (store.groups.size >= cfg.maxGroups) throw new HttpError(503, 'server_full', 'too many groups');
    const now = cfg.now();
    let code;
    do { code = randomCode(8); } while (store.groups.has(code));
    const token = randomToken(24);
    // The group token is handed to anyone who joins with the code, so it has to be
    // recoverable: it is kept alongside its hash. The join code is the real secret.
    const group = {
      code, name: groupName, tokenHash: sha256(token), token, createdAt: now, lastActive: now, members: new Map(),
    };
    store.groups.set(code, group);
    store.dirty = true;
    const out = { code: formatCode(code), groupName, groupToken: token };
    if (name) {
      const { member, secret } = addMember(group, name);
      out.memberId = member.id;
      out.memberSecret = secret;
    }
    return [201, out];
  }

  async function handleJoin(req, ip) {
    if (!limiter.hit('join', ip, cfg.rateJoin)) {
      throw new HttpError(429, 'rate_limited', 'too many join attempts from this address');
    }
    const body = await readBody(req);
    const code = normaliseCode(body.code);
    if (!code) throw new HttpError(400, 'bad_code', 'code must be 8 characters like ABCD-1234');
    const name = cleanName(body.name, cfg.maxNameLen);
    if (!name) throw new HttpError(400, 'bad_name', 'name must be a non-empty string');
    const group = store.groups.get(code);
    if (!group) throw new HttpError(404, 'no_such_group', 'no group with that code');
    const { member, secret } = addMember(group, name);
    return [200, {
      code: formatCode(code),
      groupName: group.name,
      groupToken: group.token,
      memberId: member.id,
      memberSecret: secret,
    }];
  }

  function handleMembers(req, ip, rawCode, url) {
    const group = requireGroup(req, ip, rawCode);
    // Reads deliberately do not refresh lastActive: only member writes keep a group alive.
    return [200, membersPayload(group, url.searchParams.get('trail') === '1')];
  }

  async function handlePositions(req, ip, rawCode, memberId) {
    const group = requireGroup(req, ip, rawCode);
    const member = requireMember(req, ip, group, memberId);
    const body = await readBody(req);
    let list = body.positions;
    if (list === undefined && body.position !== undefined) list = [body.position];
    if (!Array.isArray(list) || list.length === 0) {
      throw new HttpError(400, 'bad_positions', 'positions must be a non-empty array');
    }
    if (list.length > cfg.maxBatch) {
      throw new HttpError(400, 'batch_too_large', `at most ${cfg.maxBatch} positions per request`);
    }
    const now = cfg.now();
    const clean = list.map((p) => cleanPosition(p, now));
    clean.sort((a, b) => a.t - b.t);
    const latest = clean[clean.length - 1];

    member.lastSeen = now;
    group.lastActive = now;
    // State and battery describe "now", so always take them from the newest item sent.
    member.state = latest.state;
    if (latest.battery !== null) member.battery = latest.battery;
    if (now - latest.t <= cfg.positionTtlMs && (!member.position || latest.t >= member.position.t)) {
      member.position = latest;
    }
    // Trail: recent fixes only, de-duplicated by timestamp, oldest first.
    const seen = new Set(member.trail.map((p) => p.t));
    for (const p of clean) {
      if (now - p.t > cfg.trailMs || seen.has(p.t)) continue;
      seen.add(p.t);
      member.trail.push({ t: p.t, lat: p.lat, lon: p.lon, state: p.state });
    }
    member.trail.sort((a, b) => a.t - b.t);
    member.trail = member.trail.filter((p) => now - p.t <= cfg.trailMs).slice(-cfg.maxTrailPoints);
    store.dirty = true;
    // The reply doubles as a members poll so a tracking client needs one request per cycle.
    return [200, { ok: true, accepted: clean.length, ...membersPayload(group, false) }];
  }

  async function handleRename(req, ip, rawCode, memberId) {
    const group = requireGroup(req, ip, rawCode);
    const member = requireMember(req, ip, group, memberId);
    const body = await readBody(req);
    const name = cleanName(body.name, cfg.maxNameLen);
    if (!name) throw new HttpError(400, 'bad_name', 'name must be a non-empty string');
    member.name = name;
    member.lastSeen = cfg.now();
    group.lastActive = member.lastSeen;
    store.dirty = true;
    return [200, { ok: true, name }];
  }

  function handleLeave(req, ip, rawCode, memberId) {
    const group = requireGroup(req, ip, rawCode);
    requireMember(req, ip, group, memberId);
    group.members.delete(memberId);
    store.dirty = true;
    return [200, { ok: true }];
  }

  async function route(req, ip) {
    const url = new URL(req.url, 'http://localhost');
    const parts = url.pathname.split('/').filter(Boolean);
    const method = req.method;

    if (parts.length === 1 && parts[0] === 'health') {
      if (method !== 'GET' && method !== 'HEAD') throw new HttpError(405, 'method_not_allowed');
      return [200, { ok: true }];
    }
    if (!limiter.hit('general', ip, cfg.rateGeneral)) {
      throw new HttpError(429, 'rate_limited', 'too many requests');
    }
    if (parts[0] === 'api' && parts[1] === 'groups') {
      if (parts.length === 2) {
        if (method !== 'POST') throw new HttpError(405, 'method_not_allowed');
        return handleCreate(req, ip);
      }
      if (parts.length === 3 && parts[2] === 'join') {
        if (method !== 'POST') throw new HttpError(405, 'method_not_allowed');
        return handleJoin(req, ip);
      }
      if (parts.length === 4 && parts[3] === 'members') {
        if (method !== 'GET') throw new HttpError(405, 'method_not_allowed');
        return handleMembers(req, ip, parts[2], url);
      }
      if (parts.length === 5 && parts[3] === 'members') {
        if (method === 'DELETE') return handleLeave(req, ip, parts[2], parts[4]);
        if (method === 'PATCH' || method === 'PUT') return handleRename(req, ip, parts[2], parts[4]);
        throw new HttpError(405, 'method_not_allowed');
      }
      if (parts.length === 6 && parts[3] === 'members' && parts[5] === 'positions') {
        if (method !== 'POST') throw new HttpError(405, 'method_not_allowed');
        return handlePositions(req, ip, parts[2], parts[4]);
      }
    }
    throw new HttpError(404, 'not_found', 'no such endpoint');
  }

  function send(res, status, obj) {
    const body = JSON.stringify(obj);
    res.writeHead(status, {
      'Content-Type': 'application/json; charset=utf-8',
      'Content-Length': Buffer.byteLength(body),
      'Cache-Control': 'no-store',
    });
    res.end(body);
  }

  const server = http.createServer((req, res) => {
    const ip = clientIp(req);
    route(req, ip).then(
      ([status, obj]) => send(res, status, obj),
      (err) => {
        if (err instanceof HttpError) {
          // The request body may be unread (e.g. 413): close so the socket is not reused.
          if (err.status === 413) res.setHeader('Connection', 'close');
          send(res, err.status, { error: err.code, message: err.message });
        } else {
          cfg.log(`internal error: ${err && err.stack ? err.stack : err}`);
          send(res, 500, { error: 'internal', message: 'internal error' });
        }
      },
    );
  });
  server.requestTimeout = 30 * 1000;
  server.headersTimeout = 15 * 1000;
  server.keepAliveTimeout = 65 * 1000;

  const timers = [];

  function maintenance() {
    const removed = store.purge();
    limiter.sweep();
    if (removed.groups || removed.members) {
      cfg.log(`purged ${removed.groups} groups, ${removed.members} members, ${removed.positions} positions`);
    }
    return removed;
  }

  function snapshot() {
    if (!store.dirty) return false;
    try {
      store.saveSync();
      return true;
    } catch (e) {
      cfg.log(`snapshot failed: ${e.message}`);
      return false;
    }
  }

  return {
    cfg,
    store,
    server,
    purge: maintenance,
    snapshot,
    /** Load state, start timers and listen. Resolves with the bound port. */
    start() {
      const n = store.load();
      maintenance();
      if (cfg.purgeIntervalMs > 0) timers.push(setInterval(maintenance, cfg.purgeIntervalMs));
      if (cfg.snapshotIntervalMs > 0) timers.push(setInterval(snapshot, cfg.snapshotIntervalMs));
      for (const t of timers) t.unref();
      return new Promise((resolve, reject) => {
        server.once('error', reject);
        server.listen(cfg.port, cfg.host, () => {
          server.removeListener('error', reject);
          const { port } = server.address();
          cfg.log(`ski-tracker server listening on ${cfg.host}:${port}, ${n} groups loaded from ${cfg.dataDir}`);
          resolve(port);
        });
      });
    },
    /** Stop timers, write a final snapshot and close the listener. */
    stop() {
      for (const t of timers) clearInterval(t);
      timers.length = 0;
      snapshot();
      return new Promise((resolve) => {
        server.close(() => resolve());
        if (typeof server.closeIdleConnections === 'function') server.closeIdleConnections();
      });
    },
  };
}

function envInt(name, fallback) {
  const v = process.env[name];
  if (v === undefined || v === '') return fallback;
  const n = Number(v);
  return Number.isFinite(n) ? n : fallback;
}

function main() {
  const app = createApp({
    host: process.env.HOST || DEFAULTS.host,
    port: envInt('PORT', DEFAULTS.port),
    dataDir: process.env.DATA_DIR || DEFAULTS.dataDir,
    trustProxy: process.env.TRUST_PROXY !== '0',
    maxMembersPerGroup: envInt('MAX_MEMBERS_PER_GROUP', DEFAULTS.maxMembersPerGroup),
    maxGroups: envInt('MAX_GROUPS', DEFAULTS.maxGroups),
  });
  let stopping = false;
  const shutdown = (sig) => {
    if (stopping) return;
    stopping = true;
    app.cfg.log(`${sig} received, saving and shutting down`);
    const force = setTimeout(() => process.exit(0), 5000);
    force.unref();
    app.stop().then(() => process.exit(0));
  };
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));
  app.start().catch((e) => {
    console.error(`failed to start: ${e.message}`);
    process.exit(1);
  });
}

if (require.main === module) main();

module.exports = { createApp, normaliseCode, formatCode, cleanPosition, DEFAULTS };
