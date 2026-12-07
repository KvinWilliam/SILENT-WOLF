const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, name, returnType = "string") {
  const start = source.indexOf(`${returnType} ${name}(`);
  assert(start >= 0, `${name} missing`);
  const open = source.indexOf("{", start);
  let depth = 1, end = open + 1;
  for (; depth && end < source.length; end++) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
  }
  assert.equal(depth, 0);
  return source.slice(start, end);
}

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  const algorithm = extract(source, "SweepFromBars")
    .replace(/string SweepFromBars\([\s\S]*?\)\s*\{/, "function SweepFromBars(bars, start, end, previousHigh, previousLow) {")
    .replace(/\b(?:int|bool|datetime)\s+/g, "let ");
  const load = extract(source, "SweepAtSignal")
    .replace("string SweepAtSignal(const ENUM_TIMEFRAMES period, const datetime signalTime)",
      "function SweepAtSignal(period, signalTime)")
    .replace("MqlRates current[1], previous[1];", "let current = [], previous = [];")
    .replace("MqlRates bars[];", "let bars = [];")
    .replace(/\b(?:int|long|datetime)\s+/g, "let ")
    .replace("SeriesInfoInteger(_Symbol, PERIOD_M5, SERIES_SYNCHRONIZED, synchronized)",
      "(synchronized = state.synchronized, true)")
    .replace("SeriesInfoInteger(_Symbol, PERIOD_M5, SERIES_FIRSTDATE, firstDate)",
      "(firstDate = state.firstDate, true)");
  const state = {
    signalShift: 1, periodShift: 0, synchronized: 1, firstDate: 1000,
    current: { time: 1000 }, previous: { time: 500, high: 110, low: 90 },
    bars: [{ time: 1000, high: 105, low: 85, close: 95 }],
    expectedCount: 1, lastRange: null, endTime: 1300,
  };
  const barEndCode = extract(source, "SignalBarEndTime", "datetime")
    .replace("datetime SignalBarEndTime(const datetime barOpen, const int shift, const int barCount)",
      "function SignalBarEndTime(barOpen, shift, barCount)")
    .replace("MqlDateTime parts;", "let parts = {};")
    .replace("MqlDateTime nextParts;", "let nextParts = {};")
    .replace(/\(double\)/g, "")
    .replace(/\(datetime\)/g, "")
    .replace(/\b(?:datetime|int)\s+/g, "let ");
  const endTime = {
    PERIOD_MN1: 43200, PERIOD_D1: 1440, PERIOD_W1: 10080,
    _Period: 43200, _Symbol: "TEST",
    PeriodSeconds: period => period === 43200 ? 2592000 : period === 1440 ? 86400 : 604800,
    TimeToStruct: (value, result) => Object.assign(result, {
      year: new Date(value * 1000).getUTCFullYear(),
      mon: new Date(value * 1000).getUTCMonth() + 1,
      day: new Date(value * 1000).getUTCDate(),
      hour: new Date(value * 1000).getUTCHours(),
      min: new Date(value * 1000).getUTCMinutes(),
      sec: new Date(value * 1000).getUTCSeconds(),
    }) && true,
    StructToTime: parts => Date.UTC(parts.year, parts.mon - 1, parts.day,
      parts.hour, parts.min, parts.sec) / 1000,
    iTime: () => 0, MathAbs: Math.abs,
  };
  vm.createContext(endTime);
  vm.runInContext(barEndCode, endTime);
  const monthOpen = Date.UTC(2024, 0, 1) / 1000;
  assert.equal(endTime.SignalBarEndTime(monthOpen, 1, 1),
    Date.UTC(2024, 1, 1) / 1000, "indicator MN1 boundary uses the calendar month");
  assert.equal(endTime.SignalBarEndTime(monthOpen, 1, 5),
    Date.UTC(2024, 5, 1) / 1000, "monthly EQH line spans five calendar months");
  endTime._Period = endTime.PERIOD_D1;
  endTime.iTime = () => monthOpen + 23 * 3600;
  assert.equal(endTime.SignalBarEndTime(monthOpen, 1, 1), monthOpen + 23 * 3600,
    "indicator respects an adjacent broker D1 boundary");
  endTime.iTime = () => monthOpen + 3 * 86400;
  assert.equal(endTime.SignalBarEndTime(monthOpen, 1, 1), monthOpen + 86400,
    "indicator does not stretch a Friday D1 candle across the weekend");

  const context = {
    state, _Symbol: "TEST", _Period: 5, PERIOD_M5: 5, EMPTY_VALUE: Number.MAX_VALUE,
    iBarShift: (_, period) => period === 5 ? state.signalShift : state.periodShift,
    PeriodSeconds: () => 300, ArraySize: value => value.length,
    SignalBarEndTime: (barOpen, shift, count) => state.endTime,
    MathIsValidNumber: Number.isFinite,
    StringFormat: (_, high, low) => `H=${high} | L=${low}`,
    CopyRates: (_, period, start, endOrCount, result) => {
      if (period !== 5) {
        const bar = start === state.periodShift ? state.current : state.previous;
        if (!bar) return 0;
        result.push(bar);
        return 1;
      }
      state.lastRange = [start, endOrCount];
      result.push(...state.bars);
      return state.bars.length;
    },
    Bars: () => state.expectedCount,
  };
  vm.createContext(context);
  vm.runInContext(algorithm + "\n" + load, context);

  assert.equal(context.SweepAtSignal(1440, 1000), "H=0 | L=1");
  assert.deepEqual(state.lastRange, [1000, 1299], "never request bars after the signal close");
  state.bars[0] = { time: 1000, high: 111, low: 95, close: 109 };
  assert.equal(context.SweepAtSignal(1440, 1000), "H=1 | L=0");
  state.bars[0] = { time: 1000, high: 111, low: 89, close: 100 };
  assert.equal(context.SweepAtSignal(1440, 1000), "H=1 | L=1");
  state.bars[0] = { time: 1000, high: 110, low: 90, close: 100 };
  assert.equal(context.SweepAtSignal(1440, 1000), "H=0 | L=0", "touch is not a sweep");
  state.endTime = 1420;
  state.bars = [
    { time: 1000, high: 105, low: 95, close: 100 },
    { time: 1300, high: 111, low: 95, close: 109 },
  ];
  state.expectedCount = 2;
  assert.equal(context.SweepAtSignal(1440, 1000), "H=0 | L=0",
    "ignore an M5 candle that is still open at an M1-M4 signal close");
  state.bars[0] = { time: 1000, high: 111, low: 95, close: 109 };
  assert.equal(context.SweepAtSignal(1440, 1000), "H=1 | L=0",
    "include completed M5 candles before an unaligned signal close");
  state.endTime = 1300;
  state.bars = [{ time: 1000, high: 105, low: 85, close: 95 }];
  state.expectedCount = 1;
  state.bars[0] = { time: 1000, high: 111, low: 95, close: 110 };
  assert.equal(context.SweepAtSignal(1440, 1000), "H=0 | L=0", "strict reclaim required");
  state.bars[0] = { time: 1000, high: 111, low: 95, close: Number.MAX_VALUE };
  assert.equal(context.SweepAtSignal(1440, 1000), "n/d", "invalid price is not a sweep");
  assert.equal(context.SweepFromBars([
    { time: 1000, high: 111, low: 95, close: 109 },
    { time: 1300, high: 105, low: 89, close: 95 },
  ], 1000, 1600, 110, 90), "H=1 | L=1", "sweeps accumulate within the period");
  state.signalShift = 0;
  assert.equal(context.SweepAtSignal(1440, 1000), "n/d", "unclosed signal");
  state.signalShift = 1;
  state.firstDate = 1001;
  assert.equal(context.SweepAtSignal(1440, 1000), "n/d", "missing earlier history");
  state.firstDate = 1000;
  state.expectedCount = 2;
  assert.equal(context.SweepAtSignal(1440, 1000), "n/d", "partial history");
  state.expectedCount = 1;
  state.bars[0].time = 1300;
  assert.equal(context.SweepAtSignal(1440, 1000), "n/d", "future or missing final bar");
  state.bars[0].time = 1000;
  state.previous = null;
  assert.equal(context.SweepAtSignal(1440, 1000), "n/d", "missing reference period");

  const cacheCode = extract(source, "SweepTableText")
    .replace("string SweepTableText(const int field)", "function SweepTableText(field)")
    .replace(/\b(?:int|string|ENUM_TIMEFRAMES)\s+/g, "let ");
  const cache = {
    LatestSignalTime: 1000, SweepCacheSignalTime: 0, SweepCache: ["", "", ""],
    PERIOD_D1: 1440, PERIOD_W1: 10080, PERIOD_MN1: 43200,
    calls: [], result: "H=0 | L=1",
    SweepAtSignal: (period, time) => { cache.calls.push([period, time]); return cache.result; },
  };
  vm.createContext(cache);
  vm.runInContext(cacheCode, cache);
  assert.equal(cache.SweepTableText(13), "H=0 | L=1");
  assert.equal(cache.SweepTableText(13), "H=0 | L=1");
  assert.deepEqual(cache.calls, [[1440, 1000]], "successful result is cached");
  cache.result = "n/d";
  assert.equal(cache.SweepTableText(14), "n/d");
  assert.equal(cache.SweepTableText(14), "n/d");
  assert.deepEqual(cache.calls.slice(1), [[10080, 1000], [10080, 1000]], "missing data is retried");
  cache.result = "H=1 | L=0";
  cache.LatestSignalTime = 1300;
  assert.equal(cache.SweepTableText(13), "H=1 | L=0");
  assert.deepEqual(cache.calls.at(-1), [1440, 1300], "new signal invalidates the cache");
  assert.equal(cache.SweepTableText(15), "H=1 | L=0");
  assert.deepEqual(cache.calls.at(-1), [43200, 1300]);

  const lineName = extract(source, "SweepLineName")
    .replace("string SweepLineName(const int index, const bool high)", "function SweepLineName(index, high)");
  const deleteLines = extract(source, "DeleteSweepLines", "void")
    .replace("void DeleteSweepLines()", "function DeleteSweepLines()")
    .replace(/\bint\s+/g, "let ");
  const setLine = extract(source, "SetSweepLine", "void")
    .replace(/void SetSweepLine\(const string name, const double price, const bool swept, const string label,\s*const bool broken\)/,
      "function SetSweepLine(name, price, swept, label, broken)")
    .replace(/\bbool\s+/g, "let ");
  const updateLines = extract(source, "UpdateSweepLines", "void")
    .replace("void UpdateSweepLines()", "function UpdateSweepLines()")
    .replace('ENUM_TIMEFRAMES periods[3] = {PERIOD_D1, PERIOD_W1, PERIOD_MN1};',
      'let periods = [PERIOD_D1, PERIOD_W1, PERIOD_MN1];')
    .replace('string labels[3] = {"Jour", "Semaine", "Mois"};',
      'let labels = ["Jour", "Semaine", "Mois"];')
    .replace("MqlRates previous[1];", "let previous = [];")
    .replace(/\b(?:int|string)\s+/g, "let ");
  const objects = new Map();
  const lineContext = {
    LatestSignalTime: 1000, _Symbol: "TEST", PERIOD_D1: 1440, PERIOD_W1: 10080, PERIOD_MN1: 43200,
    OBJ_HLINE: "line", OBJPROP_PRICE: "price", OBJPROP_COLOR: "color", OBJPROP_STYLE: "style",
    OBJPROP_WIDTH: "width", OBJPROP_SELECTABLE: "selectable", OBJPROP_HIDDEN: "hidden",
    OBJPROP_TOOLTIP: "tooltip", clrBlue: "blue", clrRed: "red", STYLE_DOT: "dot",
    EMPTY_VALUE: Number.MAX_VALUE, IntegerToString: String, MathIsValidNumber: Number.isFinite,
    state: ["H=0 | L=1", "H=1 | L=0", "n/d"],
    AutoLiquidityPeriodTime: 1000, AutoLiquidityPeriodStates: [2, 1, 1, 0, 0, 0],
    missingPeriod: 0, dayHigh: 110,
    SweepTableText: field => lineContext.state[field - 13],
    iBarShift: () => 0,
    CopyRates: (_, period, shift, count, output) => {
      assert.equal(shift, 1, "line uses the period preceding the signal");
      if (period === lineContext.missingPeriod) return 0;
      output.push({ high: period === 1440 ? lineContext.dayHigh : 120, low: period === 1440 ? 90 : 80 });
      return 1;
    },
    StringFind: (text, match) => text.indexOf(match),
    ObjectFind: (_, name) => objects.has(name) ? 0 : -1,
    ObjectCreate: (_, name, type, subwindow, time, price) => {
      objects.set(name, { type, price });
      return true;
    },
    ObjectSetDouble: (_, name, property, value) => { objects.get(name)[property] = value; return true; },
    ObjectSetInteger: (_, name, property, value) => { objects.get(name)[property] = value; return true; },
    ObjectSetString: (_, name, property, value) => { objects.get(name)[property] = value; return true; },
    ObjectDelete: (_, name) => objects.delete(name), GetLastError: () => 0, Print: () => {},
  };
  vm.createContext(lineContext);
  vm.runInContext([lineName, deleteLines, setLine, updateLines].join("\n"), lineContext);
  lineContext.UpdateSweepLines();
  const dayHigh = objects.get(lineContext.SweepLineName(0, true));
  const dayLow = objects.get(lineContext.SweepLineName(0, false));
  assert.equal(dayHigh.price, 110);
  assert.equal(dayHigh.color, "red");
  assert.equal(dayHigh.style, "dot");
  assert.equal(dayHigh.tooltip, "Jour H : non prise");
  assert.equal(dayLow.price, 90);
  assert.equal(dayLow.color, "blue");
  assert.equal(objects.get(lineContext.SweepLineName(1, true)).color, "blue");
  assert.equal(objects.get(lineContext.SweepLineName(1, false)).color, "blue");
  assert.equal(objects.has(lineContext.SweepLineName(2, true)), false, "unknown data must not be red");
  lineContext.dayHigh = 115;
  lineContext.state[0] = "H=1 | L=1";
  lineContext.LatestSignalTime = 1300;
  lineContext.UpdateSweepLines();
  assert.equal(objects.get(lineContext.SweepLineName(0, true)).price, 115);
  assert.equal(objects.get(lineContext.SweepLineName(0, true)).color, "blue");
  lineContext.missingPeriod = 10080;
  lineContext.UpdateSweepLines();
  assert.equal(objects.has(lineContext.SweepLineName(1, true)), false, "missing reference removes old lines");
  lineContext.missingPeriod = 0;
  lineContext.state[0] = "n/d";
  lineContext.UpdateSweepLines();
  assert.equal(objects.has(lineContext.SweepLineName(0, true)), false, "stale lines are removed");
  lineContext.LatestSignalTime = 0;
  lineContext.UpdateSweepLines();
  assert.equal(objects.size, 0, "lines disappear without a signal");

  assert.doesNotMatch(extract(source, "TableLabelCellText"), /SWEEP|FORCE DU SIGNAL/);
  assert.match(source, /index == 0 \? PERIOD_D1 : index == 1 \? PERIOD_W1 : PERIOD_MN1/);
  assert.match(extract(source, "OnCalculate", "int"), /if\(!InpInternalBufferOnly\)\s*\{\s*UpdateSweepLines\(\);/);
  assert.match(extract(source, "OnTimer", "void"), /UpdateSweepLines\(\)/);
  assert.match(extract(source, "OnDeinit", "void"), /if\(InpInternalBufferOnly\)[\s\S]*?return;[\s\S]*?DeleteSweepLines\(\)/);
  console.log(`${path}: sweep cases passed`);
}
