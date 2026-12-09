const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '..', 'MQL5', 'Indicators', 'SilentWolfChartPatterns.mq5'), 'utf8');

function runtime() {
  const prefix = source.slice(source.indexOf('string PeriodPrefix('), source.indexOf('void ResetDetection('));
  const ui = source.slice(source.indexOf('color DetectionColor('));
  let code = prefix + ui;
  code = code.replace(/^(?:string|color|bool|void|int)\s+(\w+)\(([\s\S]*?)\)\s*\n\{/gm, (_, name, args) => {
    const names = args.split(',').filter(Boolean).map(arg => arg.trim()
      .replace(/^(?:const\s+)?(?:int|double|long|datetime|string|color|bool|ENUM_TIMEFRAMES|PatternDetection)\s*/, '')
      .replace(/^&/, '').replace(/\[\]$/, ''));
    return `function ${name}(${names.join(', ')})\n{`;
  });
  code = code
    .replace(/SeriesInfoInteger\(_Symbol, tf, SERIES_SYNCHRONIZED, synchronized\)/g, 'SeriesSynchronized(tf)')
    .replace(/synchronized == 0/g, '!SeriesSynchronized(tf)')
    .replace(/\(ENUM_TIMEFRAMES\)_Period/g, '_Period')
    .replace(/\((?:datetime|long)\)/g, '')
    .replace(/ObjectGetString\(0, label, OBJPROP_TEXT, 0, text\)/g, '(text = GetObjectText(label), text !== null)')
    .replace(/ObjectGetInteger\(0, label, OBJPROP_TIME, 0, previousTime\)/g, '(previousTime = GetObjectTime(label), previousTime !== null)')
    .replace(/MqlRates rates\[\];/g, 'let rates = [];')
    .replace(/string names\[3\] = \{([^}]+)\};/g, 'let names = [$1];')
    .replace(/datetime times\[\];/g, 'let times = [];')
    .replace(/double opens\[\], highs\[\], lows\[\], closes\[\];/g, 'let opens = [], highs = [], lows = [], closes = [];')
    .replace(/long volumes\[\];/g, 'let volumes = [];')
    .replace(/PatternDetection detection;/g, 'let detection = {};')
    .replace(/\b(?:string|color|datetime|bool|int|long|double|ENUM_TIMEFRAMES)\s+(\w+)\s*=/g, 'let $1 =');

  const objects = new Map();
  const data = {};
  const calls = [];
  const detectionOverrides = {};
  let clock = 100;
  const context = {
    _Symbol: 'XAUUSD', _Point: 0.01, _Period: 'PERIOD_H1',
    PatternObjectPrefix: 'SWCP_', TrackedPeriods: ['PERIOD_H1', 'PERIOD_H4'],
    PeriodFlags: [1, 2], PeriodStates: [], MaximumBreakoutLookback: 2000, MaximumChartPatternBars: 30,
    ContextBars: 12,
    clrDodgerBlue: 'blue', clrTomato: 'red', OBJ_TREND: 'trend',
    OBJ_TEXT: 'text', OBJPROP_RAY_RIGHT: 'ray', OBJPROP_COLOR: 'color',
    OBJPROP_STYLE: 'style', OBJPROP_SELECTABLE: 'selectable', OBJPROP_HIDDEN: 'hidden',
    OBJPROP_TIMEFRAMES: 'timeframes', OBJ_NO_PERIODS: 0,
    OBJPROP_TEXT: 'text', OBJPROP_FONTSIZE: 'size',
    OBJPROP_ANCHOR: 'anchor', OBJPROP_TOOLTIP: 'tooltip', STYLE_DASH: 'dash',
    ANCHOR_UPPER: 'upper', ANCHOR_LOWER: 'lower', TIME_DATE: 1, TIME_MINUTES: 2,
    INDICATOR_SHORTNAME: 'shortname', INIT_SUCCEEDED: 0, INIT_FAILED: 1, REASON_CHARTCHANGE: 3,
    MathMin: Math.min, ArraySize: a => a.length, ArraySetAsSeries: () => true,
    ArrayResize: (a, n) => { while (a.length < n) a.push({}); a.length = n; },
    EnumToString: tf => tf, StringSubstr: (str, start, length) =>
      length === undefined ? str.slice(start) : str.slice(start, start + length),
    StringFind: (str, fragment) => str.indexOf(fragment), TimeToString: String,
    TimeLocal: () => clock, GetLastError: () => 0, Print: () => {},
    IndicatorSetString: () => true, ChartRedraw: () => true,
    ObjectCreate: (_chart, name, type, _window, ...coordinates) => {
      if (objects.has(name)) return false;
      objects.set(name, { type, coordinates, properties: {} }); return true;
    },
    ObjectSetInteger: (_chart, name, property, value) => {
      if (!objects.has(name)) return false;
      objects.get(name).properties[property] = value; return true;
    },
    ObjectSetString: (_chart, name, property, value) => {
      if (!objects.has(name)) return false;
      objects.get(name).properties[property] = value; return true;
    },
    ObjectsDeleteAll: (_chart, namePrefix) => {
      let n = 0;
      for (const name of objects.keys()) if (name.startsWith(namePrefix)) { objects.delete(name); n++; }
      return n;
    },
    ObjectsTotal: () => objects.size,
    ObjectName: (_chart, index) => [...objects.keys()][index],
    ObjectDelete: (_chart, name) => objects.delete(name),
    ObjectFind: (_chart, name) => objects.has(name) ? 0 : -1,
    FindLatestDetection: (_n, _o, _h, _l, close, _v, result) => {
      calls.push(close[0]);
      if (close[0] === 0) return false;
      Object.assign(result, {
        found: true, direction: 1, breakoutShift: 1, startShift: 3, endShift: 2,
        high: 110, low: 90, name: 'Triangle haussier',
        topStart: 110, topEnd: 108, bottomStart: 90, bottomEnd: 92,
      }, detectionOverrides);
      return true;
    },
    GetObjectText: name => objects.get(name)?.properties.text ?? null,
    GetObjectTime: name => objects.get(name)?.coordinates[0] ?? null,
    iTime: (_symbol, tf) => data[tf]?.[0]?.time || 0,
    CopyRates: (_symbol, tf, _start, _count, target) => {
      const rows = data[tf];
      if (!rows) return -1;
      target.push(...rows); return rows.length;
    },
    Bars: (_symbol, tf) => data[tf]?.length || 0,
    SeriesSynchronized: tf => Boolean(data[tf]),
  };
  vm.createContext(context);
  vm.runInContext(code, context);
  return { context, objects, data, calls, detectionOverrides, advance: seconds => { clock += seconds; } };
}

function rates(time, close = 1, count = 70) {
  return Array.from({ length: count }, (_, i) =>
    ({ time: time - i, open: close, high: 111, low: 89, close, tick_volume: 10 }));
}

function publish(ctx, index, rows) {
  return ctx.PublishLatestDetection(index, rows.length, rows.map(r => r.time),
    rows.map(r => r.open), rows.map(r => r.high), rows.map(r => r.low),
    rows.map(r => r.close), rows.map(r => r.tick_volume));
}

test('timeframe changes retain candidates and clean up on removal', () => {
  const { context: c, objects } = runtime();
  c.OnInit();
  assert.equal(publish(c, 1, rates(100)), true);
  assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H4_Label').properties.text, 'Triangle haussier [H4]');
  assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H4_Upper').properties.timeframes, 3);
  c.OnDeinit(c.REASON_CHARTCHANGE);
  c.OnInit();
  assert.equal(c.PeriodStates[1].active, true);
  assert.equal(publish(c, 0, rates(200)), true);
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H4_Label'));
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H1_Label'));
  assert.equal(publish(c, 0, rates(201, 0)), true);
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H4_Label'));
  assert.equal(objects.has('SWCP_XAUUSD_PERIOD_H1_Label'), false);
  c.OnDeinit(1);
  assert.equal(objects.size, 0);
});

test('OnCalculate retains H4 and H1 detections with their own visibility masks', () => {
  const { context: c, objects, data } = runtime();
  const calculate = (rows, previous) => c.OnCalculate(rows.length, previous,
    rows.map(r => r.time), rows.map(r => r.open), rows.map(r => r.high),
    rows.map(r => r.low), rows.map(r => r.close), rows.map(r => r.tick_volume),
    rows.map(r => r.tick_volume), rows.map(() => 0));
  c._Period = 'PERIOD_H4';
  c.OnInit();
  data.PERIOD_H4 = rates(100);
  calculate(data.PERIOD_H4, 0);
  c.OnDeinit(c.REASON_CHARTCHANGE);
  c._Period = 'PERIOD_H1';
  c.OnInit();
  calculate(rates(101), 0);
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H4_Label'));
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H1_Label'));
  assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H4_Label').properties.timeframes, 3);
  assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H1_Label').properties.timeframes, 1);
});

test('H4 is visible on H1 and H4, while H1 is hidden on H4', () => {
  const { context: c, objects } = runtime();
  c.OnInit();
  publish(c, 1, rates(100));
  publish(c, 0, rates(101));
  for (const suffix of ['Label', 'Upper', 'Lower']) {
    const h4 = objects.get(`SWCP_XAUUSD_PERIOD_H4_${suffix}`).properties.timeframes;
    const h1 = objects.get(`SWCP_XAUUSD_PERIOD_H1_${suffix}`).properties.timeframes;
    assert.ok(h4 & 1);
    assert.ok(h4 & 2);
    assert.ok(h1 & 1);
    assert.equal(h1 & 2, 0);
  }
});

test('all supported timeframes use matching visibility flags up to the source timeframe', () => {
  const { context: c } = runtime();
  const periods = source.match(/const ENUM_TIMEFRAMES TrackedPeriods\[\] = \{([\s\S]*?)\};/)[1]
    .match(/PERIOD_[A-Z0-9]+/g);
  const flags = source.match(/const int PeriodFlags\[\] = \{([\s\S]*?)\};/)[1]
    .match(/OBJ_PERIOD_[A-Z0-9]+/g);
  assert.deepEqual(flags, periods.map(p => `OBJ_${p}`));
  c.TrackedPeriods = periods;
  c.PeriodFlags = periods.map((_, i) => 1 << i);
  for (let sourceIndex = 0; sourceIndex < periods.length; sourceIndex++) {
    const mask = c.VisibilityForPeriod(periods[sourceIndex]);
    for (let viewIndex = 0; viewIndex < periods.length; viewIndex++)
      assert.equal(Boolean(mask & c.PeriodFlags[viewIndex]), viewIndex <= sourceIndex);
  }
  assert.equal(c.VisibilityForPeriod('PERIOD_UNKNOWN'), 0);
});

test('legacy hidden candidates recover their per-timeframe visibility', () => {
  const { context: c, objects } = runtime();
  c.OnInit();
  publish(c, 1, rates(100));
  publish(c, 0, rates(101));
  objects.get('SWCP_XAUUSD_PERIOD_H1_Label').properties.timeframes = 0;
  objects.get('SWCP_XAUUSD_PERIOD_H4_Upper').properties.timeframes = 0;
  c.OnDeinit(c.REASON_CHARTCHANGE);
  assert.equal(c.OnInit(), 0);
  assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H1_Label').properties.timeframes, 1);
  assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H4_Upper').properties.timeframes, 3);
});

test('other periods refresh only on their own new bar, and preserve objects if history is unavailable', () => {
  const { context: c, objects, data, calls, advance } = runtime();
  c.OnInit();
  publish(c, 1, rates(100));
  c.PeriodStates[1].active = true;
  data.PERIOD_H4 = rates(100);
  c.RefreshOtherPeriods('PERIOD_H1');
  const firstCount = calls.length;
  c.RefreshOtherPeriods('PERIOD_H1');
  assert.equal(calls.length, firstCount);
  data.PERIOD_H4 = rates(104);
  c.RefreshOtherPeriods('PERIOD_H1');
  assert.equal(calls.length, firstCount + 1);
  delete data.PERIOD_H4;
  c.RefreshOtherPeriods('PERIOD_H1');
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H4_Label'));
  assert.match(objects.get('SWCP_XAUUSD_PERIOD_H4_Label').properties.text, /données indisponibles/);
  data.PERIOD_H4 = rates(104);
  advance(31);
  c.RefreshOtherPeriods('PERIOD_H1');
  assert.doesNotMatch(objects.get('SWCP_XAUUSD_PERIOD_H4_Label').properties.text, /données indisponibles/);
  delete data.PERIOD_H4;
  c.RefreshOtherPeriods('PERIOD_H1');
  data.PERIOD_H4 = rates(108, 0);
  c.RefreshOtherPeriods('PERIOD_H1');
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H4_Label'));
  advance(31);
  c.RefreshOtherPeriods('PERIOD_H1');
  assert.equal(objects.has('SWCP_XAUUSD_PERIOD_H4_Label'), false);
});

test('changing symbols removes figures from the former symbol', () => {
  const { context: c, objects } = runtime();
  c.OnInit();
  publish(c, 1, rates(100));
  c.OnDeinit(c.REASON_CHARTCHANGE);
  c._Symbol = 'EURUSD';
  c.OnInit();
  assert.equal(objects.size, 0);
  assert.equal(c.PeriodStates[1].active, false);
});

test('partial source history does not erase an earlier confirmed figure', () => {
  const { context: c, objects } = runtime();
  c.OnInit();
  publish(c, 1, rates(100));
  assert.equal(publish(c, 1, rates(101, 0, 15)), false);
  assert.match(objects.get('SWCP_XAUUSD_PERIOD_H4_Label').properties.text, /données indisponibles/);
  assert.equal(publish(c, 1, rates(101, 0)), true);
  assert.equal(objects.has('SWCP_XAUUSD_PERIOD_H4_Label'), false);
});

test('obsolete saved objects are removed while complete chart patterns are retained', () => {
  const { context: c, objects } = runtime();
  c.OnInit();
  assert.equal(publish(c, 0, rates(100)), true);
  objects.set('SWCP_XAUUSD_PERIOD_H4_Area', { properties: {} });
  objects.set('SWCP_XAUUSD_PERIOD_H4_Label', { properties: {} });
  c.OnDeinit(c.REASON_CHARTCHANGE);
  assert.equal(c.OnInit(), 0);
  assert.equal(objects.has('SWCP_XAUUSD_PERIOD_H4_Area'), false);
  assert.equal(objects.has('SWCP_XAUUSD_PERIOD_H4_Label'), false);
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H1_Label'));
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H1_Upper'));
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H1_Lower'));
});

test('incomplete saved objects are removed on initialization', () => {
  const { context: c, objects } = runtime();
  objects.set('SWCP_XAUUSD_PERIOD_H4_Label', { properties: {} });
  assert.equal(c.OnInit(), 0);
  assert.equal(objects.size, 0);
});

test('updating one timeframe replaces only its own latest detection', () => {
  const { context: c, objects } = runtime();
  c.OnInit();
  publish(c, 1, rates(100));
  publish(c, 0, rates(101));
  publish(c, 0, rates(110));
  assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H1_Label').coordinates[0], 109);
  assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H4_Label').coordinates[0], 99);
  assert.equal([...objects.keys()].filter(name => name.endsWith('_Label')).length, 2);
});

test('changed detection geometry or direction redraws even when its identity is unchanged', () => {
  const changes = [
    { endShift: 1 }, { topStart: 111 }, { topEnd: 107 },
    { bottomStart: 89 }, { bottomEnd: 93 }, { high: 112 },
    { low: 88 }, { direction: -1 },
  ];
  for (const change of changes) {
    const { context: c, objects, detectionOverrides } = runtime();
    const rows = rates(100);
    c.OnInit();
    publish(c, 1, rows);
    publish(c, 0, rows);
    const prefix = 'SWCP_XAUUSD_PERIOD_H1_';
    const previous = objects.get(prefix + 'Label');
    const other = objects.get('SWCP_XAUUSD_PERIOD_H4_Label');
    assert.equal(publish(c, 0, rows), true);
    assert.equal(objects.get(prefix + 'Label'), previous);

    Object.assign(detectionOverrides, change);
    assert.equal(publish(c, 0, rows), true);
    assert.notEqual(objects.get(prefix + 'Label'), previous, JSON.stringify(change));
    assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H4_Label'), other);
    const d = { endShift: 2, topStart: 110, topEnd: 108, bottomStart: 90,
      bottomEnd: 92, high: 110, low: 90, direction: 1, ...change };
    assert.deepEqual(objects.get(prefix + 'Upper').coordinates,
      [rows[3].time, d.topStart, rows[d.endShift].time, d.topEnd]);
    assert.deepEqual(objects.get(prefix + 'Lower').coordinates,
      [rows[3].time, d.bottomStart, rows[d.endShift].time, d.bottomEnd]);
    assert.deepEqual(objects.get(prefix + 'Label').coordinates,
      [rows[1].time, d.direction > 0 ? d.low - 0.1 : d.high + 0.1]);
    assert.equal(objects.get(prefix + 'Label').properties.color, d.direction > 0 ? 'blue' : 'red');
    assert.equal(objects.get(prefix + 'Label').properties.anchor, d.direction > 0 ? 'upper' : 'lower');
  }
});

test('incomplete history retains a detection until corrected geometry is available', () => {
  const { context: c, objects, detectionOverrides } = runtime();
  c.OnInit();
  publish(c, 1, rates(100));
  const label = objects.get('SWCP_XAUUSD_PERIOD_H4_Label');
  assert.equal(publish(c, 1, rates(100, 0, 15)), false);
  assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H4_Label'), label);
  assert.match(label.properties.text, /données indisponibles/);
  detectionOverrides.topEnd = 107;
  assert.equal(publish(c, 1, rates(100)), true);
  assert.notEqual(objects.get('SWCP_XAUUSD_PERIOD_H4_Label'), label);
  assert.equal(objects.get('SWCP_XAUUSD_PERIOD_H4_Upper').coordinates[3], 107);
});

test('a removed boundary is restored on the same bar for current and tracked periods', () => {
  const { context: c, objects, data } = runtime();
  const rows = rates(100);
  c.OnInit();
  c.OnCalculate(rows.length, 0, rows.map(r => r.time), rows.map(r => r.open),
    rows.map(r => r.high), rows.map(r => r.low), rows.map(r => r.close),
    rows.map(r => r.tick_volume), rows.map(r => r.tick_volume), rows.map(() => 0));
  objects.delete('SWCP_XAUUSD_PERIOD_H1_Upper');
  c.OnCalculate(rows.length, rows.length, rows.map(r => r.time), rows.map(r => r.open),
    rows.map(r => r.high), rows.map(r => r.low), rows.map(r => r.close),
    rows.map(r => r.tick_volume), rows.map(r => r.tick_volume), rows.map(() => 0));
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H1_Upper'));
  c.PeriodStates[1].active = true;
  data.PERIOD_H4 = rates(100);
  c.RefreshOtherPeriods('PERIOD_H1');
  objects.delete('SWCP_XAUUSD_PERIOD_H4_Lower');
  c.RefreshOtherPeriods('PERIOD_H1');
  assert.ok(objects.has('SWCP_XAUUSD_PERIOD_H4_Lower'));
});
