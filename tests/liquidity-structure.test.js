const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:bool|double|void|int) ${name}\\(`));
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
      .replace(/\b(?:bool|double|void|int)\s+(\w+)\(([^)]*)\)/,
        (_, name, args) => `function ${name}(${args.replace(/\bconst\s+/g, "")
          .replace(/\b(?:int|double|datetime|bool)\s*&?\s*/g, "").replace(/\[\]/g, "")})`)
      .replace("double prices[], tolerances[], intervening[], sorted[], minimum[];",
        "let prices = [], tolerances = [], intervening = [], sorted = [], minimum = [];")
      .replace("int roots[], childrenLeft[], childrenRight[];",
        "let roots = [], childrenLeft = [], childrenRight = [];")
      .replace("double maximum[];", "let maximum = [];")
      .replace(/\b(?:bool|double|int|long|string|datetime)\s+/g, "let ")
      .replace(/\((?:int|long)\)/g, "")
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
    EqualLiquidityVisualCheck: false, EqualLiquidityObjectReadError: false,
    EqualLiquiditySignalTime: 0, EqualLiquidityOldestTime: 0, EqualLiquidityEnd: 0,
    EqualLiquidityHistoryBars: 0, EqualLiquidityHigh: 0, EqualLiquidityLow: 0,
    EqualLiquidityClose: 0, EqualLiquidityRetryAt: 0, now: 0, ERR_OBJECT_NOT_FOUND: 4202,
    MathMin: Math.min, MathMax: Math.max, MathAbs: Math.abs, MathIsValidNumber: Number.isFinite,
    Print: (...args) => errors.push(args), PeriodSeconds: () => 300,
    SignalBarEndTime: (barOpen, shift, bars) => barOpen + 300 * bars,
    ReportDataIssue: (...args) => errors.push(args),
    PatternExtremes: (start, end, highs, lows) => { ctx.patternHigh = Math.max(...highs.slice(start, end + 1)); ctx.patternLow = Math.min(...lows.slice(start, end + 1)); },
    OBJ_TREND: 1, OBJ_ARROW: 2, OBJPROP_ARROWCODE: "arrowcode",
    OBJPROP_TYPE: "type", OBJPROP_TIME: "time", OBJPROP_PRICE: "price",
    OBJPROP_RAY_RIGHT: "ray", OBJPROP_COLOR: "color",
    OBJPROP_STYLE: "style", OBJPROP_SELECTABLE: "selectable", OBJPROP_HIDDEN: "hidden",
    OBJPROP_TOOLTIP: "tooltip", clrRed: "red", clrBlue: "blue", STYLE_DOT: "dot",
    clrLimeGreen: "green", clrTomato: "tomato", InpArrowOffsetPoints: 20,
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
    translate(swing), translate(extract(source, "UpdatePatternArrow")),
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
  const high = Array(count).fill(100), low = Array(count).fill(90), close = Array(count).fill(95);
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
          assert(Math.abs(Math.abs(result[0] - c[signal]) - Math.abs(expected - c[signal])) < 1e-10,
            `brute-force nearest level sample ${sample}`);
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
  assert.match(extract(source, "OnCalculate"), /UpdateEqualLiquidityLinesCached\(latestSignalIndex/);
  assert.match(extract(source, "OnCalculate"), /prev_calculated == 0\)\s*\{\s*EqualLiquidityCacheValid = false;/);
  assert.match(extract(source, "OnCalculate"), /!EqualLiquidityCacheValid \|\| EqualLiquidityVisualCheck/);
  assert.match(extract(source, "OnCalculate"), /UpdateSwingSweepMarkers\(rates_total/);
  assert.doesNotMatch(source, /LiquidityLabel|UpdateLiquidityStructure/);
  assert.match(extract(source, "OnDeinit"), /ObjectsDeleteAll\(0, "SilentWolfLiquidity/);
  console.log(`${path}: liquidity structure cases passed`);
}
