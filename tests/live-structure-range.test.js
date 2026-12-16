const fs = require("node:fs");
const vm = require("node:vm");
const test = require("node:test");
const assert = require("node:assert/strict");

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  test(`${path}: lateral range detection and lifecycle`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    const begin = source.indexOf("void SwCalculateSidewaysRange(");
    const end = source.indexOf("\nbool FindPatternSwingDirection(", begin);
    assert(begin >= 0 && end > begin);
    const code = source.slice(begin, end)
      .replace(/void SwCalculateSidewaysRange\([\s\S]*?\)\s*\{/,
        "function SwCalculateSidewaysRange(total, time, high, low, close, result) {")
      .replace(/void SwDrawCurrentStructureRange\([\s\S]*?\)\s*\{/,
        "function SwDrawCurrentStructureRange(ratesTotal, time, high, low) {")
      .replace(/\bSidewaysRange (\w+);/g, "let $1 = {};")
      .replace(/\b(result|completed) = (active|completed);/g, "Object.assign($1, $2);")
      .replace(/\(ENUM_TIMEFRAMES\)/g, "")
      .replace(/\bconst string /g, "let ")
      .replace(/\b(?:bool|int|double|datetime)\s+/g, "let ");
    const objects = new Map(), messages = [];
    const c = {
      StructuralRangeReady: true, LatestSidewaysRange: {}, _Point: 0.01,
      _Period: 2, clrSilver: 1, STYLE_DOT: 2,
      OBJ_RECTANGLE: 3, OBJPROP_COLOR: 4, OBJPROP_STYLE: 5, OBJPROP_WIDTH: 6,
      OBJPROP_FILL: 7, OBJPROP_BACK: 8, OBJPROP_SELECTABLE: 9,
      OBJPROP_HIDDEN: 10, OBJPROP_TOOLTIP: 11,
      MathMax: Math.max, MathMin: Math.min, MathAbs: Math.abs,
      SwStructurePriceValid: value => Number.isFinite(value),
      ZeroMemory: value => Object.assign(value,
        {start: 0, end: 0, top: 0, bottom: 0, wickHigh: 0, wickLow: 0,
          highTouches: 0, lowTouches: 0, wasHigh: false, wasLow: false, active: false}),
      PeriodSeconds: period => period * 60, GetLastError: () => 1,
      Print: (...args) => messages.push(args.join("")),
      ObjectFind: (_, name) => objects.has(name) ? 0 : -1,
      ObjectCreate: (_, name) => { objects.set(name, {}); return true; },
      ObjectDelete: (_, name) => objects.delete(name),
      ObjectMove: (_, name, index, time, price) => {
        objects.get(name)[index] = {time, price};
        return true;
      },
      ObjectSetInteger: (_, name, prop, value) => { objects.get(name)[prop] = value; return true; },
      ObjectSetString: (_, name, __, text) => { objects.get(name).tooltip = text; return true; },
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    const high = [110, 108, 108, 106], low = [104, 102, 90, 94];
    const bar = (side, close = 100) => side === "H" ? [110, 104, close]
      : side === "L" ? [96, 90, close] : [106, 94, close];
    function calculate(bars) {
      const reversed = [...bars].reverse();
      const times = [bars.length + 1, ...reversed.map((_, i) => bars.length - i)];
      const out = {};
      c.SwCalculateSidewaysRange(times.length, times,
        [100, ...reversed.map(b => b[0])],
        [100, ...reversed.map(b => b[1])],
        [100, ...reversed.map(b => b[2])], out);
      return {out, times};
    }
    const developing = ["H", "N", "L", "N", "H", "N", "N", "N"].map(x => bar(x, x === "H" ? 105 : x === "L" ? 95 : 100));
    const provisional = calculate(developing);
    assert.equal(provisional.out.start, 0, "two resistance tests and only one support test do not draw a range");
    const reverse = ["L", "N", "H", "N", "L", "N", "N", "N"]
      .map(x => bar(x, x === "H" ? 105 : x === "L" ? 95 : 100));
    assert.equal(calculate(reverse).out.start, 0, "one resistance and two support tests do not draw a range");
    c.LatestSidewaysRange = provisional.out;
    c.SwDrawCurrentStructureRange(9, provisional.times, high, low);
    assert.equal(objects.size, 0);
    const confirmedBars = [...developing, bar("L", 95)];
    const confirmed = calculate(confirmedBars);
    assert.equal(confirmed.out.highTouches, 2);
    assert.equal(confirmed.out.lowTouches, 2);
    assert.equal(confirmed.out.active, true);
    c.LatestSidewaysRange = confirmed.out;
    c.SwDrawCurrentStructureRange(10, confirmed.times, high, low);
    const rectangle = [...objects.values()][0];
    assert.equal(rectangle[0].price, 110);
    assert.equal(rectangle[1].price, 90);
    assert.equal(rectangle[c.OBJPROP_COLOR], c.clrSilver);
    assert.equal(rectangle[c.OBJPROP_FILL], true);
    assert.equal(rectangle.tooltip, "Range latéral actif");
    c.SwDrawCurrentStructureRange(10, confirmed.times, [114], [87]);
    assert.equal(rectangle[0].price, 114, "current candle high extends the rectangle");
    assert.equal(rectangle[1].price, 87, "current candle low extends the rectangle");
    const withWicks = calculate([...confirmedBars, [115, 88, 100]]);
    assert.equal(withWicks.out.top, 110, "breakout threshold remains fixed");
    assert.equal(withWicks.out.bottom, 90);
    assert.equal(withWicks.out.wickHigh, 115);
    assert.equal(withWicks.out.wickLow, 88);
    const broken = calculate([...confirmedBars, [115, 88, 100], [120, 109, 112]]);
    assert.equal(broken.out.active, false);
    assert.equal(broken.out.end, 11, "closed breakout ends the last confirmed range");
    assert.equal(broken.out.top, 110);
    assert.equal(broken.out.wickHigh, 115, "breakout candle is not part of the finished range");
    assert.equal(broken.out.wickLow, 88);
    c.LatestSidewaysRange = broken.out;
    c.SwDrawCurrentStructureRange(12, broken.times, [130], [70]);
    assert.equal(rectangle[0].price, 115, "completed range does not include subsequent candles");
    assert.equal(rectangle[1].price, 88);
    assert.equal(rectangle.tooltip, "Range latéral terminé");
    const laterIncomplete = calculate([...confirmedBars, [120, 109, 112],
      ...["H", "N", "L", "N", "H", "N", "N", "N"]
        .map(x => bar(x, x === "H" ? 105 : x === "L" ? 95 : 100))]);
    assert.equal(laterIncomplete.out.active, false, "an incomplete pattern does not replace a completed range");
    assert.equal(laterIncomplete.out.start, confirmed.out.start);
    const clustered = ["H", "N", "H", "N", "L", "N", "L", "N"]
      .map(x => bar(x, x === "H" ? 105 : x === "L" ? 95 : 100));
    const independent = calculate(clustered);
    assert.equal(independent.out.highTouches, 2, "resistance retests need not alternate with support");
    assert.equal(independent.out.lowTouches, 2);
    const adjacent = ["H", "H", "N", "L", "L", "N", "N", "N"]
      .map(x => bar(x, x === "H" ? 105 : x === "L" ? 95 : 100));
    assert.equal(calculate(adjacent).out.start, 0, "adjacent candles on one boundary count as one test");
    const both = ["H", "N", "L", "N", "H", "N", "N", "N"]
      .map(x => bar(x, x === "H" ? 105 : x === "L" ? 95 : 100));
    both.push([110, 90, 100]);
    assert.equal(calculate(both).out.start, 0, "a candle touching both bounds does not count as a test");
    const failed = calculate([...developing, [115, 109, 112]]);
    assert.equal(failed.out.start, 0, "an incomplete pattern is not displayed");
    const trend = calculate(Array.from({length: 40}, (_, i) => [102 + i, 100 + i, 101 + i]));
    assert.equal(trend.out.start, 0, "a directional trend is not a range");
    c.StructuralRangeReady = false;
    c.SwDrawCurrentStructureRange(10, confirmed.times, high, low);
    assert.equal(objects.size, 0);
    assert.deepEqual(messages, []);
    assert.match(source, /if\(!recalculateSignals\)[\s\S]*?SwDrawCurrentStructureRange/);
    assert.match(source, /if\(objectName == "SilentWolfCurrentStructureRangeForex"\s*\|\| objectName == "SilentWolfCurrentStructureRangeIndices"\)\s*continue;/);
    assert.match(source, /if\(sparam == "SilentWolfCurrentStructureRangeForex"\s*\|\| sparam == "SilentWolfCurrentStructureRangeIndices"\)\s*return;/);
  });
}
