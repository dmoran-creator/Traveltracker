'use strict';

// Turns raw WHOOP v2 API records into one row per day plus a workout list.
//
// Dates: WHOOP records carry UTC timestamps plus the timezone offset of where you
// were. Each day is the local calendar date you woke up on: a night's sleep and
// its recovery land on the morning they end, and a cycle's strain on the day it starts.

const HOUR = 3_600_000;

function offsetMinutes(offset) {
  const m = /^([+-])(\d{2}):?(\d{2})$/.exec(offset || '');
  if (!m) return 0;
  const mins = Number(m[2]) * 60 + Number(m[3]);
  return m[1] === '-' ? -mins : mins;
}

function localDate(iso, offset) {
  if (!iso) return null;
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return null;
  return new Date(t + offsetMinutes(offset) * 60_000).toISOString().slice(0, 10);
}

const round = (v, d = 1) => (v == null || Number.isNaN(v) ? null : Math.round(v * 10 ** d) / 10 ** d);
const hours = (ms) => (ms == null ? null : round(ms / HOUR, 2));
const scored = (r) => r && r.score_state === 'SCORED' && r.score;

function recoveryZone(score) {
  if (score == null) return null;
  if (score >= 67) return 'green';
  if (score >= 34) return 'yellow';
  return 'red';
}

function normalize(raw, days) {
  const byDate = new Map();
  const row = (date) => {
    if (!byDate.has(date)) {
      byDate.set(date, {
        date,
        recovery: null, recovery_zone: null, hrv_ms: null, resting_hr: null, spo2_pct: null, skin_temp_c: null,
        sleep_hours: null, in_bed_hours: null, light_hours: null, deep_hours: null, rem_hours: null, awake_hours: null,
        sleep_performance_pct: null, sleep_efficiency_pct: null, sleep_consistency_pct: null, respiratory_rate: null,
        disturbances: null, nap_hours: null,
        strain: null, calories_kcal: null, avg_hr: null, max_hr: null, workouts: 0,
      });
    }
    return byDate.get(date);
  };

  // Sleep: main (non-nap) sleep keyed by wake date; keep the longest if several.
  const sleepDate = new Map(); // sleep id -> wake date
  const mainSleepMs = new Map();
  for (const s of raw.sleep || []) {
    const date = localDate(s.end, s.timezone_offset);
    if (!date) continue;
    sleepDate.set(String(s.id), date);
    if (!scored(s)) continue;
    const st = s.score.stage_summary || {};
    const asleep = (st.total_light_sleep_time_milli || 0) + (st.total_slow_wave_sleep_time_milli || 0) + (st.total_rem_sleep_time_milli || 0);
    const r = row(date);
    if (s.nap) {
      r.nap_hours = round((r.nap_hours || 0) + asleep / HOUR, 2);
      continue;
    }
    if ((mainSleepMs.get(date) || 0) >= asleep) continue;
    mainSleepMs.set(date, asleep);
    Object.assign(r, {
      sleep_hours: hours(asleep),
      in_bed_hours: hours(st.total_in_bed_time_milli),
      light_hours: hours(st.total_light_sleep_time_milli),
      deep_hours: hours(st.total_slow_wave_sleep_time_milli),
      rem_hours: hours(st.total_rem_sleep_time_milli),
      awake_hours: hours(st.total_awake_time_milli),
      disturbances: st.disturbance_count ?? null,
      sleep_performance_pct: round(s.score.sleep_performance_percentage, 0),
      sleep_efficiency_pct: round(s.score.sleep_efficiency_percentage, 0),
      sleep_consistency_pct: round(s.score.sleep_consistency_percentage, 0),
      respiratory_rate: round(s.score.respiratory_rate, 1),
    });
  }

  // Cycles: physiological day, strain lands on the day it starts.
  const cycleDate = new Map();
  for (const c of raw.cycles || []) {
    const date = localDate(c.start, c.timezone_offset);
    if (!date) continue;
    cycleDate.set(String(c.id), date);
    if (!scored(c)) continue;
    Object.assign(row(date), {
      strain: round(c.score.strain, 1),
      calories_kcal: c.score.kilojoule == null ? null : Math.round(c.score.kilojoule / 4.184),
      avg_hr: c.score.average_heart_rate ?? null,
      max_hr: c.score.max_heart_rate ?? null,
    });
  }

  // Recovery: no timestamp of its own that means "day"; join through its sleep, else its cycle.
  for (const rec of raw.recovery || []) {
    if (!scored(rec)) continue;
    const date = sleepDate.get(String(rec.sleep_id)) || cycleDate.get(String(rec.cycle_id)) || localDate(rec.created_at, null);
    if (!date) continue;
    const sc = rec.score;
    Object.assign(row(date), {
      recovery: round(sc.recovery_score, 0),
      recovery_zone: recoveryZone(sc.recovery_score),
      hrv_ms: round(sc.hrv_rmssd_milli, 1),
      resting_hr: round(sc.resting_heart_rate, 0),
      spo2_pct: round(sc.spo2_percentage, 1),
      skin_temp_c: round(sc.skin_temp_celsius, 1),
    });
  }

  const workouts = [];
  for (const w of raw.workouts || []) {
    const date = localDate(w.start, w.timezone_offset);
    if (!date) continue;
    const sc = scored(w) ? w.score : {};
    const dur = Date.parse(w.end) - Date.parse(w.start);
    workouts.push({
      date,
      start: w.start,
      sport: prettySport(w.sport_name),
      duration_min: Number.isFinite(dur) ? Math.round(dur / 60_000) : null,
      strain: round(sc.strain, 1),
      avg_hr: sc.average_heart_rate ?? null,
      max_hr: sc.max_heart_rate ?? null,
      calories_kcal: sc.kilojoule == null ? null : Math.round(sc.kilojoule / 4.184),
      distance_km: sc.distance_meter == null ? null : round(sc.distance_meter / 1000, 2),
    });
    row(date).workouts += 1;
  }
  workouts.sort((a, b) => (a.start < b.start ? 1 : -1));

  // Keep exactly the requested window, oldest first, with empty days filled in.
  const out = [];
  const today = new Date();
  for (let i = days - 1; i >= 0; i--) {
    const d = new Date(today.getTime() - i * 86_400_000);
    const key = new Date(d.getTime() - d.getTimezoneOffset() * 60_000).toISOString().slice(0, 10);
    out.push(byDate.get(key) || row(key));
  }
  const first = out[0]?.date;

  const p = raw.profile || {};
  const b = raw.body || {};
  return {
    profile: {
      name: [p.first_name, p.last_name].filter(Boolean).join(' ') || null,
      height_m: b.height_meter ?? null,
      weight_kg: b.weight_kilogram == null ? null : round(b.weight_kilogram, 1),
      max_hr: b.max_heart_rate ?? null,
    },
    days: out,
    workouts: workouts.filter((w) => !first || w.date >= first),
  };
}

function prettySport(name) {
  if (!name) return 'Activity';
  return String(name).replace(/[-_]+/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
}

const CSV_COLUMNS = [
  'date', 'recovery', 'recovery_zone', 'hrv_ms', 'resting_hr', 'spo2_pct', 'skin_temp_c',
  'sleep_hours', 'in_bed_hours', 'light_hours', 'deep_hours', 'rem_hours', 'awake_hours',
  'sleep_performance_pct', 'sleep_efficiency_pct', 'sleep_consistency_pct', 'respiratory_rate', 'disturbances', 'nap_hours',
  'strain', 'calories_kcal', 'avg_hr', 'max_hr', 'workouts',
];

function toCsv(days) {
  const esc = (v) => (v == null ? '' : /[",\n]/.test(String(v)) ? `"${String(v).replace(/"/g, '""')}"` : String(v));
  return [CSV_COLUMNS.join(','), ...days.map((d) => CSV_COLUMNS.map((c) => esc(d[c])).join(','))].join('\n') + '\n';
}

module.exports = { normalize, toCsv, localDate, recoveryZone };
