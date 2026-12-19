#!/usr/bin/env node
// WHOOP Dashboard - a personal, local-only web app for your own WHOOP data.
// No dependencies: needs Node.js 18 or newer.
//
//   node server.js          connect to WHOOP with your developer app credentials
//   node server.js --demo   run with simulated data, no WHOOP account needed

'use strict';

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { buildDemoData } = require('./lib/demo');
const { normalize, toCsv } = require('./lib/normalize');

const ROOT = __dirname;
loadDotEnv(path.join(ROOT, '.env'));

const DEMO = process.argv.includes('--demo') || process.env.WHOOP_DEMO === '1';
const PORT = Number(process.env.PORT) || 3000;
const HOST = process.env.HOST || '127.0.0.1';
const API_BASE = (process.env.WHOOP_API_BASE || 'https://api.prod.whoop.com').replace(/\/$/, '');
const CLIENT_ID = process.env.WHOOP_CLIENT_ID || '';
const CLIENT_SECRET = process.env.WHOOP_CLIENT_SECRET || '';
const REDIRECT_URI = process.env.WHOOP_REDIRECT_URI || `http://localhost:${PORT}/callback`;
const TOKEN_FILE = process.env.WHOOP_TOKEN_FILE || path.join(ROOT, 'data', 'tokens.json');
const SCOPES = [
  'offline', 'read:profile', 'read:body_measurement',
  'read:recovery', 'read:sleep', 'read:cycles', 'read:workout',
];
const MAX_DAYS = 365;
const CACHE_MS = 5 * 60 * 1000;

const pendingStates = new Map(); // state -> expiry (ms)
const cache = new Map();         // days -> { at, payload }
let refreshing = null;           // in-flight token refresh promise

// ---------- small helpers ----------

function loadDotEnv(file) {
  if (!fs.existsSync(file)) return;
  for (const line of fs.readFileSync(file, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$/);
    if (!m || line.trim().startsWith('#')) continue;
    let v = m[2];
    if ((v.startsWith('"') && v.endsWith('"')) || (v.startsWith("'") && v.endsWith("'"))) v = v.slice(1, -1);
    if (process.env[m[1]] === undefined) process.env[m[1]] = v;
  }
}

function send(res, status, body, type = 'application/json; charset=utf-8', extra = {}) {
  const data = typeof body === 'string' || Buffer.isBuffer(body) ? body : JSON.stringify(body);
  res.writeHead(status, {
    'Content-Type': type,
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    'Referrer-Policy': 'no-referrer',
    ...extra,
  });
  res.end(data);
}

function redirect(res, location) {
  res.writeHead(302, { Location: location, 'Cache-Control': 'no-store' });
  res.end();
}

const configured = () => Boolean(CLIENT_ID && CLIENT_SECRET);

function readTokens() {
  try { return JSON.parse(fs.readFileSync(TOKEN_FILE, 'utf8')); } catch { return null; }
}

function writeTokens(t) {
  fs.mkdirSync(path.dirname(TOKEN_FILE), { recursive: true, mode: 0o700 });
  fs.writeFileSync(TOKEN_FILE, JSON.stringify(t, null, 2), { mode: 0o600 });
}

function clearTokens() {
  try { fs.unlinkSync(TOKEN_FILE); } catch { /* already gone */ }
  cache.clear();
}

function storeTokenResponse(json, previous) {
  const t = {
    access_token: json.access_token,
    // WHOOP rotates refresh tokens; keep the old one only if none was returned.
    refresh_token: json.refresh_token || (previous && previous.refresh_token) || null,
    expires_at: Date.now() + (Number(json.expires_in) || 3600) * 1000,
    scope: json.scope || '',
  };
  writeTokens(t);
  return t;
}

// ---------- WHOOP OAuth ----------

async function tokenRequest(params) {
  const body = new URLSearchParams({ ...params, client_id: CLIENT_ID, client_secret: CLIENT_SECRET });
  const r = await fetch(`${API_BASE}/oauth/oauth2/token`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
    body,
  });
  const text = await r.text();
  if (!r.ok) throw new Error(`WHOOP token request failed (${r.status}): ${text.slice(0, 300)}`);
  return JSON.parse(text);
}

async function refreshTokens(current) {
  if (!current || !current.refresh_token) throw new NeedsLogin();
  if (!refreshing) {
    refreshing = tokenRequest({ grant_type: 'refresh_token', refresh_token: current.refresh_token, scope: 'offline' })
      .then((json) => storeTokenResponse(json, current))
      .catch((err) => { throw new NeedsLogin(err.message); })
      .finally(() => { refreshing = null; });
  }
  return refreshing;
}

async function validTokens() {
  let t = readTokens();
  if (!t || !t.access_token) throw new NeedsLogin();
  if (Date.now() > t.expires_at - 60_000) t = await refreshTokens(t);
  return t;
}

class NeedsLogin extends Error {
  constructor(detail) { super('Not connected to WHOOP' + (detail ? `: ${detail}` : '')); }
}

// ---------- WHOOP API ----------

async function whoopGet(pathAndQuery, retried = false) {
  const t = await validTokens();
  const r = await fetch(`${API_BASE}${pathAndQuery}`, {
    headers: { Authorization: `Bearer ${t.access_token}`, Accept: 'application/json' },
  });
  if (r.status === 401 && !retried) {
    await refreshTokens(t);
    return whoopGet(pathAndQuery, true);
  }
  if (r.status === 429 && !retried) {
    const wait = Math.min(Number(r.headers.get('retry-after')) || 5, 60);
    await new Promise((ok) => setTimeout(ok, wait * 1000));
    return whoopGet(pathAndQuery, true);
  }
  if (r.status === 404) return null;
  const text = await r.text();
  if (!r.ok) throw new Error(`WHOOP API ${pathAndQuery.split('?')[0]} failed (${r.status}): ${text.slice(0, 300)}`);
  return text ? JSON.parse(text) : null;
}

async function collect(endpoint, start, end) {
  const records = [];
  let nextToken = null;
  for (let page = 0; page < 100; page++) {
    const q = new URLSearchParams({ limit: '25', start, end });
    if (nextToken) q.set('nextToken', nextToken);
    const json = await whoopGet(`${endpoint}?${q}`);
    if (!json) break;
    records.push(...(json.records || []));
    nextToken = json.next_token || json.nextToken || null;
    if (!nextToken) break;
  }
  return records;
}

async function fetchWhoop(days) {
  const end = new Date();
  // One extra day so the oldest day's sleep (which starts the evening before) is included.
  const start = new Date(end.getTime() - (days + 1) * 86_400_000);
  const s = start.toISOString();
  const e = end.toISOString();
  const [profile, body, recovery, sleep, cycles, workouts] = await Promise.all([
    whoopGet('/developer/v2/user/profile/basic'),
    whoopGet('/developer/v2/user/measurement/body'),
    collect('/developer/v2/recovery', s, e),
    collect('/developer/v2/activity/sleep', s, e),
    collect('/developer/v2/cycle', s, e),
    collect('/developer/v2/activity/workout', s, e),
  ]);
  return { profile, body, recovery, sleep, cycles, workouts };
}

async function getData(days, force = false) {
  const hit = cache.get(days);
  if (!force && hit && Date.now() - hit.at < CACHE_MS) return hit.payload;
  const raw = DEMO ? buildDemoData(days) : await fetchWhoop(days);
  const payload = { demo: DEMO, generated_at: new Date().toISOString(), ...normalize(raw, days) };
  cache.set(days, { at: Date.now(), payload });
  return payload;
}

// ---------- HTTP ----------

const STATIC = {
  '/': ['index.html', 'text/html; charset=utf-8'],
  '/app.js': ['app.js', 'text/javascript; charset=utf-8'],
  '/charts.js': ['charts.js', 'text/javascript; charset=utf-8'],
  '/style.css': ['style.css', 'text/css; charset=utf-8'],
};

function parseDays(url) {
  const d = Number(url.searchParams.get('days')) || 30;
  return Math.max(1, Math.min(MAX_DAYS, Math.round(d)));
}

function hostAllowed(req) {
  // Refuse requests whose Host header isn't this machine (guards against DNS rebinding).
  const host = (req.headers.host || '').toLowerCase().replace(/:\d+$/, '');
  return ['localhost', '127.0.0.1', '[::1]'].includes(host) || host === HOST.toLowerCase();
}

async function handle(req, res) {
  if (!hostAllowed(req)) return send(res, 403, { error: 'Forbidden host' });
  const url = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  const route = url.pathname;

  if (req.method === 'GET' && STATIC[route]) {
    const [file, type] = STATIC[route];
    return send(res, 200, fs.readFileSync(path.join(ROOT, 'public', file)), type, {
      'Content-Security-Policy': "default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; frame-ancestors 'none'",
    });
  }

  if (req.method === 'GET' && route === '/api/status') {
    return send(res, 200, {
      demo: DEMO,
      configured: DEMO || configured(),
      connected: DEMO || Boolean(readTokens()),
      redirect_uri: REDIRECT_URI,
    });
  }

  if (req.method === 'GET' && route === '/login') {
    if (DEMO) return redirect(res, '/');
    if (!configured()) return send(res, 400, 'Set WHOOP_CLIENT_ID and WHOOP_CLIENT_SECRET in whoop-app/.env first.', 'text/plain; charset=utf-8');
    const state = crypto.randomBytes(16).toString('hex');
    pendingStates.set(state, Date.now() + 10 * 60_000);
    const q = new URLSearchParams({
      response_type: 'code', client_id: CLIENT_ID, redirect_uri: REDIRECT_URI, scope: SCOPES.join(' '), state,
    });
    return redirect(res, `${API_BASE}/oauth/oauth2/auth?${q}`);
  }

  if (req.method === 'GET' && route === '/callback') {
    const state = url.searchParams.get('state') || '';
    const expiry = pendingStates.get(state);
    pendingStates.delete(state);
    if (url.searchParams.get('error')) {
      return send(res, 400, `WHOOP sign-in was not completed: ${url.searchParams.get('error_description') || url.searchParams.get('error')}`, 'text/plain; charset=utf-8');
    }
    if (!expiry || expiry < Date.now()) return send(res, 400, 'Sign-in link expired or invalid. Go back and press Connect again.', 'text/plain; charset=utf-8');
    const code = url.searchParams.get('code');
    if (!code) return send(res, 400, 'WHOOP did not return an authorization code.', 'text/plain; charset=utf-8');
    const json = await tokenRequest({ grant_type: 'authorization_code', code, redirect_uri: REDIRECT_URI });
    storeTokenResponse(json, null);
    cache.clear();
    return redirect(res, '/');
  }

  if (req.method === 'POST' && route === '/logout') {
    if (!DEMO) {
      const t = readTokens();
      if (t && t.access_token) {
        // Best effort: revoke this app's access on WHOOP's side too.
        await fetch(`${API_BASE}/developer/v2/user/access`, {
          method: 'DELETE', headers: { Authorization: `Bearer ${t.access_token}` },
        }).catch(() => {});
      }
      clearTokens();
    }
    return send(res, 200, { ok: true });
  }

  if (req.method === 'GET' && route === '/api/data') {
    return send(res, 200, await getData(parseDays(url), url.searchParams.get('refresh') === '1'));
  }

  if (req.method === 'GET' && route === '/api/export.csv') {
    const days = parseDays(url);
    const data = await getData(days);
    const name = `whoop_${data.days[0]?.date || 'empty'}_to_${data.days.at(-1)?.date || 'empty'}.csv`;
    return send(res, 200, toCsv(data.days), 'text/csv; charset=utf-8', {
      'Content-Disposition': `attachment; filename="${name}"`,
    });
  }

  return send(res, 404, { error: 'Not found' });
}

const server = http.createServer((req, res) => {
  handle(req, res).catch((err) => {
    if (err instanceof NeedsLogin) return send(res, 401, { error: err.message, needs_login: true });
    console.error(err);
    send(res, 502, { error: err.message });
  });
});

if (require.main === module) {
  server.listen(PORT, HOST, () => {
    console.log(`WHOOP Dashboard running at http://localhost:${PORT}${DEMO ? '  (demo mode, simulated data)' : ''}`);
    if (!DEMO && !configured()) {
      console.log('No WHOOP credentials yet: copy .env.example to .env and fill in your client ID and secret.');
    }
  });
}

module.exports = { server };
