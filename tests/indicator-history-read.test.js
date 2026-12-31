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
  assert.match(targets, /tp1 = ContextTargetPrice\(entry, stop, direction, spreadPoints\);/);
  assert.doesNotMatch(targets, /tp2/,
    "a single 2R target is published; there is no second take profit");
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
  const handleRetry = extract(source, "SwHandleDataRetry")
    .replace("void SwHandleDataRetry()", "function SwHandleDataRetry()")
    .replace(/\bbool\s+/g, "let ");
  Object.assign(c, {
    SignalsDirty: false, InpInternalBufferOnly: false, InpShowTable: true,
    refreshes: 0, renders: 0, stillUnavailable: true,
    SwRefreshInfo: () => { c.refreshes++; c.ContextDataPending = c.stillUnavailable; return true; },
    UpdateSignalTable: () => c.renders++,
  });
  vm.runInContext(handleRetry, c);
  c.SwHandleDataRetry();
  assert.equal(c.SignalsDirty, false, "optional visual data does not trigger a full history scan");
  assert.equal(c.refreshes, 1);
  assert.equal(c.renders, 1);
  assert.equal(c.NextDataRetryMs, 10000, "a missing optional value keeps the retry delay");
  c.clock = 10000;
  c.stillUnavailable = false;
  c.SwHandleDataRetry();
  assert.equal(c.ContextDataPending, false);
  assert.equal(c.NextDataRetryMs, 0);
  c.IndicatorDataPending = true;
  c.SwHandleDataRetry();
  assert.equal(c.SignalsDirty, true, "missing required signal data still rebuilds history");
  c.SignalsDirty = false;
  c.IndicatorDataPending = false;
  c.ContextDataPending = true;
  c.InpInternalBufferOnly = true;
  c.SwHandleDataRetry();
  assert.equal(c.SignalsDirty, true, "internal alert replay still rebuilds its buffers");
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
  const delayed = extract(source, "FindDelayedStructuralSignal")
    .replace(/bool FindDelayedStructuralSignal\([\s\S]*?\)\s*\{/,
      "function FindDelayedStructuralSignal(releaseIndex, rates_total, time, open, high, low, close) { let direction, patternIndex, patternLength, patternName;")
    .replace(/FindConfirmedSignal\(confirmation, rates_total, time, open,\s*high, low, close, true, true,\s*direction, patternIndex, patternLength,\s*patternName, unusedStop\)/,
      "probe(confirmation)")
    .replace(/\b(?:ENUM_REJECTION_REASON|int|double|bool|ulong)\s+/g, "let ");
  Object.assign(c, {
    StructuralExtremeIndex: [0, 0, 0, 0, 0, 8, 0, 0, 0, 0],
    StructuralDirection: [0, 0, 0, 0, 0, 1, 0, 0, -1, 0],
    StructuralReleaseOverride: 42, HistoricalSignalGapIndex: 12, SignalReadFailureSerial: 7,
    IndicatorDataPending: false, CandidateRejection: 3, CandidatePatternFound: false,
    confirmations: [], shouldFind: false,
    probe: confirmation => {
      c.confirmations.push(confirmation);
      c.HistoricalSignalGapIndex = confirmation;
      c.SignalReadFailureSerial++;
      c.IndicatorDataPending = true;
      c.CandidateRejection = 8;
      c.CandidatePatternFound = true;
      return c.shouldFind;
    },
  });
  vm.runInContext(delayed, c);
  assert.equal(c.FindDelayedStructuralSignal(5, 10, [], [], [], [], []), false);
  assert.deepEqual(c.confirmations, [7, 6], "only one- and two-candle patterns can contain the extreme");
  assert.equal(c.HistoricalSignalGapIndex, 12, "informational failures do not hide entry signals");
  assert.equal(c.SignalReadFailureSerial, 7);
  assert.equal(c.IndicatorDataPending, false);
  assert.equal(c.CandidateRejection, 3);
  assert.equal(c.CandidatePatternFound, false);
  assert.equal(c.StructuralDirection[7], 0);
  assert.equal(c.StructuralExtremeIndex[7], 0);
  assert.equal(c.StructuralReleaseOverride, 42);
  c.confirmations = [];
  c.shouldFind = true;
  assert.equal(c.FindDelayedStructuralSignal(5, 10, [], [], [], [], []), true);
  assert.equal(c.HistoricalSignalGapIndex, 12, "a successful probe also restores signal state");
  console.log(`${path}: historical data cases passed`);
}
