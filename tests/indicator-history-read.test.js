const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:void|bool|string|double|int|ENUM_INDICATOR_READ) ${name}\\(`));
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
    HistoricalSignalGapIndex: 0, SignalReadFailureSerial: 0, pending: false, calculated: 10, result: 2,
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
  const serial = c.SignalReadFailureSerial;
  c.ReportSignalReadFailure("older gap", 99);
  assert.equal(c.HistoricalSignalGapIndex, 19, "the nearest historical gap remains unchanged");
  assert.equal(c.SignalReadFailureSerial, serial + 1,
    "a separate failure on an older candle still marks that candle unready");
  assert.equal(c.ReadIndicatorBuffer(-1, 20, 1000, value, "ATR", true, 19), 1);
  assert.equal(c.pending, true, "a globally invalid handle still blocks signals");
  const targets = extract(source, "ContextTargetsAtSignal");
  assert.match(targets, /tp1 = ContextTargetPrice\(entry, stop, direction\);/);
  assert.match(targets, /tp2 = EMPTY_VALUE;/);
  assert.doesNotMatch(targets, /iBarShift|CopyRates|PERIOD_D1|PERIOD_W1|PERIOD_MN1/,
    "fixed 2R targets do not depend on higher-timeframe history");
  const contextFailure = extract(source, "ReportContextIssue")
    .replace("void ReportContextIssue(const string context)", "function ReportContextIssue(context)")
    .replace(/\bdatetime\s+/g, "let ");
  const retry = extract(source, "IndicatorRetryDue")
    .replace("bool IndicatorRetryDue()", "function IndicatorRetryDue()");
  Object.assign(c, {
    ContextDataPending: false, IndicatorDataPending: false,
    LastDataWarningTime: 0, LastContextWarningTime: 0, NextDataRetryMs: 5000,
    TimeCurrent: () => 100, GetLastError: () => 0, Print: () => {},
    GetTickCount64: () => c.clock,
  });
  vm.runInContext(contextFailure + "\n" + retry, c);
  c.clock = 4999;
  c.ReportContextIssue("missing optional signal context");
  assert.equal(c.ContextDataPending, true, "missing context is tracked for retry");
  assert.equal(c.IndicatorDataPending, false, "informational context does not block signal readiness");
  assert.equal(c.LastDataWarningTime, 0, "context warnings cannot suppress signal-data warnings");
  assert.equal(c.IndicatorRetryDue(), false);
  c.clock = 5000;
  assert.equal(c.IndicatorRetryDue(), true, "informational context is retried");
  assert.match(source, /SignalReadyBuffer\[1\] = IndicatorDataPending \? 0\.0 : 1\.0;/,
    "multi-timeframe readiness depends on signal data");
  assert.match(source, /if\(!IndicatorDataPending && currentBarEntrySignal/,
    "local alerts remain enabled when optional context is unavailable");
  assert.match(extract(source, "SwRsiAt"), /ReportContextIssue\("RSI de confirmation"\)/);
  assert.match(extract(source, "SwDivergenceAt"), /ReportContextIssue\("historique divergence RSI"\)/);
  assert.match(extract(source, "CalculateStopPrice"),
    /ReportSignalReadFailure\("spread historique de confirmation", confirmationIndex\)/);
  assert.match(source, /fullRecalculation = prev_calculated == 0 \|\| SignalsDirty \|\| missedBars\s*\|\| \(newBar && !PositionStateInitialized\)/,
    "unknown initial state must be reconstructed again on the next bar");
  assert.match(source, /LatestSignalStatus != "n\/d \(HISTORIQUE\)"/,
    "a tick-only update must not replace a historical-data status");
  console.log(`${path}: historical data cases passed`);
}
