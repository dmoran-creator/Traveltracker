// Small dependency-free SVG charts: columns (single, status-coloured or stacked) and lines.
// Colours come from CSS classes (see style.css), so light and dark mode swap in one place.

const NS = 'http://www.w3.org/2000/svg';
const M = { top: 14, right: 56, bottom: 26, left: 40 };
const HEIGHT = 220;

function el(name, attrs = {}, parent) {
  const n = document.createElementNS(NS, name);
  for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v);
  if (parent) parent.appendChild(n);
  return n;
}

const fmtDate = (iso, opts = { month: 'short', day: 'numeric' }) =>
  new Date(`${iso}T12:00:00`).toLocaleDateString(undefined, opts);

export function fmtNum(v, digits = 0) {
  if (v == null || Number.isNaN(v)) return '–';
  return Number(v).toLocaleString(undefined, { minimumFractionDigits: digits, maximumFractionDigits: digits });
}

function niceMax(v, step) {
  if (!(v > 0)) return step;
  return Math.ceil(v / step) * step;
}

function niceStep(max) {
  const raw = max / 4;
  const mag = 10 ** Math.floor(Math.log10(raw));
  const n = raw / mag;
  return (n <= 1.5 ? 1 : n <= 3 ? 2 : n <= 7 ? 5 : 10) * mag;
}

function frame(container, { data, yMin = 0, yMax, label, step: fixedStep }) {
  container.innerHTML = '';
  const width = Math.max(280, container.clientWidth);
  const svg = el('svg', { width, height: HEIGHT, viewBox: `0 0 ${width} ${HEIGHT}`, role: 'img', 'aria-label': label });
  container.appendChild(svg);
  const tip = document.createElement('div');
  tip.className = 'tooltip';
  tip.hidden = true;
  container.appendChild(tip);

  const pw = width - M.left - M.right;
  const ph = HEIGHT - M.top - M.bottom;
  const step = fixedStep || niceStep(yMax - yMin);
  const top = niceMax(yMax - yMin, step) + yMin;
  const y = (v) => M.top + ph - ((v - yMin) / (top - yMin)) * ph;
  const band = pw / data.length;
  const xc = (i) => M.left + band * i + band / 2;

  // Gridlines + y ticks
  const grid = el('g', { class: 'grid' }, svg);
  for (let v = yMin; v <= top + 1e-9; v += step) {
    el('line', { x1: M.left, x2: M.left + pw, y1: y(v), y2: y(v), class: v === yMin ? 'axis' : 'gridline' }, grid);
    const t = el('text', { x: M.left - 6, y: y(v) + 4, class: 'tick', 'text-anchor': 'end' }, grid);
    t.textContent = fmtNum(v, step < 1 ? 1 : 0);
  }
  // X ticks: about six evenly spaced dates
  const every = Math.max(1, Math.ceil(data.length / 6));
  for (let i = data.length - 1; i >= 0; i -= every) {
    const t = el('text', { x: xc(i), y: HEIGHT - 8, class: 'tick', 'text-anchor': 'middle' }, grid);
    t.textContent = fmtDate(data[i].date);
  }

  function showTip(i, html) {
    tip.innerHTML = html;
    tip.hidden = false;
    const w = tip.offsetWidth;
    let left = xc(i) - w / 2;
    left = Math.max(0, Math.min(left, width - w));
    tip.style.left = `${left}px`;
    tip.style.top = `${M.top - 6}px`;
  }
  const hideTip = () => { tip.hidden = true; };

  return { svg, y, xc, band, pw, ph, top, showTip, hideTip, width };
}

function columnPath(x, w, y0, y1, rounded = true) {
  const h = y0 - y1;
  if (h <= 0) return '';
  const r = rounded ? Math.min(4, w / 2, h) : 0;
  return `M${x},${y0}V${y1 + r}Q${x},${y1} ${x + r},${y1}H${x + w - r}Q${x + w},${y1} ${x + w},${y1 + r}V${y0}Z`;
}

function referenceLine(f, value, text) {
  if (value == null) return;
  const g = el('g', { class: 'ref' }, f.svg);
  el('line', { x1: M.left, x2: M.left + f.pw, y1: f.y(value), y2: f.y(value), class: 'refline' }, g);
  const t = el('text', { x: M.left + f.pw + 4, y: f.y(value) + 4, class: 'reflabel' }, g);
  t.textContent = text;
}

// Hit targets are the full column band, bigger than the mark itself.
function hitAreas(f, data, html, onIndex) {
  const g = el('g', {}, f.svg);
  data.forEach((d, i) => {
    const r = el('rect', {
      x: M.left + f.band * i, y: M.top, width: f.band, height: f.ph, class: 'hit', tabindex: 0,
      'aria-label': html(d).replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim(),
    }, g);
    const on = () => { f.showTip(i, html(d)); onIndex && onIndex(i); };
    const off = () => { f.hideTip(); onIndex && onIndex(null); };
    r.addEventListener('pointerenter', on);
    r.addEventListener('focus', on);
    r.addEventListener('pointerleave', off);
    r.addEventListener('blur', off);
  });
}

function barWidth(band) {
  return Math.max(2, Math.min(24, band * 0.7, band - 2));
}

/** Columns; `classOf(d)` picks each column's colour class. */
export function columnChart(container, { data, key, label, yMax, step, classOf, tooltip, average, avgLabel }) {
  const vals = data.map((d) => d[key]).filter((v) => v != null);
  const f = frame(container, { data, yMax: yMax ?? Math.max(1, ...vals), label, step });
  const w = barWidth(f.band);
  const marks = [];
  data.forEach((d, i) => {
    const v = d[key];
    if (v == null) { marks.push(null); return; }
    marks.push(el('path', { d: columnPath(f.xc(i) - w / 2, w, f.y(0), f.y(v)), class: `mark ${classOf(d)}` }, f.svg));
  });
  referenceLine(f, average, avgLabel);
  hitAreas(f, data, tooltip, (idx) => marks.forEach((m, i) => m && m.classList.toggle('dim', idx != null && i !== idx)));
}

/** Stacked columns; series = [{ key, label, cls }], bottom first. */
export function stackedChart(container, { data, series, label, tooltip, average, avgLabel }) {
  const totals = data.map((d) => series.reduce((s, x) => s + (d[x.key] || 0), 0));
  const f = frame(container, { data, yMax: Math.max(1, ...totals), label });
  const w = barWidth(f.band);
  const groups = [];
  data.forEach((d, i) => {
    const g = el('g', {}, f.svg);
    groups.push(g);
    const present = series.filter((s) => d[s.key] > 0);
    let acc = 0;
    present.forEach((s, j) => {
      const y0 = f.y(acc) - (j > 0 ? 1 : 0);          // 2px surface gap, shared by both neighbours
      acc += d[s.key];
      const y1 = f.y(acc) + (j < present.length - 1 ? 1 : 0);
      el('path', { d: columnPath(f.xc(i) - w / 2, w, y0, y1, j === present.length - 1), class: `mark ${s.cls}` }, g);
    });
  });
  referenceLine(f, average, avgLabel);
  hitAreas(f, data, tooltip, (idx) => groups.forEach((g, i) => g.classList.toggle('dim', idx != null && i !== idx)));
}

/** One line, breaks across missing days, labelled at its last value. */
export function lineChart(container, { data, key, label, cls, digits = 0, unit = '', tooltip, average, avgLabel, padTo }) {
  const vals = data.map((d) => d[key]).filter((v) => v != null);
  if (!vals.length) { container.innerHTML = '<p class="empty">No data in this range.</p>'; return; }
  const lo = Math.min(...vals);
  const hi = Math.max(...vals);
  const pad = Math.max(padTo || 1, (hi - lo) * 0.15);
  const step = niceStep(hi - lo + pad * 2);
  const yMin = Math.max(0, Math.floor((lo - pad) / step) * step);
  const f = frame(container, { data, yMin, yMax: hi + pad, label });
  referenceLine(f, average, avgLabel);

  let d = '';
  let pen = false;
  data.forEach((p, i) => {
    if (p[key] == null) { pen = false; return; }
    d += `${pen ? 'L' : 'M'}${f.xc(i)},${f.y(p[key])}`;
    pen = true;
  });
  el('path', { d, class: `line ${cls}` }, f.svg);

  const last = data.map((p, i) => [p, i]).filter(([p]) => p[key] != null).at(-1);
  if (last) {
    const [p, i] = last;
    el('circle', { cx: f.xc(i), cy: f.y(p[key]), r: 4, class: `dot ${cls}` }, f.svg);
    // Above the last point, so it never meets the average label in the right margin.
    const t = el('text', { x: f.xc(i), y: f.y(p[key]) - 10, class: 'endlabel', 'text-anchor': 'end' }, f.svg);
    t.textContent = `${fmtNum(p[key], digits)}${unit}`;
  }

  // Crosshair snaps to the nearest day.
  const cross = el('line', { y1: M.top, y2: M.top + f.ph, class: 'crosshair', visibility: 'hidden' }, f.svg);
  const hover = el('circle', { r: 4, class: `dot ${cls}`, visibility: 'hidden' }, f.svg);
  hitAreas(f, data, tooltip, (i) => {
    const on = i != null;
    cross.setAttribute('visibility', on ? 'visible' : 'hidden');
    hover.setAttribute('visibility', on && data[i][key] != null ? 'visible' : 'hidden');
    if (on) {
      cross.setAttribute('x1', f.xc(i));
      cross.setAttribute('x2', f.xc(i));
      if (data[i][key] != null) { hover.setAttribute('cx', f.xc(i)); hover.setAttribute('cy', f.y(data[i][key])); }
    }
  });
}

export { fmtDate };
