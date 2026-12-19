'use strict';

// End-to-end test against a mock WHOOP API: sign-in, token exchange, paging,
// token refresh on 401, normalisation and CSV export.

const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { normalize, localDate } = require('../lib/normalize');

function listen(server) {
  return new Promise((ok) => server.listen(0, '127.0.0.1', () => ok(server.address().port)));
}

function isoDaysAgo(n, hour) {
  const d = new Date();
  d.setUTCHours(hour, 0, 0, 0);
  return new Date(d.getTime() - n * 86_400_000).toISOString();
}

test('localDate applies the timezone offset', () => {
  assert.strictEqual(localDate('2026-03-02T03:30:00.000Z', '-05:00'), '2026-03-01');
  assert.strictEqual(localDate('2026-03-02T03:30:00.000Z', '+00:00'), '2026-03-02');
  assert.strictEqual(localDate('2026-03-01T22:00:00.000Z', '+09:00'), '2026-03-02');
});

test('normalize joins recovery to the wake date and skips naps and unscored records', () => {
  const wake = isoDaysAgo(1, 12);
  const raw = {
    sleep: [
      { id: 's1', start: isoDaysAgo(2, 4), end: wake, timezone_offset: '+00:00', nap: false, score_state: 'SCORED',
        score: { stage_summary: { total_in_bed_time_milli: 8 * 3.6e6, total_awake_time_milli: 0.5 * 3.6e6, total_light_sleep_time_milli: 4 * 3.6e6, total_slow_wave_sleep_time_milli: 1.5 * 3.6e6, total_rem_sleep_time_milli: 2 * 3.6e6, disturbance_count: 3 }, sleep_performance_percentage: 91, respiratory_rate: 15.2 } },
      { id: 's2', start: isoDaysAgo(1, 15), end: isoDaysAgo(1, 16), timezone_offset: '+00:00', nap: true, score_state: 'SCORED',
        score: { stage_summary: { total_light_sleep_time_milli: 0.5 * 3.6e6 } } },
    ],
    recovery: [
      { cycle_id: 9, sleep_id: 's1', score_state: 'SCORED', score: { recovery_score: 72, hrv_rmssd_milli: 55.55, resting_heart_rate: 51 } },
      { cycle_id: 10, sleep_id: 'missing', score_state: 'PENDING_SCORE' },
    ],
    cycles: [{ id: 9, start: wake, timezone_offset: '+00:00', score_state: 'SCORED', score: { strain: 12.34, kilojoule: 10460 } }],
    workouts: [],
  };
  const out = normalize(raw, 3);
  assert.strictEqual(out.days.length, 3);
  const day = out.days.find((d) => d.date === wake.slice(0, 10));
  assert.strictEqual(day.recovery, 72);
  assert.strictEqual(day.recovery_zone, 'green');
  assert.strictEqual(day.hrv_ms, 55.6);
  assert.strictEqual(day.sleep_hours, 7.5);
  assert.strictEqual(day.nap_hours, 0.5);
  assert.strictEqual(day.strain, 12.3);
  assert.strictEqual(day.calories_kcal, 2500);
});

test('full flow against a mock WHOOP API', async (t) => {
  const calls = [];
  let issued = 0;
  const mock = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    calls.push(`${req.method} ${url.pathname}`);
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => {
      const json = (status, obj) => { res.writeHead(status, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(obj)); };
      if (url.pathname === '/oauth/oauth2/token') {
        const p = new URLSearchParams(body);
        assert.strictEqual(p.get('client_id'), 'cid');
        assert.strictEqual(p.get('client_secret'), 'secret');
        if (p.get('grant_type') === 'authorization_code') assert.strictEqual(p.get('code'), 'good-code');
        if (p.get('grant_type') === 'refresh_token') assert.strictEqual(p.get('refresh_token'), `refresh-${issued}`);
        issued += 1;
        return json(200, { access_token: `access-${issued}`, refresh_token: `refresh-${issued}`, expires_in: 3600, scope: 'offline' });
      }
      const auth = req.headers.authorization;
      // The first token is "revoked" after sign-in so the app must refresh once.
      if (auth !== 'Bearer access-2' && auth !== 'Bearer access-3') return json(401, { error: 'expired' });
      if (url.pathname === '/developer/v2/user/profile/basic') return json(200, { first_name: 'Test', last_name: 'User' });
      if (url.pathname === '/developer/v2/user/measurement/body') return json(200, { weight_kilogram: 80 });
      if (url.pathname === '/developer/v2/recovery') {
        if (!url.searchParams.get('nextToken')) {
          return json(200, { records: [{ cycle_id: 1, sleep_id: 'a', score_state: 'SCORED', score: { recovery_score: 20, hrv_rmssd_milli: 30, resting_heart_rate: 60 } }], next_token: 'p2' });
        }
        return json(200, { records: [{ cycle_id: 2, sleep_id: 'b', score_state: 'SCORED', score: { recovery_score: 50, hrv_rmssd_milli: 40, resting_heart_rate: 58 } }], next_token: null });
      }
      if (url.pathname === '/developer/v2/activity/sleep') {
        return json(200, { records: [
          { id: 'a', start: isoDaysAgo(2, 3), end: isoDaysAgo(2, 11), timezone_offset: '+00:00', nap: false, score_state: 'SCORED', score: { stage_summary: { total_light_sleep_time_milli: 3.6e6 * 4 } } },
          { id: 'b', start: isoDaysAgo(1, 3), end: isoDaysAgo(1, 11), timezone_offset: '+00:00', nap: false, score_state: 'SCORED', score: { stage_summary: { total_light_sleep_time_milli: 3.6e6 * 6 } } },
        ] });
      }
      if (url.pathname === '/developer/v2/cycle') return json(200, { records: [] });
      if (url.pathname === '/developer/v2/activity/workout') {
        return json(200, { records: [{ id: 'w', start: isoDaysAgo(1, 14), end: isoDaysAgo(1, 15), timezone_offset: '+00:00', sport_name: 'running', score_state: 'SCORED', score: { strain: 10, distance_meter: 10000 } }] });
      }
      if (url.pathname === '/developer/v2/user/access' && req.method === 'DELETE') { res.writeHead(204); return res.end(); }
      return json(404, {});
    });
  });
  const mockPort = await listen(mock);

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'whoop-test-'));
  Object.assign(process.env, {
    WHOOP_API_BASE: `http://127.0.0.1:${mockPort}`,
    WHOOP_CLIENT_ID: 'cid',
    WHOOP_CLIENT_SECRET: 'secret',
    WHOOP_TOKEN_FILE: path.join(tmp, 'tokens.json'),
    WHOOP_REDIRECT_URI: 'http://localhost:3000/callback',
  });
  delete require.cache[require.resolve('../server')];
  const { server } = require('../server');
  const port = await listen(server);
  const base = `http://127.0.0.1:${port}`;
  t.after(() => { server.close(); mock.close(); fs.rmSync(tmp, { recursive: true, force: true }); });

  let r = await fetch(`${base}/api/status`).then((x) => x.json());
  assert.deepStrictEqual([r.configured, r.connected], [true, false]);

  r = await fetch(`${base}/api/data?days=7`);
  assert.strictEqual(r.status, 401);

  // /login redirects to WHOOP with a state; a wrong state is refused.
  r = await fetch(`${base}/login`, { redirect: 'manual' });
  assert.strictEqual(r.status, 302);
  const auth = new URL(r.headers.get('location'));
  assert.strictEqual(auth.pathname, '/oauth/oauth2/auth');
  assert.match(auth.searchParams.get('scope'), /read:recovery/);
  const state = auth.searchParams.get('state');
  assert.ok(state.length >= 8);

  r = await fetch(`${base}/callback?code=good-code&state=wrong`, { redirect: 'manual' });
  assert.strictEqual(r.status, 400);
  r = await fetch(`${base}/callback?code=good-code&state=${state}`, { redirect: 'manual' });
  assert.strictEqual(r.status, 302);
  assert.strictEqual(fs.statSync(process.env.WHOOP_TOKEN_FILE).mode & 0o777, 0o600);

  // First data call gets 401 with access-1, refreshes to access-2, and pages recovery.
  r = await fetch(`${base}/api/data?days=7`);
  assert.strictEqual(r.status, 200);
  const data = await r.json();
  assert.strictEqual(data.profile.name, 'Test User');
  assert.strictEqual(data.days.length, 7);
  const scored = data.days.filter((d) => d.recovery != null).map((d) => [d.recovery, d.recovery_zone]);
  assert.deepStrictEqual(scored, [[20, 'red'], [50, 'yellow']]);
  assert.strictEqual(data.workouts[0].sport, 'Running');
  assert.strictEqual(data.workouts[0].distance_km, 10);
  assert.ok(calls.filter((c) => c.endsWith('/recovery')).length >= 2, 'recovery should be paged');

  const csv = await fetch(`${base}/api/export.csv?days=7`).then((x) => x.text());
  assert.match(csv.split('\n')[0], /^date,recovery,recovery_zone,hrv_ms/);
  assert.strictEqual(csv.trim().split('\n').length, 8);

  // Foreign Host header is refused.
  const foreign = await new Promise((ok) => {
    http.get({ host: '127.0.0.1', port, path: '/api/status', headers: { Host: 'evil.example' } }, (res) => { res.resume(); ok(res.statusCode); });
  });
  assert.strictEqual(foreign, 403);

  r = await fetch(`${base}/logout`, { method: 'POST' });
  assert.strictEqual(r.status, 200);
  assert.ok(!fs.existsSync(process.env.WHOOP_TOKEN_FILE));
  assert.ok(calls.includes('DELETE /developer/v2/user/access'));
});
