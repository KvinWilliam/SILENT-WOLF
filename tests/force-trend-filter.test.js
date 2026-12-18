const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  test(`${path}: entries require the confirmation candle's FI trend`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    const multiAlertModule = fs.readFileSync("MQL5/Include/SilentWolf/SilentWolfMultiAlerts.mqh", "utf8");
    const fullSource = source + "\n" + multiAlertModule;
    const start = source.indexOf("bool SwEntryForceTrend(");
    const open = source.indexOf("{", start);
    let depth = 1, end = open + 1;
    for (; depth && end < source.length; end++) {
      if (source[end] === "{") depth++;
      if (source[end] === "}") depth--;
    }
    assert(start >= 0 && depth === 0);
    const helper = source.slice(start, end)
      .replace("bool SwEntryForceTrend(const int direction, const int confirmationIndex)",
        "function SwEntryForceTrend(direction, confirmationIndex)")
      .replace("SwRead(SwForceIndex[1], confirmationIndex, trend)",
        "read(SwForceIndex[1], confirmationIndex, value => trend = value)")
      .replace(/\bdouble\s+/g, "let ");
    const c = {
      SwForceIndex: [-1, 42], INVALID_HANDLE: -1, SwForceTrendRetry: 0,
      InpForceIndexTrendPeriod: 13, MODE_EMA: 1, VOLUME_TICK: 1,
      _Symbol: "TEST", _Period: 60, REJECT_DATA: 6, REJECT_FORCE: 8,
      CandidateRejection: 0, values: { 1: 5, 2: -3, 3: 0 }, now: 100,
      TimeLocal: () => c.now,
      iForce: (...args) => { c.calls.push(args); return c.newHandle; },
      calls: [], newHandle: -1, dataIssues: [], gaps: [],
      calculated: 10, BarsCalculated: () => c.calculated,
      ReportDataIssue: context => c.dataIssues.push(context),
      ReportSignalReadFailure: (context, shift) => c.gaps.push(shift),
      read: (handle, shift, assign) => {
        if (!(shift in c.values)) return false;
        assign(c.values[shift]);
        return true;
      },
    };
    vm.createContext(c);
    vm.runInContext(helper, c);
    assert.equal(c.SwEntryForceTrend(1, 1), true);
    assert.equal(c.SwEntryForceTrend(-1, 1), false);
    assert.equal(c.CandidateRejection, c.REJECT_FORCE);
    assert.equal(c.SwEntryForceTrend(-1, 2), true, "use the historical signal's bar, not the current bar");
    assert.equal(c.SwEntryForceTrend(1, 2), false);
    assert.equal(c.SwEntryForceTrend(1, 3), false, "zero is neutral");
    assert.equal(c.SwEntryForceTrend(-1, 3), false, "zero is neutral");
    assert.equal(c.SwEntryForceTrend(0, 1), false);
    assert.equal(c.SwEntryForceTrend(1, 4), false);
    assert.deepEqual(c.gaps, [4]);
    assert.equal(c.CandidateRejection, c.REJECT_DATA);
    c.SwForceIndex[1] = -1;
    assert.equal(c.SwEntryForceTrend(1, 1), false);
    assert.equal(c.dataIssues.length, 1);
    assert.equal(c.calls.length, 1);
    assert.deepEqual(c.calls[0], ["TEST", 60, 13, 1, 1]);
    c.SwEntryForceTrend(1, 1);
    assert.equal(c.calls.length, 1, "failed handle creation is throttled");
    c.now += 5;
    c.newHandle = 43;
    assert.equal(c.SwEntryForceTrend(1, 1), true, "handle creation is retried");
    assert.equal(c.SwForceIndex[1], 43);
    c.calculated = 0;
    assert.equal(c.SwEntryForceTrend(-1, 2), false);
    assert.equal(c.dataIssues.at(-1), "calcul Force Index tendance",
      "an unready handle triggers a retry even when replaying older candidates");
    const candidate = source.slice(source.indexOf("bool IsConfirmedSignalCandidate("),
      source.indexOf("bool FindConfirmedSignal("));
    assert.match(candidate, /if\(applyStopCheck && !SwEntryForceTrend\(direction, confirmationIndex\)\)\s*return false;/);
    assert.match(fullSource, /SW_READER_INT\(InpForceIndexTrendPeriod, TYPE_INT\)/);
    assert.match(fullSource, /SW_READER_INT\(InpInternalReplayFrom, TYPE_DATETIME\)/);
    assert.match(fullSource, /IndicatorCreate\(_Symbol, period, IND_CUSTOM,\s*ArraySize\(MultiAlertParameters\), MultiAlertParameters\)/);
    const guard = source.match(/if\((InpForceIndexShortPeriod < 1[\s\S]*?InpForceIndexTrendPeriod > 1000)\)\s*\{\s*Print\([^;]+;\s*return INIT_PARAMETERS_INCORRECT;/);
    assert(guard, "invalid short and trend periods must fail initialization visibly");
    const invalidPeriods = new Function("InpForceIndexShortPeriod", "InpForceIndexTrendPeriod", `return ${guard[1]};`);
    for (const [short, trend, invalid] of [[0, 13, true], [1001, 13, true], [2, 0, true], [2, 1001, true], [1, 1000, false], [2, 13, false]])
      assert.equal(invalidPeriods(short, trend), invalid);
  });
}
