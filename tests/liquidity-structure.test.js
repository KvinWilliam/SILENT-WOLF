const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:bool|double|void|int|string) ${name}\\(`));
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
  function translate(code) {
    return code
      .replace(/\b(?:bool|double|void|int|string)\s+(\w+)\(([^)]*)\)/,
        (_, name, args) => `function ${name}(${args.replace(/\bconst\s+/g, "")
          .replace(/\b(?:int|double|datetime|bool|string)\s*&?\s*/g, "").replace(/\[\]/g, "")})`)
      .replace(/\bAutoLiquidityLine\s+&(\w+)/g, "$1")
      .replace(/\bAutoLiquidityLine\s+(\w+);/g, "let $1 = {};")
      .replace("double prices[], tolerances[], intervening[], sorted[], minimum[];",
        "let prices = [], tolerances = [], intervening = [], sorted = [], minimum = [];")
      .replace("int roots[], childrenLeft[], childrenRight[];",
        "let roots = [], childrenLeft = [], childrenRight = [];")
      .replace("double maximum[];", "let maximum = [];")
      .replace(/\b(?:bool|double|int|long|ulong|string|datetime|color)\s+/g, "let ")
      .replace(/\((?:int|long|double)\)/g, "")
      .replaceAll("left + (right - left) / 2", "left + Math.floor((right - left) / 2)");
  }
  const equal = extract(source, "FindEqualLiquidity")
    .replace("double &level, bool &swept", "")
    .replace("const double &high[], const double &low[], const double &close[],\n                        )",
      "const double &high[], const double &low[], const double &close[])")
    .replace("level = EMPTY_VALUE;", "double level = EMPTY_VALUE;")
    .replace("swept = false;", "bool swept = false;")
    .replace("return true;", "return [level, swept];");
  const swing = extract(source, "FindSwingSweep")
    .replace("double &level", "")
    .replace("const double &high[], const double &low[], const double &close[],\n                    )",
      "const double &high[], const double &low[], const double &close[])")
    .replace("level = EMPTY_VALUE;", "double level = EMPTY_VALUE;")
    .replace("return level != EMPTY_VALUE;", "return level != EMPTY_VALUE ? level : false;");
  const objects = new Map(), errors = [];
  class LiquidityDoubleBits {
    constructor() { this.buffer = new DataView(new ArrayBuffer(8)); }
    get bits() { return this.buffer.getBigUint64(0); }
    set bits(value) { this.buffer.setBigUint64(0, BigInt(value)); }
    get value() { return this.buffer.getFloat64(0); }
    set value(value) { this.buffer.setFloat64(0, value); }
  }
  const ctx = {
    LiquidityDoubleBits,
    LiquidityPriceKey: value => {
      const bits = new LiquidityDoubleBits(); bits.value = value;
      const sign = 0x8000000000000000n;
      return bits.bits & sign ? BigInt.asUintN(64, ~bits.bits) : bits.bits ^ sign;
    },
    LiquidityPriceFromKey: key => {
      const bits = new LiquidityDoubleBits(), sign = 0x8000000000000000n;
      bits.bits = key & sign ? key ^ sign : BigInt.asUintN(64, ~key);
      return bits.value;
    },
    _Point: 0.01, _Digits: 2, EMPTY_VALUE: Number.MAX_VALUE, DBL_MAX: Number.MAX_VALUE, _Period: 5,
    EqualLiquiditySearchError: false, EqualLiquidityUpdateError: false,
    EqualLiquidityDrawn: [false, false], EqualLiquidityLevel: [0, 0],
    EqualLiquiditySwept: [false, false], EqualLiquidityCacheValid: false,
    SignalLiquidityCached: false, SignalLiquidityTime: 0, SignalLiquidityHistory: 0,
    SignalLiquidityHigh: 0, SignalLiquidityLow: 0, SignalLiquidityClose: 0,
    SignalLiquidityEntry: 0, SignalLiquidityDirection: 0,
    SignalLiquidityEqualDrawn: [false, false], SignalLiquidityEqualLevels: [0, 0],
    SignalLiquidityEqualHigh: false, SignalLiquidityEqualLow: false, LatestSignalTime: 100,
    EqualLiquidityVisualCheck: false, EqualLiquidityObjectReadError: false,
    EqualLiquiditySignalTime: 0, EqualLiquidityOldestTime: 0, EqualLiquidityEnd: 0,
    EqualLiquidityHistoryBars: 0, EqualLiquidityHigh: 0, EqualLiquidityLow: 0,
    EqualLiquidityClose: 0, EqualLiquidityRetryAt: 0, now: 0, ERR_OBJECT_NOT_FOUND: 4202,
    MathMin: Math.min, MathMax: Math.max, MathAbs: Math.abs, MathIsValidNumber: Number.isFinite,
    Print: (...args) => errors.push(args), PeriodSeconds: () => 300,
    SignalBarEndTime: (barOpen, shift, bars) => barOpen + 300 * bars,
    ReportDataIssue: (...args) => errors.push(args),
    PatternExtremes: (start, end, highs, lows) => { ctx.patternHigh = Math.max(...highs.slice(start, end + 1)); ctx.patternLow = Math.min(...lows.slice(start, end + 1)); },
    OBJ_TREND: 1, OBJ_ARROW: 2, OBJ_TEXT: 3, OBJPROP_ARROWCODE: "arrowcode",
    OBJPROP_TYPE: "type", OBJPROP_TIME: "time", OBJPROP_PRICE: "price",
    OBJPROP_RAY_RIGHT: "ray", OBJPROP_COLOR: "color",
    OBJPROP_STYLE: "style", OBJPROP_SELECTABLE: "selectable", OBJPROP_HIDDEN: "hidden",
    OBJPROP_TOOLTIP: "tooltip", OBJPROP_TEXT: "text", OBJPROP_FONTSIZE: "fontsize",
    OBJPROP_ANCHOR: "anchor", ANCHOR_LEFT_LOWER: 1, clrRed: "red", clrBlue: "blue", STYLE_DOT: "dot",
    clrLimeGreen: "green", clrTomato: "tomato", clrDarkGray: "gray", InpArrowOffsetPoints: 20,
    AutoLiquidityPrefix: "AutoLiquidity_",
    AutoTrackedTrends: [{ active: false }, { active: false }],
    AutoLiquidityTrendEventTime: 0, AutoLiquidityTrendEventStates: [0, 0],
    AutoLiquidityTrendEventFound: [false, false], AutoLiquidityTrendEventLevels: [0, 0],
    AutoLiquiditySignalTrendTime: 0, AutoLiquiditySignalTrendStates: [0, 0],
    AutoLiquiditySignalTrendFound: [false, false], AutoLiquiditySignalTrendLevels: [0, 0],
    AutoLiquidityPeriodTime: 0, AutoLiquidityPeriodLevels: Array(6).fill(0),
    AutoLiquidityPeriodStates: Array(6).fill(1), AutoLiquidityPeriodPending: false,
    RefreshAutoLiquidityPeriods: (signal, t) => { ctx.AutoLiquidityPeriodTime = t[signal]; return true; },
    UpdateSweepLines: () => {},
    LatestSignalDirection: 0, LatestSignalName: "", LatestEntry1Price: 0,
    AutoLiquidityNextEmaWarning: 0, SwEma: [0, 1, 2],
    emaDirections: ["BAISS", "BAISS", "BAISS"],
    SwEmaDirection: (handle, shift) => (ctx.emaByShift?.[shift] ?? ctx.emaDirections)[handle],
    ObjectsDeleteAll: (_, prefix) => { let count = 0; for (const key of objects.keys()) if (key.startsWith(prefix)) { objects.delete(key); count++; } return count; },
    ObjectCreate: (_, name, type, window, start, price, end, endPrice) => {
      objects.set(name, { type, start, end, price, endPrice }); return true;
    },
    ObjectSetInteger: (_, name, property, value) => { objects.get(name)[property] = value; return true; },
    ObjectSetString: (_, name, property, value) => { objects.get(name)[property] = value; return true; },
    ObjectFind: (_, name) => objects.has(name) ? 0 : -1,
    ObjectGetInteger: (_, name, property, index, assign) => {
      if (ctx.getFail) return false;
      const object = objects.get(name);
      assign(property === "time" ? (index ? object.end : object.start) : object[property]);
      return true;
    },
    ObjectGetDouble: (_, name, property, index, assign) => {
      if (ctx.getFail) return false;
      const object = objects.get(name);
      assign(index ? object.endPrice : object.price);
      return true;
    },
    ObjectGetString: (_, name, property, index, assign) => {
      if (ctx.getFail) return false;
      assign(objects.get(name)[property]); return true;
    },
    ObjectMove: (_, name, point, time, price) => { Object.assign(objects.get(name), { time, price }); return true; },
    ObjectDelete: (_, name) => objects.delete(name),
    GetLastError: () => 0, ResetLastError: () => {}, GetTickCount64: () => ctx.now,
    DoubleToString: (value, digits) => value.toFixed(digits),
    ArrayResize: (array, size) => { array.length = size; return size; },
    ArrayInitialize: (array, value) => array.fill(value),
    ArraySort: array => array.sort((a, b) => a - b),
  };
  const liquidityModule = fs.readFileSync("MQL5/Indicators/SilentWolfLiquidity.mqh", "utf8").replace(/\r\n/g, "\n");
  const autoUpdate = translate(extract(liquidityModule, "UpdateAutoLiquidity")
    .replace("int trendState[2] = {0, 0};", "int trendState = [0, 0];")
    .replace("bool trendFound[2] = {false, false};", "bool trendFound = [false, false];")
    .replace("double trendLevel[2] = {0.0, 0.0};", "double trendLevel = [0.0, 0.0];")
    .replace("AutoTrackedTrend nextTrends[2];", "let nextTrends = [{}, {}];"))
    .replace("(ENUM_TIMEFRAMES)", "")
    .replace("nextTrends[side] = AutoTrackedTrends[side];", "nextTrends[side] = {...AutoTrackedTrends[side]};")
    .replace("AutoTrackedTrends[side] = nextTrends[side];", "AutoTrackedTrends[side] = {...nextTrends[side]};")
    .replace("if(FindEqualLiquidity(1, limit, highSide, high, low, close, level, swept))",
      "let equal = FindEqualLiquidity(1, limit, highSide, high, low, close); if(equal && ([level, swept] = equal))");
  vm.createContext(ctx);
  vm.runInContext([
    translate(extract(source, "LiquidityPivot")), translate(extract(source, "LiquidityTolerance")),
    translate(extract(source, "LiquidityNextPrice"))
      .replace("LiquidityDoubleBits bits;", "let bits = new LiquidityDoubleBits();"),
    translate(extract(source, "LiquidityPriceBound"))
      .replace(/\bulong\b/g, "let ")
      .replace("Math.floor((right - left) / 2)", "((right - left) / 2n)")
      .replace("mid - 1;", "mid - 1n;")
      .replace("mid + 1;", "mid + 1n;"),
    ...["LiquidityLowerBound", "LiquidityInsertVersion", "LiquidityRangeMaximum",
      "LiquidityInsertMinimum", "LiquidityFindMinimum"].map(name => translate(extract(source, name))
        .replace("let node = ++used;", "let node = ++used.value;")),
    translate(equal).replace("let used = 0;", "let used = {value: 0};"),
    translate(swing),
    ...["AutoLiquidityEmaTrend", "AutoLiquidityStructure", "AutoLiquidityPrice", "AutoLiquidityState", "FindAutoLiquiditySwing", "FindAutoEqualAnchor",
      "FindAutoLiquidityTrend", "ResolveTrackedLiquidityTrend",
      "AutoLiquidityDataValid", "DrawAutoLiquidityLine", "AutoLiquidityReference"]
      .map(name => translate(extract(liquidityModule, name))),
    autoUpdate,
    translate(extract(source, "UpdateSignalLiquidity")),
    translate(extract(source, "UpdatePatternArrow")),
    translate(extract(source, "UpdateSwingSweepMarkers"))
      .replace("if(!FindSwingSweep(1, rates_total, findHigh, high, low, close, level))",
        "level = FindSwingSweep(1, rates_total, findHigh, high, low, close); if(level === false)"),
    translate(extract(source, "UpdateEqualLiquidityLines"))
      .replace("let level;", "let level;")
      .replace("if(!FindEqualLiquidity(signal, rates_total, findHigh, high, low, close, level, swept))",
        "let result = FindEqualLiquidity(signal, rates_total, findHigh, high, low, close); if(!result)")
      .replace("         continue;\n      }\n      let name", "         continue;\n      }\n      [level, swept] = result;\n      let name"),
    translate(extract(source, "EqualLiquidityObjectsIntact"))
      .replace(/\bulong\b/g, "let ")
      .replace(/\(long\)/g, "")
      .replace(/ObjectGet(Integer|Double|String)\(0, name, (OBJPROP_\w+), ([01]), (\w+)\)/g,
        "ObjectGet$1(0, name, $2, $3, value => $4 = value)"),
    translate(extract(source, "UpdateEqualLiquidityLinesCached"))
      .replace(/\bulong\b/g, "let "),
  ].join("\n"), ctx);

  const count = 80;
  const time = Array.from({ length: count }, (_, i) => 10000 - i * 60);
  ctx.AutoLiquidityTrendEventTime = time[1];
  const high = Array(count).fill(100), low = Array(count).fill(90), close = Array(count).fill(95);
  ctx.UpdateSignalLiquidity(-1, count, time, high, low, close);
  assert.equal(ctx.LatestSignalLiquidity, "--");
  ctx.UpdateSignalLiquidity(1, count, time, high, low, close);
  assert.equal(ctx.LatestSignalLiquidity, "n/d");
  ctx.EqualLiquidityCacheValid = true;
  ctx.EqualLiquidityDrawn = [true, false];
  ctx.EqualLiquiditySwept = [true, false];
  ctx.UpdateSignalLiquidity(1, count, time, high, low, close);
  assert.equal(ctx.LatestSignalLiquidity, "EQH");
  ctx.EqualLiquidityDrawn = [false, false];
  ctx.EqualLiquiditySwept = [false, false];
  ctx.UpdateSignalLiquidity(1, count, time, high, low, close);
  assert.equal(ctx.LatestSignalLiquidity, "Aucun sweep");
  ctx.EqualLiquidityCacheValid = false;
  {
    const savedSwing = ctx.FindAutoLiquiditySwing;
    ctx.FindAutoLiquiditySwing = (_signal, _total, side, _time, _h, _l, _c, line) => {
      line.first = side ? 112 : 87;
      line.state = 0;
      return true;
    };
    const h = Array(count).fill(101), l = Array(count).fill(99), c = Array(count).fill(100);
    ctx.EqualLiquidityCacheValid = true;
    ctx.EqualLiquidityDrawn = [true, true];
    ctx.EqualLiquidityLevel = [110, 90];
    ctx.EqualLiquiditySwept = [false, false];
    ctx.AutoLiquidityTrendEventTime = time[1];
    ctx.AutoLiquidityTrendEventStates = [0, 0];
    ctx.AutoLiquidityTrendEventFound = [true, true];
    ctx.AutoLiquidityTrendEventLevels = [105, 95];
    ctx.LatestSignalTime = time[1];
    ctx.LatestEntry1Price = 100;
    ctx.LatestSignalDirection = 1;
    ctx.SignalLiquidityCached = false;
    ctx.UpdateSignalLiquidity(1, count, time, h, l, c);
    assert.equal(ctx.LatestSignalLiquidity, "Aucun sweep");
    assert.equal(ctx.LatestLiquidityStop, "Trend L 95.00");
    assert.equal(ctx.LatestLiquidityTarget, "Trend H 105.00");
    ctx.LatestSignalDirection = -1;
    ctx.UpdateSignalLiquidity(1, count, time, h, l, c);
    assert.equal(ctx.LatestLiquidityStop, "Trend H 105.00");
    assert.equal(ctx.LatestLiquidityTarget, "Trend L 95.00",
      "changing direction invalidates the cached zone selection");
    ctx.AutoLiquidityTrendEventFound = [false, false];
    ctx.AutoLiquiditySignalTrendTime = 0;
    ctx.EqualLiquidityLevel = [109, 91];
    ctx.UpdateSignalLiquidity(1, count, time, h, l, c);
    assert.equal(ctx.LatestLiquidityStop, "EQH 109.00");
    assert.equal(ctx.LatestLiquidityTarget, "EQL 91.00",
      "equal level changes invalidate the cache and nearest zones win");
    ctx.AutoLiquidityPeriodLevels = [103, 97, 120, 80, 130, 70];
    ctx.AutoLiquidityPeriodStates = [0, 0, 0, 0, 0, 0];
    ctx.SignalLiquidityCached = false;
    ctx.UpdateSignalLiquidity(1, count, time, h, l, c);
    assert.equal(ctx.LatestLiquidityStop, "Jour H 103.00");
    assert.equal(ctx.LatestLiquidityTarget, "Jour L 97.00",
      "active period extremes compete with swings and equal levels");
    ctx.AutoLiquidityPeriodStates = Array(6).fill(1);
    h[1] = 110; c[1] = 108;
    ctx.UpdateSignalLiquidity(1, count, time, h, l, c);
    assert.equal(ctx.LatestLiquidityStop, "Intact SELLER 112.00",
      "a consumed level is not offered as an active SL reference");
    ctx.EqualLiquidityDrawn = [false, false];
    ctx.FindAutoLiquiditySwing = () => false;
    ctx.UpdateSignalLiquidity(1, count, time, h, l, c);
    assert.equal(ctx.LatestLiquidityStop, "n/d");
    assert.equal(ctx.LatestLiquidityTarget, "n/d");
    ctx.LatestLiquidityStop = "ancien SL";
    ctx.LatestLiquidityTarget = "ancien TP";
    h[2] = NaN;
    ctx.SignalLiquidityCached = false;
    ctx.UpdateSignalLiquidity(1, count, time, h, l, c);
    assert.equal(ctx.LatestLiquidityStop, "n/d", "invalid history clears stale stop references");
    assert.equal(ctx.LatestLiquidityTarget, "n/d", "invalid history clears stale target references");
    h[2] = 101;
    ctx.EqualLiquidityCacheValid = false;
    ctx.UpdateSignalLiquidity(1, count, time, h, l, c);
    assert.equal(ctx.LatestLiquidityStop, "n/d", "unavailable data clears the previous stop reference");
    assert.equal(ctx.LatestLiquidityTarget, "n/d", "unavailable data clears the previous target reference");
    ctx.UpdateSignalLiquidity(-1, count, time, h, l, c);
    assert.equal(ctx.LatestLiquidityStop, "--");
    assert.equal(ctx.LatestLiquidityTarget, "--");
    ctx.FindAutoLiquiditySwing = savedSwing;
    ctx.LatestSignalDirection = 0;
    ctx.LatestEntry1Price = 0;
    ctx.EqualLiquidityCacheValid = false;
    ctx.SignalLiquidityCached = false;
    ctx.AutoLiquidityTrendEventFound = [false, false];
  }

  {
    const moduleSource = fs.readFileSync("MQL5/Indicators/SilentWolfLiquidity.mqh", "utf8");
    const refresh = extract(moduleSource, "RefreshAutoLiquidityPeriods")
      .replace(/bool RefreshAutoLiquidityPeriods\([^)]*\)/, "function RefreshAutoLiquidityPeriods(signal, time)")
      .replace("double levels[6];", "let levels = [];")
      .replace("int states[6];", "let states = [];")
      .replace("ENUM_TIMEFRAMES periods[3] = {PERIOD_D1, PERIOD_W1, PERIOD_MN1};",
        "let periods = [PERIOD_D1, PERIOD_W1, PERIOD_MN1];")
      .replace("MqlRates current[1], previous[1], bars[];", "let current = [], previous = [], bars = [];")
      .replace("SeriesInfoInteger(_Symbol, PERIOD_M5, SERIES_SYNCHRONIZED, synchronized)",
        "(synchronized = state.synchronized, true)")
      .replace("SeriesInfoInteger(_Symbol, PERIOD_M5, SERIES_FIRSTDATE, firstDate)",
        "(firstDate = state.firstDate, true)")
      .replace(/\b(?:int|double|long|datetime|bool)\s+/g, "let ");
    const liquidityState = extract(moduleSource, "AutoLiquidityState")
      .replace(/int AutoLiquidityState\([^)]*\)/, "function AutoLiquidityState(highSide, level, high, low, close)")
      .replace(/\bbool\s+/g, "let ");
    const state = {
      _Symbol: "TEST", PERIOD_D1: 1, PERIOD_W1: 2, PERIOD_MN1: 3, PERIOD_M5: 5,
      SERIES_SYNCHRONIZED: 1, SERIES_FIRSTDATE: 2, EMPTY_VALUE: Number.MAX_VALUE,
      AutoLiquidityPeriodTime: 0, AutoLiquidityPeriodRetryAt: 0, AutoLiquidityPeriodPending: false,
      AutoLiquidityNextPeriodWarning: 0, AutoLiquidityPeriodLevels: Array(6).fill(0),
      AutoLiquidityPeriodStates: Array(6).fill(0), now: 0, synchronized: 1, firstDate: 1000,
      end: 1600, bars: [{ time: 1000, high: 105, low: 95, close: 100 },
        { time: 1300, high: 111, low: 94, close: 109 }],
      SignalBarEndTime: () => state.end, GetTickCount64: () => state.now, Print: () => {},
      iBarShift: () => 0, PeriodSeconds: () => 300, MathIsValidNumber: Number.isFinite,
      SeriesInfoInteger: () => true,
      Bars: () => state.bars.length,
      CopyRates: (_symbol, period, start, _end, out) => {
        if (period === 5) { out.push(...state.bars); return state.bars.length; }
        out.push(start === 0 ? { time: 1000 } : { time: 500, high: 110 + (period - 1) * 10,
          low: 90 - (period - 1) * 10 });
        return 1;
      },
    };
    state.state = state;
    vm.createContext(state);
    vm.runInContext(`${liquidityState}\n${refresh}`, state);
    assert.equal(state.RefreshAutoLiquidityPeriods(1, [1900, 1300]), true);
    assert.deepEqual(Array.from(state.AutoLiquidityPeriodLevels), [110, 90, 120, 80, 130, 70]);
    assert.deepEqual(Array.from(state.AutoLiquidityPeriodStates), [1, 0, 0, 0, 0, 0],
      "a reclaimed daily high is consumed, other levels remain active");
    state.end = 1750;
    state.bars.push({ time: 1600, high: 999, low: 95, close: 998 });
    assert.equal(state.RefreshAutoLiquidityPeriods(1, [2200, 1450]), true);
    assert.equal(state.AutoLiquidityPeriodStates[0], 1, "an M5 bar open at signal close is ignored");
    state.end = 1900;
    state.bars[2] = { time: 1600, high: 112, low: 95, close: 111 };
    assert.equal(state.RefreshAutoLiquidityPeriods(1, [2200, 1600]), true);
    assert.equal(state.AutoLiquidityPeriodStates[0], 2, "a closing breakout is red and no longer active");
    state.firstDate = 1001;
    assert.equal(state.RefreshAutoLiquidityPeriods(1, [2500, 1900]), false);
    assert.equal(state.AutoLiquidityPeriodTime, 1600, "missing history cannot publish partial levels");
    assert.equal(state.AutoLiquidityPeriodPending, true);
    state.firstDate = 1000;
    state.now = 5000;
    state.end = 2200;
    state.bars.push({ time: 1900, high: 105, low: 95, close: 100 });
    assert.equal(state.RefreshAutoLiquidityPeriods(1, [2500, 1900]), true);
    assert.equal(state.AutoLiquidityPeriodPending, false, "period data is retried after recovery");
  }
  {
    const h = Array(count).fill(80), l = Array(count).fill(65), c = Array(count).fill(70);
    h[30] = 120; h[20] = 110; l[40] = 60; l[25] = 55; h[1] = 92; c[1] = 85;
    const line = {};
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, true, time, h, l, c, line), true);
    assert.equal(line.older, 30);
    assert.equal(line.newer, 20);
    assert.equal(line.state, 1, "wick through the projected trend line and close inside is a sweep");
    ctx.EqualLiquidityCacheValid = true;
    ctx.EqualLiquidityDrawn = [false, false];
    ctx.EqualLiquiditySwept = [false, false];
    ctx.AutoLiquidityTrendEventStates = [1, 0];
    ctx.SignalLiquidityCached = false;
    ctx.UpdateSignalLiquidity(1, count, time, h, l, c);
    assert.equal(ctx.LatestSignalLiquidity, "Trend H", "table reports the sweep on the signal bar");
    h[0] = 1000;
    ctx.SignalLiquidityCached = false;
    ctx.UpdateSignalLiquidity(1, count, time, h, l, c);
    assert.equal(ctx.LatestSignalLiquidity, "Trend H", "the open bar cannot change signal liquidity");
    ctx.AutoLiquidityTrendEventStates = [0, 0];
    h[1] = 95; c[1] = 94;
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, true, time, h, l, c, line), true);
    assert.equal(line.state, 2, "a close beyond the trend line is a breakout, not a sweep");
    h[1] = 92; c[1] = 91;
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, true, time, h, l, c, line), true);
    assert.equal(line.state, 3, "a close exactly on the line is not a confirmed breakout");
    h[1] = 91; c[1] = 85;
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, true, time, h, l, c, line), true);
    assert.equal(line.state, 0, "a touch without crossing remains active");
    h[9] = h[10] = h[11] = 100;
    const replacement = ctx.FindAutoLiquidityTrend(1, count, true, time, h, l, c, line);
    assert.ok(!replacement || line.older !== 30 || line.newer !== 20,
      "an earlier crossing consumes the old trend line, though a new pivot can form another");
  }
  {
    const h = Array(count).fill(120), l = Array(count).fill(100), c = Array(count).fill(110);
    ctx.emaDirections = ["HAUSS", "HAUSS", "HAUSS"];
    h[40] = 130; h[25] = 140; l[30] = 60; l[20] = 70; l[1] = 88; c[1] = 95;
    const line = {};
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, false, time, h, l, c, line), true);
    assert.equal(line.state, 1, "rising support can be swept and reclaimed");
    l[1] = 85; c[1] = 87;
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, false, time, h, l, c, line), true);
    assert.equal(line.state, 2);
    ctx.emaDirections = ["BAISS", "BAISS", "BAISS"];
  }
  {
    const h = Array(count).fill(80), l = Array(count).fill(65), c = Array(count).fill(70);
    h[30] = 120; h[20] = 110; l[40] = 60; l[25] = 55;
    h[19] = 109.9;
    const line = {};
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, true, time, h, l, c, line), false,
      "a breach while confirming the newer pivot consumes a descending resistance");
    ctx.emaDirections = ["HAUSS", "HAUSS", "HAUSS"];
    h.fill(120); l.fill(100); c.fill(110);
    h[40] = 130; h[25] = 140; l[30] = 60; l[20] = 70; l[19] = 70.1;
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, false, time, h, l, c, line), false,
      "a breach while confirming the newer pivot consumes an ascending support");
    ctx.emaDirections = ["BAISS", "BAISS", "BAISS"];
  }
  {
    const h = Array(count).fill(100), l = Array(count).fill(90), c = Array(count).fill(95);
    h[30] = 110; h[20] = 110;
    const line = {};
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, true, time, h, l, c, line), false,
      "horizontal equal highs are not classified as an oblique trend");
    assert.equal(ctx.AutoLiquidityDataValid(1, count, time, h, l, c), true);
    const badTime = [...time]; badTime[10] = badTime[9];
    assert.equal(ctx.AutoLiquidityDataValid(1, count, badTime, h, l, c), false);
  }
  {
    const h = Array(count).fill(80), l = Array(count).fill(65), c = Array(count).fill(70);
    h[30] = 120; h[20] = 110; l[40] = 60; l[25] = 55;
    const find = () => ctx.FindAutoLiquidityTrend(1, count, true, time, h, l, c, {});
    assert.equal(find(), true, "falling highs and lows confirm bearish structure");
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, false, time, h, l, c, {}), false);
    l[25] = 65;
    assert.equal(find(), false, "falling highs alone do not confirm a bearish structure");
    l[25] = 55;
    for (const directions of [
      ["BAISS", "HAUSS", "BAISS"],
      ["BAISS", "PLATE", "BAISS"],
      ["BAISS", "n/d", "BAISS"],
      ["HAUSS", "HAUSS", "HAUSS"],
    ]) {
      ctx.emaDirections = directions;
      assert.equal(find(), false, "mixed, flat, unavailable or opposite EMA slopes reject the line");
    }
    ctx.emaDirections = ["BAISS", "BAISS", "BAISS"];
    h[0] = 1000; h[1] = 92; c[1] = 85;
    assert.equal(find(), true, "the current and signal candles cannot change prior pivots");
    h[20] = 80; h[3] = 110;
    assert.equal(find(), false, "a pivot confirmed only by the signal candle is too late");
  }
  {
    const h = Array(count).fill(120), l = Array(count).fill(100), c = Array(count).fill(110);
    h[40] = 130; h[25] = 140; l[30] = 60; l[20] = 70;
    ctx.emaDirections = ["HAUSS", "HAUSS", "HAUSS"];
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, false, time, h, l, c, {}), true);
    h[25] = 120;
    assert.equal(ctx.FindAutoLiquidityTrend(1, count, false, time, h, l, c, {}), false,
      "rising lows alone do not confirm a bullish structure");
    ctx.emaDirections = ["BAISS", "BAISS", "BAISS"];
  }
  {
    const h = Array(count).fill(100), l = Array(count).fill(90), c = Array(count).fill(95);
    h[20] = 110; h[1] = 111;
    const line = {};
    assert.equal(ctx.FindAutoLiquiditySwing(1, count, true, time, h, l, c, line), true);
    assert.equal(line.state, 1);
    assert.equal(ctx.DrawAutoLiquidityLine("H", "Swing haut", line, time), true);
    assert.equal(objects.get("AutoLiquidity_H").ray, false);
    assert.equal(objects.get("AutoLiquidity_H").tooltip, "Swing haut : balayée");
    assert.equal(objects.has("AutoLiquidity_H_label"), false);
    assert.equal(objects.get("AutoLiquidity_H").color, "blue");
    h[1] = 109;
    assert.equal(ctx.FindAutoLiquiditySwing(1, count, true, time, h, l, c, line), true);
    assert.equal(line.state, 0);
    assert.equal(ctx.DrawAutoLiquidityLine("H", "Swing haut", line, time), true);
    assert.equal(objects.get("AutoLiquidity_H").ray, true);
    assert.equal(objects.get("AutoLiquidity_H").tooltip, "Swing haut : active");
    assert.equal(objects.get("AutoLiquidity_H").color, "blue");
    line.state = 3;
    assert.equal(ctx.DrawAutoLiquidityLine("H", "Swing haut", line, time), true);
    assert.equal(objects.get("AutoLiquidity_H").color, "blue");
    line.state = 2;
    assert.equal(ctx.DrawAutoLiquidityLine("H", "Swing haut", line, time), true);
    assert.equal(objects.get("AutoLiquidity_H").color, "red");
    ctx.ObjectsDeleteAll(0, "AutoLiquidity_");
    const create = ctx.ObjectCreate;
    ctx.ObjectCreate = () => false;
    assert.equal(ctx.DrawAutoLiquidityLine("H", "Swing haut", line, time), false);
    assert.equal(objects.size, 0, "a failed line must not leave a misleading object");
    ctx.ObjectCreate = create;
    h[1] = 112; h[2] = 111;
    assert.equal(ctx.FindAutoLiquiditySwing(1, count, true, time, h, l, c, line), false,
      "a prior breach consumes the previous swing");
    ctx.ObjectsDeleteAll(0, "AutoLiquidity_");
  }
  {
    const n = 400;
    const t = Array.from({ length: n }, (_, i) => 100000 - i * 60);
    const h = Array.from({ length: n }, (_, i) => 100 + Math.sin(i * Math.PI / 4) + i * 0.001);
    const l = h.map(value => value - 5);
    const c = [...h];
    const pivot = ctx.LiquidityPivot;
    let pivotCalls = 0;
    ctx.LiquidityPivot = (...args) => { pivotCalls++; return pivot(...args); };
    ctx.FindAutoLiquidityTrend(1, n, true, t, h, l, c, {});
    assert.ok(pivotCalls <= 3900, "the search remains bounded by the 300-bar and pivot limits");
    ctx.LiquidityPivot = pivot;
  }
  high[50] = 110; high[40] = 110.3;
  low[49] = 80; low[39] = 79.8;
  high[10] = 111; low[10] = 79; close[10] = 95;
  assert.deepEqual(Array.from(ctx.FindEqualLiquidity(10, count, true, high, low, close)), [110.3, true]);
  assert.deepEqual(Array.from(ctx.FindEqualLiquidity(10, count, false, high, low, close)), [79.8, true]);
  ctx.UpdateEqualLiquidityLines(10, count, time, high, low, close);
  assert.equal(objects.size, 2);
  for (const obj of objects.values()) {
    assert.equal(obj.start, time[10]);
    assert.equal(obj.end, time[10] + 1500);
    assert.equal(obj.price, obj.endPrice);
    assert.equal(obj.style, "dot");
    assert.equal(obj.color, "blue");
    assert.equal(obj.ray, false);
  }
  high[9] = 150; low[9] = 40;
  assert.deepEqual(Array.from(ctx.FindEqualLiquidity(10, count, true, high, low, close)), [110.3, true],
    "future bars cannot change the level at a historical signal");
  high[12] = 111; close[12] = 105;
  assert.equal(ctx.FindEqualLiquidity(10, count, true, high, low, close), false,
    "a level crossed before the signal is no longer available");
  high[12] = 100; close[12] = 95;
  high[10] = 110.3; close[10] = 100;
  assert.deepEqual(Array.from(ctx.FindEqualLiquidity(10, count, true, high, low, close)), [110.3, false],
    "a touch is not a sweep");
  high[10] = 111; close[10] = 110.3;
  assert.deepEqual(Array.from(ctx.FindEqualLiquidity(10, count, true, high, low, close)), [110.3, false],
    "a close on the level is not a reclaim");
  ctx.UpdateEqualLiquidityLines(10, count, time, high, low, close);
  assert([...objects.values()].some(obj => obj.tooltip.includes("cassure sans réintégration")));
  ctx.UpdateEqualLiquidityLines(-1, count, time, high, low, close);
  assert.equal(objects.size, 0, "lines disappear without a signal");
  high[11] = Number.MAX_VALUE;
  assert.equal(ctx.FindEqualLiquidity(10, count, true, high, low, close), false);
  assert(errors.length > 0, "invalid history is reported");
  high[11] = 100;

  {
    const n = 700, h = Array(n).fill(100), l = Array(n).fill(90), c = Array(n).fill(95);
    h[450] = 110; h[100] = 110.3;
    l[460] = 80; l[110] = 79.8;
    h[10] = 111; l[10] = 79;
    assert.deepEqual(Array.from(ctx.FindEqualLiquidity(10, n, true, h, l, c)), [110.3, true],
      "equal pivots can be separated by more than 100 bars and older than 300 bars");
    assert.deepEqual(Array.from(ctx.FindEqualLiquidity(10, n, false, h, l, c)), [79.8, true]);
    h[80] = 120;
    assert.equal(ctx.FindEqualLiquidity(10, n, true, h, l, c), false,
      "a pre-signal break consumes a distant pair");
  }
  {
    const n = 800, h = Array(n).fill(100), l = Array(n).fill(99.9), c = Array(n).fill(99.95);
    h[20] = h[700] = 110; l[20] = l[700] = 109.9; c[20] = c[700] = 109.95;
    for (let k = 0; k < 40; k++) {
      const p = 36 + k * 16;
      h[p] = 101 + k / 10; l[p] = h[p] - 0.1; c[p] = h[p] - 0.05;
    }
    h[10] = 110.1; l[10] = 109.8; c[10] = 109.9;
    assert.deepEqual(Array.from(ctx.FindEqualLiquidity(10, n, true, h, l, c)), [110, true],
      "the only equal high pair remains detectable across 40 intervening pivots");
    const mirroredHigh = l.map(value => -value);
    const mirroredLow = h.map(value => -value);
    const mirroredClose = c.map(value => -value);
    assert.deepEqual(Array.from(ctx.FindEqualLiquidity(10, n, false, mirroredHigh, mirroredLow, mirroredClose)),
      [-110, true], "the same holds for equal lows");
  }
  {
    const n = 80, h = Array(n).fill(99.9), l = Array(n).fill(99.899), c = Array(n).fill(99.8995);
    h[40] = 100.01; h[50] = 100;
    assert.equal(ctx.FindEqualLiquidity(10, n, true, h, l, c), false,
      "floating-point tolerance comparisons agree with direct subtraction");
    h[40] = 100.0099;
    assert.deepEqual(Array.from(ctx.FindEqualLiquidity(10, n, true, h, l, c)), [100.0099, false]);
    for (const price of [-100, -1, 0, 0.1, 100, 1e10])
      for (const tolerance of [0.01, 1, 100])
        for (const upper of [false, true]) {
          const bound = ctx.LiquidityPriceBound(price, tolerance, upper);
          assert(Math.abs(bound - price) <= tolerance);
          assert(Math.abs(ctx.LiquidityNextPrice(bound, upper) - price) > tolerance);
        }
  }
  {
    let seed = 1234567;
    const random = () => ((seed = (seed * 1664525 + 1013904223) >>> 0) / 2 ** 32);
    for (let sample = 0; sample < 150; sample++) {
      const n = 100 + Math.floor(random() * 50), signal = 3;
      const h = [], l = [], c = [];
      for (let i = 0; i < n; i++) {
        l[i] = 90 + Math.floor(random() * 80) / 10;
        h[i] = l[i] + 1 + Math.floor(random() * 30) / 10;
        c[i] = (h[i] + l[i]) / 2;
      }
      for (const findHigh of [true, false]) {
        let expected = null;
        for (let newer = signal + 3; newer <= n - 15; newer++) {
          if (!ctx.LiquidityPivot(newer, findHigh, h, l)) continue;
          for (let older = newer + 1; older <= n - 15; older++) {
            if (!ctx.LiquidityPivot(older, findHigh, h, l)) continue;
            const a = findHigh ? h[newer] : l[newer], b = findHigh ? h[older] : l[older];
            if (Math.abs(a - b) > Math.min(ctx.LiquidityTolerance(newer, h, l),
              ctx.LiquidityTolerance(older, h, l))) continue;
            const candidate = findHigh ? Math.max(a, b) : Math.min(a, b);
            let consumed = false;
            for (let bar = newer - 3; bar > signal; bar--)
              if (findHigh ? h[bar] > candidate : l[bar] < candidate) consumed = true;
            if (!consumed && (expected === null || Math.abs(candidate - c[signal]) < Math.abs(expected - c[signal])))
              expected = candidate;
          }
        }
        const result = ctx.FindEqualLiquidity(signal, n, findHigh, h, l, c);
        assert.equal(result === false, expected === null, `brute-force availability sample ${sample}`);
        if (result !== false)
        {
          assert(Math.abs(Math.abs(result[0] - c[signal]) - Math.abs(expected - c[signal])) < 1e-10,
            `brute-force nearest level sample ${sample}`);
          assert(ctx.FindAutoEqualAnchor(signal, n, findHigh, result[0], h, l) >= 0,
            `selected equal level has real pivot anchors, sample ${sample}`);
        }
      }
    }
  }
  {
    const n = 80, h = Array(n).fill(100), l = Array(n).fill(90), c = Array(n).fill(95);
    h[40] = h[50] = 110;
    const resize = ctx.ArrayResize;
    ctx.ArrayResize = () => -1;
    assert.equal(ctx.FindEqualLiquidity(10, n, true, h, l, c), false,
      "allocation failure cannot produce a partial level");
    assert(errors.some(args => args.join(" ").includes("mémoire insuffisante")));
    ctx.ArrayResize = resize;
  }
  {
    const n = 2400, h = Array(n).fill(100), l = Array(n).fill(99), c = Array(n).fill(99.5);
    for (let i = 20; i < n - 20; i += 4) h[i] = 110 + (i % 80) / 100;
    let queries = 0;
    const maximum = ctx.LiquidityRangeMaximum, minimum = ctx.LiquidityFindMinimum;
    ctx.LiquidityRangeMaximum = (...args) => { queries++; return maximum(...args); };
    ctx.LiquidityFindMinimum = (...args) => { queries++; return minimum(...args); };
    ctx.FindEqualLiquidity(10, n, true, h, l, c);
    assert(queries < 100000, "indexed queries do not enumerate all pivot pairs");
    ctx.LiquidityRangeMaximum = maximum;
    ctx.LiquidityFindMinimum = minimum;
  }
  {
    const n = 80, t = Array.from({ length: n }, (_, i) => 10000 - i * 60);
    const h = Array(n).fill(100), l = Array(n).fill(90), c = Array(n).fill(95);
    h[40] = 110; h[50] = 110.3; l[39] = 80; l[49] = 79.8;
    h[10] = 111; l[10] = 79;
    let searches = 0;
    const find = ctx.FindEqualLiquidity;
    ctx.FindEqualLiquidity = (...args) => { searches++; return find(...args); };
    const update = (index = 10) => ctx.UpdateEqualLiquidityLinesCached(index, t.length, t, h, l, c);
    ctx.EqualLiquidityCacheValid = false;
    ctx.EqualLiquidityRetryAt = 0;
    update();
    assert.equal(searches, 2);
    assert.equal(ctx.EqualLiquidityCacheValid, true);
    update();
    assert.equal(searches, 2, "unchanged signal and history reuse both sides");
    t.unshift(10100); h.unshift(100); l.unshift(90); c.unshift(95);
    update(11);
    assert.equal(searches, 2, "ordinary bar shift does not invalidate historical signal");
    objects.clear();
    update(11);
    assert.equal(searches, 4, "deleted lines are restored");
    [...objects.values()][0].color = "wrong";
    update(11);
    assert.equal(searches, 6, "external property changes are restored");
    t[t.length - 1] -= 60;
    update(11);
    assert.equal(searches, 8, "changed oldest history invalidates cache");
    ctx.EqualLiquidityCacheValid = false;
    ctx.EqualLiquidityRetryAt = 0;
    update(11);
    assert.equal(searches, 10, "history reset forces recalculation");
    h[11] += 1;
    update(11);
    assert.equal(searches, 12, "corrected signal price invalidates cache");
    const resize = ctx.ArrayResize;
    ctx.EqualLiquidityCacheValid = false;
    ctx.ArrayResize = () => -1;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, false, "allocation errors are not cached as no level");
    const failedSearches = searches;
    ctx.ArrayResize = resize;
    update(11);
    assert.equal(searches, failedSearches, "retries are throttled");
    ctx.now += 5000;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, true, "allocation failure is retried");
    h[12] = Number.MAX_VALUE;
    ctx.EqualLiquidityCacheValid = false;
    ctx.EqualLiquidityRetryAt = 0;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, false, "invalid OHLC is not cached as absence");
    h[12] = 100;
    ctx.now += 5000;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, true);
    const create = ctx.ObjectCreate;
    ctx.ObjectCreate = () => false;
    ctx.EqualLiquidityCacheValid = false;
    ctx.EqualLiquidityRetryAt = 0;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, false, "drawing failures remain retryable");
    ctx.ObjectCreate = create;
    ctx.now += 5000;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, true);
    ctx.getFail = true;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, false, "property read failure remains retryable");
    ctx.getFail = false;
    ctx.now += 5000;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, true);
    const set = ctx.ObjectSetInteger;
    ctx.ObjectSetInteger = () => false;
    ctx.EqualLiquidityCacheValid = false;
    ctx.EqualLiquidityRetryAt = 0;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, false, "property write failure is retried");
    ctx.ObjectSetInteger = set;
    ctx.now += 5000;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, true);
    const removeAll = ctx.ObjectsDeleteAll;
    ctx.ObjectsDeleteAll = () => -1;
    ctx.EqualLiquidityCacheValid = false;
    ctx.EqualLiquidityRetryAt = 0;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, false, "deletion failure is retried");
    ctx.ObjectsDeleteAll = removeAll;
    ctx.now += 5000;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, true);
    const sort = ctx.ArraySort;
    ctx.ArraySort = () => false;
    ctx.EqualLiquidityCacheValid = false;
    ctx.EqualLiquidityRetryAt = 0;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, false, "sort failure is not cached as no level");
    ctx.ArraySort = sort;
    ctx.now += 5000;
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, true);
    update(-1);
    assert.equal(objects.size, 0, "signal removal removes the lines");
    const before = searches;
    update(-1);
    assert.equal(searches, before, "absence of signal is cached");
    h.fill(100); l.fill(90); c.fill(95);
    update(11);
    assert.equal(ctx.EqualLiquidityCacheValid, true, "valid history with no levels is cacheable");
    const absentSearches = searches;
    update(11);
    assert.equal(searches, absentSearches, "absence of both levels is reused");
    update(-1);
    ctx.FindEqualLiquidity = find;
  }
  {
    const n = 80, h = Array(n).fill(100), l = Array(n).fill(90), c = Array(n).fill(95);
    h[30] = 110; l[40] = 80; h[1] = 111; l[1] = 79;
    assert.equal(ctx.FindSwingSweep(1, n, true, h, l, c), 110);
    assert.equal(ctx.FindSwingSweep(1, n, false, h, l, c), 80);
    ctx.EqualLiquidityCacheValid = true;
    ctx.EqualLiquidityDrawn = [true, true];
    ctx.EqualLiquiditySwept = [true, false];
    ctx.UpdateSignalLiquidity(1, n, time, h, l, c);
    assert.equal(ctx.LatestSignalLiquidity, "Swing H / Swing L / EQH");
    h[2] = NaN;
    ctx.SignalLiquidityCached = false;
    ctx.UpdateSignalLiquidity(1, n, time, h, l, c);
    assert.equal(ctx.LatestSignalLiquidity, "n/d");
    h[2] = 100;
    ctx.UpdateSwingSweepMarkers(n, time, h, l, c);
    assert.equal(objects.size, 2, "independent sweeps appear without a signal or pattern");
    assert([...objects.values()].every(o => o.time === undefined && o.start === time[1]));
    assert([...objects.values()].every(o => o.tooltip.includes("Sweep swing")));
    assert([...objects.values()].every(o => o.arrowcode === 159),
      "sweeps use dots, not trading signal arrows");
    h[2] = 111; l[2] = 79;
    assert.equal(ctx.FindSwingSweep(1, n, true, h, l, c), false, "earlier break consumes a swing high");
    assert.equal(ctx.FindSwingSweep(1, n, false, h, l, c), false, "earlier break consumes a swing low");
    ctx.UpdateSwingSweepMarkers(n, time, h, l, c);
    assert.equal(objects.size, 0);
    h[2] = 100; l[2] = 90; h[1] = 110; l[1] = 80;
    assert.equal(ctx.FindSwingSweep(1, n, true, h, l, c), false, "touch is not a sweep");
    h[1] = 111; c[1] = 110;
    assert.equal(ctx.FindSwingSweep(1, n, true, h, l, c), false, "close on level is not a reclaim");
    c[1] = 95; h[0] = 1000;
    assert.equal(ctx.FindSwingSweep(1, n, true, h, l, c), 110, "open candle is ignored");
    h[3] = 111;
    assert.equal(ctx.FindSwingSweep(1, n, true, h, l, c), false,
      "a pattern candle that already crossed the level consumes it before the signal");
    h[3] = 100; h[1] = 111;
    h[20] = Number.MAX_VALUE;
    const previousErrors = errors.length;
    assert.equal(ctx.FindSwingSweep(1, n, true, h, l, c), false);
    assert(errors.length > previousErrors, "invalid history is logged");
    h[20] = 100;
    const create = ctx.ObjectCreate;
    ctx.ObjectCreate = () => false;
    ctx.UpdateSwingSweepMarkers(n, time, h, l, c);
    assert(errors.some(args => args.join(" ").includes("impossible de créer")),
      "object creation failure is logged");
    ctx.ObjectCreate = create;
    const setInteger = ctx.ObjectSetInteger;
    ctx.ObjectSetInteger = () => false;
    ctx.UpdateSwingSweepMarkers(n, time, h, l, c);
    assert(errors.some(args => args.join(" ").includes("impossible d'actualiser")),
      "object update failure is logged");
    assert.equal(objects.size, 0, "partially configured markers are removed");
    ctx.ObjectSetInteger = setInteger;
  }

  for (const name of ["InpSwingLookbackBars", "InpPinSwingLookbackBars", "InpPinSwingLookbackM5",
    "InpPinSwingLookbackM15", "InpPinSwingLookbackM30", "InpPinSwingLookbackH1"]) {
    assert.doesNotMatch(source, new RegExp(`\\b${name}\\b`), `${name} must not be configurable`);
  }
  high[16] = 100; low[16] = 75; low[17] = 80;

  ctx.UpdatePatternArrow(15, 2, 1, count, time, high, low);
  let arrow = [...objects.values()][0];
  assert.equal(arrow.time, time[16]);
  assert.equal(arrow.price, 74.8);
  assert.equal(arrow.arrowcode, 233);
  low[17] = 70;
  ctx.UpdatePatternArrow(15, 2, 1, count, time, high, low);
  arrow = [...objects.values()][0];
  assert.equal(arrow.time, time[17], "the fused pattern arrow follows its actual low");
  high[17] = 120;
  ctx.UpdatePatternArrow(15, 2, -1, count, time, high, low);
  assert.equal(arrow.time, time[17]);
  assert.equal(arrow.price, 120.2);
  assert.equal(arrow.arrowcode, 234);
  ctx.UpdatePatternArrow(-1, 0, 0, count, time, high, low);
  assert.equal(objects.size, 0, "the pattern arrow is removed when there is no signal");
  {
    const h = Array(count).fill(100), l = Array(count).fill(90), c = Array(count).fill(95);
    h[50] = 110; h[40] = 110.3; h[1] = 111; c[1] = 100;
    assert.equal(ctx.UpdateAutoLiquidity(count, time, h, l, c, false), true);
    assert.equal(objects.get("AutoLiquidity_EQH").tooltip, "EQH : balayée",
      "equal highs are displayed even without a trading signal");
    assert.equal(objects.get("AutoLiquidity_EQH").start, time[50],
      "the equal-high line starts at its older pivot, not the history boundary");
    h[2] = 111; h[1] = 100; c[1] = 95;
    assert.equal(ctx.UpdateAutoLiquidity(count, time, h, l, c, false), true);
    assert.equal(objects.has("AutoLiquidity_EQH"), false, "a previously swept level is no longer active");
    ctx.ObjectsDeleteAll(0, "AutoLiquidity_");
  }
  {
    ctx.AutoTrackedTrends = [{ active: false }, { active: false }];
    const h = Array(count).fill(80), l = Array(count).fill(65), c = Array(count).fill(70);
    h[30] = 120; h[20] = 110; h[3] = 92; l[40] = 60; l[25] = 55;
    const alerts = [];
    Object.assign(ctx, {
      _Symbol: "TEST", EnumToString: () => "M5",
      StringFormat: (...args) => args.join(" "), RaiseAlert: message => alerts.push(message),
    });
    assert.equal(ctx.UpdateAutoLiquidity(count, time, h, l, c, false), true);
    assert.equal(ctx.AutoTrackedTrends[0].olderTime, time[30]);
    assert.equal(ctx.AutoTrackedTrends[0].newerTime, time[20]);
    const nextTime = [time[0] + 60, ...time.slice(0, -1)];
    const nextHigh = [80, ...h.slice(0, -1)];
    const nextLow = [65, ...l.slice(0, -1)];
    const nextClose = [70, ...c.slice(0, -1)];
    nextHigh[1] = 91; nextClose[1] = 89;
    assert.equal(ctx.UpdateAutoLiquidity(count, nextTime, nextHigh, nextLow, nextClose, true), true);
    assert.equal(objects.get("AutoLiquidity_TrendH").tooltip, "Ligne de tendance H : balayée",
      "the previously displayed line is evaluated before newly confirmed pivots");
    assert.equal(ctx.AutoLiquidityTrendEventTime, nextTime[1]);
    assert.equal(ctx.AutoLiquidityTrendEventStates[0], 1);
    ctx.EqualLiquidityCacheValid = true;
    ctx.EqualLiquidityDrawn = [false, false];
    ctx.LatestSignalTime = nextTime[1];
    ctx.SignalLiquidityCached = false;
    ctx.UpdateSignalLiquidity(1, count, nextTime, nextHigh, nextLow, nextClose);
    assert(ctx.LatestSignalLiquidity.includes("Trend H"), "the signal table uses the tracked line");
    const laterTime = [nextTime[0] + 60, ...nextTime.slice(0, -1)];
    const laterHigh = [80, ...nextHigh.slice(0, -1)];
    const laterLow = [65, ...nextLow.slice(0, -1)];
    const laterClose = [70, ...nextClose.slice(0, -1)];
    ctx.AutoLiquidityTrendEventStates = [0, 0];
    ctx.UpdateSignalLiquidity(2, count, laterTime, laterHigh, laterLow, laterClose);
    assert(ctx.LatestSignalLiquidity.includes("Trend H"), "the last signal retains its observed sweep");
    assert.equal(alerts.length, 1);
    assert(alerts[0].includes("balayée"));
    assert.equal(ctx.AutoTrackedTrends[0].active, false);
    ctx.AutoTrackedTrends = [{ active: false }, { active: false }];
    ctx.AutoLiquidityTrendEventTime = time[1];
    ctx.AutoLiquidityTrendEventStates = [0, 0];
    ctx.AutoLiquiditySignalTrendTime = 0;
    ctx.ObjectsDeleteAll(0, "AutoLiquidity_");
  }
  {
    const h = Array(count).fill(100), l = Array(count).fill(80), c = Array(count).fill(90);
    ctx.AutoTrackedTrends = [{
      active: true, olderTime: time[30], newerTime: time[20], lastClosedTime: time[3],
      first: 110, second: 120,
    }, { active: false }];
    h[2] = 150; c[2] = 145;
    assert.equal(ctx.ResolveTrackedLiquidityTrend(0, count, time, h, l, c, {}), false,
      "an unobserved earlier crossing consumes the tracked line without a late alert");
    ctx.AutoTrackedTrends = [{ active: false }, { active: false }];
  }
  {
    const h = Array(count).fill(80), l = Array(count).fill(65), c = Array(count).fill(70);
    h[30] = 120; h[20] = 110; l[40] = 60; l[25] = 55;
    const alerts = [];
    Object.assign(ctx, {
      _Symbol: "TEST", EnumToString: () => "M5",
      StringFormat: (...args) => args.join(" "), RaiseAlert: message => alerts.push(message),
      AutoTrackedTrends: [{ active: false }, { active: false }],
    });
    assert.equal(ctx.UpdateAutoLiquidity(count, time, h, l, c, false), true);
    assert(objects.has("AutoLiquidity_TrendH"));
    l[25] = 65;
    assert.equal(ctx.UpdateAutoLiquidity(count, time, h, l, c, true), true);
    assert.equal(objects.has("AutoLiquidity_TrendH"), false, "contradictory structure removes the tracked line");
    assert.equal(alerts.length, 0);
    l[25] = 55;
    assert.equal(ctx.UpdateAutoLiquidity(count, time, h, l, c, false), true);
    assert(objects.has("AutoLiquidity_TrendH"));
    ctx.emaByShift = { 1: ["HAUSS", "HAUSS", "HAUSS"] };
    assert.equal(ctx.UpdateAutoLiquidity(count, time, h, l, c, true), true);
    assert.equal(objects.has("AutoLiquidity_TrendH"), false, "a reversal removes the tracked line");
    assert.equal(ctx.AutoTrackedTrends[0].active, false);
    assert.equal(alerts.length, 0, "a line opposing the displayed EMA cannot alert");
    delete ctx.emaByShift;
    assert.equal(ctx.UpdateAutoLiquidity(count, time, h, l, c, false), true);
    assert.equal(ctx.AutoTrackedTrends[0].active, true);
    ctx.emaDirections = ["n/d", "BAISS", "BAISS"];
    assert.equal(ctx.UpdateAutoLiquidity(count, time, h, l, c, true), false);
    assert.equal(objects.has("AutoLiquidity_TrendH"), false, "unavailable EMA must not leave a stale line");
    assert.equal(ctx.AutoTrackedTrends[0].active, true, "a transient failure preserves tracking for retry");
    assert(objects.has("AutoLiquidity_SwingH"), "EMA failures do not hide independent swing levels");
    assert.equal(alerts.length, 0);
    ctx.emaDirections = ["BAISS", "BAISS", "BAISS"];
    assert.equal(ctx.UpdateAutoLiquidity(count, time, h, l, c, false), true);
    assert(objects.has("AutoLiquidity_TrendH"), "the tracked line returns when EMA data recovers");
    ctx.AutoTrackedTrends[0].lastClosedTime = time[4];
    ctx.emaByShift = { 3: ["HAUSS", "HAUSS", "HAUSS"] };
    assert.equal(ctx.ResolveTrackedLiquidityTrend(0, count, time, h, l, c, {}), false,
      "a missed EMA reversal invalidates a tracked line");
    delete ctx.emaByShift;
    ctx.AutoTrackedTrends = [{ active: false }, { active: false }];
    ctx.EqualLiquidityCacheValid = true;
    ctx.SignalLiquidityCached = false;
    ctx.LatestSignalTime = time[2];
    h[2] = 93; c[2] = 85;
    ctx.emaByShift = { 2: ["HAUSS", "HAUSS", "HAUSS"] };
    ctx.UpdateSignalLiquidity(2, count, time, h, l, c);
    assert(!ctx.LatestSignalLiquidity.includes("Trend H"),
      "historical reconstruction uses the same signal-close EMA gate as live tracking");
    ctx.SignalLiquidityCached = false;
    ctx.emaByShift = { 1: ["HAUSS", "HAUSS", "HAUSS"] };
    ctx.UpdateSignalLiquidity(2, count, time, h, l, c);
    assert(ctx.LatestSignalLiquidity.includes("Trend H"), "later EMA changes cannot alter a historical signal");
    ctx.SignalLiquidityCached = false;
    ctx.emaByShift = { 3: ["n/d", "BAISS", "BAISS"] };
    ctx.UpdateSignalLiquidity(2, count, time, h, l, c);
    assert.equal(ctx.LatestSignalLiquidity, "n/d", "a historical signal with missing EMA is not a negative result");
    delete ctx.emaByShift;
    ctx.ObjectsDeleteAll(0, "AutoLiquidity_");
  }
  {
    const saved = {};
    for (const name of ["AutoLiquidityDataValid", "AutoLiquidityStructure", "FindAutoLiquiditySwing", "FindAutoEqualAnchor",
      "FindAutoLiquidityTrend", "ResolveTrackedLiquidityTrend",
      "FindEqualLiquidity", "DrawAutoLiquidityLine"])
      saved[name] = ctx[name];
    const alerts = [];
    Object.assign(ctx, {
      _Symbol: "TEST", EnumToString: () => "M5",
      StringFormat: (...args) => args.join(" "), RaiseAlert: message => alerts.push(message),
      AutoLiquidityDataValid: () => true,
      AutoLiquidityStructure: () => true,
      FindAutoEqualAnchor: () => 30,
      FindAutoLiquiditySwing: () => false,
      FindEqualLiquidity: () => false,
      ResolveTrackedLiquidityTrend: () => false,
      FindAutoLiquidityTrend: (_signal, _total, side, _time, _high, _low, _close, line) => {
        line.state = side ? 1 : 2;
        return true;
      },
      DrawAutoLiquidityLine: () => true,
      EqualLiquiditySearchError: false,
    });
    assert.equal(ctx.UpdateAutoLiquidity(count, time, high, low, close, false), true);
    assert.equal(alerts.length, 0, "loading historical data must not alert");
    ctx.DrawAutoLiquidityLine = () => false;
    assert.equal(ctx.UpdateAutoLiquidity(count, time, high, low, close, true), false);
    assert.equal(alerts.length, 0, "failed drawings must not trigger partial alerts");
    ctx.DrawAutoLiquidityLine = () => true;
    assert.equal(ctx.UpdateAutoLiquidity(count, time, high, low, close, true), true);
    assert.equal(alerts.length, 1, "only the trend side matching the EMA is reported");
    assert(alerts[0].includes("balayée"));
    const drawn = [];
    ctx.DrawAutoLiquidityLine = (suffix, _description, line) => { drawn.push([suffix, line.state]); return true; };
    ctx.FindEqualLiquidity = () => [97, true];
    assert.equal(ctx.UpdateAutoLiquidity(count, time, high, low, close, false), true);
    assert(drawn.some(([suffix]) => suffix === "EQH"));
    assert(drawn.some(([suffix]) => suffix === "EQL"));
    const intactDescriptions = [];
    ctx.FindAutoLiquiditySwing = (_signal, _total, _highSide, _time, _high, _low, _close, line) => {
      line.state = 0;
      return true;
    };
    ctx.DrawAutoLiquidityLine = (suffix, description) => {
      intactDescriptions.push([suffix, description]);
      return true;
    };
    assert.equal(ctx.UpdateAutoLiquidity(count, time, high, low, close, false), true);
    assert(intactDescriptions.some(([suffix, description]) =>
      suffix === "SwingH" && description === "Intact SELLER"));
    assert(intactDescriptions.some(([suffix, description]) =>
      suffix === "SwingL" && description === "Intact BUYER"));
    intactDescriptions.length = 0;
    ctx.FindAutoLiquiditySwing = (_signal, _total, _highSide, _time, _high, _low, _close, line) => {
      line.state = 1;
      return true;
    };
    assert.equal(ctx.UpdateAutoLiquidity(count, time, high, low, close, false), true);
    assert.equal(intactDescriptions.some(([suffix]) => suffix === "SwingH" || suffix === "SwingL"),
      false, "liquidity already swept at confirmation is not shown as intact");
    Object.assign(ctx, saved);
  }
  {
    const calc = extract(source, "OnCalculate");
    const start = calc.indexOf("   if(!InpInternalBufferOnly)\n   {\n      if(AutoLiquiditySeenBar");
    const end = calc.indexOf("   if(!SwSupportsSignals())", start);
    assert(start >= 0 && end > start);
    const state = {
      InpInternalBufferOnly: false, AutoLiquiditySeenBar: 0, AutoLiquidityLastBar: 0,
      AutoLiquidityRetryAt: 0, AutoLiquidityPendingNotification: false, now: 0,
      SignalLiquidityCached: false, autoLiquidityUpdated: false, LatestSignalTime: 0,
      rates_total: count, high, low, close, attempts: [], succeeds: true,
      GetTickCount64: () => state.now,
      UpdateAutoLiquidity: (_n, _time, _h, _l, _c, notify) => {
        state.attempts.push(notify);
        return state.succeeds;
      },
    };
    vm.createContext(state);
    vm.runInContext(`function updateLive(time) { ${calc.slice(start, end)} }`, state);
    state.updateLive([100]);
    state.updateLive([100]);
    assert.deepEqual(state.attempts, [false]);
    state.succeeds = false;
    state.updateLive([200]);
    state.updateLive([200]);
    assert.deepEqual(state.attempts, [false, true], "failure is retried only after the delay");
    state.now = 5000;
    state.succeeds = true;
    state.updateLive([200]);
    state.updateLive([200]);
    assert.deepEqual(state.attempts, [false, true, true], "successful retry consumes the alert");
  }
  {
    const handler = extract(source, "OnChartEvent");
    const start = handler.indexOf("   if(StringFind(sparam, AutoLiquidityPrefix)");
    const end = handler.indexOf("   if(!InpInternalBufferOnly", start);
    assert(start >= 0 && end > start);
    const state = {
      AutoLiquidityPrefix: "SilentWolfAutoLiquidityForex_",
      CHARTEVENT_OBJECT_CREATE: 1, CHARTEVENT_OBJECT_DELETE: 2,
      CHARTEVENT_OBJECT_CHANGE: 3, CHARTEVENT_OBJECT_DRAG: 4,
      StringFind: (text, prefix) => text.indexOf(prefix), forwarded: 0,
    };
    vm.createContext(state);
    vm.runInContext(`function dispatch(id, sparam) { ${handler.slice(start, end)} forwarded++; }`, state);
    for (const id of [1, 2, 3, 4]) state.dispatch(id, "SilentWolfAutoLiquidityForex_SwingH");
    assert.equal(state.forwarded, 0, "automatic line events must not be archived as user zones");
    state.dispatch(1, "SilentWolfUserZone");
    assert.equal(state.forwarded, 1, "events for other objects remain visible");
  }
  assert.match(extract(source, "OnCalculate"), /UpdateEqualLiquidityLinesCached\(latestSignalIndex/);
  assert.match(extract(source, "OnCalculate"), /prev_calculated == 0\)\s*\{\s*SignalLiquidityCached = false;\s*AutoLiquidityLastBar = 0;\s*AutoLiquidityTrendEventTime = 0;\s*EqualLiquidityCacheValid = false;/);
  assert.match(extract(source, "OnCalculate"), /!EqualLiquidityCacheValid \|\| EqualLiquidityVisualCheck/);
  assert.match(extract(source, "OnCalculate"), /UpdateSwingSweepMarkers\(rates_total/);
  assert.doesNotMatch(source, /LiquidityLabel|UpdateLiquidityStructure/);
  assert.match(extract(source, "OnDeinit"), /ObjectsDeleteAll\(0, "SilentWolfLiquidity/);
  console.log(`${path}: liquidity structure cases passed`);
}
