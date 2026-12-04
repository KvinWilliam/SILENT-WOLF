const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, type, name) {
  const start = source.indexOf(`${type} ${name}(`);
  assert(start >= 0, name);
  let end = source.indexOf("{", start) + 1, depth = 1;
  while (depth) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
    end++;
  }
  return source.slice(start, end);
}

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  let three = extract(source, "bool", "FindThreeContinuation")
    .replace(/bool FindThreeContinuation\([\s\S]*?\)\n\{/,
      "function FindThreeContinuation(i, rates_total, open, close)\n{ let direction, name;")
    .replace("return true;", "return direction;")
    .replace(/\b(?:int|double|bool)\s+/g, "let ");
  let name = extract(source, "bool", "IsContinuationName")
    .replace("bool IsContinuationName(const string name)", "function IsContinuationName(name)");
  let breakout = extract(source, "bool", "IsHaramiConfirmationBreakout")
    .replace(/bool IsHaramiConfirmationBreakout\([\s\S]*?\)\n\{/,
      "function IsHaramiConfirmationBreakout(confirmationIndex, patternIndex, patternLength, direction, patternName, high, low, close)\n{")
    .replace("PatternExtremes(patternIndex, patternEnd, high, low, patternHigh, patternLow);",
      "patternHigh = Math.max(...high.slice(patternIndex, patternEnd + 1)); patternLow = Math.min(...low.slice(patternIndex, patternEnd + 1));")
    .replace(/\b(?:int|double|bool)\s+/g, "let ");
  let candidate = extract(source, "bool", "IsConfirmedSignalCandidate")
    .replace(/bool IsConfirmedSignalCandidate\([\s\S]*?\)\n\{/,
      "function IsConfirmedSignalCandidate(confirmationIndex, ratesTotal, time, open, high, low, close, requireZone, applyStopCheck, patternIndex, patternLength, direction, patternName)\n{ let pinShape, stopPrice;")
    .replace("ENUM_REJECTION_REASON rangeRejection;", "let rangeRejection;")
    .replace(/CalculateStopPrice\(confirmationIndex, patternIndex, patternLength, direction, ratesTotal,\s*high, low, stopPrice, spreadPrice\)/,
      "((stopPrice = direction > 0 ? 1 : 30, spreadPrice = 0), cfg.stopOk)")
    .replace(/\b(?:int|double|bool|string)\s+/g, "let ");
  const ctx = {
    MathMin: Math.min, MathMax: Math.max, EMPTY_VALUE: Infinity,
    StringFind: (s, part) => s.indexOf(part),
    IsInsideBarName: name => name.startsWith("Inside bar"),
    InpRequireCloseBeyondPattern: false, InpRejectIfStopTouched: false,
    REJECT_SWING: 1, REJECT_GEOMETRY: 2, REJECT_CONFIRMATION: 3,
    REJECT_ZONE: 4, REJECT_DATA: 5, REJECT_STOP: 6,
    cfg: { trend: true, zone: true, follow: true, stopOk: true, pin: false }, pinCalls: 0,
    HasContinuationTrend: () => ctx.cfg.trend,
    IsConfirmedPinBar: () => { ctx.pinCalls++; return ctx.cfg.pin; },
    PassesMinRangeFilter: () => true,
    IsFollowThroughCandle: () => ctx.cfg.follow,
    IsPatternInAnyZone: () => ctx.cfg.zone,
  };
  vm.createContext(ctx);
  vm.runInContext([three, name, breakout, candidate].join("\n"), ctx);
  const upO = [0, 0, 13, 12, 10], upC = [0, 0, 15, 14, 13];
  const downO = [0, 0, 7, 8, 10], downC = [0, 0, 5, 6, 7];
  assert.equal(ctx.FindThreeContinuation(2, 5, upO, upC), 1);
  assert.equal(ctx.FindThreeContinuation(2, 5, downO, downC), -1);
  assert.equal(ctx.FindThreeContinuation(2, 5, [999, 999, 13, 12, 10],
    [-999, -999, 15, 14, 13]), 1, "later and forming candles cannot influence the pattern");
  assert.equal(ctx.FindThreeContinuation(2, 4, upO, upC), false, "three bars required");
  assert.equal(ctx.FindThreeContinuation(2, 5, [0, 0, 13, 13, 10], upC), false,
    "opening exactly at prior close is outside the strict body");
  assert.equal(ctx.FindThreeContinuation(2, 5, upO, [0, 0, 14, 14, 13]), false,
    "closes must progress strictly");
  assert.equal(ctx.FindThreeContinuation(2, 5, downO, [0, 0, 5, 9, 7]), false,
    "all three candles must point in the same direction");
  function check(direction, patternName, length, confirmationClose, cfg = {}) {
    Object.assign(ctx.cfg, { trend: true, zone: true, follow: true, stopOk: true, pin: false }, cfg);
    ctx.pinCalls = 0;
    const highs = [0, 0, 12, 13, 14], lows = [0, 0, 8, 7, 6];
    const close = [0, confirmationClose, 10, 10, 10];
    return ctx.IsConfirmedSignalCandidate(1, 5, [], [], highs, lows, close, true,
      true, 2, length, direction, patternName);
  }
  for (const [direction, name, good, bad] of [
    [1, "Trois soldats blancs", 15, 14], [-1, "Trois corbeaux noirs", 5, 6],
    [1, "Inside bar continuation", 14, 13], [-1, "Inside bar continuation", 6, 7],
  ]) {
    const length = name.startsWith("Inside") ? 2 : 3;
    assert.equal(check(direction, name, length, good), true, `${name}: accepted`);
    assert.equal(ctx.pinCalls, 0, `${name}: no artificial pin requirement`);
    assert.equal(check(direction, name, length, bad), false, `${name}: breakout required`);
    assert.equal(check(direction, name, length, good, { trend: false }), false, `${name}: trend required`);
    assert.equal(check(direction, name, length, good, { zone: false }), false, `${name}: zone required`);
    assert.equal(check(direction, name, length, good, { follow: false }), false, `${name}: confirmation required`);
    assert.equal(check(direction, name, length, good, { stopOk: false }), false, `${name}: valid stop required`);
  }
  for (const [direction, good, bad] of [[1, 14, 13], [-1, 6, 7]]) {
    assert.equal(check(direction, "Inside bar", 2, good, { trend: false, pin: true }), true,
      "reversal inside requires a fused pin but not a continuation trend");
    assert.equal(ctx.pinCalls, 1);
    assert.equal(check(direction, "Inside bar", 2, good, { trend: false, pin: false }), false);
    assert.equal(check(direction, "Inside bar", 2, bad, { trend: false, pin: true }), false,
      "reversal inside still requires breakout");
    assert.equal(check(direction, "Inside bar", 2, good, { zone: false, pin: true }), false);
  }
}
