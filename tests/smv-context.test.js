const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const inlineModule = require("./inline-module");

const source = inlineModule("SilentWolfSMVContext");
function extract(name) {
  const start = source.search(new RegExp("\\b(?:bool|int) " + name + "\\("));
  assert(start >= 0, name + " missing");
  const open = source.indexOf("{", start);
  let depth = 1, end = open + 1;
  for (; depth && end < source.length; end++) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
  }
  assert.equal(depth, 0);
  return source.slice(start, end);
}
function translate(code) {
  return code.replace(/\b(?:bool|int)\s+(\w+)\(([^)]*)\)/,
    (_, name, args) => `function ${name}(${args.replace(/\bconst\s+/g, "")
      .replace(/\b(?:MqlRates|int)\s*&?\s*/g, "").replace(/\[\]/g, "")})`)
    .replace(/\b(?:int|double)\s+/g, "let ");
}
const ctx = {
  InpSMVPivotBars: 2, EMPTY_VALUE: Infinity,
  SMVNextRetryAt: 0, clock: 0, GetTickCount64: () => ctx.clock,
  SwMarketStructureBias: (h1, h2, l1, l2) =>
    [h1, h2, l1, l2].includes(Infinity) ? 2 :
      h1 > h2 && l1 > l2 ? 1 : h1 < h2 && l1 < l2 ? -1 : 0,
};
vm.createContext(ctx);
for (const name of ["SwSMVRatesPivotHigh", "SwSMVRatesPivotLow", "SwSMVCalculateRatesBias"])
  vm.runInContext(translate(extract(name)), ctx);
vm.runInContext(translate(extract("SwSMVRetryDue")), ctx);
assert.equal(ctx.SwSMVRetryDue(), false);
ctx.SMVNextRetryAt = 5000;
ctx.clock = 4999;
assert.equal(ctx.SwSMVRetryDue(), false);
ctx.clock = 5000;
assert.equal(ctx.SwSMVRetryDue(), true);
const rates = [1, 2, 8, 3, 1, 3, 7, 2, 0, 2, 6, 1, -1].map(n => ({ high: n, low: n }));
assert.equal(ctx.SwSMVRatesPivotHigh(rates, rates.length, 2), true);
assert.equal(ctx.SwSMVRatesPivotHigh(rates, rates.length, 1), false);
assert.equal(ctx.SwSMVRatesPivotLow(rates, rates.length, 4), true);
assert.equal(ctx.SwSMVCalculateRatesBias(rates, rates.length), 1);
assert.match(source, /CopyRates\(_Symbol, timeframe, 1, requested, SMVHTFRates\)/,
  "higher-timeframe bias excludes the forming candle");
assert.doesNotMatch(source, /SwSMVFindLatestZone|SwSMVFindIDM|SwSMVUpdateChartObjects/);

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const indicator = fs.readFileSync(path, "utf8");
  assert.match(indicator, /SwSMVUpdateContext\(rates_total, time, close\)/);
  assert.match(indicator, /if\(!recalculateSignals\)\s*\{\s*if\(!InpInternalBufferOnly && SwSMVRetryDue\(\)\)[\s\S]*?SwSMVUpdateContext\(rates_total, time, close\)[\s\S]*?UpdateSignalTable\(\)/,
    "a due informational retry runs without a new bar or full signal scan");
  assert.match(indicator, /InpSMVRetracementMaxPercent = 20/);
  assert.doesNotMatch(indicator, /InpSMVZoneBodyOnly|InpSMVDojiMaxBodyPercent/);
}
