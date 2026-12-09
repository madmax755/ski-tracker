'use strict';
// Fall Line: Ski Tracker friend-location server.
// Zero npm dependencies: node:http, node:crypto, node:fs, node:path, node:zlib, and
// node:net and node:tls for the optional mail of sign-in codes. Node 20+.
//
// See README.md for the HTTP API.

const http = require('node:http');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const net = require('node:net');
const tls = require('node:tls');
const zlib = require('node:zlib');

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
  // The day's numbers outlive the position: the leaderboard is read in the
  // evening, hours after the last lift. The app only counts today's.
  statsTtlMs: 36 * HOUR,
  memberIdleMs: 3 * DAY,
  groupIdleMs: 14 * DAY,
  snapshotIntervalMs: 30 * 1000,
  purgeIntervalMs: 60 * 1000,
  // Rate limits: [max events, window ms] per client IP.
  rateCreate: [10, HOUR],
  rateJoin: [30, 10 * MIN],
  rateAuthFail: [60, 10 * MIN],
  rateGeneral: [600, MIN],
  rateInvite: [60, 10 * MIN], // invite page views
  // Per member (not per IP: a chalet's phones share one address).
  rateMeetup: [20, 10 * MIN],
  rateStatus: [30, 10 * MIN],
  rateGroupName: [20, 10 * MIN],
  rateStatsAlone: [30, 10 * MIN],
  rateLiftSpeeds: [10, 10 * MIN],
  // Lift speeds learned from recorded rides: for every lift (OpenStreetMap
  // way id) the newest measurements, whoever sent them.
  maxLifts: 50000,
  maxLiftSamples: 30,
  maxLiftRides: 60, // rides per POST
  // Meet-up point: one per group, gone a few hours after it was set.
  maxLabelLen: 40,
  meetupTtlMs: 3 * HOUR,
  meetupAfterTimeMs: HOUR, // one with a time stays until this long after that time
  meetupMaxAheadMs: 12 * HOUR,
  // Quick status ("lunch at ..."): one per member, short-lived.
  maxStatusLen: 60,
  statusTtlMs: 30 * MIN,
  statusMaxTtlMs: 4 * HOUR,
  // Optional https link shown on the invite page as "Get the app".
  appUrl: '',
  // Optional Strava connection, {clientId, clientSecret}, from the
  // environment. Null keeps every /strava path a 404, as before.
  strava: null,
  stravaPendingMs: 15 * MIN,
  stravaMaxPending: 500,
  rateStrava: [60, 10 * MIN],
  // Optional accounts: sign-in with a code sent to an email address, and a
  // backup of ski days, one gzip-compressed GPX file per day. accountMail is
  // an async function ({to, subject, text}) that sends the code, set from
  // the environment. Null keeps every /api/account path a 404, as before.
  accountMail: null,
  accountCodeTtlMs: 10 * MIN,
  accountCodeTries: 5, // wrong tries before a code is void
  maxAccounts: 5000,
  maxAccountSessions: 10, // signed-in devices per account
  accountSessionIdleMs: 400 * DAY, // a session not used for this long is gone
  maxDeviceLen: 40,
  maxDayBytes: 1000 * 1000, // one day's file; nginx in front allows 1 MB bodies
  maxDays: 2000, // per account
  rateAccountCode: [10, HOUR], // codes asked for, per client IP
  rateAccountCodeEmail: [5, HOUR], // and per address, whoever asks
  // Per account: a first backup of a few seasons has to go through.
  rateAccountUpload: [600, 10 * MIN],
  // Piste tiles (GET /api/pistes/9/{x}/{y}): see createPistes.
  pistes: true,
  // Fill Europe's ski areas by itself. Off unless asked for (main() turns
  // it on unless PISTE_SEED=0), so tests never do it.
  pisteSeed: false,
  pisteSeedAreas: null, // [[name, s, w, n, e], ...]; null: EUROPE_SKI_AREAS
  pisteSpacingMs: 10 * 1000, // between two Overpass requests
  pisteBackoffMs: MIN, // first wait after a 429/504, doubled each time
  pisteMaxBackoffMs: 30 * MIN,
  pisteRetryFailedMs: 30 * MIN, // a tile that failed is not tried again before
  pisteRefreshMs: 30 * DAY, // older tiles are fetched again, after everything else
  pisteRescanMs: 6 * HOUR, // how often old tiles are looked for and seeding resumes
  pisteMaxQueue: 300, // tiles asked for and waiting
  ratePisteAsk: [120, 10 * MIN], // new tiles queued per IP
  pisteMaxAgeS: 7 * 24 * 3600, // Cache-Control max-age of a tile
  overpassEndpoints: null, // null: OVERPASS_ENDPOINTS
  overpassTimeoutMs: 200 * 1000,
  pisteUserAgent: 'FallLine-SkiTracker-server/1.0 (piste tiles; one request at a time)',
  pisteFetch: null, // stands in for fetch in tests
  now: () => Date.now(),
  log: (msg) => console.log(`${new Date().toISOString()} ${msg}`),
};

// Crockford base32 without I, L, O, U.
const CODE_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const STATES = new Set(['idle', 'skiing', 'lift', 'unknown']);
// Sent with every member list so a client can tell what this server can do
// (a server from before this list existed sends none).
const FEATURES = ['trail', 'stats', 'meetup', 'status', 'invite', 'groupname', 'statsalone', 'liftspeeds', 'pistes'];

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

/** SHA-256 of bytes (sha256 above takes text). */
function sha256Bytes(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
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

/**
 * A typed email address as an account is keyed by it: trimmed and in lower
 * case. Null for anything that cannot be one. ASCII only, and no spaces,
 * brackets or control characters, so it is safe in an SMTP command.
 */
function normaliseEmail(input) {
  if (typeof input !== 'string') return null;
  const s = input.trim().toLowerCase();
  if (s.length > 254) return null;
  const m = /^([a-z0-9.!#$%&'*+/=?^_`{|}~-]{1,64})@(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$/.exec(s);
  if (!m || m[1].startsWith('.') || m[1].endsWith('.') || m[1].includes('..')) return null;
  return s;
}

/** An address for the log: the first character and the domain. */
function maskEmail(email) {
  return `${email.slice(0, 1)}***${email.slice(email.lastIndexOf('@'))}`;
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

/** True for a calendar date written as the integer yyyymmdd. */
function validDay(v) {
  if (!Number.isInteger(v)) return false;
  const y = Math.floor(v / 10000);
  const m = Math.floor(v / 100) % 100;
  const d = v % 100;
  if (y < 2000 || y > 2199 || m < 1 || m > 12 || d < 1) return false;
  return d <= new Date(Date.UTC(y, m, 0)).getUTCDate();
}

/** Validate a member's day summary. Returns a clean object or throws HttpError. */
function cleanStats(s, now) {
  if (!s || typeof s !== 'object' || Array.isArray(s)) {
    throw new HttpError(400, 'bad_stats', 'stats must be an object');
  }
  if (!validDay(s.day)) throw new HttpError(400, 'bad_stats', 'day must be a date as yyyymmdd');
  const out = {
    day: s.day,
    runs: optNum(s.runs, 0, 999, 0),
    vertical: optNum(s.vertical, 0, 200000, 0),
    distance: optNum(s.distance, 0, 2000000, 0),
    topSpeed: optNum(s.topSpeed, 0, 200, 2),
    at: now,
  };
  for (const k of ['runs', 'vertical', 'distance', 'topSpeed']) {
    if (out[k] === undefined) throw new HttpError(400, 'bad_stats', `${k} out of range`);
  }
  return out;
}

/** A stored value read back from a snapshot: a finite number or the fallback. */
function storedNum(v, fallback = null) {
  return typeof v === 'number' && Number.isFinite(v) ? v : fallback;
}

function storedStats(s) {
  if (!s || typeof s !== 'object' || !validDay(s.day)) return null;
  return {
    day: s.day,
    runs: storedNum(s.runs),
    vertical: storedNum(s.vertical),
    distance: storedNum(s.distance),
    topSpeed: storedNum(s.topSpeed),
    at: storedNum(s.at, 0),
  };
}

function storedStatus(s) {
  if (!s || typeof s !== 'object' || typeof s.text !== 'string' || s.text.length === 0) return null;
  if (storedNum(s.expiresAt) === null) return null;
  return { text: s.text, at: storedNum(s.at, 0), expiresAt: s.expiresAt };
}

function storedMeetup(m) {
  if (!m || typeof m !== 'object' || !num(m.lat, -90, 90) || !num(m.lon, -180, 180)) return null;
  if (storedNum(m.expiresAt) === null) return null;
  return {
    lat: m.lat,
    lon: m.lon,
    label: typeof m.label === 'string' && m.label.length > 0 ? m.label : null,
    time: storedNum(m.time),
    by: typeof m.by === 'string' ? m.by : null,
    byName: typeof m.byName === 'string' ? m.byName : '?',
    at: storedNum(m.at, 0),
    expiresAt: m.expiresAt,
  };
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
    this.lifts = new Map(); // way id -> { at, v: [m/s, newest last] }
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
    // Absent in snapshots written before lift speeds were learned.
    for (const l of Array.isArray(data.lifts) ? data.lifts : []) {
      if (!Array.isArray(l) || l.length < 3 || !Number.isSafeInteger(l[0]) || !Number.isFinite(l[1])) continue;
      const v = l.slice(2).filter((x) => typeof x === 'number' && x >= 0.5 && x <= 15).slice(-this.cfg.maxLiftSamples);
      if (v.length) this.lifts.set(l[0], { at: l[1], v });
    }
    for (const g of data.groups) {
      if (!g || typeof g.code !== 'string' || typeof g.tokenHash !== 'string') continue;
      const group = {
        code: g.code,
        name: typeof g.name === 'string' ? g.name : '',
        tokenHash: g.tokenHash,
        token: typeof g.token === 'string' ? g.token : null,
        createdAt: g.createdAt || 0,
        lastActive: g.lastActive || 0,
        // Absent in snapshots written before meet-up points existed.
        meetup: storedMeetup(g.meetup),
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
          stats: storedStats(m.stats),
          status: storedStatus(m.status),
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
        meetup: g.meetup,
        members: Array.from(g.members.values()),
      });
    }
    // Still version 1: everything added since is optional, so the previous
    // server can load this file too (it ignores what it does not know).
    const lifts = [];
    for (const [id, l] of this.lifts) lifts.push([id, l.at, ...l.v]);
    return JSON.stringify({ version: 1, savedAt: this.cfg.now(), groups, lifts });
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
      if (g.meetup && g.meetup.expiresAt <= now) {
        g.meetup = null;
        this.dirty = true;
      }
      for (const [id, m] of g.members) {
        if (now - Math.max(m.lastSeen, m.joinedAt) > memberIdleMs) {
          g.members.delete(id);
          removed.members++;
          continue;
        }
        if (m.status && m.status.expiresAt <= now) {
          m.status = null;
          this.dirty = true;
        }
        // The day summary outlives the position (see statsTtlMs).
        if (m.stats && now - m.stats.at > this.cfg.statsTtlMs) {
          m.stats = null;
          this.dirty = true;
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

/** Best effort: make a rename in [dir] last through a power cut. */
function syncDir(dir) {
  try {
    const fd = fs.openSync(dir, 'r');
    try { fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
  } catch (_) { /* not every platform can sync a directory */ }
}

/** Write [data] to [file] so that it is there whole or not at all: temp file, fsync, rename. */
function writeFileAtomicSync(file, data) {
  const tmp = `${file}.tmp-${process.pid}`;
  try {
    const fd = fs.openSync(tmp, 'w', 0o600);
    try {
      fs.writeSync(fd, data);
      fs.fsyncSync(fd);
    } finally {
      fs.closeSync(fd);
    }
    fs.renameSync(tmp, file);
  } catch (e) {
    try { fs.unlinkSync(tmp); } catch (_) { /* never made, or already renamed */ }
    throw e;
  }
  syncDir(path.dirname(file));
}

const ACCOUNT_ID = /^[0-9a-f]{16}$/;
const HASH_HEX = /^[0-9a-f]{64}$/;

/**
 * The optional accounts: who they are, their sessions and the list of their
 * backed-up days, in accounts.json (apart from state.json, which the previous
 * server reads). The days themselves are files:
 * accounts/<account id>/<yyyymmdd>.gpx.gz.
 */
class AccountStore {
  constructor(cfg) {
    this.cfg = cfg;
    this.accounts = new Map(); // id -> account
    this.byEmail = new Map(); // email -> account
    this.bySession = new Map(); // sha256 of a session token -> {account, session}
    this.dirty = false;
  }

  get file() {
    return path.join(this.cfg.dataDir, 'accounts.json');
  }

  get dir() {
    return path.join(this.cfg.dataDir, 'accounts');
  }

  /** The id is random hex made here and the day a checked integer: nothing a client typed is in a path. */
  dirOf(account) {
    return path.join(this.dir, account.id);
  }

  dayFile(account, day) {
    return path.join(this.dirOf(account), `${day}.gpx.gz`);
  }

  load() {
    let raw;
    try {
      raw = fs.readFileSync(this.file, 'utf8');
    } catch (e) {
      if (e.code === 'ENOENT') return 0;
      throw e;
    }
    let data = null;
    try {
      data = JSON.parse(raw);
    } catch (_) { /* handled below */ }
    if (!data || !Array.isArray(data.accounts)) {
      // As for state.json: keep the corrupt file for inspection and start
      // without accounts. The day files stay where they are.
      const bad = `${this.file}.corrupt-${this.cfg.now()}`;
      try { fs.renameSync(this.file, bad); } catch (_) { /* ignore */ }
      this.cfg.log(`accounts file was corrupt, moved to ${bad}`);
      return 0;
    }
    let skipped = 0;
    for (const a of data.accounts) {
      const email = a ? normaliseEmail(a.email) : null;
      if (!email || typeof a.id !== 'string' || !ACCOUNT_ID.test(a.id) || this.accounts.has(a.id) || this.byEmail.has(email)) {
        skipped++;
        continue;
      }
      const account = {
        id: a.id,
        email,
        createdAt: storedNum(a.createdAt, 0),
        lastSeen: storedNum(a.lastSeen, 0),
        sessions: [],
        days: new Map(), // yyyymmdd -> {size, sha256, at}
      };
      for (const s of Array.isArray(a.sessions) ? a.sessions : []) {
        if (!s || typeof s.hash !== 'string' || !HASH_HEX.test(s.hash) || this.bySession.has(s.hash)) continue;
        const session = {
          hash: s.hash,
          createdAt: storedNum(s.createdAt, 0),
          lastUsed: storedNum(s.lastUsed, 0),
          device: typeof s.device === 'string' && s.device.length > 0 ? s.device : null,
        };
        account.sessions.push(session);
        this.bySession.set(session.hash, { account, session });
      }
      for (const d of Array.isArray(a.days) ? a.days : []) {
        if (!d || !validDay(d.day) || !num(d.size, 1, Number.MAX_SAFE_INTEGER)) continue;
        if (typeof d.sha256 !== 'string' || !HASH_HEX.test(d.sha256)) continue;
        account.days.set(d.day, { size: d.size, sha256: d.sha256, at: storedNum(d.at, 0) });
      }
      this.accounts.set(account.id, account);
      this.byEmail.set(email, account);
      this.tidy(account);
    }
    // They are gone from the file at the next change; their day files stay on the disk.
    if (skipped) this.cfg.log(`accounts file: ${skipped} entries could not be read and were skipped`);
    return this.accounts.size;
  }

  /** Remove what an upload cut short by a crash left behind. */
  tidy(account) {
    let names;
    try {
      names = fs.readdirSync(this.dirOf(account));
    } catch (_) {
      return; // no day yet
    }
    for (const name of names) {
      if (!name.includes('.tmp-')) continue;
      try { fs.unlinkSync(path.join(this.dirOf(account), name)); } catch (_) { /* ignore */ }
    }
  }

  serialise() {
    const accounts = [];
    for (const a of this.accounts.values()) {
      accounts.push({
        id: a.id,
        email: a.email,
        createdAt: a.createdAt,
        lastSeen: a.lastSeen,
        sessions: a.sessions,
        days: Array.from(a.days, ([day, d]) => ({ day, ...d })),
      });
    }
    return JSON.stringify({ version: 1, savedAt: this.cfg.now(), accounts });
  }

  /**
   * Written in full after every change that was acknowledged to a client (a
   * sign-in, an upload), not only by the snapshot timer: those must survive a crash.
   */
  saveSync() {
    this.dirty = true; // stays set if the write fails, so the snapshot timer tries again
    fs.mkdirSync(this.cfg.dataDir, { recursive: true });
    writeFileAtomicSync(this.file, this.serialise());
    this.dirty = false;
  }

  create(email, now) {
    let id;
    do { id = crypto.randomBytes(8).toString('hex'); } while (this.accounts.has(id));
    const account = { id, email, createdAt: now, lastSeen: now, sessions: [], days: new Map() };
    this.accounts.set(id, account);
    this.byEmail.set(email, account);
    return account;
  }

  /** Forget the account and delete its files, files first: a crash in between leaves no orphaned days. */
  remove(account) {
    fs.rmSync(this.dirOf(account), { recursive: true, force: true });
    for (const s of account.sessions) this.bySession.delete(s.hash);
    account.sessions = [];
    this.accounts.delete(account.id);
    this.byEmail.delete(account.email);
  }

  addSession(account, session) {
    account.sessions.push(session);
    this.bySession.set(session.hash, { account, session });
    // Over the cap the session that has gone unused the longest makes room.
    while (account.sessions.length > this.cfg.maxAccountSessions) {
      const others = account.sessions.filter((s) => s !== session);
      if (others.length === 0) break;
      this.removeSession(account, others.reduce((a, b) => (b.lastUsed < a.lastUsed ? b : a)));
    }
  }

  removeSession(account, session) {
    account.sessions = account.sessions.filter((s) => s !== session);
    this.bySession.delete(session.hash);
  }

  writeDay(account, day, bytes) {
    fs.mkdirSync(this.dirOf(account), { recursive: true, mode: 0o700 });
    writeFileAtomicSync(this.dayFile(account, day), bytes);
  }

  /** Drop sessions nobody has used for a long time. Returns how many. */
  purge() {
    const now = this.cfg.now();
    let removed = 0;
    for (const account of this.accounts.values()) {
      for (const s of account.sessions) {
        if (now - s.lastUsed <= this.cfg.accountSessionIdleMs) continue;
        this.removeSession(account, s);
        removed++;
      }
    }
    if (removed) this.dirty = true;
    return removed;
  }
}

/** An HTML response (nearly everything else the server sends is JSON). */
class Html {
  constructor(body, headers = {}) {
    this.body = body;
    this.headers = headers;
  }
}

/** A response that is a file's bytes: a backed-up day. */
class Bytes {
  constructor(body, headers = {}) {
    this.body = body;
    this.headers = headers;
  }
}

function escapeHtml(s) {
  return String(s).replace(/[&<>"']/g, (ch) => `&#${ch.charCodeAt(0)};`);
}

const INVITE_CSS = `
*{box-sizing:border-box}
html{-webkit-text-size-adjust:100%;text-size-adjust:100%}
body{margin:0;min-height:100vh;background:#000 radial-gradient(120% 60% at 50% -10%,#0d3347 0%,#061a26 38%,#000 78%) no-repeat;
color:#fff;font:17px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,"Helvetica Neue",Arial,sans-serif;
-webkit-font-smoothing:antialiased}
main{max-width:460px;margin:0 auto;padding:max(28px,env(safe-area-inset-top)) 22px max(32px,env(safe-area-inset-bottom))}
.brand{display:flex;align-items:center;gap:12px;font-weight:700;font-size:17px;letter-spacing:.02em}
.brand svg{width:44px;height:44px;border-radius:11px;flex:none}
h1{font-size:30px;line-height:1.15;margin:34px 0 10px;letter-spacing:-.01em}
.lead{margin:0 0 26px;color:#a9b4c0}
.card{background:#14181d;border:1px solid #2a3440;border-radius:20px;padding:20px 18px 18px;text-align:center;
box-shadow:0 1px 0 rgba(255,255,255,.06) inset,0 18px 40px rgba(0,0,0,.45)}
.label{font-size:12px;font-weight:700;letter-spacing:.16em;color:#a9b4c0}
.code{margin:8px 0 16px;font:700 clamp(34px,12.5vw,54px)/1.1 ui-monospace,"SF Mono",Menlo,Consolas,"Roboto Mono","Droid Sans Mono",monospace;
letter-spacing:.06em;white-space:nowrap;-webkit-user-select:all;user-select:all}
.code i{font-style:normal;color:#35c2ff;margin:0 .04em}
button,.app{display:block;width:100%;min-height:56px;border-radius:14px;font:inherit;font-weight:700;font-size:18px;cursor:pointer}
button{border:0;background:#35c2ff;color:#00131c}
button:active{background:#7bd8ff}
button.ok{background:#1fd15a;color:#00190a}
button[hidden]{display:none}
.note{margin:12px 0 0;font-size:14px;color:#a9b4c0}
ol{list-style:none;counter-reset:s;margin:30px 0 0;padding:0}
li{counter-increment:s;position:relative;padding:0 0 18px 48px;min-height:34px}
li::before{content:counter(s);position:absolute;left:0;top:-3px;width:32px;height:32px;border-radius:50%;
border:1px solid #2a3440;background:#14181d;color:#35c2ff;font-weight:700;font-size:15px;line-height:30px;text-align:center}
b{font-weight:700;color:#fff}
.app{margin-top:10px;padding:15px 12px;border:1px solid #2a3440;background:transparent;color:#35c2ff;text-align:center;text-decoration:none}
.fine{margin:26px 0 0;padding-top:18px;border-top:1px solid #1f262e;font-size:14px;color:#a9b4c0}
:focus-visible{outline:3px solid #fff;outline-offset:3px}
`.trim();

// The code is read from the page, so this script is the same for every invite
// and can be allowed by hash in the Content-Security-Policy.
const INVITE_JS = `
(function(){
var b=document.getElementById('copy'),c=document.getElementById('code');
if(!b||!c)return;
var label=b.textContent,timer;
b.hidden=false;
function done(ok){
b.textContent=ok?'Copied':'Press and hold the code to copy it';
b.className=ok?'ok':'';
clearTimeout(timer);
timer=setTimeout(function(){b.textContent=label;b.className='';},2500);
}
function select(){
try{
var r=document.createRange();r.selectNodeContents(c);
var s=window.getSelection();s.removeAllRanges();s.addRange(r);
return document.execCommand('copy');
}catch(e){return false;}
}
b.addEventListener('click',function(){
var text=c.textContent.replace(/\\s+/g,'');
if(navigator.clipboard&&navigator.clipboard.writeText){
navigator.clipboard.writeText(text).then(function(){done(true);},function(){done(select());});
}else{done(select());}
});
})();
`.trim();

const INVITE_LOGO = '<svg viewBox="0 0 48 48" aria-hidden="true"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">'
  + '<stop offset="0" stop-color="#2f7dff"/><stop offset="1" stop-color="#19c8b4"/></linearGradient></defs>'
  + '<rect width="48" height="48" fill="url(#g)"/>'
  + '<path d="M6 37 19.5 14l6.5 10.5 4-5.5L42 37z" fill="#fff"/>'
  + '<path d="M19.5 19c3 3.5-2.5 6.5 1 10s6 3.5 4.5 8" fill="none" stroke="#2f7dff" stroke-width="2.2" stroke-linecap="round"/></svg>';

const INVITE_ICON = 'data:image/svg+xml,' + encodeURIComponent(
  '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48"><rect width="48" height="48" rx="11" fill="#1f9fe0"/>'
  + '<path d="M6 37 19.5 14l6.5 10.5 4-5.5L42 37z" fill="#fff"/></svg>',
);

function sha256Base64(s) {
  return crypto.createHash('sha256').update(s, 'utf8').digest('base64');
}

/**
 * Pre-renders the invite page. [appUrl] (optional, https only) adds a "Get the
 * app" link. Returns {forCode(code), invalid, limited, headers}.
 */
function buildInvitePage(appUrl = '') {
  let appLink = '';
  try {
    if (appUrl && new URL(appUrl).protocol === 'https:') {
      appLink = `<a class="app" href="${escapeHtml(new URL(appUrl).href)}" rel="noopener noreferrer">Get the app</a>`;
    }
  } catch (_) { /* not a URL: no link */ }

  const page = ({ title, description, body, script }) => `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex, nofollow">
<meta name="referrer" content="no-referrer">
<meta name="format-detection" content="telephone=no">
<meta name="color-scheme" content="dark">
<meta name="theme-color" content="#061a26">
<title>${title}</title>
<meta property="og:type" content="website">
<meta property="og:site_name" content="Fall Line: Ski Tracker">
<meta property="og:title" content="${title}">
<meta property="og:description" content="${description}">
<meta name="description" content="${description}">
<link rel="icon" href="${INVITE_ICON}">
<style>${INVITE_CSS}</style>
</head>
<body>
<main>
<div class="brand">${INVITE_LOGO}<span>Fall Line</span></div>
${body}
</main>
${script ? `<script>${INVITE_JS}</script>` : ''}
</body>
</html>
`;

  const privacy = '<p class="fine">No account needed. Your position is shared with the group only while you are '
    + 'recording a ski day, and you can switch sharing off at any time.</p>';

  // [code] is always a normalised XXXX-XXXX code: letters and digits only.
  const forCode = (code) => page({
    title: 'Join my ski group on Fall Line: Ski Tracker',
    description: `See each other on the piste map. In Fall Line: Ski Tracker open Friends, tap Join with a code and enter ${code}.`,
    script: true,
    body: `<h1>You&#8217;re invited to a ski group</h1>
<p class="lead">Join to see each other on the piste map: who is skiing, who is on a lift, and where to meet.</p>
<section class="card">
<div class="label" id="code-label">GROUP CODE</div>
<div class="code" id="code" aria-labelledby="code-label">${code.slice(0, 4)}<i>-</i>${code.slice(5)}</div>
<button id="copy" type="button" hidden>Copy code</button>
<noscript><p class="note">Press and hold the code to copy it.</p></noscript>
</section>
<ol>
<li>Open <b>Fall Line</b> and go to the <b>Friends</b> tab.</li>
<li>Tap <b>Join with a code</b>.</li>
<li>Paste or type the code. Capitals and the dash do not matter.</li>
</ol>
${appLink}
${privacy}`,
  });

  const invalid = page({
    title: 'Invite link not recognised · Fall Line: Ski Tracker',
    description: 'This Fall Line: Ski Tracker invite link is incomplete.',
    script: false,
    body: `<h1>This invite link is incomplete</h1>
<p class="lead">A group code has 8 letters and digits, like <b>7KQ2-M4XD</b>. Part of the link seems to be missing:
ask your friend to send it again, or to read the code out to you.</p>
<ol>
<li>Open <b>Fall Line</b> and go to the <b>Friends</b> tab.</li>
<li>Tap <b>Join with a code</b>.</li>
<li>Type the code your friend gives you.</li>
</ol>
${appLink}`,
  });

  const limited = page({
    title: 'Try again in a few minutes · Fall Line: Ski Tracker',
    description: 'Too many requests.',
    script: false,
    body: `<h1>Try again in a few minutes</h1>
<p class="lead">This page was opened too many times from your network in a short while.
The code is the last part of the link you were sent: you can type it into Fall Line: Ski Tracker directly.</p>`,
  });

  const headers = {
    'Cache-Control': 'no-store',
    'Content-Security-Policy': [
      "default-src 'none'",
      `style-src 'sha256-${sha256Base64(INVITE_CSS)}'`,
      `script-src 'sha256-${sha256Base64(INVITE_JS)}'`,
      'img-src data:',
      "base-uri 'none'",
      "form-action 'none'",
      "frame-ancestors 'none'",
    ].join('; '),
    'X-Content-Type-Options': 'nosniff',
    'X-Frame-Options': 'DENY',
    // The code is in the URL: never hand it to another site or a search engine.
    'Referrer-Policy': 'no-referrer',
    'X-Robots-Tag': 'noindex, nofollow',
    'Cross-Origin-Opener-Policy': 'same-origin',
    'Cross-Origin-Resource-Policy': 'same-origin',
    'Permissions-Policy': 'geolocation=(), camera=(), microphone=(), payment=()',
  };

  return { forCode, invalid, limited, headers };
}

// ---------------------------------------------------------------------------
// Strava (optional): off unless STRAVA_CLIENT_ID and STRAVA_CLIENT_SECRET are
// set. Strava wants the app's client secret to swap the code from its consent
// page for tokens and to refresh them, and an app cannot keep a secret, so
// this server does those calls for it. Tokens pass through in memory only:
// never written to disk, never logged.
// ---------------------------------------------------------------------------

const STRAVA_TOKEN_URL = 'https://www.strava.com/oauth/token';
const STRAVA_REVOKE_URL = 'https://www.strava.com/oauth/revoke';

function stravaPage(title, text) {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex, nofollow">
<meta name="referrer" content="no-referrer">
<meta name="color-scheme" content="dark">
<title>${escapeHtml(title)}</title>
<style>${INVITE_CSS}</style>
</head>
<body>
<main>
<div class="brand">${INVITE_LOGO}<span>Fall Line</span></div>
<h1>${escapeHtml(title)}</h1>
<p class="lead">${escapeHtml(text)}</p>
</main>
</body>
</html>`;
}

/**
 * The Strava routes, or null when Strava is not configured. [cfg.strava] is
 * {clientId, clientSecret}; [cfg.stravaFetch] stands in for fetch in tests.
 */
function createStrava(cfg, limiter, pageHeaders) {
  const sc = cfg.strava;
  if (!sc || !sc.clientId || !sc.clientSecret) return null;
  const doFetch = cfg.stravaFetch || ((...a) => fetch(...a));
  // state -> {keyHash, expires, result}; result stays null until Strava answered.
  const pending = new Map();

  function sweep() {
    const now = cfg.now();
    for (const [k, v] of pending) if (v.expires <= now) pending.delete(k);
  }

  async function strava(url, params, headers = {}) {
    const res = await doFetch(url, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded', accept: 'application/json', ...headers },
      body: new URLSearchParams(params).toString(),
      signal: AbortSignal.timeout(15 * 1000),
    });
    let json = null;
    try { json = await res.json(); } catch (_) { /* empty or not JSON */ }
    return { status: res.status, json };
  }

  /** Only what the app needs from a token answer. */
  function tokens(j) {
    if (!j || typeof j.access_token !== 'string' || typeof j.refresh_token !== 'string' || typeof j.expires_at !== 'number') {
      return null;
    }
    const out = { access_token: j.access_token, refresh_token: j.refresh_token, expires_at: j.expires_at };
    if (typeof j.scope === 'string') out.scope = j.scope;
    if (j.athlete && typeof j.athlete === 'object') {
      out.athlete = { id: j.athlete.id, firstname: j.athlete.firstname, lastname: j.athlete.lastname };
    }
    return out;
  }

  function page(status, title, text) {
    return [status, new Html(stravaPage(title, text), pageHeaders)];
  }

  async function callback(url) {
    sweep();
    const state = url.searchParams.get('state') || '';
    const entry = pending.get(state);
    if (!entry || entry.result) {
      return page(400, 'This link has run out', 'Start again from Settings in Fall Line.');
    }
    const code = url.searchParams.get('code');
    if (url.searchParams.get('error') || !code) {
      entry.result = { error: 'denied' };
      return page(200, 'Not connected', 'Strava was not given access. Go back to Fall Line.');
    }
    entry.result = { error: 'failed' };
    try {
      const r = await strava(STRAVA_TOKEN_URL, {
        client_id: sc.clientId, client_secret: sc.clientSecret, code, grant_type: 'authorization_code',
      });
      const t = r.status === 200 ? tokens(r.json) : null;
      if (!t) {
        cfg.log(`strava: code exchange answered ${r.status}`);
        return page(502, 'Not connected', 'Strava did not complete the connection. Go back to Fall Line and try again.');
      }
      entry.result = { tokens: t };
      return page(200, 'Connected to Strava', 'Go back to Fall Line: it finishes on its own.');
    } catch (e) {
      cfg.log(`strava: code exchange failed (${e && e.name})`);
      return page(502, 'Not connected', 'Strava could not be reached. Go back to Fall Line and try again.');
    }
  }

  function token(v, name) {
    if (typeof v !== 'string' || v.length === 0 || v.length > 200) {
      throw new HttpError(400, 'bad_token', `${name} must be a string`);
    }
    return v;
  }

  async function handle(req, ip, parts, url, readBody, authFail) {
    const method = req.method;
    const what = parts[1];
    if (parts.length !== 2) return null;
    if (what === 'config') {
      if (method !== 'GET') throw new HttpError(405, 'method_not_allowed');
      return [200, { clientId: String(sc.clientId), scope: 'activity:write' }];
    }
    if (what === 'callback') {
      if (method !== 'GET') throw new HttpError(405, 'method_not_allowed');
      return callback(url);
    }
    if (!['begin', 'claim', 'refresh', 'revoke'].includes(what)) return null;
    if (method !== 'POST') throw new HttpError(405, 'method_not_allowed');
    if (!limiter.hit('strava', ip, cfg.rateStrava)) throw new HttpError(429, 'rate_limited', 'too many requests');
    const body = await readBody(req);
    if (what === 'begin') {
      sweep();
      if (pending.size >= cfg.stravaMaxPending) throw new HttpError(503, 'busy', 'try again in a few minutes');
      const state = randomToken(18);
      const key = randomToken(24);
      pending.set(state, { keyHash: sha256(key), expires: cfg.now() + cfg.stravaPendingMs, result: null });
      return [200, { clientId: String(sc.clientId), state, key }];
    }
    if (what === 'claim') {
      sweep();
      const entry = typeof body.state === 'string' ? pending.get(body.state) : null;
      if (!entry) throw new HttpError(404, 'not_found', 'unknown or expired state');
      if (typeof body.key !== 'string' || !safeEqualHex(sha256(body.key), entry.keyHash)) {
        throw authFail(ip, 403, 'forbidden', 'wrong key');
      }
      if (!entry.result) return [202, { pending: true }];
      pending.delete(body.state);
      if (entry.result.tokens) return [200, entry.result.tokens];
      if (entry.result.error === 'denied') throw new HttpError(403, 'denied', 'access was not given on Strava');
      throw new HttpError(502, 'strava_failed', 'Strava did not complete the connection');
    }
    if (what === 'refresh') {
      const refresh = token(body.refresh_token, 'refresh_token');
      let r;
      try {
        r = await strava(STRAVA_TOKEN_URL, {
          client_id: sc.clientId, client_secret: sc.clientSecret, grant_type: 'refresh_token', refresh_token: refresh,
        });
      } catch (_) {
        throw new HttpError(502, 'strava_unreachable', 'Strava could not be reached');
      }
      if (r.status === 400 || r.status === 401) throw new HttpError(401, 'strava_refused', 'Strava refused the refresh token');
      const t = r.status === 200 ? tokens(r.json) : null;
      if (!t) throw new HttpError(502, 'strava_failed', `Strava answered ${r.status}`);
      return [200, t];
    }
    // revoke
    const t = token(body.token, 'token');
    const basic = Buffer.from(`${sc.clientId}:${sc.clientSecret}`).toString('base64');
    let r;
    try {
      r = await strava(STRAVA_REVOKE_URL, { token: t }, { authorization: `Basic ${basic}` });
    } catch (_) {
      throw new HttpError(502, 'strava_unreachable', 'Strava could not be reached');
    }
    if (r.status !== 200) throw new HttpError(502, 'strava_failed', `Strava answered ${r.status}`);
    return [200, { ok: true }];
  }

  return { handle, sweep, pending };
}

// ---------------------------------------------------------------------------
// Mail for the sign-in codes: a small SMTP submission client. One message to
// one address per connection, which is all the accounts need.
// ---------------------------------------------------------------------------

/** The only hosts mail may go to without TLS: it never leaves the machine. */
const LOCAL_HOSTS = new Set(['localhost', '127.0.0.1', '::1']);

/** A header value with no line breaks; anything not ASCII as RFC 2047 encoded words. */
function mailHeader(value) {
  const s = String(value).replace(/[\u0000-\u001f\u007f]+/g, ' ').trim();
  if (/^[\x20-\x7e]*$/.test(s)) return s;
  const words = [];
  let word = '';
  for (const ch of s) {
    if (Buffer.byteLength(word + ch) > 45) {
      words.push(word);
      word = '';
    }
    word += ch;
  }
  words.push(word);
  return words.map((w) => `=?UTF-8?B?${Buffer.from(w).toString('base64')}?=`).join('\r\n ');
}

/** MAIL_FROM, "address" or "Name <address>" -> {address, header}. Throws if it is neither. */
function parseMailFrom(value) {
  const s = String(value || '').trim();
  const m = /^([^<>]*)<([^<>]*)>$/.exec(s);
  const address = normaliseEmail(m ? m[2] : s);
  if (!address) throw new Error('the sender must be an email address or "Name <address>"');
  const name = m ? m[1].replace(/[\u0000-\u001f\u007f"\\]+/g, ' ').replace(/\s+/g, ' ').trim() : '';
  if (!name) return { address, header: address };
  const shown = /^[\x20-\x7e]*$/.test(name) ? `"${name}"` : mailHeader(name);
  return { address, header: `${shown} <${address}>` };
}

/** Checks the settings that do not depend on the message. Returns what smtpSend works with. */
function smtpSettings(options) {
  const host = String(options.host || '');
  if (!host) throw new Error('smtp: no host');
  const port = Number(options.port) || 465;
  const from = parseMailFrom(options.from);
  // 465 is TLS from the first byte; on any other port the connection starts
  // in the clear and has to be upgraded with STARTTLS before anything is sent.
  const mode = options.secure || (port === 465 ? 'tls' : 'starttls');
  if (!['tls', 'starttls', 'plain'].includes(mode)) throw new Error('smtp: secure must be tls, starttls or plain');
  if (mode === 'plain' && !LOCAL_HOSTS.has(host)) {
    throw new Error('smtp: refusing to send without TLS to a host other than localhost');
  }
  return { host, port, from, mode };
}

/** The message as it goes after DATA: CRLF line ends, dots at line starts doubled. */
function mailMessage(from, to, subject, text) {
  const body = String(text);
  const simple = /^[\t\n\r\x20-\x7e]*$/.test(body) && body.split(/\r\n|\r|\n/).every((l) => l.length <= 990);
  const lines = simple
    ? body.split(/\r\n|\r|\n/).map((l) => (l.startsWith('.') ? `.${l}` : l))
    : Buffer.from(body, 'utf8').toString('base64').match(/.{1,76}/g) || [];
  return [
    `From: ${from.header}`,
    `To: <${to}>`,
    `Subject: ${mailHeader(subject)}`,
    `Date: ${new Date().toUTCString().replace('GMT', '+0000')}`,
    `Message-ID: <${crypto.randomBytes(12).toString('hex')}@${from.address.slice(from.address.lastIndexOf('@') + 1)}>`,
    'MIME-Version: 1.0',
    'Content-Type: text/plain; charset=utf-8',
    `Content-Transfer-Encoding: ${simple ? '7bit' : 'base64'}`,
    'Auto-Submitted: auto-generated',
    '',
    ...lines,
  ].join('\r\n');
}

/**
 * Send one plain-text mail through an SMTP submission server.
 *
 * {host, port = 465, from, to, subject, text} and optionally {user, pass}
 * (AUTH PLAIN, or LOGIN where that is all the server offers), {timeoutMs}
 * for the whole exchange (10 s), {tls} (extra options for the TLS
 * connection, such as a private CA) and {secure}: 'tls' (from the first
 * byte, the default on port 465), 'starttls' (the default on any other
 * port) or 'plain' (no TLS, only for a relay on localhost). Neither the
 * mail nor the password ever goes over an unencrypted connection to another
 * host. Rejects with an Error whose message has no password in it.
 */
async function smtpSend(options) {
  const { host, port, from, mode } = smtpSettings(options);
  const to = normaliseEmail(options.to);
  if (!to) throw new Error('smtp: the recipient is not an email address');
  // The app waits about 12 s for an answer: fail before it gives up.
  const timeoutMs = options.timeoutMs || 10 * 1000;
  const tlsOptions = { host, ...(net.isIP(host) ? {} : { servername: host }), ...options.tls };
  const helo = from.address.slice(from.address.lastIndexOf('@') + 1);

  let socket = null;
  let buffer = '';
  let waiter = null; // {resolve, reject, connecting}: the one thing being waited for
  let failed = null;
  const fail = (e) => {
    if (!failed) failed = e;
    const w = waiter;
    waiter = null;
    if (w) w.reject(failed);
    if (socket) socket.destroy();
  };
  const timer = setTimeout(() => fail(new Error(`smtp: ${host} took longer than ${timeoutMs} ms`)), timeoutMs);

  // A reply is any number of lines "250-text" and then one "250 text".
  const deliver = () => {
    if (!waiter || waiter.connecting) return;
    const lines = buffer.split('\r\n');
    const last = lines.findIndex((l, i) => i < lines.length - 1 && /^\d{3}( |$)/.test(l));
    if (last < 0) return;
    buffer = lines.slice(last + 1).join('\r\n');
    const w = waiter;
    waiter = null;
    w.resolve({ code: Number(lines[last].slice(0, 3)), lines: lines.slice(0, last + 1).map((l) => l.slice(4)) });
  };
  const wait = (connecting) => new Promise((resolve, reject) => {
    if (failed) return reject(failed);
    waiter = { resolve, reject, connecting };
    deliver();
  });
  /** Take [s] as the connection and wait until it is open. */
  const open = (s, event) => {
    socket = s;
    s.on('data', (chunk) => {
      buffer += chunk.toString('utf8');
      if (buffer.length > 64 * 1024) fail(new Error('smtp: the reply is too long'));
      else deliver();
    });
    s.on('error', (e) => fail(new Error(`smtp: ${e.message}`)));
    s.on('close', () => fail(new Error('smtp: the connection was closed')));
    s.once(event, () => {
      const w = waiter;
      waiter = null;
      if (w) w.resolve();
    });
    return wait(true);
  };
  const expect = async (what, codes) => {
    const r = await wait(false);
    if (!codes.includes(r.code)) throw new Error(`smtp: ${what} answered ${r.code} ${r.lines[r.lines.length - 1]}`);
    return r;
  };
  const command = (line, what, codes) => {
    socket.write(`${line}\r\n`);
    return expect(what, codes);
  };
  const base64 = (s) => Buffer.from(String(s), 'utf8').toString('base64');

  try {
    if (mode === 'tls') await open(tls.connect({ port, ...tlsOptions }), 'secureConnect');
    else await open(net.connect({ host, port }), 'connect');
    await expect('the greeting', [220]);
    let hello = await command(`EHLO ${helo}`, 'EHLO', [250]);
    if (mode === 'starttls') {
      if (!hello.lines.some((l) => l.toUpperCase() === 'STARTTLS')) {
        throw new Error('smtp: the server does not offer STARTTLS');
      }
      await command('STARTTLS', 'STARTTLS', [220]);
      // Nothing sent in the clear may be read as if it came through TLS.
      if (buffer.length > 0) throw new Error('smtp: unexpected data before the TLS handshake');
      socket.removeAllListeners('data');
      await open(tls.connect({ socket, ...tlsOptions }), 'secureConnect');
      hello = await command(`EHLO ${helo}`, 'EHLO', [250]);
    }
    if (options.user && options.pass) {
      if (!socket.encrypted && !LOCAL_HOSTS.has(host)) {
        throw new Error('smtp: refusing to send the password over an unencrypted connection');
      }
      const offered = hello.lines.map((l) => l.toUpperCase().split(/[ =]+/)).find((w) => w[0] === 'AUTH') || [];
      if (offered.includes('LOGIN') && !offered.includes('PLAIN')) {
        await command('AUTH LOGIN', 'AUTH', [334]);
        await command(base64(options.user), 'AUTH', [334]);
        await command(base64(options.pass), 'AUTH', [235]);
      } else {
        await command(`AUTH PLAIN ${base64(`\u0000${options.user}\u0000${options.pass}`)}`, 'AUTH', [235]);
      }
    }
    await command(`MAIL FROM:<${from.address}>`, 'MAIL FROM', [250]);
    await command(`RCPT TO:<${to}>`, 'RCPT TO', [250, 251]);
    await command('DATA', 'DATA', [354]);
    await command(`${mailMessage(from, to, options.subject, options.text)}\r\n.`, 'the message', [250]);
    // The mail is accepted: how the goodbye goes no longer matters.
    socket.setTimeout(5000, () => socket.destroy());
    socket.end('QUIT\r\n');
  } catch (e) {
    fail(e);
    throw e;
  } finally {
    clearTimeout(timer);
  }
}

/** A mailer for cfg.accountMail that sends through [options] (see smtpSend). Throws if they cannot work. */
function smtpMailer(options) {
  smtpSettings(options);
  return (mail) => smtpSend({ ...options, ...mail });
}

/**
 * The mailer for sign-in codes as the environment asks for it, or null:
 * accounts stay off. Never throws: a mistake in these settings must not keep
 * the rest of the server from starting.
 */
function accountMailFromEnv(env, log) {
  const mode = String(env.ACCOUNT_MAIL || '').toLowerCase();
  if (mode === 'off') return null;
  if (env.SMTP_HOST && env.MAIL_FROM) {
    const options = {
      host: env.SMTP_HOST,
      port: Number(env.SMTP_PORT) || 465,
      user: env.SMTP_USER || '',
      pass: env.SMTP_PASS || '',
      from: env.MAIL_FROM,
      secure: String(env.SMTP_SECURE || '').toLowerCase() || undefined,
    };
    try {
      const mailer = smtpMailer(options);
      log(`accounts: sign-in codes are mailed through ${options.host}:${options.port}`);
      return mailer;
    } catch (e) {
      log(`accounts are off, the mail settings cannot work: ${e.message}`);
      return null;
    }
  }
  if (mode === 'log') {
    log('accounts: sign-in codes are written to this log, not mailed (ACCOUNT_MAIL=log)');
    return async ({ to, subject }) => log(`account: mail to ${maskEmail(to)} not sent, it says: ${subject}`);
  }
  if (env.SMTP_HOST || env.MAIL_FROM) log('accounts are off: SMTP_HOST and MAIL_FROM are both needed');
  return null;
}

// ---------------------------------------------------------------------------
// Accounts (optional): off unless a mailer is configured. Sign-in is by a
// one-time code sent to an email address, with no password. An account keeps
// backups of ski days, one gzip-compressed GPX file per calendar day, until
// the skier deletes them. Nothing here touches the groups.
// ---------------------------------------------------------------------------

/**
 * The account routes, or null when no mailer is configured. [cfg.accountMail]
 * is an async function ({to, subject, text}); tests pass one that records.
 */
function createAccounts(cfg, limiter) {
  if (typeof cfg.accountMail !== 'function') return null;
  const store = new AccountStore(cfg);
  // email -> {hash, expires, tries}. In memory only: a restart voids the
  // codes that are out, and none is ever in a file.
  const codes = new Map();
  const codeKey = crypto.randomBytes(32);
  const codeHash = (email, code) => crypto.createHmac('sha256', codeKey).update(`${email}\n${code}`).digest('hex');

  function sweep() {
    const now = cfg.now();
    for (const [email, c] of codes) if (c.expires <= now) codes.delete(email);
    const removed = store.purge();
    if (removed) cfg.log(`accounts: purged ${removed} unused sessions`);
  }

  /** Write accounts.json if something changed that no request has written yet. */
  function flush() {
    if (!store.dirty) return false;
    try {
      store.saveSync();
      return true;
    } catch (e) {
      cfg.log(`accounts snapshot failed: ${e.message}`);
      return false;
    }
  }

  function limits() {
    return { maxDayBytes: cfg.maxDayBytes, maxDays: cfg.maxDays };
  }

  /** The raw request body, at most [max] bytes. Stops reading as soon as that is passed. */
  function readBytes(req, max) {
    return new Promise((resolve, reject) => {
      const tooLarge = () => new HttpError(413, 'body_too_large', `body larger than ${max} bytes`);
      const declared = Number(req.headers['content-length']);
      if (Number.isFinite(declared) && declared > max) {
        reject(tooLarge());
        return;
      }
      const chunks = [];
      let size = 0;
      let done = false;
      req.on('data', (c) => {
        if (done) return;
        size += c.length;
        if (size > max) {
          done = true;
          chunks.length = 0;
          req.pause();
          reject(tooLarge());
          return;
        }
        chunks.push(c);
      });
      req.on('end', () => {
        if (done) return;
        done = true;
        resolve(Buffer.concat(chunks, size));
      });
      req.on('error', () => {
        if (done) return;
        done = true;
        // The phone went away mid-upload: nobody is left to read the answer.
        reject(new HttpError(400, 'bad_request', 'the body did not arrive whole'));
      });
    });
  }

  /** The account and session the bearer token belongs to. */
  function requireAccount(req, ip, tools) {
    if (limiter.blocked('authfail', ip, cfg.rateAuthFail)) {
      throw new HttpError(429, 'rate_limited', 'too many failed attempts, try later');
    }
    const token = tools.bearer(req);
    if (!token) throw tools.authFail(ip, 401, 'unauthorized', 'missing session token');
    const found = store.bySession.get(sha256(token));
    if (!found) throw tools.authFail(ip, 401, 'unauthorized', 'unknown session token');
    // Noted by the hour, and written with the next snapshot: enough to tell
    // which sessions are still in use.
    const now = cfg.now();
    if (now - found.session.lastUsed >= HOUR) {
      found.session.lastUsed = now;
      found.account.lastSeen = now;
      store.dirty = true;
    }
    return found;
  }

  function requireDay(raw) {
    const day = /^\d{8}$/.test(raw) ? Number(raw) : null;
    if (!validDay(day)) throw new HttpError(400, 'bad_day', 'day must be a date as yyyymmdd');
    return day;
  }

  async function handleCode(req, ip, tools) {
    if (!limiter.hit('accountcode', ip, cfg.rateAccountCode)) {
      throw new HttpError(429, 'rate_limited', 'too many codes asked for from this address');
    }
    const body = await tools.readBody(req);
    const email = normaliseEmail(body.email);
    if (!email) throw new HttpError(400, 'bad_email', 'email must be an email address');
    if (!limiter.hit('accountcodeto', email, cfg.rateAccountCodeEmail)) {
      throw new HttpError(429, 'rate_limited', 'too many codes asked for this email, try later');
    }
    // The same for an address with an account and one without: signing in
    // and signing up are one thing, and the answer says nothing either way.
    const code = String(crypto.randomInt(0, 1000000)).padStart(6, '0');
    const minutes = Math.round(cfg.accountCodeTtlMs / MIN);
    const entry = { hash: codeHash(email, code), expires: cfg.now() + cfg.accountCodeTtlMs, tries: 0 };
    const previous = codes.get(email);
    codes.set(email, entry); // a new code replaces the one before
    try {
      await cfg.accountMail({
        to: email,
        subject: `${code} is your Fall Line sign-in code`,
        text: [
          'Your sign-in code for Fall Line: Ski Tracker is',
          '',
          `    ${code}`,
          '',
          `It works once, within the next ${minutes} minutes.`,
          '',
          'If you did not ask for it, ignore this email: nobody can sign in without the code.',
          '',
        ].join('\n'),
      });
    } catch (e) {
      // The code never left: the one before, if any, stays good.
      if (codes.get(email) === entry) {
        if (previous) codes.set(email, previous);
        else codes.delete(email);
      }
      const why = String(e && e.message ? e.message : e).split(email).join(maskEmail(email)).slice(0, 300);
      cfg.log(`account: mail to ${maskEmail(email)} failed (${why})`);
      throw new HttpError(503, 'mail_failed', 'the code could not be sent, try again later');
    }
    return [200, { ok: true }];
  }

  /** A typed code as six digits, or null. Spaces and dashes do not matter. */
  function cleanCode(v) {
    if (Number.isInteger(v) && v >= 0) v = String(v).padStart(6, '0');
    if (typeof v !== 'string') return null;
    const s = v.replace(/[\s-]/g, '');
    return /^\d{6}$/.test(s) ? s : null;
  }

  async function handleSignIn(req, ip, tools) {
    if (limiter.blocked('authfail', ip, cfg.rateAuthFail)) {
      throw new HttpError(429, 'rate_limited', 'too many failed attempts, try later');
    }
    const body = await tools.readBody(req);
    const email = normaliseEmail(body.email);
    if (!email) throw new HttpError(400, 'bad_email', 'email must be an email address');
    const code = cleanCode(body.code);
    const now = cfg.now();
    const entry = codes.get(email);
    // One answer whether no code is out, it has run out, was used up or is wrong.
    if (!entry || entry.expires <= now) {
      codes.delete(email);
      throw tools.authFail(ip, 403, 'bad_code', 'wrong or expired code');
    }
    if (!code || !safeEqualHex(codeHash(email, code), entry.hash)) {
      entry.tries++;
      if (entry.tries >= cfg.accountCodeTries) codes.delete(email);
      throw tools.authFail(ip, 403, 'bad_code', 'wrong or expired code');
    }
    codes.delete(email); // a code works once
    let account = store.byEmail.get(email);
    const created = !account;
    if (!account) {
      if (store.accounts.size >= cfg.maxAccounts) throw new HttpError(503, 'server_full', 'too many accounts');
      account = store.create(email, now);
    }
    const token = randomToken(32);
    const device = typeof body.device === 'string' ? cleanName(body.device, cfg.maxDeviceLen) : null;
    // Only the hash is kept: the token cannot be read back from accounts.json.
    store.addSession(account, { hash: sha256(token), createdAt: now, lastUsed: now, device });
    account.lastSeen = now;
    store.saveSync();
    if (created) cfg.log(`account: ${account.id} created for ${maskEmail(email)}`);
    return [200, { accountId: account.id, email, token, created }];
  }

  function handleAccount(req, ip, tools) {
    const { account } = requireAccount(req, ip, tools);
    const days = Array.from(account.days, ([day, d]) => ({ day, ...d })).sort((a, b) => a.day - b.day);
    return [200, {
      accountId: account.id,
      email: account.email,
      createdAt: account.createdAt,
      serverTime: cfg.now(),
      days,
      bytes: days.reduce((sum, d) => sum + d.size, 0),
      ...limits(),
    }];
  }

  function handleSignOut(req, ip, tools) {
    const { account, session } = requireAccount(req, ip, tools);
    store.removeSession(account, session);
    store.saveSync();
    return [200, { ok: true }];
  }

  function handleAccountDelete(req, ip, tools) {
    const { account } = requireAccount(req, ip, tools);
    const days = account.days.size;
    store.remove(account);
    store.saveSync();
    cfg.log(`account: ${account.id} deleted with its ${days} days (${maskEmail(account.email)})`);
    return [200, { ok: true }];
  }

  async function handleDayPut(req, ip, tools, rawDay) {
    const { account, session } = requireAccount(req, ip, tools);
    const day = requireDay(rawDay);
    if (!limiter.hit('accountupload', account.id, cfg.rateAccountUpload)) {
      throw new HttpError(429, 'rate_limited', 'too many uploads, try again in a few minutes');
    }
    const check = () => {
      if (!account.days.has(day) && account.days.size >= cfg.maxDays) {
        throw new HttpError(409, 'too_many_days', `an account holds at most ${cfg.maxDays} days`);
      }
    };
    check(); // before the body is read, and again once it is here
    const bytes = await readBytes(req, cfg.maxDayBytes);
    if (bytes.length === 0) throw new HttpError(400, 'empty_body', 'the body must be the gzip file');
    if (bytes.length < 2 || bytes[0] !== 0x1f || bytes[1] !== 0x8b) {
      throw new HttpError(400, 'not_gzip', 'the body must be a gzip file');
    }
    // The body took a while: the account may have been deleted, or this
    // session signed out, in the meantime.
    if (!store.bySession.has(session.hash)) throw new HttpError(401, 'unauthorized', 'unknown session token');
    check();
    const entry = { size: bytes.length, sha256: sha256Bytes(bytes), at: cfg.now() };
    // The file first, then the list: a crash in between leaves a file the
    // list does not know (the upload was never acknowledged and comes again).
    store.writeDay(account, day, bytes);
    account.days.set(day, entry);
    store.saveSync();
    return [200, { day, ...entry }];
  }

  function handleDayGet(req, ip, tools, rawDay) {
    const { account } = requireAccount(req, ip, tools);
    const day = requireDay(rawDay);
    const entry = account.days.get(day);
    if (!entry) throw new HttpError(404, 'no_such_day', 'no backup of that day');
    let bytes;
    try {
      bytes = fs.readFileSync(store.dayFile(account, day));
    } catch (e) {
      if (e.code !== 'ENOENT') throw e;
      // Listed but not there (accounts.json put back from a backup, a file
      // removed by hand). If the account's directory is there, the file is
      // really gone: stop listing it, so that the app uploads the day again.
      if (fs.existsSync(store.dirOf(account))) {
        account.days.delete(day);
        store.dirty = true;
      }
      cfg.log(`account: ${account.id} day ${day} is listed but its file is missing`);
      throw new HttpError(404, 'no_such_day', 'no backup of that day');
    }
    return [200, new Bytes(bytes, { 'Content-Type': 'application/gzip', 'X-Content-Sha256': entry.sha256 })];
  }

  function handleDayDelete(req, ip, tools, rawDay) {
    const { account } = requireAccount(req, ip, tools);
    const day = requireDay(rawDay);
    // The file first: a crash in between must not leave a day behind that the list no longer shows.
    try {
      fs.unlinkSync(store.dayFile(account, day));
    } catch (e) {
      if (e.code !== 'ENOENT') throw e;
    }
    if (account.days.delete(day)) store.saveSync();
    return [200, { ok: true }];
  }

  /** [parts] is the path, ['api', 'account', ...]. Null for a path that is not one of these. */
  async function handle(req, ip, parts, tools) {
    const method = req.method;
    const notAllowed = () => new HttpError(405, 'method_not_allowed');
    if (parts.length === 2) {
      if (method === 'GET') return handleAccount(req, ip, tools);
      if (method === 'DELETE') return handleAccountDelete(req, ip, tools);
      throw notAllowed();
    }
    if (parts.length === 3 && parts[2] === 'config') {
      if (method !== 'GET') throw notAllowed();
      return [200, { signIn: 'email-code', codeLength: 6, ...limits() }];
    }
    if (parts.length === 3 && parts[2] === 'code') {
      if (method !== 'POST') throw notAllowed();
      return handleCode(req, ip, tools);
    }
    if (parts.length === 3 && parts[2] === 'session') {
      if (method === 'POST') return handleSignIn(req, ip, tools);
      if (method === 'DELETE') return handleSignOut(req, ip, tools);
      throw notAllowed();
    }
    if (parts.length === 4 && parts[2] === 'days') {
      if (method === 'PUT') return handleDayPut(req, ip, tools, parts[3]);
      if (method === 'GET') return handleDayGet(req, ip, tools, parts[3]);
      if (method === 'DELETE') return handleDayDelete(req, ip, tools, parts[3]);
      throw notAllowed();
    }
    return null;
  }

  return { handle, sweep, flush, store };
}

// ---------------------------------------------------------------------------
// Piste tiles: OpenStreetMap pistes, lifts and places on a fixed grid of
// slippy-map tiles at zoom 9 (about 50 km square), fetched from Overpass by
// one polite worker and kept as one gzipped file per tile under
// DATA_DIR/pistes/9/<x>/<y>.json.gz. Nothing of it is held in memory or in
// state.json. The body is the app's own stored piste format
// ({v:1, bounds, ways:[{id,k,n,d,c}], places:[{n,t,la,lo}]}), so the app
// reads a tile with the code that reads a saved region.

const PISTE_ZOOM = 9;
const PISTE_TILES = 1 << PISTE_ZOOM;

/** The public Overpass servers the app itself tries, in the same order. */
const OVERPASS_ENDPOINTS = [
  'https://overpass-api.de/api/interpreter',
  'https://overpass.private.coffee/api/interpreter',
  'https://overpass.openstreetmap.fr/api/interpreter',
];

/**
 * Where Europe skis: [name, south, west, north, east]. Seeding fills the zoom
 * 9 tiles that touch these boxes; anywhere else is fetched when first asked for.
 */
const EUROPE_SKI_AREAS = [
  ['Western Alps', 43.7, 5.3, 46.6, 7.9],
  ['Central Alps', 45.7, 7.9, 47.6, 10.5],
  ['Eastern Alps', 46.2, 10.5, 47.9, 16.0],
  ['Jura', 46.2, 5.6, 47.3, 7.2],
  ['Vosges', 47.7, 6.7, 48.5, 7.4],
  ['Black Forest', 47.6, 7.7, 48.4, 8.4],
  ['Massif Central', 44.9, 2.4, 45.7, 3.3],
  ['Pyrenees', 42.2, -1.2, 43.1, 2.6],
  ['Sierra Nevada', 36.95, -3.5, 37.2, -3.25],
  ['Sistema Central and Serra da Estrela', 40.2, -7.8, 41.3, -3.4],
  ['Cantabrian Mountains', 42.2, -7.4, 43.2, -4.0],
  ['Sistema Iberico', 40.0, -3.2, 42.4, -0.5],
  ['Northern Apennines', 44.0, 10.2, 44.4, 11.0],
  ['Central Apennines', 41.6, 13.0, 42.6, 14.3],
  ['Etna', 37.65, 14.9, 37.85, 15.1],
  ['Southern Norway', 59.0, 6.0, 62.5, 12.5],
  ['Central Sweden', 61.0, 12.5, 63.6, 14.5],
  ['Northern Scandinavia', 67.5, 16.5, 69.8, 20.5],
  ['Finnish Lapland', 66.0, 24.0, 68.5, 27.6],
  ['Ruka and Syote', 65.5, 27.4, 66.3, 29.4],
  ['Scottish Highlands', 56.4, -5.2, 57.4, -3.0],
  ['German uplands', 50.3, 8.2, 51.9, 13.5],
  ['Bohemian Forest', 48.7, 12.9, 49.2, 13.8],
  ['Krkonose', 50.6, 15.3, 50.9, 16.0],
  ['Tatras and Beskids', 48.8, 18.8, 49.8, 20.4],
  ['Ukrainian Carpathians', 48.2, 24.1, 48.5, 24.5],
  ['Romanian Carpathians', 45.3, 24.5, 45.7, 25.8],
  ['Bulgaria', 41.5, 23.3, 42.3, 24.9],
  ['Dinaric Alps', 42.8, 18.1, 43.9, 19.7],
  ['Kopaonik', 43.2, 20.7, 43.4, 20.9],
  ['Mavrovo', 41.6, 20.6, 41.8, 20.8],
  ['Greece', 38.5, 21.8, 40.95, 22.6],
  ['Caucasus', 42.4, 40.2, 43.7, 44.6],
  ['Uludag', 40.05, 29.05, 40.15, 29.25],
  ['Kartalkaya', 40.55, 31.6, 40.65, 31.8],
  ['Erciyes', 38.45, 35.4, 38.6, 35.6],
  ['Palandoken and Sarikamis', 39.8, 41.2, 40.4, 42.6],
  ['Jeseniky', 49.9, 16.8, 50.3, 17.4],
  ['Blafjoll', 63.95, -21.75, 64.05, -21.55],
  ['North Iceland', 65.6, -18.7, 66.0, -18.0],
];

/** The box a tile covers: [south, west, north, east]. */
function pisteTileBounds(x, y, z = PISTE_ZOOM) {
  const n = 1 << z;
  const lat = (row) => (Math.atan(Math.sinh(Math.PI * (1 - (2 * row) / n))) * 180) / Math.PI;
  return [lat(y + 1), (x / n) * 360 - 180, lat(y), ((x + 1) / n) * 360 - 180];
}

function lonToTile(lon, z = PISTE_ZOOM) {
  const n = 1 << z;
  return Math.min(n - 1, Math.max(0, Math.floor(((lon + 180) / 360) * n)));
}

function latToTile(lat, z = PISTE_ZOOM) {
  const n = 1 << z;
  const r = (lat * Math.PI) / 180;
  const y = ((1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2) * n;
  return Math.min(n - 1, Math.max(0, Math.floor(y)));
}

/** Every tile of a list of [name, s, w, n, e] boxes, once each, in list order. */
function pisteSeedTiles(boxes = EUROPE_SKI_AREAS) {
  const out = [];
  const seen = new Set();
  for (const [, s, w, n, e] of boxes) {
    for (let y = latToTile(n); y <= latToTile(s); y++) {
      for (let x = lonToTile(w); x <= lonToTile(e); x++) {
        const k = `${x}/${y}`;
        if (seen.has(k)) continue;
        seen.add(k);
        out.push({ x, y });
      }
    }
  }
  return out;
}

/**
 * The app's piste query (overpassQuery in lib/core/pistes.dart) for one
 * tile, with the places in an output of their own so they come as centres.
 */
function pisteQuery([s, w, n, e]) {
  const bbox = `${s},${w},${n},${e}`;
  return '[out:json][timeout:180];'
    + `(way["piste:type"="downhill"](${bbox});way["aerialway"](${bbox});way["railway"="funicular"](${bbox}););`
    + 'out tags geom;'
    + `(node["place"~"^(town|village|hamlet|suburb|neighbourhood|locality)$"]["name"](${bbox});`
    + `nwr["amenity"~"^(restaurant|cafe|bar|pub|fast_food)$"]["name"](${bbox});`
    + `nwr["tourism"~"^(alpine_hut|wilderness_hut)$"]["name"](${bbox}););`
    + 'out tags center;';
}

/**
 * Overpass's own account of a query it did not finish (it still answers 200,
 * usually with nothing), or null. As PisteService.overpassFailure in the app.
 */
function overpassFailure(text) {
  const tail = text.slice(text.lastIndexOf(']') + 1);
  const m = /"remark"\s*:\s*"((?:[^"\\]|\\.)*)"/.exec(tail);
  if (!m) return null;
  const lower = m[1].toLowerCase();
  return lower.includes('error') || lower.includes('timed out') || lower.includes('out of memory') ? m[1] : null;
}

const LIFT_TYPES = new Set([
  'cable_car', 'gondola', 'mixed_lift', 'chair_lift', 'drag_lift', 't-bar', 'j-bar', 'platter',
  'rope_tow', 'magic_carpet', 'funicular',
]);
const FOOD = new Set(['restaurant', 'cafe', 'bar', 'pub', 'fast_food']);
const VILLAGE = new Set(['town', 'village', 'hamlet', 'suburb', 'neighbourhood', 'locality']);

const round6 = (v) => Math.round(v * 1e6) / 1e6;
const tagText = (v) => (v === undefined || v === null ? null : String(v));

/**
 * Overpass elements to the app's stored form, by the rules of the app's
 * parseOverpass and parsePlaces (lib/core/pistes.dart, route_places.dart).
 * Coordinates are rounded to 6 decimals (10 cm) and a point repeated by that
 * is dropped. Places more than about 2 km from every piste and lift are left
 * out: a 50 km tile holds whole towns, whose cafés are no use on a ski map.
 */
function encodePisteTile(elements, bounds) {
  const ways = [];
  const cells = new Set();
  const CELL = 0.02;
  for (const e of elements) {
    if (!e || e.type !== 'way' || !Array.isArray(e.geometry) || e.geometry.length < 2) continue;
    const tags = e.tags && typeof e.tags === 'object' ? e.tags : {};
    const c = [];
    for (const g of e.geometry) {
      if (!g || typeof g.lat !== 'number' || typeof g.lon !== 'number') continue;
      const lat = round6(g.lat);
      const lon = round6(g.lon);
      if (c.length >= 2 && c[c.length - 2] === lat && c[c.length - 1] === lon) continue;
      c.push(lat, lon);
    }
    if (c.length < 4 || !Number.isSafeInteger(e.id)) continue;
    const aerialway = typeof tags.aerialway === 'string' ? tags.aerialway : (tags.railway === 'funicular' ? 'funicular' : null);
    if (aerialway !== null && LIFT_TYPES.has(aerialway)) {
      ways.push({ id: e.id, k: 'l', n: tagText(tags.name ?? tags.ref) ?? '', d: aerialway, c });
    } else if (tags['piste:type'] === 'downhill') {
      const name = tagText(tags['piste:name'] ?? tags.name ?? tags['piste:ref'] ?? tags.ref) ?? '';
      ways.push({ id: e.id, k: 'p', n: name, d: tagText(tags['piste:difficulty']) ?? '', c });
    } else {
      continue;
    }
    for (let i = 0; i < c.length; i += 2) cells.add(`${Math.floor(c[i] / CELL)},${Math.floor(c[i + 1] / CELL)}`);
  }
  const nearWays = (lat, lon) => {
    const r = Math.floor(lat / CELL);
    const q = Math.floor(lon / CELL);
    for (let dr = -1; dr <= 1; dr++) {
      for (let dq = -1; dq <= 1; dq++) if (cells.has(`${r + dr},${q + dq}`)) return true;
    }
    return false;
  };
  const places = [];
  const byName = new Map();
  for (const e of elements) {
    if (!e || !e.tags || typeof e.tags !== 'object') continue;
    const name = String(e.tags.name ?? '').trim();
    if (!name) continue;
    const { place, amenity, tourism } = e.tags;
    let kind;
    if (tourism === 'alpine_hut' || tourism === 'wilderness_hut') kind = 'hut';
    else if (FOOD.has(amenity)) kind = 'food';
    else if (VILLAGE.has(place) && e.type === 'node') kind = 'village';
    else continue;
    let lat = null;
    let lon = null;
    if (typeof e.lat === 'number' && typeof e.lon === 'number') {
      lat = e.lat;
      lon = e.lon;
    } else if (e.center && typeof e.center.lat === 'number' && typeof e.center.lon === 'number') {
      lat = e.center.lat;
      lon = e.center.lon;
    } else if (Array.isArray(e.geometry)) {
      let la = 0;
      let lo = 0;
      let n = 0;
      for (const g of e.geometry) {
        if (g && typeof g.lat === 'number' && typeof g.lon === 'number') {
          la += g.lat;
          lo += g.lon;
          n++;
        }
      }
      if (n > 0) {
        lat = la / n;
        lon = lo / n;
      }
    }
    if (lat === null || !nearWays(lat, lon)) continue;
    const key = `${kind}|${name.toLowerCase()}`;
    const same = byName.get(key) || [];
    if (same.some((p) => Math.abs(p.la - lat) < 0.0014 && Math.abs(p.lo - lon) < 0.002)) continue;
    const p = { n: name, t: kind, la: round6(lat), lo: round6(lon) };
    same.push(p);
    byName.set(key, same);
    places.push(p);
  }
  return { v: 1, bounds: bounds.map(round6), ways, places };
}

/** A response body sent as it is, with its own headers. */
class Raw {
  constructor(body, headers = {}) {
    this.body = typeof body === 'string' ? Buffer.from(body) : body;
    this.headers = headers;
  }
}

/**
 * The tile files, the Overpass worker that fills them and the
 * GET /api/pistes/9/{x}/{y} route. [cfg.pisteFetch] stands in for fetch in
 * tests, which therefore never reach Overpass.
 */
function createPistes(cfg, limiter) {
  const doFetch = cfg.pisteFetch || ((...a) => fetch(...a));
  const endpoints = cfg.overpassEndpoints || OVERPASS_ENDPOINTS;
  const root = path.join(cfg.dataDir, 'pistes', String(PISTE_ZOOM));
  const requested = new Map(); // "x/y" -> {x, y}: asked for by an app, first in first out
  const refresh = new Map(); // "x/y" -> {x, y}: held but old
  const failedUntil = new Map(); // "x/y" -> ms: not tried again before then
  const seed = cfg.pisteSeed ? pisteSeedTiles(cfg.pisteSeedAreas || EUROPE_SKI_AREAS) : [];
  let seedPos = seed.length; // start() begins the pass
  let current = null; // the tile being fetched
  let running = false;
  let timer = null;
  let rescanTimer = null;
  let lastEnd = 0; // real time the previous Overpass request ended
  let backoffMs = 0;
  let idleWaiters = [];
  const stats = { fetched: 0, failed: 0, seeded: 0 };

  const key = (x, y) => `${x}/${y}`;
  const fileOf = (x, y) => path.join(root, String(x), `${y}.json.gz`);

  function has(x, y) {
    try {
      fs.accessSync(fileOf(x, y));
      return true;
    } catch (_) {
      return false;
    }
  }

  function writeTile(x, y, gz) {
    const file = fileOf(x, y);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const tmp = `${file}.tmp-${process.pid}`;
    fs.writeFileSync(tmp, gz);
    // A tile's age is on the server's clock (the test's clock in tests).
    const t = cfg.now() / 1000;
    fs.utimesSync(tmp, t, t);
    fs.renameSync(tmp, file);
  }

  async function overpass(query) {
    let last = null;
    for (const url of endpoints) {
      const host = new URL(url).host;
      try {
        const res = await doFetch(url, {
          method: 'POST',
          headers: {
            'content-type': 'application/x-www-form-urlencoded',
            accept: 'application/json',
            'user-agent': cfg.pisteUserAgent,
          },
          body: new URLSearchParams({ data: query }).toString(),
          signal: AbortSignal.timeout(cfg.overpassTimeoutMs),
        });
        const text = await res.text();
        if (res.status !== 200) {
          const err = new Error(`${host} answered HTTP ${res.status}`);
          err.status = res.status;
          throw err;
        }
        if (!text.trimStart().startsWith('{')) throw new Error(`${host} did not answer with JSON`);
        const remark = overpassFailure(text);
        if (remark) {
          const err = new Error(`${host} gave up: ${remark.slice(0, 120)}`);
          err.status = 504;
          throw err;
        }
        const json = JSON.parse(text);
        if (!json || !Array.isArray(json.elements)) throw new Error(`${host} sent no elements`);
        return json.elements;
      } catch (e) {
        // A busy server is what decides the backoff: keep that error.
        if (!last || e.status === 429 || e.status === 504) last = e;
      }
    }
    throw last || new Error('no Overpass server');
  }

  async function fetchTile({ x, y }) {
    const bounds = pisteTileBounds(x, y);
    const elements = await overpass(pisteQuery(bounds));
    const body = encodePisteTile(elements, bounds);
    const gz = await new Promise((resolve, reject) => {
      zlib.gzip(JSON.stringify(body), { level: 9 }, (err, out) => (err ? reject(err) : resolve(out)));
    });
    writeTile(x, y, gz);
    return body;
  }

  const hasWork = () => requested.size > 0 || seedPos < seed.length || refresh.size > 0;

  /** The next tile to fetch: asked for first, then seeding, then old ones. */
  function next() {
    const now = cfg.now();
    for (const [k, t] of requested) {
      requested.delete(k);
      return { ...t, why: 'asked' };
    }
    while (seedPos < seed.length) {
      const t = seed[seedPos++];
      if ((failedUntil.get(key(t.x, t.y)) || 0) > now || has(t.x, t.y)) continue;
      return { ...t, why: 'seed' };
    }
    for (const [k, t] of refresh) {
      refresh.delete(k);
      if ((failedUntil.get(k) || 0) > now) continue;
      return { ...t, why: 'refresh' };
    }
    return null;
  }

  function schedule(ms) {
    if (!running || timer) return;
    timer = setTimeout(() => {
      timer = null;
      pump();
    }, Math.max(0, ms));
    timer.unref();
  }

  function settleIdle() {
    if (current || hasWork()) return;
    const waiters = idleWaiters;
    idleWaiters = [];
    for (const w of waiters) w();
  }

  async function pump() {
    if (!running || current) return;
    if (!hasWork()) return settleIdle();
    const wait = lastEnd + cfg.pisteSpacingMs + backoffMs - Date.now();
    if (wait > 0) return schedule(wait);
    const t = next();
    if (!t) return settleIdle();
    current = t;
    const k = key(t.x, t.y);
    try {
      const body = await fetchTile(t);
      failedUntil.delete(k);
      // Fetched now, whoever else had it down as old meanwhile.
      refresh.delete(k);
      backoffMs = 0;
      stats.fetched++;
      if (t.why === 'seed') {
        stats.seeded++;
        if (stats.seeded % 100 === 0) cfg.log(`pistes: ${stats.seeded} tiles seeded, ${seed.length - seedPos} left to look at`);
        if (seedPos >= seed.length) cfg.log(`pistes: seeding pass done, ${stats.seeded} tiles fetched`);
      } else if (t.why === 'asked' && stats.fetched <= 20) {
        cfg.log(`pistes: fetched tile ${k} (${body.ways.length} ways)`);
      }
    } catch (e) {
      stats.failed++;
      const busyServer = !!e && (e.status === 429 || e.status === 504);
      if (busyServer) backoffMs = Math.min(Math.max(backoffMs * 2, cfg.pisteBackoffMs), cfg.pisteMaxBackoffMs);
      failedUntil.set(k, cfg.now() + cfg.pisteRetryFailedMs);
      if (stats.failed <= 5 || stats.failed % 50 === 0) {
        const why = e && e.message ? e.message : String(e);
        cfg.log(`pistes: tile ${k} failed (${why})${busyServer ? `, next request in ${Math.round(backoffMs / 1000)} s` : ''}, ${stats.failed} failures so far`);
      }
    } finally {
      current = null;
      lastEnd = Date.now();
    }
    schedule(0);
  }

  /** Restart the seeding pass and queue the tiles held for too long. */
  async function rescan() {
    seedPos = 0;
    const now = cfg.now();
    let xs = [];
    try {
      xs = await fs.promises.readdir(root);
    } catch (_) {
      xs = [];
    }
    for (const xName of xs) {
      if (!/^\d+$/.test(xName)) continue;
      let ys = [];
      try {
        ys = await fs.promises.readdir(path.join(root, xName));
      } catch (_) {
        continue;
      }
      for (const f of ys) {
        const m = /^(\d+)\.json\.gz$/.exec(f);
        if (!m) continue;
        try {
          const st = await fs.promises.stat(path.join(root, xName, f));
          if (now - st.mtimeMs > cfg.pisteRefreshMs) refresh.set(key(+xName, +m[1]), { x: +xName, y: +m[1] });
        } catch (_) { /* gone meanwhile */ }
      }
    }
    if (refresh.size > 0) cfg.log(`pistes: ${refresh.size} tiles older than ${Math.round(cfg.pisteRefreshMs / DAY)} days to fetch again`);
    pump();
  }

  /** Ask for a tile not held: [status, seconds to wait]. */
  function ask(x, y, ip) {
    const k = key(x, y);
    const now = cfg.now();
    const failed = failedUntil.get(k) || 0;
    if (failed > now) return [202, Math.min(3600, Math.ceil((failed - now) / 1000))];
    let ahead;
    if (current && current.x === x && current.y === y) {
      ahead = 0;
    } else if (requested.has(k)) {
      ahead = [...requested.keys()].indexOf(k) + 1;
    } else {
      if (requested.size >= cfg.pisteMaxQueue) return [503, 120];
      if (!limiter.hit('pisteask', ip, cfg.ratePisteAsk)) return [429, 600];
      requested.set(k, { x, y });
      ahead = requested.size;
      pump();
    }
    // A tile takes the spacing plus a few seconds of Overpass.
    const perTile = cfg.pisteSpacingMs + 8000;
    return [202, Math.min(600, Math.max(2, Math.ceil((ahead * perTile + backoffMs) / 1000)))];
  }

  function etagMatches(req, etag) {
    const inm = req.headers['if-none-match'];
    if (typeof inm !== 'string') return false;
    // A proxy that recompresses the body (Cloudflare) sends the ETag back weak.
    return inm.split(',').some((v) => {
      const t = v.trim();
      return t === '*' || t.replace(/^W\//, '') === etag;
    });
  }

  /** GET /api/pistes/9/{x}/{y}; null for a path that is not under /api/pistes. */
  async function handle(req, ip, parts) {
    if (parts[0] !== 'api' || parts[1] !== 'pistes') return null;
    const ok = parts.length === 5 && parts[2] === String(PISTE_ZOOM) && /^\d{1,3}$/.test(parts[3]) && /^\d{1,3}$/.test(parts[4]);
    const x = ok ? Number(parts[3]) : -1;
    const y = ok ? Number(parts[4]) : -1;
    if (!ok || x >= PISTE_TILES || y >= PISTE_TILES) throw new HttpError(404, 'not_found', 'no such tile');
    if (req.method !== 'GET' && req.method !== 'HEAD') throw new HttpError(405, 'method_not_allowed');
    const file = fileOf(x, y);
    let gz = null;
    let st = null;
    try {
      st = await fs.promises.stat(file);
      gz = await fs.promises.readFile(file);
    } catch (e) {
      if (e.code !== 'ENOENT') throw e;
    }
    if (!gz) {
      const [status, retry] = ask(x, y, ip);
      const code = status === 202 ? 'queued' : status === 503 ? 'busy' : 'rate_limited';
      return [status, new Raw(JSON.stringify({ status: code, retryAfter: retry }), {
        'Content-Type': 'application/json; charset=utf-8',
        'Cache-Control': 'no-store',
        'Retry-After': String(retry),
      })];
    }
    if (cfg.now() - st.mtimeMs > cfg.pisteRefreshMs && !refresh.has(key(x, y))) {
      refresh.set(key(x, y), { x, y });
      pump();
    }
    const etag = `"${crypto.createHash('sha1').update(gz).digest('base64url').slice(0, 22)}"`;
    const headers = {
      ETag: etag,
      'Cache-Control': `public, max-age=${Math.round(cfg.pisteMaxAgeS)}`,
      Vary: 'Accept-Encoding',
      'Last-Modified': new Date(st.mtimeMs).toUTCString(),
    };
    if (etagMatches(req, etag)) return [304, new Raw(Buffer.alloc(0), headers)];
    const gzip = /\bgzip\b/i.test(String(req.headers['accept-encoding'] || ''));
    return [200, new Raw(gzip ? gz : zlib.gunzipSync(gz), {
      ...headers,
      'Content-Type': 'application/json; charset=utf-8',
      ...(gzip ? { 'Content-Encoding': 'gzip' } : {}),
    })];
  }

  return {
    handle,
    stats,
    get queued() {
      return requested.size;
    },
    start() {
      running = true;
      if (seed.length) cfg.log(`pistes: seeding ${seed.length} tiles of Europe's ski areas (tiles already held are skipped)`);
      if (cfg.pisteRescanMs > 0) {
        rescanTimer = setInterval(() => { rescan().catch(() => {}); }, cfg.pisteRescanMs);
        rescanTimer.unref();
      }
      this.ready = rescan().catch(() => {});
    },
    /** Resolves once the look at the tiles on disk made at start is done. */
    ready: Promise.resolve(),
    stop() {
      running = false;
      if (timer) clearTimeout(timer);
      timer = null;
      if (rescanTimer) clearInterval(rescanTimer);
      rescanTimer = null;
      const waiters = idleWaiters;
      idleWaiters = [];
      for (const w of waiters) w();
    },
    /** Resolves once nothing is queued or being fetched (for tests). */
    idle() {
      if (!current && !hasWork()) return Promise.resolve();
      return new Promise((resolve) => idleWaiters.push(resolve));
    },
    rescan,
  };
}

function createApp(options = {}) {
  const cfg = { ...DEFAULTS, ...options };
  const store = new Store(cfg);
  const limiter = new RateLimiter(cfg.now);
  const invitePage = buildInvitePage(cfg.appUrl);
  const stravaRoutes = createStrava(cfg, limiter, invitePage.headers);
  const accountRoutes = createAccounts(cfg, limiter);
  const pistes = cfg.pistes ? createPistes(cfg, limiter) : null;
  // A server with piste tiles switched off does not offer them.
  const features = pistes ? FEATURES : FEATURES.filter((f) => f !== 'pistes');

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

  /** A trail point as sent to clients (without the server's own bookkeeping). */
  const publicTrailPoint = (p) => ({ t: p.t, lat: p.lat, lon: p.lon, state: p.state });

  /**
   * [trail]: null for none, otherwise {since}: only the trail points this
   * server received at or after that server time (0 = the whole trail).
   */
  function publicMember(m, trail, now) {
    const out = {
      id: m.id,
      name: m.name,
      lastSeen: m.lastSeen || null,
      state: m.state,
      battery: m.battery,
      position: m.position,
      stats: m.stats && now - m.stats.at <= cfg.statsTtlMs ? m.stats : null,
      status: m.status && m.status.expiresAt > now ? m.status : null,
    };
    if (trail) {
      // Points from a snapshot older than `r` count as received when they were fixed.
      const points = trail.since > 0 ? m.trail.filter((p) => (p.r || p.t) >= trail.since) : m.trail;
      out.trail = points.map(publicTrailPoint);
    }
    return out;
  }

  function publicMeetup(group, now) {
    const m = group.meetup;
    if (!m || m.expiresAt <= now) return null;
    const setter = m.by ? group.members.get(m.by) : null;
    // The setter's current name; the stored one if they have left since.
    return { ...m, byName: setter ? setter.name : m.byName };
  }

  function membersPayload(group, trail = null) {
    const now = cfg.now();
    return {
      serverTime: now,
      features,
      group: { code: formatCode(group.code), name: group.name },
      meetup: publicMeetup(group, now),
      members: Array.from(group.members.values())
        .sort((a, b) => a.joinedAt - b.joinedAt)
        .map((m) => publicMember(m, trail, now)),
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
      stats: null,
      status: null,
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
      code, name: groupName, tokenHash: sha256(token), token, createdAt: now, lastActive: now, meetup: null,
      members: new Map(),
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
    let trail = null;
    if (url.searchParams.get('trail') === '1') {
      // trailSince (the serverTime of the client's previous answer) lets a client
      // that already holds the trail fetch only what arrived since.
      const since = Number(url.searchParams.get('trailSince'));
      trail = { since: Number.isFinite(since) && since > 0 ? since : 0 };
    }
    return [200, membersPayload(group, trail)];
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
    // Optional summary of the member's day so far, for the group leaderboard.
    const stats = body.stats === undefined || body.stats === null ? null : cleanStats(body.stats, now);

    if (stats) member.stats = stats;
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
      // r: when it reached the server. A backlog sent after a dead zone has old
      // fix times but is new to everyone else, which is what trailSince asks for.
      member.trail.push({ t: p.t, lat: p.lat, lon: p.lon, state: p.state, r: now });
    }
    member.trail.sort((a, b) => a.t - b.t);
    member.trail = member.trail.filter((p) => now - p.t <= cfg.trailMs).slice(-cfg.maxTrailPoints);
    store.dirty = true;
    // The reply doubles as a members poll so a tracking client needs one request per cycle.
    return [200, { ok: true, accepted: clean.length, ...membersPayload(group) }];
  }

  /** Count one write by a member against a per-member limit. */
  function memberRate(kind, group, member, limit) {
    if (!limiter.hit(kind, `${group.code}/${member.id}`, limit)) {
      throw new HttpError(429, 'rate_limited', 'too many changes, try again in a few minutes');
    }
  }

  /** An optional short text: undefined/null/blank -> null, a non-string -> undefined (invalid). */
  function optText(value, maxLen) {
    if (value === undefined || value === null) return null;
    if (typeof value !== 'string') return undefined;
    return cleanName(value, maxLen);
  }

  async function handleMeetupSet(req, ip, rawCode, memberId) {
    const group = requireGroup(req, ip, rawCode);
    const member = requireMember(req, ip, group, memberId);
    memberRate('meetup', group, member, cfg.rateMeetup);
    const body = await readBody(req);
    const now = cfg.now();
    if (!num(body.lat, -90, 90) || !num(body.lon, -180, 180)) {
      throw new HttpError(400, 'bad_meetup', 'lat/lon out of range');
    }
    const label = optText(body.label, cfg.maxLabelLen);
    if (label === undefined) throw new HttpError(400, 'bad_meetup', 'label must be a string');
    let time = null;
    if (body.time !== undefined && body.time !== null) {
      // A little slack backwards for phone clocks that run fast or slow.
      if (!num(body.time, now - 15 * MIN, now + cfg.meetupMaxAheadMs)) {
        throw new HttpError(400, 'bad_meetup', `time must be epoch ms within the next ${cfg.meetupMaxAheadMs / HOUR} hours`);
      }
      time = Math.round(body.time);
    }
    group.meetup = {
      lat: Math.round(body.lat * 1e6) / 1e6,
      lon: Math.round(body.lon * 1e6) / 1e6,
      label,
      time,
      by: member.id,
      byName: member.name,
      at: now,
      expiresAt: Math.max(now + cfg.meetupTtlMs, time === null ? 0 : time + cfg.meetupAfterTimeMs),
    };
    group.lastActive = now;
    store.dirty = true;
    return [200, { ok: true, ...membersPayload(group) }];
  }

  function handleMeetupClear(req, ip, rawCode, memberId) {
    const group = requireGroup(req, ip, rawCode);
    const member = requireMember(req, ip, group, memberId);
    memberRate('meetup', group, member, cfg.rateMeetup);
    if (group.meetup) {
      group.meetup = null;
      group.lastActive = cfg.now();
      store.dirty = true;
    }
    return [200, { ok: true, ...membersPayload(group) }];
  }

  async function handleStatusSet(req, ip, rawCode, memberId) {
    const group = requireGroup(req, ip, rawCode);
    const member = requireMember(req, ip, group, memberId);
    memberRate('status', group, member, cfg.rateStatus);
    const body = await readBody(req);
    const text = cleanName(body.text, cfg.maxStatusLen);
    if (!text) throw new HttpError(400, 'bad_status', 'text must be a non-empty string');
    let ttlMs = cfg.statusTtlMs;
    if (body.ttlMin !== undefined && body.ttlMin !== null) {
      if (!num(body.ttlMin, 1, cfg.statusMaxTtlMs / MIN)) {
        throw new HttpError(400, 'bad_status', `ttlMin must be 1..${cfg.statusMaxTtlMs / MIN}`);
      }
      ttlMs = Math.round(body.ttlMin * MIN);
    }
    const now = cfg.now();
    // lastSeen is left alone: it says how fresh the position is.
    member.status = { text, at: now, expiresAt: now + ttlMs };
    group.lastActive = now;
    store.dirty = true;
    return [200, { ok: true, ...membersPayload(group) }];
  }

  function handleStatusClear(req, ip, rawCode, memberId) {
    const group = requireGroup(req, ip, rawCode);
    const member = requireMember(req, ip, group, memberId);
    memberRate('status', group, member, cfg.rateStatus);
    if (member.status) {
      member.status = null;
      store.dirty = true;
    }
    return [200, { ok: true, ...membersPayload(group) }];
  }

  /**
   * The page behind an invite link. It never looks the group up, so it shows
   * the same thing for a code that exists and one that does not, and a visit
   * changes nothing on the server.
   */
  function handleInvite(ip, rawCode) {
    if (!limiter.hit('invite', ip, cfg.rateInvite)) {
      return [429, new Html(invitePage.limited, { 'Retry-After': String(Math.ceil(cfg.rateInvite[1] / 1000)) })];
    }
    let code = null;
    try {
      code = normaliseCode(decodeURIComponent(rawCode));
    } catch (_) { /* malformed escape: not a code */ }
    if (!code) return [404, new Html(invitePage.invalid)];
    return [200, new Html(invitePage.forCode(formatCode(code)))];
  }

  /**
   * The member's day summary on its own, without a position: after STOP, or
   * in the evening, so the leaderboard has the day's final numbers.
   */
  async function handleStatsAlone(req, ip, rawCode, memberId) {
    const group = requireGroup(req, ip, rawCode);
    const member = requireMember(req, ip, group, memberId);
    memberRate('statsalone', group, member, cfg.rateStatsAlone);
    const body = await readBody(req);
    const now = cfg.now();
    if (body.stats === undefined || body.stats === null) throw new HttpError(400, 'bad_stats', 'stats must be an object');
    member.stats = cleanStats(body.stats, now);
    member.lastSeen = now;
    group.lastActive = now;
    store.dirty = true;
    return [200, { ok: true, ...membersPayload(group) }];
  }

  /**
   * Speeds of lifts as measured on a member's recorded rides: the way id
   * of the lift and metres per second along its line, nothing else. Kept
   * per lift, not per member or group.
   */
  async function handleLiftSpeedsAdd(req, ip, rawCode, memberId) {
    const group = requireGroup(req, ip, rawCode);
    const member = requireMember(req, ip, group, memberId);
    memberRate('liftspeeds', group, member, cfg.rateLiftSpeeds);
    const body = await readBody(req);
    if (!Array.isArray(body.rides) || body.rides.length > cfg.maxLiftRides) {
      throw new HttpError(400, 'bad_rides', `rides must be a list of at most ${cfg.maxLiftRides}`);
    }
    const now = cfg.now();
    let accepted = 0;
    for (const r of body.rides) {
      if (!r || !Number.isSafeInteger(r.id) || r.id <= 0 || !num(r.v, 0.5, 15)) continue;
      let lift = store.lifts.get(r.id);
      if (!lift) {
        if (store.lifts.size >= cfg.maxLifts) continue;
        lift = { at: now, v: [] };
        store.lifts.set(r.id, lift);
      }
      lift.v.push(Math.round(r.v * 100) / 100);
      if (lift.v.length > cfg.maxLiftSamples) lift.v.splice(0, lift.v.length - cfg.maxLiftSamples);
      lift.at = now;
      accepted++;
    }
    if (accepted) store.dirty = true;
    return [200, { ok: true, accepted }];
  }

  /** Every lift's learned speed (the median of its measurements), or those changed since `since`. */
  function handleLiftSpeeds(req, ip, rawCode, url) {
    requireGroup(req, ip, rawCode);
    const since = Number(url.searchParams.get('since')) || 0;
    const lifts = [];
    for (const [id, l] of store.lifts) {
      if (l.at <= since) continue;
      const sorted = [...l.v].sort((a, b) => a - b);
      const mid = sorted.length >> 1;
      const median = sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
      lifts.push([id, Math.round(median * 100) / 100, sorted.length]);
    }
    return [200, { serverTime: cfg.now(), lifts }];
  }

  /** Any member may rename the group; everyone sees it in their next member list. */
  async function handleGroupName(req, ip, rawCode, memberId) {
    const group = requireGroup(req, ip, rawCode);
    const member = requireMember(req, ip, group, memberId);
    memberRate('groupname', group, member, cfg.rateGroupName);
    const body = await readBody(req);
    const name = cleanName(body.groupName, cfg.maxGroupNameLen);
    if (!name) throw new HttpError(400, 'bad_group_name', 'groupName must be a non-empty string');
    group.name = name;
    group.lastActive = cfg.now();
    store.dirty = true;
    return [200, { ok: true, groupName: name, ...membersPayload(group) }];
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
    if (parts.length === 2 && parts[0] === 'j') {
      if (method !== 'GET' && method !== 'HEAD') throw new HttpError(405, 'method_not_allowed');
      return handleInvite(ip, parts[1]);
    }
    if (parts[0] === 'api' && parts[1] === 'pistes' && pistes) {
      const out = await pistes.handle(req, ip, parts);
      if (out) return out;
    }
    if (parts[0] === 'strava' && stravaRoutes) {
      const out = await stravaRoutes.handle(req, ip, parts, url, readBody, authFail);
      if (out) return out;
    }
    if (parts[0] === 'api' && parts[1] === 'account' && accountRoutes) {
      const out = await accountRoutes.handle(req, ip, parts, { readBody, bearer, authFail });
      if (out) return out;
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
      if (parts.length === 4 && parts[3] === 'liftspeeds') {
        if (method !== 'GET') throw new HttpError(405, 'method_not_allowed');
        return handleLiftSpeeds(req, ip, parts[2], url);
      }
      if (parts.length === 6 && parts[3] === 'members' && parts[5] === 'liftspeeds') {
        if (method !== 'POST') throw new HttpError(405, 'method_not_allowed');
        return handleLiftSpeedsAdd(req, ip, parts[2], parts[4]);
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
      if (parts.length === 6 && parts[3] === 'members' && parts[5] === 'meetup') {
        if (method === 'PUT' || method === 'POST') return handleMeetupSet(req, ip, parts[2], parts[4]);
        if (method === 'DELETE') return handleMeetupClear(req, ip, parts[2], parts[4]);
        throw new HttpError(405, 'method_not_allowed');
      }
      if (parts.length === 6 && parts[3] === 'members' && parts[5] === 'status') {
        if (method === 'PUT' || method === 'POST') return handleStatusSet(req, ip, parts[2], parts[4]);
        if (method === 'DELETE') return handleStatusClear(req, ip, parts[2], parts[4]);
        throw new HttpError(405, 'method_not_allowed');
      }
      if (parts.length === 6 && parts[3] === 'members' && parts[5] === 'stats') {
        if (method === 'PUT' || method === 'POST') return handleStatsAlone(req, ip, parts[2], parts[4]);
        throw new HttpError(405, 'method_not_allowed');
      }
      if (parts.length === 6 && parts[3] === 'members' && parts[5] === 'groupname') {
        if (method === 'PUT' || method === 'PATCH') return handleGroupName(req, ip, parts[2], parts[4]);
        throw new HttpError(405, 'method_not_allowed');
      }
    }
    throw new HttpError(404, 'not_found', 'no such endpoint');
  }

  function send(res, status, obj) {
    if (obj instanceof Raw) {
      res.writeHead(status, {
        ...obj.headers,
        ...(status === 304 ? {} : { 'Content-Length': obj.body.length }),
        'X-Content-Type-Options': 'nosniff',
      });
      res.end(status === 304 ? undefined : obj.body);
      return;
    }
    if (obj instanceof Html) {
      res.writeHead(status, {
        'Content-Type': 'text/html; charset=utf-8',
        'Content-Length': Buffer.byteLength(obj.body),
        ...invitePage.headers,
        ...obj.headers,
      });
      res.end(obj.body);
      return;
    }
    if (obj instanceof Bytes) {
      res.writeHead(status, {
        'Content-Length': obj.body.length,
        'Cache-Control': 'no-store',
        'X-Content-Type-Options': 'nosniff',
        ...obj.headers,
      });
      res.end(obj.body);
      return;
    }
    const body = JSON.stringify(obj);
    res.writeHead(status, {
      'Content-Type': 'application/json; charset=utf-8',
      'Content-Length': Buffer.byteLength(body),
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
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
    if (stravaRoutes) stravaRoutes.sweep();
    if (accountRoutes) accountRoutes.sweep();
    if (removed.groups || removed.members) {
      cfg.log(`purged ${removed.groups} groups, ${removed.members} members, ${removed.positions} positions`);
    }
    return removed;
  }

  function snapshot() {
    // Accounts write their file with every change; this catches what is
    // only noted in passing (when a session was last used).
    if (accountRoutes) accountRoutes.flush();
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
    /** The account store, or null while accounts are off. */
    accounts: accountRoutes ? accountRoutes.store : null,
    pistes,
    server,
    purge: maintenance,
    snapshot,
    /** Load state, start timers and listen. Resolves with the bound port. */
    start() {
      const n = store.load();
      // Without a mailer accounts.json is not even read.
      if (accountRoutes) cfg.log(`accounts are on, ${accountRoutes.store.load()} loaded from ${cfg.dataDir}`);
      if (pistes) pistes.start();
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
      if (pistes) pistes.stop();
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
    appUrl: process.env.APP_URL || DEFAULTS.appUrl,
    strava: process.env.STRAVA_CLIENT_ID && process.env.STRAVA_CLIENT_SECRET
      ? { clientId: process.env.STRAVA_CLIENT_ID, clientSecret: process.env.STRAVA_CLIENT_SECRET }
      : null,
    accountMail: accountMailFromEnv(process.env, DEFAULTS.log),
    pistes: process.env.PISTES !== '0',
    pisteSeed: process.env.PISTE_SEED !== '0',
    // Never closer than 10 s apart, whatever the environment says.
    pisteSpacingMs: Math.max(10, envInt('PISTE_SPACING_S', DEFAULTS.pisteSpacingMs / 1000)) * 1000,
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

module.exports = {
  createApp, normaliseCode, formatCode, cleanPosition, cleanStats, buildInvitePage, DEFAULTS, FEATURES,
  normaliseEmail, smtpSend, smtpMailer, accountMailFromEnv,
  encodePisteTile, pisteSeedTiles, pisteTileBounds, pisteQuery, EUROPE_SKI_AREAS, OVERPASS_ENDPOINTS,
};
