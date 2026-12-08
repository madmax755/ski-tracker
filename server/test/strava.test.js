'use strict';
// The optional Strava connection: off without credentials, and with them the
// begin / callback / claim / refresh / revoke round trip against a fake Strava.
const test = require('node:test');
const assert = require('node:assert/strict');

const { MIN, startApp } = require('./helpers.js');

const CLIENT = { clientId: '12345', clientSecret: 'shh-secret' };

/** A fake Strava: records every call, answers from [answers] by grant type. */
function fakeStrava(answers = {}) {
  const calls = [];
  const fetch = async (url, init) => {
    const params = Object.fromEntries(new URLSearchParams(init.body));
    calls.push({ url, params, headers: init.headers });
    const key = url.endsWith('/revoke') ? 'revoke' : params.grant_type;
    const a = answers[key] || { status: 500, json: {} };
    if (a.throws) throw new Error('network down');
    return { status: a.status, json: async () => a.json };
  };
  return { fetch, calls };
}

const tokenAnswer = {
  status: 200,
  json: {
    token_type: 'Bearer', access_token: 'acc-1', refresh_token: 'ref-1', expires_at: 1800021600, expires_in: 21600,
    scope: 'activity:write', athlete: { id: 77, firstname: 'Max', lastname: 'K', city: 'Lyon', profile: 'x' },
  },
};

test('without credentials every /strava path is a 404, as before', async (t) => {
  const ctx = await startApp();
  t.after(() => ctx.app.stop());
  for (const [method, path] of [['GET', '/strava/config'], ['POST', '/strava/begin'], ['GET', '/strava/callback?state=x&code=y'],
    ['POST', '/strava/claim'], ['POST', '/strava/refresh'], ['POST', '/strava/revoke']]) {
    const r = await ctx.call(method, path, method === 'POST' ? { body: {} } : {});
    assert.equal(r.status, 404, path);
    assert.equal(r.json.error, 'not_found');
  }
  // Half the credentials is none.
  const half = await startApp({ strava: { clientId: '1', clientSecret: '' } });
  t.after(() => half.app.stop());
  assert.equal((await half.call('GET', '/strava/config')).status, 404);
});

test('connect: begin, Strava sends the browser back, the app claims the tokens once', async (t) => {
  const s = fakeStrava({ authorization_code: tokenAnswer });
  const logs = [];
  const ctx = await startApp({ strava: CLIENT, stravaFetch: s.fetch, log: (m) => logs.push(m) });
  t.after(() => ctx.app.stop());

  const config = await ctx.call('GET', '/strava/config');
  assert.deepEqual(config.json, { clientId: '12345', scope: 'activity:write' });

  const begun = await ctx.call('POST', '/strava/begin', { body: {} });
  assert.equal(begun.status, 200);
  const { state, key, clientId } = begun.json;
  assert.equal(clientId, '12345');
  assert.ok(state.length >= 20 && key.length >= 30);

  // Before Strava has answered.
  assert.equal((await ctx.call('POST', '/strava/claim', { body: { state, key } })).status, 202);
  // The wrong key gets nothing.
  assert.equal((await ctx.call('POST', '/strava/claim', { body: { state, key: 'nope' } })).status, 403);

  const page = await ctx.call('GET', `/strava/callback?state=${state}&code=the-code&scope=read,activity:write`);
  assert.equal(page.status, 200);
  assert.match(page.headers.get('content-type'), /text\/html/);
  assert.match(page.text, /Connected to Strava/);
  assert.doesNotMatch(page.text, /acc-1|ref-1/);
  assert.match(page.headers.get('content-security-policy'), /default-src 'none'/);

  assert.equal(s.calls.length, 1);
  assert.equal(s.calls[0].url, 'https://www.strava.com/oauth/token');
  assert.deepEqual(s.calls[0].params, { client_id: '12345', client_secret: 'shh-secret', code: 'the-code', grant_type: 'authorization_code' });

  const claimed = await ctx.call('POST', '/strava/claim', { body: { state, key } });
  assert.equal(claimed.status, 200);
  assert.deepEqual(claimed.json, {
    access_token: 'acc-1', refresh_token: 'ref-1', expires_at: 1800021600, scope: 'activity:write',
    athlete: { id: 77, firstname: 'Max', lastname: 'K' },
  });
  // Once only.
  assert.equal((await ctx.call('POST', '/strava/claim', { body: { state, key } })).status, 404);
  // The callback cannot be replayed either.
  assert.equal((await ctx.call('GET', `/strava/callback?state=${state}&code=again`)).status, 400);
  assert.equal(s.calls.length, 1);

  // No token, secret or code in the log.
  for (const line of logs) assert.doesNotMatch(line, /acc-1|ref-1|shh-secret|the-code/);
});

test('connect: refused on Strava, failed exchange, unknown and expired states', async (t) => {
  const s = fakeStrava({ authorization_code: { status: 400, json: { message: 'Bad Request' } } });
  const ctx = await startApp({ strava: CLIENT, stravaFetch: s.fetch });
  t.after(() => ctx.app.stop());

  const a = (await ctx.call('POST', '/strava/begin', { body: {} })).json;
  const denied = await ctx.call('GET', `/strava/callback?state=${a.state}&error=access_denied`);
  assert.match(denied.text, /Not connected/);
  const r = await ctx.call('POST', '/strava/claim', { body: { state: a.state, key: a.key } });
  assert.equal(r.status, 403);
  assert.equal(r.json.error, 'denied');

  const b = (await ctx.call('POST', '/strava/begin', { body: {} })).json;
  assert.equal((await ctx.call('GET', `/strava/callback?state=${b.state}&code=c`)).status, 502);
  const failed = await ctx.call('POST', '/strava/claim', { body: { state: b.state, key: b.key } });
  assert.equal(failed.status, 502);
  assert.equal(failed.json.error, 'strava_failed');

  assert.equal((await ctx.call('GET', '/strava/callback?state=made-up&code=c')).status, 400);

  const c = (await ctx.call('POST', '/strava/begin', { body: {} })).json;
  ctx.clock.now += 16 * MIN;
  assert.equal((await ctx.call('GET', `/strava/callback?state=${c.state}&code=c`)).status, 400);
  assert.equal((await ctx.call('POST', '/strava/claim', { body: { state: c.state, key: c.key } })).status, 404);
  ctx.app.purge();
  assert.equal(s.calls.length, 1);
});

test('refresh and revoke go to Strava with the secret; refusals are told apart', async (t) => {
  const s = fakeStrava({
    refresh_token: { status: 200, json: { access_token: 'acc-2', refresh_token: 'ref-2', expires_at: 1800043200 } },
    revoke: { status: 200, json: null },
  });
  const ctx = await startApp({ strava: CLIENT, stravaFetch: s.fetch });
  t.after(() => ctx.app.stop());

  const r = await ctx.call('POST', '/strava/refresh', { body: { refresh_token: 'ref-1' } });
  assert.equal(r.status, 200);
  assert.deepEqual(r.json, { access_token: 'acc-2', refresh_token: 'ref-2', expires_at: 1800043200 });
  assert.deepEqual(s.calls[0].params, { client_id: '12345', client_secret: 'shh-secret', grant_type: 'refresh_token', refresh_token: 'ref-1' });

  assert.equal((await ctx.call('POST', '/strava/refresh', { body: {} })).status, 400);

  const v = await ctx.call('POST', '/strava/revoke', { body: { token: 'ref-2' } });
  assert.equal(v.status, 200);
  const call = s.calls.at(-1);
  assert.equal(call.url, 'https://www.strava.com/oauth/revoke');
  assert.deepEqual(call.params, { token: 'ref-2' });
  assert.equal(call.headers.authorization, `Basic ${Buffer.from('12345:shh-secret').toString('base64')}`);

  const refused = await startApp({ strava: CLIENT, stravaFetch: fakeStrava({ refresh_token: { status: 400, json: {} } }).fetch });
  t.after(() => refused.app.stop());
  const no = await refused.call('POST', '/strava/refresh', { body: { refresh_token: 'old' } });
  assert.equal(no.status, 401);
  assert.equal(no.json.error, 'strava_refused');

  const down = await startApp({ strava: CLIENT, stravaFetch: fakeStrava({ refresh_token: { throws: true } }).fetch });
  t.after(() => down.app.stop());
  assert.equal((await down.call('POST', '/strava/refresh', { body: { refresh_token: 'x' } })).status, 502);

  // GET on a POST route, and paths beyond the five.
  assert.equal((await ctx.call('GET', '/strava/refresh')).status, 405);
  assert.equal((await ctx.call('GET', '/strava/other')).status, 404);
});
