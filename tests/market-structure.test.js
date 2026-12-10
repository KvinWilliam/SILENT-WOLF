const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const includePath = "MQL5/Indicators/SilentWolfMarketStructure.mqh";
const indicatorPaths = [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
];

function translate(source) {
  return source
    .replace(/#ifndef[^\n]*|#define[^\n]*|#endif/g, "")
    .replace(/enum ENUM_SW_MARKET_STRUCTURE_EVENT\s*\{[\s\S]*?\};/, "")
    .replace(/\bconst\s+(?=(?:string|bool|int|double|datetime)\b)/g, "")
    .replace(/\b(?:string|bool|int|double|void)\s+(\w+)\(([^)]*)\)/g,
      (_, name, args) => "function " + name + "(" +
        args.replace(/\bconst\s+/g, "")
          .replace(/\b(?:bool|int|double|string|datetime)\s*&?\s*/g, "")
          .replace(/\[\]/g, "") + ")")
    .replace(/\b(?:string|bool|int|double|datetime)\s+/g, "var ")
    .replace(/ArraySize\(([^()]*)\)/g, "$1.length")
    .replace(/MathIsValidNumber/g, "Number.isFinite");
}

const eventValues = {
  SW_STRUCTURE_EVENT_UNAVAILABLE: -1,
  SW_STRUCTURE_EVENT_NONE: 0,
  SW_STRUCTURE_EVENT_BOS_BULLISH: 1,
  SW_STRUCTURE_EVENT_BOS_BEARISH: 2,
  SW_STRUCTURE_EVENT_CHOCH_BULLISH: 3,
  SW_STRUCTURE_EVENT_CHOCH_BEARISH: 4,
  SW_STRUCTURE_EVENT_RANGE_HIGH: 5,
  SW_STRUCTURE_EVENT_RANGE_LOW: 6,
  SW_STRUCTURE_EVENT_AMBIGUOUS: 7,
};

const context = {
  ...eventValues,
  SW_STRUCTURE_BREAK_CLOSE: 0,
  SW_STRUCTURE_BREAK_WICK: 1,
  SW_MARKET_BIAS_UNAVAILABLE: 2,
  InpStructureBreakMode: 0,
  EMPTY_VALUE: Infinity,
  TIME_DATE: 1,
  TIME_MINUTES: 2,
  _Digits: 2,
  DoubleToString: (value, digits) => Number(value).toFixed(digits),
  TimeToString: value => String(value),
};
vm.createContext(context);
vm.runInContext(translate(fs.readFileSync(includePath, "utf8")), context);

assert.equal(context.SwMarketStructureBias(110, 100, 90, 80), 1);
assert.equal(context.SwMarketStructureBias(90, 100, 70, 80), -1);
assert.equal(context.SwMarketStructureBias(110, 100, 70, 80), 0);
assert.equal(context.SwMarketStructureBias(Infinity, 100, 90, 80), 2);

const classify = context.SwClassifyStructureBreak;
const baseBreak = [1, 110, 90, 109, 95, 108, 113, 100, 111];
assert.equal(classify(...baseBreak, 0), context.SW_STRUCTURE_EVENT_BOS_BULLISH);
assert.equal(classify(-1, 110, 90, 109, 95, 108, 113, 100, 111, 0),
  context.SW_STRUCTURE_EVENT_CHOCH_BULLISH);
assert.equal(classify(1, 110, 90, 109, 95, 108, 109, 88, 89, 0),
  context.SW_STRUCTURE_EVENT_CHOCH_BEARISH);
assert.equal(classify(1, 110, 90, 109, 95, 108, 111, 95, 109, 0),
  context.SW_STRUCTURE_EVENT_NONE, "close mode ignores a wick-only breakout");
assert.equal(classify(1, 110, 90, 109, 95, 108, 111, 95, 109, 1),
  context.SW_STRUCTURE_EVENT_BOS_BULLISH, "wick mode recognizes the wick-only breakout");
assert.equal(classify(1, 110, 90, 109, 95, 100, 112, 88, 100, 1),
  context.SW_STRUCTURE_EVENT_AMBIGUOUS, "same-bar double breaks are not guessed");

for (const path of indicatorPaths) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  assert.match(source, /#include "\.\.\\\\SilentWolfMarketStructure\.mqh"/);
  assert.match(source, /InpStructureBreakMode\s*=\s*SW_STRUCTURE_BREAK_CLOSE/);
  assert.match(source,
    /SwUpdateMarketStructureContext\(rates_total, time, high, low, close, fullRecalculation\)/);
  assert.match(source, /const int FieldCount\s*=\s*13/);
}

context.StructuralHighLatest = Array(5).fill(Infinity);
context.StructuralHighPrevious = Array(5).fill(Infinity);
context.StructuralLowLatest = Array(5).fill(Infinity);
context.StructuralLowPrevious = Array(5).fill(Infinity);
for (const index of [1, 2]) {
  context.StructuralHighLatest[index] = 110;
  context.StructuralHighPrevious[index] = 100;
  context.StructuralLowLatest[index] = 90;
  context.StructuralLowPrevious[index] = 80;
}
context.InpStructureBreakMode = context.SW_STRUCTURE_BREAK_CLOSE;
context.SwUpdateMarketStructureContext(5, [5, 4, 3, 2, 1],
  [0, 113, 109, 105, 102], [0, 100, 95, 90, 88], [0, 111, 108, 100, 95], true);
assert.equal(context.MarketStructureEventType, context.SW_STRUCTURE_EVENT_BOS_BULLISH);
assert.equal(context.MarketStructureEventTime, 4);
assert.equal(context.LatestMarketStructure, "Haussière (HH/HL)");
assert.match(context.LatestMarketStructureEvent, /BOS haussier clôture/);

context.StructuralHighLatest[2] = 112;
context.SwUpdateMarketStructureContext(5, [5, 4, 3, 2, 1],
  [0, 113, 109, 105, 102], [0, 100, 95, 90, 88], [0, 111, 108, 100, 95], false);
assert.equal(context.MarketStructureEventType, context.SW_STRUCTURE_EVENT_BOS_BULLISH,
  "reprocessing the same closed bar does not replace or repeat its event");
assert.equal(context.MarketStructureEventPrice, 110,
  "same-bar updates do not reclassify the event against changed swing inputs");

console.log("market structure: bias, break classification, replay, and indicator wiring passed");
