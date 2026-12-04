const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(
  path.join(__dirname, '..', 'MQL5', 'Indicators', 'SilentWolfChartPatterns.mq5'), 'utf8');

function transpile({ prefilter = true, counter = { boundaryFits: 0 } } = {}) {
  const start = source.indexOf('void ResetDetection(');
  const end = source.indexOf('color DetectionColor(');
  const consts = [...source.matchAll(/^const (?:int|double) (\w+) = ([^;]+);/gm)]
    .map(m => `const ${m[1]} = ${m[2]};`).join('\n');
  let body = source.slice(start, end);
  if (!prefilter) {
    const original = body;
    body = body.replace(/length < MinimumFlagBars\s*\|\| body < MeanRange\(shift, breakoutShift \+ 1, ratesTotal, high, low\) \* 0\.5/,
      'length < MinimumFlagBars');
    assert.notEqual(body, original, 'reference must disable the body prefilter');
  }
  body = body
    .replace(/\bconst\s+/g, '')
    .replace(/\(double\)|\(int\)/g, '')
    .replace(/(\w+)\s+(\w+)\[\];/g, 'let $2 = [];')
    .replace(/\b(PatternDetection|PriceRange|TrendLine|Boundaries)\s+(\w+);/g, 'let $2 = {};')
    .replace(/\b(?:int|double|bool|string)\s+(\w+)\s*=/g, 'let $1 =')
    .replace(/\b(?:int|double|bool)\s+(\w+)\s*,\s*(\w+)\s*,\s*(\w+)\s*,\s*(\w+)\s*=\s*0\s*;/g, 'let $1=0,$2=0,$3=0,$4=0;')
    .replace(/\b(?:int|double)\s+(\w+)\s*=\s*0\s*,\s*(\w+)\s*=\s*0\s*,\s*(\w+)\s*=\s*0\s*,\s*(\w+)\s*=\s*0\s*;/g, 'let $1=0,$2=0,$3=0,$4=0;')
    .replace(/\b(?:int|double)\s+(\w+)\s*;/g, 'let $1;')
    .replace(/\b(best|latest) = candidate;/g, 'Object.assign($1, candidate);')
    .replace(/for\(int /g, 'for(let ');
  // function headers: drop types and reference markers
  body = body.replace(/^(?:void|bool|int|double|string)\s+(\w+)\(([\s\S]*?)\)\s*\n\{/gm, (m, name, args) => {
    const cleaned = args.split(',').map(a => a.trim()
      .replace(/^const\s+/, '')
      .replace(/^(?:int|double|bool|string|long|datetime|PatternDetection|PriceRange|TrendLine|Boundaries)\s*/, '')
      .replace(/^&\s*/, '').replace(/\[\]$/, '')).join(', ');
    return `function ${name}(${cleaned})\n{`;
  });
  body = body.replace(/(function BuildBoundaries\([^)]*\)\s*\n\{)/,
    '$1\ncounter.boundaryFits++;');
  const sandbox = {
    EMPTY_VALUE: Number.MAX_VALUE, DBL_MAX: Number.MAX_VALUE, _Point: 0.01, Math,
    MathIsValidNumber: Number.isFinite, MathFloor: Math.floor, MathMax: Math.max,
    MathMin: Math.min, MathAbs: Math.abs,
    ArraySize: a => a.length, ArrayResize: (a, n) => { a.length = n; return n; }, counter,
  };
  vm.createContext(sandbox);
  vm.runInContext(`${consts}\n${body}\nthis.api = { DetectAtBreakout, FindLatestDetection, DetectChannel, HasTrend, FitBoundary, BuildBoundaries, KeepBest };`, sandbox);
  return sandbox.api;
}

const api = transpile();

test('among formations confirmed on the same candle, the longer formation wins', () => {
  const best = { found: false };
  api.KeepBest(best, { found: true, startShift: 8, name: 'short' });
  api.KeepBest(best, { found: true, startShift: 15, name: 'long' });
  api.KeepBest(best, { found: true, startShift: 10, name: 'other' });
  assert.equal(best.name, 'long');
});

// Series arrays are indexed by shift: index 0 is the forming bar.
function build(count) {
  const bars = [];
  for (let i = 0; i < count; i++) bars.push({ o: 100, h: 101, l: 99, c: 100, v: 100 });
  return bars;
}

function toSeries(bars) {
  return {
    open: bars.map(b => b.o), high: bars.map(b => b.h), low: bars.map(b => b.l),
    close: bars.map(b => b.c), volume: bars.map(b => b.v), total: bars.length,
  };
}

// Place a consolidation window ending just before the gap bar; shifts are serial (0 = newest).
function scenario({ dir = 1, length, upper, lower, pole = false, trend = true, breakVol = 300,
                    poleVol = 250 }) {
  const shiftBreak = 1;
  const older = shiftBreak + length + 1;
  const newer = shiftBreak + 2;
  const total = 120;
  const bars = new Array(total);
  for (let s = 0; s < total; s++) bars[s] = { o: 100, h: 101, l: 99, c: 100, v: 100 };
  for (let s = older; s >= newer; s--) {
    const x = older - s;
    const hi = upper(x), lo = lower(x);
    const mod = x % 3;
    let h, l;
    if (mod === 0) { h = hi; l = hi - 3; }
    else if (mod === 1) { l = lo; h = lo + 3; }
    else { h = (hi + lo) / 2 + 1; l = (hi + lo) / 2 - 1; }
    const c = (h + l) / 2;
    const early = x < length / 2;
    bars[s] = { o: c, h, l, c, v: early ? 120 : 60 };
  }
  const gapUpper = upper(length - 1), gapLower = lower(length - 1);
  const gapMid = (gapUpper + gapLower) / 2;
  bars[shiftBreak + 1] = { o: gapMid, h: gapMid + 1, l: gapMid - 1, c: gapMid, v: 70 };
  const edge = dir > 0 ? upper(length) : lower(length);
  const bo = edge + dir * 5;
  bars[shiftBreak] = { o: edge - dir * 0.5, h: Math.max(bo, edge) + 1, l: Math.min(bo, edge) - 1, c: bo, v: breakVol };
  if (trend) {
    for (let k = 0; k < 12; k++) {
      const s = older + 1 + k;
      const level = dir > 0 ? 100 - (k) * 2.5 : 100 + k * 2.5;
      bars[s] = { o: level, h: level + 1, l: level - 1, c: level, v: 100 };
    }
  }
  if (pole) {
    for (let step = 0; step < 8; step++) {
      const s = older + 8 - step;
      const level = dir > 0 ? 58 + 6 * step : 142 - 6 * step;
      bars[s] = { o: level - dir * 3, h: level + 2, l: level - 2, c: level, v: poleVol };
    }
  }
  return toSeries(bars);
}

function detect(series) {
  const det = {};
  api.DetectAtBreakout(1, series.total, series.open, series.high, series.low, series.close,
    series.volume, det);
  return det;
}

test('source has no user inputs and no dead MQL constructs', () => {
  assert.doesNotMatch(source, /^input\s/m);
  assert.match(source, /tick_volume/);
});

test('body prefilter preserves detections while avoiding unnecessary boundary fits', () => {
  const counter = { boundaryFits: 0 }, baselineCounter = { boundaryFits: 0 };
  const optimized = transpile({ counter });
  const baseline = transpile({ prefilter: false, counter: baselineCounter });
  const scenarios = [
    scenario({ length: 10, upper: () => 110, lower: () => 90 }),
    scenario({ dir: -1, length: 10, upper: () => 110, lower: () => 90 }),
    scenario({ length: 10, upper: x => 110 - 0.5 * x, lower: x => 90 + 0.5 * x }),
    scenario({ length: 8, pole: true, upper: x => 110 - 0.5 * x, lower: x => 100 - 0.5 * x }),
  ];
  for (const original of scenarios) {
    for (const body of [0.01, 0.5, 2, 8]) {
      const s = { ...original, open: [...original.open] };
      s.open[1] = s.close[1] - body;
      const a = {}, b = {};
      optimized.DetectAtBreakout(1, s.total, s.open, s.high, s.low, s.close, s.volume, a);
      baseline.DetectAtBreakout(1, s.total, s.open, s.high, s.low, s.close, s.volume, b);
      assert.deepEqual(a, b);
    }
  }
  assert.ok(counter.boundaryFits < baselineCounter.boundaryFits);
});

test('a short impulse and pause without chart-pattern boundaries is not detected', () => {
  const bars = build(60);
  for (let shift = 6; shift <= 13; shift++) {
    const close = 100 + 5 * (13 - shift);
    bars[shift] = { o: close - 4, h: close + 1, l: close - 5, c: close, v: 100 };
  }
  bars[5] = { o: 135, h: 136, l: 134, c: 135.5, v: 100 };
  for (let shift = 2; shift <= 4; shift++)
    bars[shift] = { o: 136, h: 137.5, l: 135.5, c: 136.5, v: 100 };
  bars[1] = { o: 136.5, h: 147, l: 136, c: 146, v: 100 };
  const series = toSeries(bars);
  assert.equal(detect(series).found, false);
  const latest = {};
  assert.equal(api.FindLatestDetection(series.total, series.open, series.high, series.low,
    series.close, series.volume, latest), false);
});

test('boundary fitting ignores internal pivots and retains outer contacts', () => {
  const high = Array(20).fill(102);
  const close = Array(20).fill(100);
  for (const shift of [15, 9, 3]) high[shift] = 110;
  for (const shift of [12, 6]) high[shift] = 106;
  const line = {}, touches = [];
  assert.equal(api.FitBoundary(15, 3, high, close, true, 0.6, line, touches), true);
  assert.equal(line.slope, 0);
  assert.equal(line.intercept, 110);
  assert.deepEqual(touches, [15, 9, 3]);
});

test('the bar immediately before breakout is part of the fitted boundaries', () => {
  const s = scenario({ length: 10, upper: () => 110, lower: () => 90 });
  s.high[2] = 130; s.low[2] = 120; s.close[2] = 125;
  const b = {};
  if (api.BuildBoundaries(1, 10, s.total, s.high, s.low, s.close, b)) {
    assert.equal(b.newer, 2);
    assert.ok(s.close[2] <= b.highIntercept + b.highSlope * (b.older - 2) + b.tolerance);
  }
  assert.equal(detect(s).found, false);
});

test('a wick through the boundary without a closing breakout does not confirm a pattern', () => {
  const s = scenario({ length: 10, upper: () => 110, lower: () => 90 });
  s.open[1] = 100; s.close[1] = 100; s.high[1] = 120; s.low[1] = 99;
  assert.equal(detect(s).found, false);
});

test('insufficient history returns no detection', () => {
  const s = toSeries(build(40));
  const latest = {};
  assert.equal(api.FindLatestDetection(s.total, s.open, s.high, s.low, s.close, s.volume, latest), false);
  assert.equal(latest.found, false);
});

test('flat market yields nothing', () => {
  const s = toSeries(build(150));
  const latest = {};
  assert.equal(api.FindLatestDetection(s.total, s.open, s.high, s.low, s.close, s.volume, latest), false);
});

test('rectangle with prior trend and volume is detected both ways', () => {
  for (const dir of [1, -1]) {
    const s = scenario({ dir, length: 10, upper: () => 110, lower: () => 90 });
    const d = detect(s);
    assert.equal(d.found, true, `dir ${dir}`);
    assert.match(d.name, dir > 0 ? /Rectangle haussier/ : /Rectangle baissier/);
    assert.equal(d.direction, dir);
  }
});

test('rectangle rejected without breakout volume', () => {
  assert.equal(detect(scenario({ length: 10, upper: () => 110, lower: () => 90, breakVol: 50 })).found, false);
});

test('triangle converging with trend is detected', () => {
  const d = detect(scenario({ length: 10, upper: x => 110 - 0.5 * x, lower: x => 90 + 0.5 * x }));
  assert.equal(d.found, true);
  assert.match(d.name, /Triangle haussier|Pennant haussier/);
});

test('pennant requires a pole', () => {
  const up = x => 110 - 0.8 * x, lo = x => 90 + 0.8 * x;
  const withPole = detect(scenario({ length: 6, upper: up, lower: lo, pole: true }));
  assert.equal(withPole.found, true);
  assert.match(withPole.name, /Pennant haussier/);
  const noPole = detect(scenario({ length: 6, upper: up, lower: lo, pole: false }));
  assert.notEqual(noPole.name, 'Pennant haussier');
});

test('a countertrend channel continues in the direction of the prior trend', () => {
  for (const slope of [0.5, -0.5]) {
    const dir = slope > 0 ? -1 : 1;
    const d = detect(scenario({ dir, length: 10,
      upper: x => 110 + slope * x, lower: x => 100 + slope * x }));
    assert.equal(d.found, true, `slope ${slope} dir ${dir}`);
    assert.match(d.name, slope > 0 ? /Canal haussier/ : /Canal baissier/);
    assert.equal(d.direction, dir);
  }
});

test('channel requires a matching trend and a countertrend slope', () => {
  for (const slope of [0.5, -0.5]) {
    for (const direction of [1, -1]) {
      for (const trend of [direction, -direction, 0]) {
        const bars = build(60);
        for (let k = 0; k < 12; k++) {
          const c = 100 - trend * k * 2.5;
          bars[12 + k] = { o: c, h: c + 1, l: c - 1, c, v: 100 };
        }
        const boundary = direction > 0 ? 110 + slope * 10 : 100 + slope * 10;
        const c = boundary + direction * 3;
        bars[1] = { o: c - direction * 2, h: c + 2, l: c - 2, c, v: 100 };
        const s = toSeries(bars);
        const b = { older: 11, newer: 2, highIntercept: 110, lowIntercept: 100,
          highSlope: slope, lowSlope: slope, average: 2, tolerance: 0.6 };
        s.close[2] = 105 + slope * 9;
        const d = {};
        const found = api.DetectChannel(1, s.total, b, false, s.open, s.high, s.low, s.close, s.volume, d);
        assert.equal(found, trend === direction && slope * direction < 0,
          `slope ${slope}, breakout ${direction}, trend ${trend}`);
        if (found) {
          assert.equal(d.direction, direction);
          assert.equal(d.name, slope > 0 ? 'Canal haussier' : 'Canal baissier');
        }
      }
    }
  }
});

test('a single extreme close does not manufacture a prior trend', () => {
  const s = toSeries(build(60));
  s.high[12] = 111;
  s.close[12] = 110;
  assert.equal(api.HasTrend(1, 11, s.total, s.high, s.low, s.close), false);
  s.high[12] = 101;
  s.low[12] = 89;
  s.close[12] = 90;
  assert.equal(api.HasTrend(-1, 11, s.total, s.high, s.low, s.close), false);
  assert.equal(api.HasTrend(-1, 11, 20, s.high, s.low, s.close), false);
});

test('flat prior market does not produce a channel continuation', () => {
  for (const direction of [1, -1]) {
    const s = scenario({ dir: direction, length: 10, trend: false,
      upper: x => 110 + 0.5 * x, lower: x => 100 + 0.5 * x });
    assert.equal(detect(s).found, false);
  }
});

test('flag needs a pole and a counter-sloped parallel channel', () => {
  const d = detect(scenario({ dir: 1, length: 8, pole: true,
    upper: x => 110 - 0.5 * x, lower: x => 100 - 0.5 * x }));
  assert.equal(d.found, true);
  assert.match(d.name, /Flag haussière/);
  const b = detect(scenario({ dir: -1, length: 8, pole: true,
    upper: x => 110 + 0.5 * x, lower: x => 100 + 0.5 * x }));
  assert.equal(b.found, true);
  assert.match(b.name, /Flag baissière/);
});

test('the latest breakout waits for a closed follow-up bar', () => {
  const s = scenario({ length: 10, upper: () => 110, lower: () => 90 });
  const latest = {};
  assert.equal(api.FindLatestDetection(s.total, s.open, s.high, s.low, s.close, s.volume, latest), false);
  for (const k of ['open', 'high', 'low', 'close', 'volume']) s[k].unshift(s[k][0]);
  s.total++;
  s.open[1] = 115; s.high[1] = 117; s.low[1] = 114; s.close[1] = 116;
  assert.equal(api.FindLatestDetection(s.total, s.open, s.high, s.low, s.close, s.volume, latest), true);
  assert.equal(latest.breakoutShift, 2);
});

test('fakeout: breakout followed by a close back inside is rejected', () => {
  const base = scenario({ length: 10, upper: () => 110, lower: () => 90 });
  const shifted = outside => {
    const s = {};
    for (const k of ['open', 'high', 'low', 'close', 'volume']) s[k] = [...base[k]];
    s.total = base.total + 1;
    const c = outside ? 120 : 100;
    s.open.unshift(c); s.high.unshift(c + 1); s.low.unshift(c - 1); s.close.unshift(c); s.volume.unshift(100);
    s.open[1] = c; s.high[1] = c + 1; s.low[1] = c - 1; s.close[1] = c;
    return s;
  };
  const run = s => { const d = {}; api.DetectAtBreakout(2, s.total, s.open, s.high, s.low, s.close, s.volume, d); return d.found; };
  assert.equal(run(shifted(true)), true);
  assert.equal(run(shifted(false)), false);
  for (const outside of [true, false]) {
    const s = shifted(outside);
    const latest = {};
    assert.equal(api.FindLatestDetection(s.total, s.open, s.high, s.low, s.close, s.volume, latest), outside);
  }
});