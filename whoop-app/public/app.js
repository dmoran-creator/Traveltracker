import { columnChart, stackedChart, lineChart, fmtNum, fmtDate } from '/charts.js';

const $ = (id) => document.getElementById(id);
let days = 30;
let current = null;

const ZONE = {
  green: { cls: 'good', icon: '▲', name: 'Green' },
  yellow: { cls: 'warning', icon: '■', name: 'Yellow' },
  red: { cls: 'critical', icon: '▼', name: 'Red' },
};

function esc(s) {
  return String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

const avg = (rows, key) => {
  const v = rows.map((r) => r[key]).filter((x) => x != null);
  return v.length ? v.reduce((a, b) => a + b, 0) / v.length : null;
};
const lastWith = (rows, key) => [...rows].reverse().find((r) => r[key] != null) || null;
const hm = (h) => (h == null ? '–' : `${Math.floor(h)}:${String(Math.round((h % 1) * 60)).padStart(2, '0')}`);

async function init() {
  const status = await fetch('/api/status').then((r) => r.json());
  $('demo-banner').hidden = !status.demo;
  if (!status.configured) {
    $('redirect-uri').textContent = status.redirect_uri;
    $('setup').hidden = false;
    return;
  }
  if (!status.connected) { $('connect').hidden = false; return; }
  $('actions').hidden = false;
  if (status.demo) $('logout').hidden = true;
  wireControls();
  load();
}

function wireControls() {
  document.querySelectorAll('.range button').forEach((b) => b.addEventListener('click', () => {
    days = Number(b.dataset.days);
    document.querySelectorAll('.range button').forEach((x) => x.setAttribute('aria-pressed', String(x === b)));
    $('csv').href = `/api/export.csv?days=${days}`;
    load();
  }));
  $('refresh').addEventListener('click', () => load(true));
  $('logout').addEventListener('click', async () => {
    if (!confirm('Disconnect this dashboard from your WHOOP account?')) return;
    await fetch('/logout', { method: 'POST' });
    location.reload();
  });
  let t;
  window.addEventListener('resize', () => { clearTimeout(t); t = setTimeout(() => current && render(current), 150); });
}

async function load(force = false) {
  $('error').hidden = true;
  $('loading').hidden = false;
  try {
    const r = await fetch(`/api/data?days=${days}${force ? '&refresh=1' : ''}`);
    const json = await r.json();
    if (r.status === 401 && json.needs_login) {
      $('dash').hidden = true; $('actions').hidden = true; $('connect').hidden = false;
      return;
    }
    if (!r.ok) throw new Error(json.error || `Request failed (${r.status})`);
    current = json;
    $('dash').hidden = false;
    render(json);
  } catch (err) {
    $('error').textContent = `Couldn't load WHOOP data: ${err.message}`;
    $('error').hidden = false;
  } finally {
    $('loading').hidden = true;
  }
}

function tile(label, value, unit, meta) {
  return `<div class="tile"><div class="label">${esc(label)}</div><div class="value">${value}${unit ? `<small>${esc(unit)}</small>` : ''}</div><div class="meta">${meta}</div></div>`;
}

function delta(v, base, digits, upIsGood, unit = '') {
  if (v == null || base == null) return '';
  const d = v - base;
  if (Math.abs(d) < 10 ** -digits / 2) return `level with ${days}-day avg`;
  const good = d > 0 === upIsGood;
  return `<span class="${good ? 'up-good' : 'down-bad'}">${d > 0 ? '+' : '−'}${fmtNum(Math.abs(d), digits)}${unit}</span> vs ${days}-day avg`;
}

function render(data) {
  const rows = data.days;
  const name = data.profile.name;
  $('who').textContent = `${name ? `${name} · ` : ''}${fmtDate(rows[0].date, { month: 'short', day: 'numeric', year: 'numeric' })} – ${fmtDate(rows.at(-1).date, { month: 'short', day: 'numeric', year: 'numeric' })}`;

  // Tiles
  const rec = lastWith(rows, 'recovery');
  const hrv = lastWith(rows, 'hrv_ms');
  const rhr = lastWith(rows, 'resting_hr');
  const sl = lastWith(rows, 'sleep_hours');
  const st = lastWith(rows, 'strain');
  const z = rec && ZONE[rec.recovery_zone];
  $('tiles').innerHTML = [
    tile('Recovery', rec ? fmtNum(rec.recovery) : '–', '%',
      rec ? `<span class="zone"><span class="key status-${z.cls}" aria-hidden="true">${z.icon}</span>${z.name} · ${fmtDate(rec.date)}</span>` : 'No score yet'),
    tile('HRV', hrv ? fmtNum(hrv.hrv_ms) : '–', ' ms', hrv ? delta(hrv.hrv_ms, avg(rows, 'hrv_ms'), 0, true, ' ms') : ''),
    tile('Resting heart rate', rhr ? fmtNum(rhr.resting_hr) : '–', ' bpm', rhr ? delta(rhr.resting_hr, avg(rows, 'resting_hr'), 0, false) : ''),
    tile('Sleep', sl ? hm(sl.sleep_hours) : '–', ' h', sl ? `${fmtNum(sl.sleep_performance_pct)}% performance · ${fmtDate(sl.date)}` : ''),
    tile('Day strain', st ? fmtNum(st.strain, 1) : '–', '', st ? `${fmtNum(st.calories_kcal)} kcal · ${fmtDate(st.date)}` : ''),
  ].join('');

  const day = (d) => `<b>${esc(fmtDate(d.date, { weekday: 'short', month: 'short', day: 'numeric' }))}</b><br>`;
  const avgRec = avg(rows, 'recovery');

  columnChart($('chart-recovery'), {
    data: rows, key: 'recovery', label: 'Daily recovery score', yMax: 100, step: 25,
    classOf: (d) => ZONE[d.recovery_zone].cls,
    average: avgRec, avgLabel: `avg ${fmtNum(avgRec)}`,
    tooltip: (d) => day(d) + (d.recovery == null ? '<span class="muted">No recovery</span>'
      : `${ZONE[d.recovery_zone].icon} ${fmtNum(d.recovery)}% <span class="muted">${ZONE[d.recovery_zone].name} zone</span>`),
  });

  const aHrv = avg(rows, 'hrv_ms');
  lineChart($('chart-hrv'), {
    data: rows, key: 'hrv_ms', label: 'HRV in milliseconds', cls: 's1', unit: ' ms', padTo: 5,
    average: aHrv, avgLabel: `avg ${fmtNum(aHrv)}`,
    tooltip: (d) => day(d) + (d.hrv_ms == null ? '<span class="muted">No data</span>' : `HRV ${fmtNum(d.hrv_ms, 1)} ms`),
  });

  const aRhr = avg(rows, 'resting_hr');
  lineChart($('chart-rhr'), {
    data: rows, key: 'resting_hr', label: 'Resting heart rate in beats per minute', cls: 's1', unit: ' bpm', padTo: 3,
    average: aRhr, avgLabel: `avg ${fmtNum(aRhr)}`,
    tooltip: (d) => day(d) + (d.resting_hr == null ? '<span class="muted">No data</span>' : `Resting HR ${fmtNum(d.resting_hr)} bpm`),
  });

  const aSleep = avg(rows, 'sleep_hours');
  stackedChart($('chart-sleep'), {
    data: rows, label: 'Hours asleep per night by stage',
    series: [{ key: 'deep_hours', cls: 's1' }, { key: 'rem_hours', cls: 's2' }, { key: 'light_hours', cls: 's3' }],
    average: aSleep, avgLabel: `avg ${hm(aSleep)}`,
    tooltip: (d) => day(d) + (d.sleep_hours == null ? '<span class="muted">No sleep recorded</span>'
      : `Asleep <b>${hm(d.sleep_hours)}</b> <span class="muted">(${fmtNum(d.sleep_performance_pct)}% perf.)</span><br>`
        + `Deep ${hm(d.deep_hours)} · REM ${hm(d.rem_hours)} · Light ${hm(d.light_hours)}<br>`
        + `<span class="muted">Awake ${hm(d.awake_hours)} · in bed ${hm(d.in_bed_hours)}</span>`),
  });

  const aStrain = avg(rows, 'strain');
  columnChart($('chart-strain'), {
    data: rows, key: 'strain', label: 'Day strain', yMax: 21, step: 7, classOf: () => 's1',
    average: aStrain, avgLabel: `avg ${fmtNum(aStrain, 1)}`,
    tooltip: (d) => day(d) + (d.strain == null ? '<span class="muted">No data</span>'
      : `Strain ${fmtNum(d.strain, 1)} <span class="muted">· ${fmtNum(d.calories_kcal)} kcal · ${d.workouts} workout${d.workouts === 1 ? '' : 's'}</span>`),
  });

  // Workouts table
  $('workouts').innerHTML = data.workouts.length
    ? `<thead><tr><th>Date</th><th class="l">Activity</th><th>Duration</th><th>Strain</th><th>Avg HR</th><th>Max HR</th><th>kcal</th><th>Distance</th></tr></thead><tbody>${
      data.workouts.map((w) => `<tr><td>${esc(fmtDate(w.date, { weekday: 'short', month: 'short', day: 'numeric' }))}</td><td class="l">${esc(w.sport)}</td><td>${w.duration_min ?? '–'} min</td><td>${fmtNum(w.strain, 1)}</td><td>${fmtNum(w.avg_hr)}</td><td>${fmtNum(w.max_hr)}</td><td>${fmtNum(w.calories_kcal)}</td><td>${w.distance_km == null ? '–' : `${fmtNum(w.distance_km, 1)} km`}</td></tr>`).join('')}</tbody>`
    : '<tbody><tr><td class="l">No workouts in this range.</td></tr></tbody>';

  // Table view
  const cols = [
    ['Date', (d) => fmtDate(d.date, { weekday: 'short', month: 'short', day: 'numeric' })],
    ['Recovery %', (d) => (d.recovery == null ? '–' : `${ZONE[d.recovery_zone].icon} ${d.recovery}`)],
    ['HRV ms', (d) => fmtNum(d.hrv_ms, 1)],
    ['RHR bpm', (d) => fmtNum(d.resting_hr)],
    ['SpO₂ %', (d) => fmtNum(d.spo2_pct, 1)],
    ['Asleep', (d) => hm(d.sleep_hours)],
    ['Deep', (d) => hm(d.deep_hours)],
    ['REM', (d) => hm(d.rem_hours)],
    ['Light', (d) => hm(d.light_hours)],
    ['Sleep perf. %', (d) => fmtNum(d.sleep_performance_pct)],
    ['Resp. rate', (d) => fmtNum(d.respiratory_rate, 1)],
    ['Strain', (d) => fmtNum(d.strain, 1)],
    ['kcal', (d) => fmtNum(d.calories_kcal)],
    ['Workouts', (d) => d.workouts],
  ];
  $('daily').innerHTML = `<thead><tr>${cols.map(([h]) => `<th>${esc(h)}</th>`).join('')}</tr></thead><tbody>${
    [...rows].reverse().map((d) => `<tr>${cols.map(([, f]) => `<td>${esc(f(d))}</td>`).join('')}</tr>`).join('')}</tbody>`;

  $('foot').textContent = `${data.demo ? 'Simulated demo data. ' : ''}Updated ${new Date(data.generated_at).toLocaleString()}. Days are the local date you woke up.`;
}

init().catch((err) => {
  $('error').textContent = `Couldn't start: ${err.message}`;
  $('error').hidden = false;
});
