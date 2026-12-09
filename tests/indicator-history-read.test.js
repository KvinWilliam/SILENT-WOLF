const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:void|bool|ENUM_INDICATOR_READ) ${name}\\(`));
  assert(start >= 0, name);
  const open = source.indexOf("{", start);
  let end = open + 1, depth = 1;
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
  const source = fs.readFileSync(path, "utf8");
  const failure = extract(source, "ReportSignalReadFailure")
    .replace("void ReportSignalReadFailure(const string context, const int confirmationIndex)",
      "function ReportSignalReadFailure(context, confirmationIndex)");
  const read = extract(source, "ReadIndicatorBuffer")
    .replace(/ENUM_INDICATOR_READ ReadIndicatorBuffer\([\s\S]*?\)\s*\{/,
      "function ReadIndicatorBuffer(handle, barIndex, ratesTotal, value, context, requirePositive, confirmationIndex = 0) {")
    .replace("double buffer[1];", "let buffer = [0];")
    .replace(/value = EMPTY_VALUE;/g, "value.v = EMPTY_VALUE;")
    .replace("value = buffer[0];", "value.v = buffer[0];")
    .replace(/\bint\s+/g, "let ");
  const c = {
    INVALID_HANDLE: -1, EMPTY_VALUE: Infinity, INDICATOR_READ_PENDING: 1,
    INDICATOR_READ_UNAVAILABLE: 2, INDICATOR_READ_OK: 0,
    HistoricalSignalGapIndex: 0, pending: false, calculated: 10, result: 2,
    BarsCalculated: () => c.calculated,
    CopyBuffer: (_, __, bar, ___, out) => {
      if (c.result === null) return -1;
      out[0] = c.result;
      return 1;
    },
    MathIsValidNumber: Number.isFinite,
    ReportDataIssue: () => { c.pending = true; },
  };
  vm.createContext(c);
  vm.runInContext(failure + "\n" + read, c);
  const value = {};
  assert.equal(c.ReadIndicatorBuffer(1, 2, 1000, value, "ATR", true, 1), 0,
    "available recent buffer values do not require the entire old series");
  assert.equal(value.v, 2);
  c.result = null;
  assert.equal(c.ReadIndicatorBuffer(1, 100, 1000, value, "ATR", true, 99), 1);
  assert.equal(c.pending, false);
  assert.equal(c.HistoricalSignalGapIndex, 99);
  assert.equal(c.ReadIndicatorBuffer(1, 2, 1000, value, "ATR", true, 1), 1);
  assert.equal(c.pending, true, "missing current confirmation data blocks readiness");
  c.pending = false;
  c.result = Infinity;
  assert.equal(c.ReadIndicatorBuffer(1, 20, 1000, value, "ATR", true, 19), 2);
  assert.equal(c.HistoricalSignalGapIndex, 19);
  assert.equal(c.ReadIndicatorBuffer(-1, 20, 1000, value, "ATR", true, 19), 1);
  assert.equal(c.pending, true, "a globally invalid handle still blocks signals");
  const targets = extract(source, "ContextTargetsAtSignal");
  assert.match(targets, /if\(confirmationIndex <= 1\) ReportDataIssue/);
  assert.match(targets, /if\(!levelsComplete\)\s*return false;/);
  assert.match(extract(source, "CalculateStopPrice"),
    /ReportSignalReadFailure\("spread historique de confirmation", confirmationIndex\)/);
  assert.match(source, /fullRecalculation = prev_calculated == 0 \|\| SignalsDirty \|\| missedBars\s*\|\| \(newBar && !PositionStateInitialized\)/,
    "unknown initial state must be reconstructed again on the next bar");
  assert.match(source, /LatestSignalStatus != "n\/d \(HISTORIQUE\)"/,
    "a tick-only update must not turn missing target history into an active status");
  console.log(`${path}: historical data cases passed`);
}
