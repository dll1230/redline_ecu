const isGame = typeof GetParentResourceName === 'function';
const RES = isGame ? GetParentResourceName() : 'redline_ecu';
const $ = id => document.getElementById(id);
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
// Lua sends empty tables as {} instead of [], so normalise
const arr = x => Array.isArray(x) ? x : Object.values(x || {});

let S = null, draft = {}, table = 'boost', lastLog = [], strip = [], scale = 1;
const REDLINE = 7000;

function post(name, data = {}) {
  if (!isGame) return Promise.resolve(mock(name, data));
  return fetch(`https://${RES}/${name}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data) })
    .then(r => r.json()).catch(() => ({}));
}
function toast(msg) { $('toast').textContent = msg; clearTimeout(toast.t); toast.t = setTimeout(() => $('toast').textContent = '', 4000); }

/* ================= resolution scaling (1080p → 4K) ================= */
function fit() {
  scale = Math.min(innerWidth / 1560, innerHeight / 1000);
  $('app').style.transform = `scale(${scale})`;
  redrawCharts();
}
window.addEventListener('resize', fit);

function prepCanvas(c) {
  const w = +c.dataset.w, h = +c.dataset.h, k = (window.devicePixelRatio || 1) * scale;
  if (c.width !== Math.round(w * k)) { c.width = Math.round(w * k); c.height = Math.round(h * k); }
  const ctx = c.getContext('2d'); ctx.setTransform(k, 0, 0, k, 0, 0); ctx.clearRect(0, 0, w, h);
  return { ctx, w, h };
}

/* ================= tabs ================= */
const titles = { live: 'Live Data', map: 'Map Editor', feat: 'Launch & Pops', log: 'Datalog & Dyno' };
document.querySelectorAll('nav button').forEach(b => b.onclick = () => {
  document.querySelectorAll('nav button').forEach(x => x.classList.toggle('active', x === b));
  document.querySelectorAll('.tab').forEach(t => t.classList.toggle('active', t.id === 'tab-' + b.dataset.tab));
  $('title').textContent = titles[b.dataset.tab];
  if (b.dataset.tab === 'log') refreshLog();
  redrawCharts();
});

/* ================= SVG gauges ================= */
const NS = 'http://www.w3.org/2000/svg';
function el(tag, attrs, parent) { const e = document.createElementNS(NS, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); if (parent) parent.appendChild(e); return e; }
const A0 = -225, SWEEP = 270, R = 120, CX = 145, CY = 150;
const pt = (deg, r) => [CX + r * Math.cos(deg * Math.PI / 180), CY + r * Math.sin(deg * Math.PI / 180)];
function arcPath(d0, d1, r) { const [x0, y0] = pt(d0, r), [x1, y1] = pt(d1, r); return `M${x0} ${y0}A${r} ${r} 0 ${d1 - d0 > 180 ? 1 : 0} 1 ${x1} ${y1}`; }

function makeGauge(host, o) {
  const svg = el('svg', { viewBox: '0 0 290 300' }, host);
  const defs = el('defs', {}, svg);
  const g = el('linearGradient', { id: o.id + 'g', x1: 0, x2: 1 }, defs);
  el('stop', { offset: 0, 'stop-color': '#3c80ff' }, g); el('stop', { offset: .6, 'stop-color': '#36e0a0' }, g); el('stop', { offset: 1, 'stop-color': '#ff2d3d' }, g);
  const f = el('filter', { id: o.id + 'f', x: '-50%', y: '-50%', width: '200%', height: '200%' }, defs);
  el('feGaussianBlur', { stdDeviation: 5 }, f);
  el('circle', { cx: CX, cy: CY, r: 138, fill: 'rgba(0,0,0,.35)', stroke: 'rgba(255,255,255,.06)' }, svg);
  el('path', { d: arcPath(A0, A0 + SWEEP, R), stroke: 'rgba(255,255,255,.07)', 'stroke-width': 14, fill: 'none', 'stroke-linecap': 'round' }, svg);
  const dz = A0 + SWEEP * (o.danger - o.min) / (o.max - o.min);
  el('path', { d: arcPath(dz, A0 + SWEEP, R + 13), stroke: '#ff2d3d', 'stroke-width': 4, fill: 'none', opacity: .9 }, svg);
  const len = Math.PI * 2 * R * SWEEP / 360;
  const glow = el('path', { d: arcPath(A0, A0 + SWEEP, R), stroke: `url(#${o.id}g)`, 'stroke-width': 14, fill: 'none', 'stroke-linecap': 'round', filter: `url(#${o.id}f)`, opacity: .55, 'stroke-dasharray': len, 'stroke-dashoffset': len }, svg);
  const val = el('path', { d: arcPath(A0, A0 + SWEEP, R), stroke: `url(#${o.id}g)`, 'stroke-width': 14, fill: 'none', 'stroke-linecap': 'round', 'stroke-dasharray': len, 'stroke-dashoffset': len }, svg);
  for (let i = 0; i <= o.ticks; i++) {
    const v = o.min + (o.max - o.min) * i / o.ticks, d = A0 + SWEEP * i / o.ticks;
    const [x0, y0] = pt(d, R - 14), [x1, y1] = pt(d, R - 24), [tx, ty] = pt(d, R - 40);
    el('line', { x1: x0, y1: y0, x2: x1, y2: y1, stroke: v >= o.danger ? '#ff2d3d' : '#9aa3b5', 'stroke-width': 2.5, 'stroke-linecap': 'round' }, svg);
    const t = el('text', { x: tx, y: ty + 5, 'text-anchor': 'middle', fill: v >= o.danger ? '#ff6b78' : '#8790a3', 'font-size': 14, 'font-family': 'Bahnschrift' }, svg);
    t.textContent = o.label(v);
  }
  const needle = el('g', { style: 'transition:transform .25s ease-out;transform-origin:145px 150px' }, svg);
  el('path', { d: `M${CX - 4} ${CY}L${CX} ${CY - R + 6}L${CX + 4} ${CY}Z`, fill: '#fff', style: 'filter:drop-shadow(0 0 6px #ff2d3d)' }, needle);
  el('circle', { cx: CX, cy: CY, r: 13, fill: '#1a1d24', stroke: '#ff2d3d', 'stroke-width': 3 }, svg);
  const num = el('text', { x: CX, y: CY + 98, 'text-anchor': 'middle', fill: '#fff', 'font-size': 38, 'font-weight': 700, 'font-family': 'Cascadia Mono,Consolas' }, svg);
  const unit = el('text', { x: CX, y: CY + 120, 'text-anchor': 'middle', fill: '#8790a3', 'font-size': 13, 'letter-spacing': 3, 'font-family': 'Bahnschrift' }, svg);
  unit.textContent = o.unit;
  return v => {
    const t = clamp((v - o.min) / (o.max - o.min), 0, 1);
    val.setAttribute('stroke-dashoffset', len * (1 - t)); glow.setAttribute('stroke-dashoffset', len * (1 - t));
    needle.style.transform = `rotate(${t * SWEEP - 135}deg)`;
    num.textContent = o.fmt(v); num.setAttribute('fill', v >= o.danger ? '#ff4d5b' : '#fff');
  };
}
let setRpm, setBoost;

/* ================= model (mirrors client/main.lua) ================= */
const fuelOf = t => S.fuels[t.fueltype] || S.fuels['95'];
function lambdaFor(t, boost) { return clamp(1 + (boost * 12 + fuelOf(t).extraFuel - t.fuel) / 100 * 0.8, 0.65, 1.35); }
function powerFor(t, lambda) {
  let m = 1 + t.boost * S.powerPerBar + t.timing * S.powerPerDegree + fuelOf(t).bonus;
  if (lambda < 0.78) m -= 0.78 - lambda;
  return clamp(m, 0.5, 2.0);
}
function predict(t) {
  const boost = S.stockBoost + t.boost, lambda = lambdaFor(t, boost), f = fuelOf(t);
  const safe = f.safeTiming - (boost > 1.2 ? 2 : 0);
  let risk = Math.max(0, t.timing - safe) * 0.04;
  if (lambda > 0.85) risk += (lambda - 0.85) * 0.6 * (0.5 + boost);
  const warns = [];
  if (boost > S.safeBoost) warns.push(`Boost ${boost.toFixed(1)} bar is past the turbo limit (${S.safeBoost} bar). The engine will take damage and the turbo can let go.`);
  if (lambda > 0.95) warns.push('Lean on boost. Add fuel enrichment or the engine will smoke and then blow.');
  if (lambda < 0.75) warns.push('Very rich. You are losing power.');
  if (t.timing > safe) warns.push(`Timing is ${t.timing - safe}° past the knock limit for ${f.label}. It will detonate and damage the engine. Use higher octane or pull timing.`);
  return { boost, lambda, afr: lambda * f.stoich, power: powerFor(t, lambda), risk, warns };
}

/* ================= map table ================= */
const RPMS = [1000, 1500, 2000, 2500, 3000, 3500, 4000, 4500, 5000, 5500, 6000, 6500];
const LOADS = [100, 90, 80, 70, 60, 50, 40, 30];
function cellValue(kind, t, rpm, load) {
  const spool = clamp((rpm - 1800) / 2200, 0, 1), l = load / 100;
  const boost = (S.stockBoost + t.boost) * spool * clamp((l - 0.3) / 0.6, 0, 1);
  if (kind === 'boost') return boost;
  if (kind === 'ign') return clamp(8 + rpm / REDLINE * 24 - l * 12 - boost * 4 + t.timing, -5, 50);
  return l < 0.6 ? 1.0 : lambdaFor(t, boost);
}
const RANGE = { boost: [0, 2.4, v => v.toFixed(2)], ign: [0, 40, v => v.toFixed(1)], fuel: [0.7, 1.1, v => v.toFixed(2)] };
function heat(kind, v) {
  const [lo, hi] = RANGE[kind];
  let t = clamp((v - lo) / (hi - lo), 0, 1);
  if (kind === 'fuel') t = 1 - t; // richer = "hotter" colour
  const hue = 225 - 225 * t;
  return `hsl(${hue} 85% ${52 + 8 * Math.sin(t * Math.PI)}%)`;
}
function renderTable() {
  const m = $('mapTable'); m.innerHTML = '';
  const add = (cls, txt, bg) => { const d = document.createElement('div'); d.className = cls; d.textContent = txt; if (bg) d.style.background = bg; m.appendChild(d); };
  LOADS.forEach(load => {
    add('ay', load + '%');
    RPMS.forEach(rpm => { const v = cellValue(table, draft, rpm, load); add('c', RANGE[table][2](v), heat(table, v)); });
  });
  add('ax', '');
  RPMS.forEach(r => add('ax', r));
}
document.querySelectorAll('#tableSel button').forEach(b => b.onclick = () => {
  table = b.dataset.t;
  document.querySelectorAll('#tableSel button').forEach(x => x.classList.toggle('on', x === b));
  renderTable();
});

/* ================= map editor ================= */
function sliderFill(s) { s.style.setProperty('--p', ((s.value - s.min) / (s.max - s.min) * 100) + '%'); }
function setupSlider(key, fmt) {
  const s = $('s-' + key), lim = S.limits[key];
  s.min = lim.min; s.max = lim.max; s.step = lim.step; s.value = draft[key];
  const show = () => { $('v-' + key).textContent = fmt(+s.value); sliderFill(s); };
  s.oninput = () => { draft[key] = +s.value; show(); renderPredict(); };
  show();
}
function renderFuelBtns() {
  $('fuelBtns').innerHTML = '';
  Object.entries(S.fuels).forEach(([k, f]) => {
    const b = document.createElement('button');
    b.textContent = f.label; b.className = draft.fueltype === k ? 'on' : '';
    b.onclick = () => { draft.fueltype = k; renderFuelBtns(); renderPredict(); };
    $('fuelBtns').appendChild(b);
  });
}
function renderPredict() {
  const p = predict(draft);
  $('p-power').textContent = Math.round(p.power * 100) + '%';
  $('p-power').className = p.power > 1.01 ? 'good' : '';
  $('p-boost').textContent = p.boost.toFixed(1) + ' bar';
  $('p-boost').className = p.boost > S.safeBoost ? 'bad' : '';
  $('p-afr').textContent = p.afr.toFixed(1);
  const k = p.risk < 0.05 ? ['LOW', 'good'] : p.risk < 0.15 ? ['MEDIUM', 'warn'] : ['HIGH', 'bad'];
  $('p-knock').textContent = k[0]; $('p-knock').className = k[1];
  $('warns').innerHTML = p.warns.map(w => `<div>${w}</div>`).join('');
  renderTable(); drawDyno();
}
/* ================= launch & pops ================= */
let lastLaunch = 4500;
function renderFeatures() {
  document.querySelectorAll('#popsSel button').forEach(b => b.classList.toggle('on', b.dataset.v === draft.pops));
  const on = draft.launch > 0, s = $('s-launch'), L = S.launchLimits;
  $('launchTg').classList.toggle('on', on);
  $('alTg').classList.toggle('on', !!draft.antilag);
  $('flameTg').classList.toggle('on', draft.flames !== false);
  ['flameSize', 'flameLength'].forEach(f => { $('s-' + f).disabled = draft.flames === false; });
  s.min = L.min; s.max = L.max; s.step = L.step; s.value = on ? draft.launch : lastLaunch; s.disabled = !on;
  $('v-launch').textContent = on ? draft.launch + ' rpm' : 'OFF';
  sliderFill(s);
  POP_KEYS.forEach(([field, key, fmt]) => {
    const sl = $('s-' + field), lim = S.popTune[key];
    sl.min = lim.min; sl.max = lim.max; sl.step = lim.step; sl.value = draft[field];
    $('v-' + field).textContent = fmt(draft[field]); sliderFill(sl);
  });
  // rpm / length / amount only matter for Aggressive pops
  ['popRpm', 'popTime', 'popAmount'].forEach(f => $('s-' + f).parentElement.classList.toggle('dim', draft.pops !== 'aggressive'));
}
const POP_KEYS = [
  ['popRpm', 'rpm', v => v + ' rpm'], ['popTime', 'time', v => (v / 1000).toFixed(1) + ' s'], ['popAmount', 'amount', v => v + '%'],
  ['popVolume', 'volume', v => v + '%'], ['popBass', 'bass', v => v + '%'], ['popCrack', 'crack', v => v + '%'],
  ['popPitch', 'pitch', v => v + '%'], ['popTail', 'tail', v => v + '%'], ['popEcho', 'echo', v => v + '%'],
  ['flameSize', 'flameSize', v => v + '%'], ['flameLength', 'flameLength', v => v + '%'],
];
const SOUND_FIELDS = ['popVolume', 'popBass', 'popCrack', 'popPitch', 'popTail', 'popEcho'];
const soundOf = d => ({ bass: d.popBass, crack: d.popCrack, pitch: d.popPitch, tail: d.popTail, echo: d.popEcho });
POP_KEYS.forEach(([field]) => {
  const sl = $('s-' + field);
  sl.oninput = () => { draft[field] = +sl.value; renderFeatures(); };
  if (SOUND_FIELDS.includes(field)) sl.onchange = previewPops;
});
function previewPops() { popBurst(draft.popVolume / 100, Math.max(3, Math.round(draft.popAmount / 12)), soundOf(draft)); }
document.querySelectorAll('#popsSel button').forEach(b => b.onclick = () => { draft.pops = b.dataset.v; renderFeatures(); if (draft.pops === 'aggressive') previewPops(); });
$('launchTg').onclick = () => { draft.launch = draft.launch > 0 ? 0 : lastLaunch; renderFeatures(); };
$('s-launch').oninput = e => { lastLaunch = draft.launch = +e.target.value; renderFeatures(); };
$('alTg').onclick = () => { draft.antilag = !draft.antilag; renderFeatures(); };
$('flameTg').onclick = () => { draft.flames = draft.flames === false; renderFeatures(); };
$('testPops').onclick = previewPops;
$('flashBtn2').onclick = () => { document.querySelector('nav button[data-tab="map"]').click(); $('flashBtn').click(); };

/* ================= pop sound engine (WebAudio, no files) ================= */
let AC = null, noiseBuf = null, BUS = null;
function audio() {
  if (!AC) {
    AC = new (window.AudioContext || window.webkitAudioContext)();
    noiseBuf = AC.createBuffer(1, AC.sampleRate * 0.5, AC.sampleRate);
    const d = noiseBuf.getChannelData(0);
    for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
    // loudness stage: squash the peaks, then turn it right up
    const comp = AC.createDynamicsCompressor();
    comp.threshold.value = -20; comp.knee.value = 4; comp.ratio.value = 10; comp.attack.value = 0.001; comp.release.value = 0.08;
    const makeup = AC.createGain(); makeup.gain.value = 2.6;
    // soft limiter: loud and punchy without harsh digital clipping
    const clip = AC.createWaveShaper(), curve = new Float32Array(2048);
    for (let i = 0; i < curve.length; i++) { const x = i / 1023.5 - 1; curve[i] = Math.tanh(x * 2.2) / Math.tanh(2.2) * 0.98; }
    clip.curve = curve; clip.oversample = '4x';
    const pre = AC.createGain(); pre.gain.value = 0.5; // maps the bus into the shaper's -1..1 input
    BUS = AC.createGain(); BUS.gain.value = 1;
    BUS.connect(comp).connect(makeup).connect(pre).connect(clip).connect(AC.destination);
  }
  if (AC.state === 'suspended') AC.resume();
  return AC;
}
// s = { bass, crack, pitch, tail, echo } all 0-100
function pop(vol, when, s) {
  const ac = audio(), t = ac.currentTime + when, big = Math.random();
  const b = s.bass / 100, c = s.crack / 100, p = 0.55 + (s.pitch / 100) * 0.9, len = 0.45 + (s.tail / 100) * 1.3, e = s.echo / 100;
  const out = ac.createGain(); out.connect(BUS);
  // crack: filtered noise burst
  const n = ac.createBufferSource(); n.buffer = noiseBuf;
  const lp = ac.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.value = (700 + c * 7000 + big * 1200) * p;
  const hp = ac.createBiquadFilter(); hp.type = 'highpass'; hp.frequency.value = 60 + c * 500;
  const g = ac.createGain(), decay = (0.11 - c * 0.07 + big * 0.05) * len;
  g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(vol * (0.5 + c * 0.9) * (0.7 + big * 0.5), t + 0.0015);
  g.gain.exponentialRampToValueAtTime(0.001, t + decay);
  n.connect(hp).connect(lp).connect(g).connect(out); n.start(t, Math.random() * 0.2); n.stop(t + decay + 0.05);
  // thump: pitched-down sine, deeper and longer with more bass
  const o = ac.createOscillator(), og = ac.createGain(), thump = (0.07 + b * 0.18) * len;
  o.frequency.setValueAtTime((110 + (1 - b) * 120 + big * 40) * p, t); o.frequency.exponentialRampToValueAtTime((28 + (1 - b) * 30) * p, t + (0.06 + b * 0.1) * len);
  og.gain.setValueAtTime(vol * (0.2 + b * 1.4), t); og.gain.exponentialRampToValueAtTime(0.001, t + thump);
  o.connect(og).connect(out); o.start(t); o.stop(t + thump + 0.05);
  // echo: delayed, darker repeats off buildings
  if (e > 0.02) {
    const d = ac.createDelay(1); d.delayTime.value = 0.06 + big * 0.05 + e * 0.12;
    const fb = ac.createGain(); fb.gain.value = e * 0.55;
    const dl = ac.createBiquadFilter(); dl.type = 'lowpass'; dl.frequency.value = 2400;
    const wet = ac.createGain(); wet.gain.value = 0.25 + e * 0.6;
    g.connect(d); og.connect(d); d.connect(dl).connect(fb).connect(d); dl.connect(wet).connect(out);
  }
}
function popBurst(vol, count, sound = {}) {
  const s = { bass: 50, crack: 50, pitch: 50, tail: 50, echo: 30, ...sound };
  let when = 0;
  for (let i = 0; i < count; i++) { pop(clamp(vol, 0, 2), when, s); when += 0.05 + Math.random() * 0.14; }
}

function loadDraft(t) {
  draft = { boost: t.boost, timing: t.timing, fuel: t.fuel, fueltype: t.fueltype, pops: t.pops || 'off', launch: t.launch || 0, antilag: !!t.antilag, flames: t.flames !== false };
  POP_KEYS.forEach(([field, key]) => { draft[field] = t[field] != null ? +t[field] : S.popTune[key].default; });
  if (draft.launch > 0) lastLaunch = draft.launch;
  // build this car's pop sounds now so the first bang doesn't hitch
  setTimeout(() => { try { audio(); } catch (e) {} }, 50);
  renderFeatures();
  setupSlider('boost', v => '+' + v.toFixed(1) + ' bar');
  setupSlider('timing', v => (v > 0 ? '+' : '') + v + '°');
  setupSlider('fuel', v => (v > 0 ? '+' : '') + v + '%');
  renderFuelBtns(); renderPredict();
  $('h-fuel').textContent = fuelOf(t).label;
}
function setMapState(stock) { $('mapState').textContent = stock ? 'STOCK MAP' : 'CUSTOM MAP'; $('mapState').classList.toggle('custom', !stock); }

$('flashBtn').onclick = () => {
  const bar = $('flashBar'), fill = bar.querySelector('.fill');
  $('flashBtn').disabled = $('resetBtn').disabled = true;
  bar.classList.remove('hidden'); let pct = 0;
  const steps = ['Reading ECU', 'Calculating checksum', 'Writing map', 'Verifying'];
  const iv = setInterval(() => {
    pct += 2; fill.style.width = pct + '%';
    $('flashText').textContent = `${steps[Math.min(3, Math.floor(pct / 25))]}… ${pct}%`;
    if (pct >= 100) {
      clearInterval(iv);
      post('flash', { tune: draft }).then(r => {
        $('flashBtn').disabled = $('resetBtn').disabled = false;
        bar.classList.add('hidden'); fill.style.width = '0';
        toast(r.ok ? (isGame ? 'Writing to ECU…' : 'Map flashed successfully') : (r.msg || 'Flash failed'));
        if (r.ok && !isGame) setMapState(false);
      });
    }
  }, 60);
};
$('resetBtn').onclick = () => post('reset').then(r => toast(r.ok ? 'Stock map restored' : (r.msg || 'Failed')));


/* ================= live ================= */
function renderLive(l) {
  setRpm(l.rpm); setBoost(l.boost);
  $('l-speed').textContent = l.speed;
  $('l-thr').style.width = Math.round((l.throttle || 0) * 100) + '%';
  $('l-afr').textContent = l.afr.toFixed(1);
  $('l-afr').className = l.lambda > 0.95 && l.boost > 0.6 ? 'bad' : l.lambda < 0.75 ? 'warn' : '';
  $('l-afrn').style.left = (clamp((l.lambda - 0.65) / 0.6, 0, 1) * 100) + '%';
  $('l-lambda').textContent = 'λ ' + l.lambda.toFixed(2);
  $('l-timing').textContent = l.timing.toFixed(1) + '°';
  $('l-knock').textContent = l.knock.toFixed(1) + '°';
  $('l-knock').className = l.knock >= 6 ? 'bad' : l.knock > 0 ? 'warn' : 'good';
  document.querySelectorAll('#leds i').forEach((led, i) => { led.className = l.knock > i * 2.5 ? (l.knock >= 6 ? 'hot' : 'on') : ''; });
  $('l-temp').textContent = Math.round(l.temp) + '°C';
  $('l-temp').className = l.temp > 105 ? 'bad' : '';
  $('l-tempb').style.width = clamp(l.temp / 130 * 100, 0, 100) + '%';
  $('l-tempb').style.backgroundPosition = -clamp(l.temp / 130, 0, 1) * 200 + 'px 0';
  $('l-health').textContent = Math.round(l.health / 10) + '%';
  $('l-health').className = l.health < 400 ? 'bad' : l.health < 800 ? 'warn' : '';
  $('l-healthb').style.width = clamp(l.health / 10, 0, 100) + '%';
  $('h-power').textContent = (l.power || 100) + '%';
  const eng = l.health <= 0 ? ['BLOWN', 'bad'] : l.health < (S.smokeAt || 400) ? ['SMOKING', 'bad'] : l.health < 800 ? ['WORN', 'warn'] : ['OK', 'ok'];
  $('h-eng').textContent = eng[0]; $('h-eng').className = eng[1];
  const m = $('l-mode');
  m.className = 'mode' + (l.launch ? ' launch' : l.antilag ? ' al' : '');
  m.textContent = l.launch ? 'LAUNCH ARMED' : l.antilag ? 'ANTI-LAG' : '';
  strip.push({ boost: l.boost, afr: l.afr, knock: l.knock }); if (strip.length > 120) strip.shift();
  drawTrace($('stripCanvas'), strip);
}

/* ================= charts ================= */
function grid(ctx, w, h) {
  ctx.strokeStyle = 'rgba(255,255,255,.05)'; ctx.lineWidth = 1;
  for (let i = 1; i < 6; i++) { const y = Math.round(h * i / 6) + .5; ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(w, y); ctx.stroke(); }
  for (let i = 1; i < 12; i++) { const x = Math.round(w * i / 12) + .5; ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, h); ctx.stroke(); }
}
function line(ctx, pts, color, w = 2.2, fillTo) {
  if (!pts.length) return;
  ctx.save(); ctx.lineJoin = 'round'; ctx.lineWidth = w; ctx.strokeStyle = color; ctx.shadowColor = color; ctx.shadowBlur = 10;
  ctx.beginPath(); pts.forEach(([x, y], i) => i ? ctx.lineTo(x, y) : ctx.moveTo(x, y)); ctx.stroke();
  if (fillTo !== undefined) {
    ctx.shadowBlur = 0; ctx.lineTo(pts[pts.length - 1][0], fillTo); ctx.lineTo(pts[0][0], fillTo); ctx.closePath();
    const g = ctx.createLinearGradient(0, 0, 0, fillTo); g.addColorStop(0, color + '55'); g.addColorStop(1, color + '00'); ctx.fillStyle = g; ctx.fill();
  }
  ctx.restore();
}
function drawTrace(c, data) {
  if (!c.offsetParent) return;
  const { ctx, w, h } = prepCanvas(c); grid(ctx, w, h);
  if (!data.length) { ctx.fillStyle = '#565e70'; ctx.font = '15px Bahnschrift'; ctx.fillText('No data yet. Drive the car with the engine running.', 24, h / 2); return; }
  const n = data.length, x = i => i / Math.max(1, n - 1) * w, pad = 10;
  line(ctx, data.map((p, i) => [x(i), h - pad - p.boost / 2.5 * (h - pad * 2)]), '#ff2d3d', 2.4, h);
  line(ctx, data.map((p, i) => [x(i), h - pad - (p.afr - 8) / 9 * (h - pad * 2)]), '#36e0a0');
  line(ctx, data.map((p, i) => [x(i), h - pad - p.knock / 10 * (h - pad * 2)]), '#ffb547');
}
function curve(mult, boostAdd) {
  const pts = [];
  for (let i = 0; i <= 60; i++) {
    const r = i / 60, base = Math.sin(Math.PI * (0.12 + r * 0.78)) * 0.85 + r * 0.22, spool = clamp((r - 0.22) / 0.3, 0, 1);
    pts.push([r, base * (1 + (mult - 1) * (0.35 + 0.65 * spool)) * (1 + boostAdd * 0.05 * spool)]);
  }
  return pts;
}
function drawDyno() {
  const c = $('dynoCanvas'); if (!S || !c.offsetParent) return;
  const { ctx, w, h } = prepCanvas(c); grid(ctx, w, h);
  const p = predict(draft), stock = curve(1, 0), tuned = curve(p.power, draft.boost);
  const max = Math.max(...tuned.map(q => q[1]), ...stock.map(q => q[1])) * 1.12;
  const map = pts => pts.map(([r, v]) => [r * w, h - v / max * h]);
  line(ctx, map(stock), '#5b6478', 2);
  line(ctx, map(tuned), '#ff2d3d', 3, h);
  ctx.fillStyle = '#565e70'; ctx.font = '12px Bahnschrift';
  [1000, 2000, 3000, 4000, 5000, 6000].forEach(r => ctx.fillText(r + ' rpm', r / REDLINE * w + 4, h - 8));
  const g = Math.round((p.power - 1) * 100);
  $('dynoGain').textContent = (g >= 0 ? '+' : '') + g + '% power';
  $('dynoGain').style.color = g >= 0 ? '#36e0a0' : '#ff4d5b';
}
function redrawCharts() { if (!S) return; drawTrace($('stripCanvas'), strip); drawTrace($('logCanvas'), lastLog); drawDyno(); }
function refreshLog() { post('getLog').then(r => { lastLog = arr(r.log); drawTrace($('logCanvas'), lastLog); drawDyno(); }); }
$('refreshLog').onclick = refreshLog;

/* ================= open / close / messages ================= */
function open(d) {
  S = d;
  if (!setRpm) {
    setRpm = makeGauge($('g-rpm'), { id: 'rpm', min: 0, max: 8000, danger: REDLINE, ticks: 8, unit: 'RPM', label: v => v / 1000, fmt: v => Math.round(v) });
    setBoost = makeGauge($('g-boost'), { id: 'bst', min: -1, max: 2.5, danger: d.safeBoost, ticks: 7, unit: 'BOOST BAR', label: v => v.toFixed(1), fmt: v => v.toFixed(2) });
  }
  $('plate').textContent = d.plate;
  setMapState(d.stock);
  $('stage').classList.remove('hidden');
  fit();
  loadDraft(d.tune); renderLive(d.live);
}
function close() { $('stage').classList.add('hidden'); post('close'); }

window.addEventListener('message', e => {
  const d = e.data;
  if (d.action === 'pops') { popBurst(d.volume, d.count, d.sound || {}); return; }
  if (d.action === 'flashResult') { toast(d.msg || (d.ok ? 'Map flashed successfully' : 'Flash failed')); return; }
  if (d.action === 'open') open(d);
  else if (!S) return;
  else if (d.action === 'live') renderLive(d.live);
  else if (d.action === 'tune') { setMapState(d.stock); loadDraft(d.tune); }
});
$('closeBtn').onclick = close;
document.addEventListener('keydown', e => { if (e.key === 'Escape' && !$('stage').classList.contains('hidden')) close(); });

/* ================= browser preview (outside FiveM) ================= */
function mock(name) {
  if (name === 'getLog') return { log: Array.from({ length: 120 }, (_, i) => { const r = (i % 40) / 40; return { boost: Math.max(0, (r - 0.25) * 2.0), afr: 14.7 - Math.max(0, r - 0.25) * 4.2, knock: i % 40 > 33 ? 2 + (i % 40 - 34) : 0 }; }) };
  return { ok: true };
}
if (!isGame) {
  document.body.style.background = 'linear-gradient(135deg,#2b3240,#11141a)';
  open({
    plate: 'RDL 001', stock: false, tune: { boost: 0.6, timing: 3, fuel: 8, fueltype: '98', pops: 'aggressive', launch: 4500, antilag: false },
    launchLimits: { min: 3000, max: 6500, step: 500 },
    popTune: { rpm: { min: 2500, max: 6500, step: 250, default: 5000 }, time: { min: 400, max: 3000, step: 100, default: 1200 }, amount: { min: 10, max: 100, step: 5, default: 70 }, volume: { min: 0, max: 200, step: 5, default: 100 }, bass: { min: 0, max: 100, step: 5, default: 50 }, crack: { min: 0, max: 100, step: 5, default: 50 }, pitch: { min: 0, max: 100, step: 5, default: 50 }, tail: { min: 0, max: 100, step: 5, default: 50 }, echo: { min: 0, max: 100, step: 5, default: 30 }, flameSize: { min: 25, max: 300, step: 25, default: 100 }, flameLength: { min: 0, max: 100, step: 10, default: 30 } },
    smokeAt: 400,
    limits: { boost: { min: 0, max: 1.8, step: 0.1 }, timing: { min: -6, max: 10, step: 1 }, fuel: { min: -10, max: 45, step: 1 } },
    fuels: { '95': { label: '95 RON', safeTiming: 2, stoich: 14.7, extraFuel: 0, bonus: 0 }, '98': { label: '98 RON', safeTiming: 4, stoich: 14.7, extraFuel: 0, bonus: 0.02 }, 'e85': { label: 'E85', safeTiming: 8, stoich: 9.8, extraFuel: 30, bonus: 0.05 } },
    safeBoost: 1.6, stockBoost: 0.5, powerPerBar: 0.3, powerPerDegree: 0.012,
    live: { rpm: 5400, speed: 87, boost: 1.04, afr: 12.1, lambda: 0.82, timing: 24.6, knock: 2, temp: 96, health: 930, throttle: .92, power: 121 },
  });
  // preview.html#map etc. opens that tab (used for README screenshots)
  const hashTab = document.querySelector(`nav button[data-tab="${location.hash.slice(1)}"]`);
  if (hashTab) hashTab.click();
  // fake live feed so the preview moves
  let t = 0;
  setInterval(() => {
    t += 0.08; const r = (Math.sin(t) + 1) / 2;
    renderLive({ rpm: 1500 + r * 5200, speed: Math.round(40 + r * 70), boost: Math.max(0, r * 1.25 - 0.1), afr: 14.7 - r * 3, lambda: 1 - r * 0.2, timing: 14 + r * 12, knock: r > 0.92 ? 2 : 0, temp: 92 + r * 6, health: 930, throttle: r, power: 121, launch: r < 0.15 });
  }, 120);
}
