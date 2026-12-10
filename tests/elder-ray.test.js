const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const source = fs.readFileSync('MQL5/Indicators/SilentWolfElderRay.mqh', 'utf8')
  .replace(/^(?:int|bool)\s+(\w+)\(([\s\S]*?)\)\s*\n\{/gm, (_, name, args) => {
    const names = args.split(',').map(arg => arg.trim()
      .replace(/^(?:const\s+)?(?:int|double|bool)\s+&?/, '').replace(/\[\]$/, ''));
    return `function ${name}(${names.join(', ')})\n{`;
  })
  .replace(/\b(?:int|double)\s+(\w+)\s*=/g, 'let $1 =');
const ctx = {
  EMPTY_VALUE: Number.MAX_VALUE,
  MathIsValidNumber: Number.isFinite,
};
vm.createContext(ctx);
vm.runInContext(source, ctx);

test('Elder Ray requires EMA bias and prior power in the correct territory', () => {
  assert.equal(ctx.SwElderDirection(101, 100, 103, 102, 99.5, 98), 1);
  assert.equal(ctx.SwElderDirection(99, 100, 100, 102, 97, 98), -1);
  assert.equal(ctx.SwElderDirection(101, 100, 103, 102, 99.5, 100), 0);
  assert.equal(ctx.SwElderDirection(101, 100, 103, 102, 98, 98), 0);
  assert.equal(ctx.SwElderDirection(99, 100, 99, 100, 97, 98), 0);
  assert.equal(ctx.SwElderDirection(99, 100, 102, 102, 97, 98), 0);
  assert.equal(ctx.SwElderDirection(100, 100, 103, 102, 99, 98), 0);
  assert.equal(ctx.SwElderDirection(100, 101, 104, 103, 98, 97), 0);
  assert.equal(ctx.SwElderDirection(NaN, 100, 103, 102, 99, 98), 0);
});

for (const path of [
  'MQL5/Indicators/Forex/silentwolfforex.mq5',
  'MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5',
]) {
  test(`${path}: power is evaluated at the displayed signal`, () => {
    const indicator = fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
    let code = indicator.slice(indicator.indexOf('string SwElderPowerText()'),
      indicator.indexOf('string SwForceIndexPlanLabel('));
    code = code.replace('string SwElderPowerText()', 'function SwElderPowerText()')
      .replace('double ema, previousEma, high[2], low[2];',
        'let ema, previousEma, high = [], low = [];')
      .replace(/SwRead\(SwElderEma, (shift(?: \+ 1)?), (ema|previousEma)\)/g,
        'read($1, value => $2 = value)')
      .replace(/\bint (shift|direction) =/g, 'let $1 =');
    const c = {
      ...ctx, _Symbol: 'TEST', _Period: 15, SwElderEma: 1,
      LatestSignalTime: 100, LatestSignalDirection: 1, LatestSignalName: 'pattern',
      LatestPatternLength: 1, signalShift: 4, SwElderPowerSignalTime: 0,
      SwElderPowerSignalDirection: 0, SwElderPowerPatternLength: 0,
      SwElderPowerSignalName: '', SwElderPowerCached: '',
      ema: {4: 101, 5: 100, 1: 99, 2: 100},
      highs: {4: 103, 5: 102, 1: 100, 2: 102},
      lows: {4: 99.5, 5: 98, 1: 97, 2: 98},
      iBarShift: (_s, _p, time, exact) => time === 100 && exact ? c.signalShift : -1,
      iTime: () => c.returnTime === undefined ? 100 : c.returnTime,
      read: (shift, set) => { if (!(shift in c.ema)) return false; set(c.ema[shift]); return true; },
      CopyHigh: (_s, _p, shift, _n, out) => {
        if (!(shift in c.highs) || !(shift + 1 in c.highs)) return 0;
        out[0] = c.highs[shift + 1]; out[1] = c.highs[shift]; return 2;
      },
      CopyLow: (_s, _p, shift, _n, out) => {
        if (!(shift in c.lows) || !(shift + 1 in c.lows)) return 0;
        out[0] = c.lows[shift + 1]; out[1] = c.lows[shift]; return 2;
      },
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    assert.equal(c.SwElderPowerText(), 'HAUSSIER', 'older signal ignores opposite latest bar');
    c.ema[4] = 100;
    assert.equal(c.SwElderPowerText(), 'HAUSSIER', 'same signal keeps its initial assessment');
    c.ema[4] = 101;
    c.LatestSignalDirection = -1;
    assert.equal(c.SwElderPowerText(), 'HAUSSIER', 'assessment is independent of signal direction');
    c.signalShift = 1;
    c.LatestSignalName = 'new pattern';
    assert.equal(c.SwElderPowerText(), 'BAISSIER', 'sell condition is shown');
    c.LatestSignalDirection = 1;
    assert.equal(c.SwElderPowerText(), 'BAISSIER');
    c.ema[1] = 100;
    c.LatestSignalName = 'another pattern';
    assert.equal(c.SwElderPowerText(), 'INDECIS', 'no Elder trigger is indecisive');
    c.ema[1] = 99;
    c.LatestSignalName = 'unavailable pattern';
    c.signalShift = -1;
    assert.equal(c.SwElderPowerText(), 'n/d', 'missing signal bar is not approximated');
    c.signalShift = 4;
    c.returnTime = 101;
    assert.equal(c.SwElderPowerText(), 'n/d', 'history shift during reads is rejected');
    c.returnTime = 100;
    delete c.ema[5];
    assert.equal(c.SwElderPowerText(), 'n/d', 'missing prior EMA is not a negative result');
    c.ema[5] = 100;
    assert.equal(c.SwElderPowerText(), 'HAUSSIER', 'unavailable data is retried');
    c.LatestSignalTime = 0;
    assert.equal(c.SwElderPowerText(), 'AUCUN', 'no signal has no power assessment');
    const calculate = indicator.slice(indicator.indexOf('int OnCalculate('), indicator.indexOf('void OnDeinit('));
    assert.doesNotMatch(calculate, /SwElderEvaluate|SwElderDirection|SwElderPowerText/);
    assert.match(calculate, /bool accepted = FindConfirmedSignal\(/);
  });
}
for (const path of [
  'MQL5/Indicators/Forex/silentwolfforex.mq5',
  'MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5',
]) {
  test(`${path}: Force Index is an informational signal-time snapshot`, () => {
    const indicator = fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
    let code = indicator.slice(indicator.indexOf('string SwForceIndexPlanLabel('),
      indicator.indexOf('string SwForceIndexTradePlanTooltip()'));
    code = code.replace(/string SwForceIndexPlanLabel\(const int direction, const double shortForce,\s*const double trendForce\)/,
        'function SwForceIndexPlanLabel(direction, shortForce, trendForce)')
      .replace('string SwForceIndexText()', 'function SwForceIndexText()')
      .replace('double shortForce, trendForce;', 'let shortForce, trendForce;')
      .replace(/\bstring (shortDirection|trendDirection|combined) =/g, 'let $1 =')
      .replace(/SwRead\(SwForceIndex\[(\d)\], shift, (\w+)\)/g,
        'read($1, shift, value => $2 = value)')
      .replace(/\bint shift =/g, 'let shift =');
    const c = {
      ...ctx, _Symbol: 'TEST', _Period: 15, LatestSignalTime: 100,
      LatestSignalDirection: -1, LatestSignalName: 'pattern', LatestPatternLength: 2,
      InpForceIndexShortPeriod: 2, InpForceIndexTrendPeriod: 13,
      SwForceIndex: [1, 2], SwForceIndexSignalTime: 0,
      SwForceIndexPatternLength: 0, SwForceIndexSignalDirection: 0,
      SwForceIndexShortValue: Infinity, SwForceIndexTrendValue: Infinity,
      SwForceIndexSignalName: '', SwForceIndexCached: '',
      shift: 4, values: { '0:4': 1.5, '1:4': -3.2 },
      iBarShift: () => c.shift,
      iTime: () => 100,
      read: (handle, shift, set) => {
        const key = `${handle}:${shift}`;
        if (!(key in c.values)) return false;
        set(c.values[key]); return true;
      },
      StringFormat: (_format, shortPeriod, shortDirection, trendPeriod, trendDirection) =>
        `${shortPeriod}: ${shortDirection} | ${trendPeriod}: ${trendDirection}`,
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    assert.equal(c.SwForceIndexText(), '2: HAUSSIER | 13: BAISSIER');
    c.LatestSignalDirection = 1;
    c.values['0:4'] = -1;
    assert.equal(c.SwForceIndexText(), '2: BAISSIER | 13: BAISSIER',
      'the MT5 bullish/bearish reading is independent of SENS');
    assert.equal(c.SwForceIndexPlanLabel(1, -1, 1), 'REPLI POSSIBLE');
    assert.equal(c.SwForceIndexPlanLabel(-1, 1, -1), 'REPLI POSSIBLE');
    assert.equal(c.SwForceIndexPlanLabel(1, 1, 1), 'MOMENTUM SANS POURSUITE');
    assert.equal(c.SwForceIndexPlanLabel(-1, -1, -1), 'MOMENTUM SANS POURSUITE');
    assert.equal(c.SwForceIndexPlanLabel(1, -1, -1), 'ATTENDRE');
    assert.equal(c.SwForceIndexPlanLabel(1, Infinity, 1), 'n/d');
    const cases = [
      [-1, 3, '2: BAISSIER | 13: HAUSSIER'],
      [1, 3, '2: HAUSSIER | 13: HAUSSIER'],
      [-1, -3, '2: BAISSIER | 13: BAISSIER'],
      [0, 3, '2: INDECIS | 13: HAUSSIER'],
      [0, -3, '2: INDECIS | 13: BAISSIER'],
      [-1, 0, '2: BAISSIER | 13: INDECIS'],
      [1, 0, '2: HAUSSIER | 13: INDECIS'],
      [0, 0, '2: INDECIS | 13: INDECIS'],
    ];
    for (const [shortForce, trendForce, expected] of cases) {
      c.LatestSignalTime++;
      c.iTime = () => c.LatestSignalTime;
      c.values['0:4'] = shortForce;
      c.values['1:4'] = trendForce;
      assert.equal(c.SwForceIndexText(), expected);
    }
    c.LatestSignalTime++;
    c.InpForceIndexShortPeriod = 3;
    c.InpForceIndexTrendPeriod = 20;
    c.values['0:4'] = -1;
    delete c.values['1:4'];
    assert.equal(c.SwForceIndexText(), 'n/d', 'missing trend data is not a neutral reading');
    c.values['1:4'] = 1;
    assert.equal(c.SwForceIndexText(), '3: BAISSIER | 20: HAUSSIER',
      'unavailable data is retried and configured periods are displayed');
    c.LatestSignalTime = 0;
    assert.equal(c.SwForceIndexText(), 'AUCUN');
    c.LatestSignalTime = 102;
    c.iBarShift = () => -1;
    assert.equal(c.SwForceIndexText(), 'n/d');
    c.iBarShift = () => 4;
    c.iTime = () => 999;
    assert.equal(c.SwForceIndexText(), 'n/d', 'a moving history index cannot mislabel the snapshot');
    const calculate = indicator.slice(indicator.indexOf('int OnCalculate('), indicator.indexOf('void OnDeinit('));
    assert.doesNotMatch(calculate, /SwForceIndex|InpForceIndex/);
    assert.match(indicator, /iForce\(_Symbol, _Period, forcePeriods\[i\], MODE_EMA, VOLUME_TICK\)/);
    assert.match(indicator, /InpForceIndexShortPeriod\s*=\s*2/);
    assert.match(indicator, /InpForceIndexTrendPeriod\s*=\s*13/);
  });
}
