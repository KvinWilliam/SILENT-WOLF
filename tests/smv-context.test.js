const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const includePath = "MQL5/Indicators/SilentWolfSMVContext.mqh";
const source = fs.readFileSync(includePath, "utf8").replace(/\r\n/g, "\n");

function extractFunction(name) {
  const start = source.search(new RegExp("\\b(?:bool|int|string|SW_SMV_ZONE) " + name + "\\("));
  assert(start >= 0, name + " missing");
  const open = source.indexOf("{", start);
  let depth = 1;
  let end = open + 1;
  for (; depth && end < source.length; end++) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
  }
  assert.equal(depth, 0, name + " has an incomplete body");
  return source.slice(start, end);
}

function translate(code) {
  return code
    .replace(/\b(?:bool|int|string|SW_SMV_ZONE)\s+(\w+)\(([^)]*)\)/,
      (_, name, args) => "function " + name + "(" +
        args.replace(/\bconst\s+/g, "")
          .replace(/\b(?:double|int|bool|string|datetime|ulong|color|MqlRates|ENUM_TIMEFRAMES)\s*&?\s*/g, "")
          .replace(/\[\]/g, "") + ")")
    .replace(/\bSW_SMV_ZONE\s+(\w+);/g, "let $1 = {};")
    .replace(/\bSW_SMV_ZONE\s+/g, "let ")
    .replace(/\b(?:bool|int|double|string|datetime)\s+/g, "let ")
    .replace(/\bMathMin\b/g, "Math.min")
    .replace(/\bMathMax\b/g, "Math.max");
}

const context = {
  EMPTY_VALUE: Infinity,
  SW_MARKET_BIAS_UNAVAILABLE: 2,
  SW_SMV_ZONE_ACTIVE: 0,
  SW_SMV_ZONE_TESTED: 1,
  SW_SMV_ZONE_BREAKER_PENDING: 2,
  SW_SMV_ZONE_BREAKER_CONFIRMED: 3,
  SW_SMV_ZONE_INVALID: 4,
  SW_SMV_ZONE_EXPIRED: 5,
  SW_STRUCTURE_EVENT_BOS_BULLISH: 1,
  SW_STRUCTURE_EVENT_BOS_BEARISH: 2,
  SW_STRUCTURE_EVENT_CHOCH_BULLISH: 3,
  SW_STRUCTURE_EVENT_CHOCH_BEARISH: 4,
  SW_STRUCTURE_EVENT_RANGE_HIGH: 5,
  SW_STRUCTURE_EVENT_RANGE_LOW: 6,
  PERIOD_CURRENT: 0,
  InpSMVRetestWindow: 10,
  InpSMVPivotBars: 2,
  InpSMVLookbackBars: 300,
  InpSMVDisplacementWindow: 3,
  InpSMVDisplacementMinBodyPercent: 50,
  InpSMVDojiMaxBodyPercent: 20,
  InpSMVWickBodyMinRatio: 2,
  InpSMVZoneBodyOnly: false,
  MathAbs: Math.abs,
  MathMin: Math.min,
  MathMax: Math.max,
  SwStructurePriceValid: price => Number.isFinite(price) && price !== Infinity,
  SMVCurrentZone: {},
  SMVHTFRates: [],
  SMVHTFRatesCount: 0,
  SMVHTFZoneClosedBarTime: 0,
  SMVZoneTimeframe: 0,
  closedBarTime: 0,
  iTime: () => context.closedBarTime,
  _Symbol: "TEST",
  MarketStructureEventType: 0,
  MarketStructureEventPrice: Infinity,
  MarketStructureEventTime: 0,
};
vm.createContext(context);
for (const name of ["SwSMVPivotHigh", "SwSMVPivotLow", "SwSMVRatesPivotHigh",
  "SwSMVRatesPivotLow", "SwSMVFindSweptPivot", "SwSMVDisplacementConfirmationShift",
  "SwSMVAssessZone", "SwSMVFindLatestZone", "SwSMVUpdateHigherZone",
  "SwSMVMarketShiftDirection",
  "SwSMVHasBreakerMarketShiftConfluence"]) {
  vm.runInContext(translate(extractFunction(name)), context);
}
assert.match(source, /CopyRates\(_Symbol, timeframe, 1, requested, SMVHTFRates\)/,
  "higher-timeframe zone data must exclude the forming bar");
assert.match(source, /SMVCurrentZone = SwSMVFindLatestZone\(SMVHTFRatesCount, SMVHTFRates\)/);

const high = [98, 100, 101, 110, 105, 104, 103];
const low = [105, 104, 103, 90, 95, 96, 98];
assert.equal(context.SwSMVPivotHigh(high, high.length, 2), false,
  "an unclosed current bar must not confirm a chart pivot");
assert.equal(context.SwSMVPivotHigh(high, high.length, 3), true);
assert.equal(context.SwSMVPivotLow(low, low.length, 2), false,
  "an unclosed current bar must not confirm a chart pivot");
assert.equal(context.SwSMVPivotLow(low, low.length, 3), true);
context.InpSMVPivotBars = 3;
const widerPivotHigh = [98, 100, 101, 103, 110, 105, 104, 103, 102];
assert.equal(context.SwSMVPivotHigh(widerPivotHigh, widerPivotHigh.length, 3), false);
assert.equal(context.SwSMVPivotHigh(widerPivotHigh, widerPivotHigh.length, 4), true,
  "a pivot must have the configured number of closed bars on each side");
context.InpSMVPivotBars = 2;

function zoneArrays() {
  return {
    high: Array(8).fill(14),
    low: Array(8).fill(13),
    close: Array(8).fill(13.5),
  };
}
function asRates(data) {
  return data.high.map((high, index) => ({
    time: 100 - index,
    open: data.open ? data.open[index] : data.close[index],
    high,
    low: data.low[index],
    close: data.close[index],
  }));
}
function assessDemand(data) {
  return context.SwSMVAssessZone(1, 5, 10, 12, asRates(data));
}

let data = zoneArrays();
data.high[4] = 14; data.low[4] = 13; data.close[4] = 13.5;
data.high[3] = 14; data.low[3] = 13; data.close[3] = 13.5;
data.high[2] = 14; data.low[2] = 13; data.close[2] = 13.5;
data.high[1] = 14; data.low[1] = 13; data.close[1] = 13.5;
assert.equal(assessDemand(data), context.SW_SMV_ZONE_ACTIVE);

data = zoneArrays();
data.high[4] = 14; data.low[4] = 13; data.close[4] = 13.5;
data.high[3] = 14; data.low[3] = 13; data.close[3] = 13.5;
data.high[1] = 14; data.low[1] = 13; data.close[1] = 13.5;
data.high[2] = 11.5; data.low[2] = 10.5; data.close[2] = 11;
assert.equal(assessDemand(data), context.SW_SMV_ZONE_TESTED);

data = zoneArrays();
data.high[4] = 14; data.low[4] = 13; data.close[4] = 13.5;
data.high[3] = 11; data.low[3] = 9; data.close[3] = 9.5;
for (let index = 0; index <= 2; index++) {
  data.high[index] = 9.8; data.low[index] = 9.2; data.close[index] = 9.5;
}
assert.equal(assessDemand(data), context.SW_SMV_ZONE_BREAKER_PENDING);

data = zoneArrays();
data.high[4] = 14; data.low[4] = 13; data.close[4] = 13.5;
data.high[3] = 11; data.low[3] = 9; data.close[3] = 9.5;
data.high[2] = 10.2; data.low[2] = 9.4; data.close[2] = 9.8;
assert.equal(assessDemand(data), context.SW_SMV_ZONE_BREAKER_CONFIRMED);

data = zoneArrays();
data.high[4] = 14; data.low[4] = 13; data.close[4] = 13.5;
data.high[3] = 11; data.low[3] = 9; data.close[3] = 9.5;
data.high[2] = 12.5; data.low[2] = 11.5; data.close[2] = 12.1;
assert.equal(assessDemand(data), context.SW_SMV_ZONE_INVALID);

context.InpSMVRetestWindow = 2;
data = zoneArrays();
data.high[6] = 14; data.low[6] = 13; data.close[6] = 13.5;
data.high[5] = 11; data.low[5] = 9; data.close[5] = 9.5;
for (let index = 0; index <= 4; index++) {
  data.high[index] = 9.8; data.low[index] = 9.2; data.close[index] = 9.5;
}
assert.equal(context.SwSMVAssessZone(1, 7, 10, 12,
  asRates(data)), context.SW_SMV_ZONE_EXPIRED);
context.InpSMVRetestWindow = 10;

data = zoneArrays();
data.high[4] = 9.5; data.low[4] = 8.5; data.close[4] = 9;
data.high[3] = 13; data.low[3] = 11; data.close[3] = 12.5;
data.high[2] = 12.1; data.low[2] = 11.8; data.close[2] = 12.1;
assert.equal(context.SwSMVAssessZone(-1, 5, 10, 12,
  asRates(data)), context.SW_SMV_ZONE_BREAKER_CONFIRMED);

const rateHistory = Array.from({ length: 20 }, (_, index) => ({
  time: 100 - index, open: 106, high: 112, low: 104, close: 111,
}));
rateHistory[12] = { time: 88, open: 105, high: 106, low: 91, close: 104 };
rateHistory[8] = { time: 92, open: 100, high: 101, low: 90, close: 100.2 };
rateHistory[7] = { time: 93, open: 102, high: 108, low: 101.5, close: 106 };
const latestZone = context.SwSMVFindLatestZone(rateHistory.length, rateHistory);
assert.equal(latestZone.valid, true, "HTF sweep, Doji, and displacement create a zone");
assert.equal(latestZone.direction, 1);
assert.equal(latestZone.startTime, 92);
assert.equal(latestZone.confirmationTime, 93);
assert.equal(latestZone.state, context.SW_SMV_ZONE_ACTIVE);
context.SMVHTFRates = rateHistory;
context.SMVHTFRatesCount = rateHistory.length;
context.closedBarTime = 95;
assert.equal(context.SwSMVUpdateHigherZone(15), true);
assert.equal(context.SMVCurrentZone.valid, true);
assert.equal(context.SMVZoneTimeframe, 15);
assert.equal(context.SMVHTFZoneClosedBarTime, 95);
const originalFindZone = context.SwSMVFindLatestZone;
context.SwSMVFindLatestZone = () => { throw new Error("same HTF candle must use the cached zone"); };
assert.equal(context.SwSMVUpdateHigherZone(15), true);
context.SwSMVFindLatestZone = originalFindZone;
assert.equal(context.SwSMVUpdateHigherZone(context.PERIOD_CURRENT), true);
assert.equal(context.SMVCurrentZone.valid, false,
  "without a higher timeframe, no chart-timeframe zone is substituted");

context.SMVCurrentZone = {
  valid: true, state: context.SW_SMV_ZONE_BREAKER_CONFIRMED,
  direction: 1, low: 90, high: 101, startTime: 92,
};
context.MarketStructureEventType = context.SW_STRUCTURE_EVENT_CHOCH_BEARISH;
assert.equal(context.SwSMVMarketShiftDirection(), -1);
context.MarketStructureEventPrice = 95;
context.MarketStructureEventTime = 94;
assert.equal(context.SwSMVHasBreakerMarketShiftConfluence("MS+"), true,
  "a bearish market shift inside a confirmed broken demand zone is a confluence");
assert.equal(context.SwSMVHasBreakerMarketShiftConfluence("MS~"), false,
  "an unconfirmed market shift is not a confluence");
context.MarketStructureEventPrice = 102;
assert.equal(context.SwSMVHasBreakerMarketShiftConfluence("MS+"), false,
  "a shift outside the breaker zone is not a confluence");
context.MarketStructureEventPrice = 95;
context.MarketStructureEventType = context.SW_STRUCTURE_EVENT_CHOCH_BULLISH;
assert.equal(context.SwSMVHasBreakerMarketShiftConfluence("MS+"), false,
  "a shift opposing the inverted breaker polarity is not a confluence");
context.MarketStructureEventType = context.SW_STRUCTURE_EVENT_BOS_BEARISH;
assert.equal(context.SwSMVHasBreakerMarketShiftConfluence("MS+"), true,
  "a confirmed BOS retest can also be a Market Shift");
context.MarketStructureEventType = context.SW_STRUCTURE_EVENT_CHOCH_BEARISH;
context.MarketStructureEventTime = 91;
assert.equal(context.SwSMVHasBreakerMarketShiftConfluence("MS+"), false,
  "a market shift predating the zone is not a confluence");

const indicatorPaths = [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
];
let baselineInputs;
for (const path of indicatorPaths) {
  const indicator = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  assert.match(indicator, /#include "\.\.\\\\SilentWolfSMVContext\.mqh"/);
  assert.match(indicator, /SwSMVUpdateContext\(rates_total, time, open, high, low, close\)/);
  assert.match(indicator, /SwSMVDeleteChartObjects\(\)/);
  assert.match(indicator, /InpSMVAutoHigherTimeframeMultiple = 4/);
  assert.match(indicator, /InpSMVPivotBars = 2/);
  assert.match(indicator, /InpSMVRetracementMaxPercent = 20/);
  const inputs = indicator.match(/input (?:ENUM_TIMEFRAMES|double|int|bool) InpSMV\w+[^\n]*/g);
  assert.equal(inputs.length, 12);
  if (baselineInputs) assert.deepEqual(inputs, baselineInputs);
  else baselineInputs = inputs;
}

console.log("SMV context: closed pivots, zone lifecycle, and indicator wiring passed");
