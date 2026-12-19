'use strict';

// Simulated WHOOP v2 API records for demo mode. Not real data: the dashboard
// labels everything it shows in demo mode as simulated.

function rng(seed) {
  let s = seed >>> 0;
  return () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const SPORTS = ['running', 'cycling', 'functional-fitness', 'walking', 'weightlifting', 'hiking'];
const OFFSET = '-05:00';
const HOUR = 3_600_000;

function buildDemoData(days) {
  const rand = rng(20261219);
  const sleep = [];
  const recovery = [];
  const cycles = [];
  const workouts = [];
  const now = new Date();
  // Local midnight today in the demo time zone (UTC-5), expressed in UTC.
  const todayLocal = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()) + 5 * HOUR);

  for (let i = days; i >= 0; i--) {
    const wake = new Date(todayLocal.getTime() - i * 86_400_000 + (6.5 + rand()) * HOUR);
    const asleepH = 5.8 + rand() * 2.6;
    const awakeH = 0.3 + rand() * 0.6;
    const bed = new Date(wake.getTime() - (asleepH + awakeH) * HOUR);
    const deep = asleepH * (0.17 + rand() * 0.08);
    const rem = asleepH * (0.2 + rand() * 0.08);
    const light = asleepH - deep - rem;
    const id = `demo-sleep-${i}`;
    const perf = Math.min(100, Math.round((asleepH / 7.8) * 100));
    sleep.push({
      id, start: bed.toISOString(), end: wake.toISOString(), timezone_offset: OFFSET, nap: false,
      score_state: 'SCORED',
      score: {
        stage_summary: {
          total_in_bed_time_milli: (asleepH + awakeH) * HOUR,
          total_awake_time_milli: awakeH * HOUR,
          total_light_sleep_time_milli: light * HOUR,
          total_slow_wave_sleep_time_milli: deep * HOUR,
          total_rem_sleep_time_milli: rem * HOUR,
          disturbance_count: Math.round(4 + rand() * 10),
        },
        respiratory_rate: 14.5 + rand() * 1.5,
        sleep_performance_percentage: perf,
        sleep_consistency_percentage: Math.round(65 + rand() * 25),
        sleep_efficiency_percentage: Math.round((asleepH / (asleepH + awakeH)) * 100),
      },
    });

    const hrv = 48 + (asleepH - 7) * 6 + (rand() - 0.5) * 18;
    const rhr = 56 - (asleepH - 7) * 1.5 + (rand() - 0.5) * 5;
    const score = Math.max(5, Math.min(99, Math.round(20 + hrv * 0.9 + (perf - 80) * 0.6 + (rand() - 0.5) * 20)));
    const cycleId = 1000 + days - i;
    recovery.push({
      cycle_id: cycleId, sleep_id: id, created_at: wake.toISOString(), score_state: 'SCORED',
      score: {
        user_calibrating: false, recovery_score: score, resting_heart_rate: rhr, hrv_rmssd_milli: hrv,
        spo2_percentage: 95 + rand() * 3, skin_temp_celsius: 33.4 + rand() * 0.8,
      },
    });

    const hasWorkout = rand() < 0.6;
    const strain = 6 + rand() * 6 + (hasWorkout ? 3 + rand() * 5 : 0);
    cycles.push({
      id: cycleId, start: wake.toISOString(), end: i === 0 ? null : new Date(wake.getTime() + 24 * HOUR).toISOString(),
      timezone_offset: OFFSET, score_state: 'SCORED',
      score: { strain: Math.min(21, strain), kilojoule: 8000 + strain * 450, average_heart_rate: 64 + Math.round(strain), max_heart_rate: 120 + Math.round(strain * 3) },
    });

    if (hasWorkout && i > 0) {
      const sport = SPORTS[Math.floor(rand() * SPORTS.length)];
      const start = new Date(wake.getTime() + (9 + rand() * 4) * HOUR);
      const mins = 30 + Math.round(rand() * 60);
      const moving = ['running', 'cycling', 'walking', 'hiking'].includes(sport);
      const speed = { running: 10, cycling: 26, walking: 5.5, hiking: 4.5 }[sport] || 0;
      workouts.push({
        id: `demo-workout-${i}`, start: start.toISOString(), end: new Date(start.getTime() + mins * 60_000).toISOString(),
        timezone_offset: OFFSET, sport_name: sport, score_state: 'SCORED',
        score: {
          strain: 6 + rand() * 9, average_heart_rate: 120 + Math.round(rand() * 30), max_heart_rate: 160 + Math.round(rand() * 25),
          kilojoule: mins * 45 + rand() * 400, distance_meter: moving ? (speed * mins * 1000) / 60 : null,
        },
      });
    }
  }

  return {
    profile: { first_name: 'Demo', last_name: 'Athlete' },
    body: { height_meter: 1.8, weight_kilogram: 82, max_heart_rate: 188 },
    recovery, sleep, cycles, workouts,
  };
}

module.exports = { buildDemoData };
