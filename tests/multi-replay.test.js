const assert = require("node:assert/strict");
const vm = require("node:vm");
const test = require("node:test");
const inlineModule = require("./inline-module");

const source = inlineModule("SilentWolfMultiAlerts").replace(/\r\n/g, "\n");
const start = source.indexOf("bool ProcessMultiAlertCursor(");
const end = source.length;
assert(start >= 0 && end > start);
const code = source.slice(start, end)
  .replace("bool ProcessMultiAlertCursor(const int index, const bool exitRead, const datetime current)",
    "function ProcessMultiAlertCursor(index, exitRead, current)")
  .replace("void UpdateMultiAlerts()", "function UpdateMultiAlerts()")
  .replace("void QueueChartZoneChangeAlerts()", "function QueueChartZoneChangeAlerts()")
  .replace("double ready[1], first[1], second[1];", "let ready = [], first = [], second = [];")
  .replace("double warmup[1];", "let warmup = [];")
  .replace(/\b(?:ENUM_TIMEFRAMES|datetime|int|bool|string)\s+/g, "let ");

function runtime(chartPeriod, watchedPeriod) {
  const c = {
    MultiAlertStates: [{
      timeframe: watchedPeriod, handle: -1, observedBar: 0, pendingBar: 0,
      pendingExitBar: 0, lastEntryAlertBar: 0, lastExitAlertBar: 0,
    }],
    IsMultiAlertTimeframeSelected: () => true,
    MultiAlertParameters: [{}], _Symbol: "TEST", _Period: chartPeriod,
    MultiAlertChartEntryTime: 0, MultiAlertChartEntryDirection: 0, MultiAlertChartEntryMessage: "",
    INVALID_HANDLE: -1, MQL_TESTER: 1, IND_CUSTOM: 1, EMPTY_VALUE: Infinity,
    SERIES_SYNCHRONIZED: 1, synchronized: true,
    TIME_DATE: 1, TIME_MINUTES: 2,     bars: [100], series: {[watchedPeriod]: [100]}, values: {}, failures: new Set(),
    serverNow: 1, TimeTradeServer: () => c.serverNow,
    alerts: [], warnings: [], createdFrom: [], events: [], tickChanges: false,
    ArraySize: value => value.length, MQLInfoInteger: () => false,
    Print: (...parts) => c.warnings.push(parts.join("")),
    PrepareMultiAlertParameters: () => true, ResetLastError: () => {},
    GetLastError: () => 4806, MathIsValidNumber: Number.isFinite,
    EnumToString: period => `M${period}`, TimeToString: String,
    iTime: (_symbol, period, shift) => {
      const bars = c.series[period] || [];
      return bars[bars.length - 1 - shift] || 0;
    },
    iBarShift: (_symbol, period, time, exact) => {
      const bars = c.series[period] || [];
      let index = bars.indexOf(time);
      if (index < 0 && exact === false)
        index = bars.findLastIndex(bar => bar < time);
      return index < 0 ? -1 : bars.length - 1 - index;
    },
    Bars: (_symbol, period) => (c.series[period] || []).length,
    SeriesInfoInteger: () => c.synchronized ? 1 : 0,
    IndicatorCreate: () => {
      c.createdFrom.push(c.MultiAlertParameters.at(-1).integer_value);
      return 42;
    },
    IndicatorRelease: () => {},
    CopyBuffer: (_handle, buffer, shift, _count, output) => {
      const time = c.bars[c.bars.length - 1 - shift];
      if (c.failures.has(`${time}:${buffer}`)) return -1;
      const row = c.values[time] || {};
      output[0] = row[buffer] === undefined ? (buffer === 2 || buffer === 4 ? 1 : Infinity) : row[buffer];
      if (c.tickChanges) { c.tickChanges = false; c.bars.push(c.bars.at(-1) + 100); }
      return 1;
    },
    MultiAlertWarning: text => c.warnings.push(text),
    MultiAlertReaderWarning: (_i, _exit, stage, error) => c.warnings.push(`${stage}:${error}`),
    SaveMultiAlertsCheckpoint: () => { c.events.push("checkpoint"); return true; },
    StringFormat: (format, side, symbol, period, time) =>
      `${format.startsWith("SORTIE") ? "exit" : "entry"}:${side}:${symbol}:${period}:${time}`,
    EnqueueMultiAlert: message => { if (c.enqueueBlocked) return false; c.alerts.push(message); return true; },
    DrainMultiAlerts: () => c.events.push("drain"),
  };
  c.series[watchedPeriod] = c.bars;
  vm.createContext(c);
  vm.runInContext(code, c);
  return c;
}

for (const [chart, monitored] of [[1, 2], [2, 1], [5, 1], [1, 5], [5, 5]]) {
  test(`M${chart}: replay ordered signals on M${monitored}`, () => {
    const c = runtime(chart, monitored);
    c.values[100] = {0: 1};
    c.UpdateMultiAlerts();
    assert.deepEqual(c.alerts, [], "startup warms the reader without replaying past signals");
    assert.deepEqual(c.createdFrom, [100]);
    c.bars.push(200, 300, 400);
    c.values[200] = {1: 1, 3: 1};
    c.values[300] = {0: 1, 3: -1};
    c.UpdateMultiAlerts();
    assert.deepEqual(c.alerts, [
      `entry:achat:TEST:M${monitored}:200`,
      `exit:achat:TEST:M${monitored}:300`,
      `entry:vente:TEST:M${monitored}:300`,
      `exit:vente:TEST:M${monitored}:400`,
      `entry:achat:TEST:M${monitored}:400`,
    ]);
    assert.deepEqual(c.events.slice(-2), ["checkpoint", "drain"],
      "the committed cursor is saved before queued pushes are sent");
    c.UpdateMultiAlerts();
    assert.equal(c.alerts.length, 5, "a completed candle is not sent twice");
  });

  test("an unreadable older exit blocks newer entry alerts until it can be replayed", () => {
    const c = runtime(1, 5);
    c.UpdateMultiAlerts();
    c.bars.push(200, 300);
    c.values[100] = {3: 1, 4: 0};
    c.values[200] = {0: 1, 4: 1};
    c.UpdateMultiAlerts();
    assert.deepEqual(c.alerts, [], "a newer entry cannot overtake the pending older exit");
    assert.equal(c.MultiAlertStates[0].pendingExitBar, 100);
    assert.equal(c.MultiAlertStates[0].pendingBar, 100);
    c.values[100][4] = 1;
    c.UpdateMultiAlerts();
    assert.deepEqual(c.alerts, [
      "exit:achat:TEST:M5:200",
      "entry:achat:TEST:M5:300",
    ]);
  });
}

test("pending exits hold later entries and recover in chronological order", () => {
  const c = runtime(5, 1);
  c.UpdateMultiAlerts();
  c.bars.push(200);
  c.values[100] = {0: 1, 2: 0, 3: -1, 4: 0};
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 100);
  assert.equal(c.MultiAlertStates[0].pendingExitBar, 100);
  assert.deepEqual(c.alerts, []);
  c.bars.push(300, 400);
  c.values[100][2] = 1;
  c.values[100][4] = 1;
  c.values[200] = {1: 1, 3: Infinity, 4: 1};
  c.values[300] = {0: 1, 3: 1, 4: 1};
  c.UpdateMultiAlerts();
  assert.deepEqual(c.alerts, [
    "exit:vente:TEST:M1:200",
    "entry:achat:TEST:M1:200",
    "entry:vente:TEST:M1:300",
    "exit:achat:TEST:M1:400",
    "entry:achat:TEST:M1:400",
  ]);
  assert.equal(c.MultiAlertStates[0].pendingExitBar, 0);
  assert.equal(c.MultiAlertStates[0].pendingBar, 0);
});

test("reader recreation retains the oldest pending candle", () => {
  const c = runtime(5, 1);
  c.UpdateMultiAlerts();
  c.bars.push(200);
  c.failures.add("100:2");
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 100);
  c.MultiAlertStates[0].handle = -1;
  c.bars.push(300);
  c.failures.clear();
  c.values[100] = {0: 1};
  c.UpdateMultiAlerts();
  assert.deepEqual(c.createdFrom, [100, 100]);
  assert.deepEqual(c.alerts, ["entry:achat:TEST:M1:200"]);
});

test("a missing or moving candle is never acknowledged", () => {
  const c = runtime(5, 1);
  c.UpdateMultiAlerts();
  c.bars.push(200);
  c.values[100] = {0: 1};
  c.tickChanges = true;
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 100);
  assert.deepEqual(c.alerts, []);
  c.bars = [200, 300];
  c.series[1] = c.bars;
  c.values[200] = {0: 1};
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 0);
  assert.deepEqual(c.alerts, ["entry:achat:TEST:M1:300"]);
  assert(c.warnings.some(w => w.includes("signaux du trou non reconstructibles")));
});

test("a candle trimmed from broker history is reported and replay resumes at available data", () => {
  const c = runtime(5, 1);
  c.UpdateMultiAlerts();
  c.bars.push(200, 300, 400);
  c.failures.add("100:2");
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 100);
  c.bars = [300, 400];
  c.series[1] = c.bars;
  c.failures.clear();
  c.values[300] = {0: 1};
  c.synchronized = false;
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 100,
    "an unsynchronized series does not cause a pending candle to be skipped");
  c.synchronized = true;
  c.UpdateMultiAlerts();
  assert.deepEqual(c.alerts, ["entry:achat:TEST:M1:400"]);
  assert.equal(c.MultiAlertStates[0].pendingBar, 0);
  assert(c.warnings.some(w => w.includes("signaux du trou non reconstructibles")));
});

test("replay resumes after a missing candle immediately newer than the oldest available candle", () => {
  const c = runtime(5, 1);
  c.bars.push(200);
  c.UpdateMultiAlerts();
  c.bars.push(300);
  c.failures.add("200:4");
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingExitBar, 200);
  c.bars = [100, 300, 400];
  c.series[1] = c.bars;
  c.failures.clear();
  c.values[300] = {0: 1};
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingExitBar, 0);
  assert.equal(c.MultiAlertStates[0].pendingBar, 0);
  assert.deepEqual(c.alerts, ["entry:achat:TEST:M1:400"]);
  assert(c.warnings.some(w => w.includes("signaux du trou non reconstructibles")));
});

test("a full notification queue retains the event until it can be accepted", () => {
  const c = runtime(5, 1);
  c.UpdateMultiAlerts();
  c.bars.push(200);
  c.values[100] = {0: 1};
  c.enqueueBlocked = true;
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 100);
  assert.deepEqual(c.alerts, []);
  c.enqueueBlocked = false;
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 0);
  assert.deepEqual(c.alerts, ["entry:achat:TEST:M1:200"]);
});

test("stale backlog is skipped before reading and recent signals still fire", () => {
  const c = runtime(1, 1);
  c.UpdateMultiAlerts();
  for (let time = 200; time <= 2000; time += 100) c.bars.push(time);
  c.serverNow = 2000;
  for (let time = 100; time <= 1900; time += 100) c.values[time] = {0: 1};
  c.UpdateMultiAlerts();
  assert.deepEqual(c.alerts, Array.from({length: 9}, (_, i) =>
    `entry:achat:TEST:M1:${1200 + i * 100}`));
  assert.equal(c.MultiAlertStates[0].pendingBar, 0);
  assert(c.warnings.some(w => w.includes("15 minutes")));
});

test("unavailable server time preserves the pending alert", () => {
  const c = runtime(1, 1);
  c.UpdateMultiAlerts();
  c.bars.push(200);
  c.values[100] = {0: 1};
  c.serverNow = 0;
  c.UpdateMultiAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 100);
  assert.deepEqual(c.alerts, []);
  c.serverNow = 200;
  c.UpdateMultiAlerts();
  assert.deepEqual(c.alerts, ["entry:achat:TEST:M1:200"]);
});

test("backlogs are processed in bounded batches without skipping candles", () => {
  const c = runtime(5, 1);
  c.UpdateMultiAlerts();
  for (let time = 200; time <= 4100; time += 100) c.bars.push(time);
  for (let time = 100; time <= 4000; time += 100) c.values[time] = {0: 1};
  c.UpdateMultiAlerts();
  assert.equal(c.alerts.length, 32);
  assert.equal(c.MultiAlertStates[0].pendingBar, 3300);
  c.UpdateMultiAlerts();
  assert.equal(c.alerts.length, 40);
  assert.equal(c.MultiAlertStates[0].pendingBar, 0);
});

test("an in-bar zone change can re-evaluate once without duplicating an alert", () => {
  const c = runtime(1, 1);
  c.UpdateMultiAlerts();
  c.bars.push(200);
  c.UpdateMultiAlerts();
  assert.deepEqual(c.alerts, []);
  c.values[100] = {0: 1};
  c.QueueChartZoneChangeAlerts();
  c.UpdateMultiAlerts();
  assert.deepEqual(c.alerts, ["entry:achat:TEST:M1:200"]);
  c.QueueChartZoneChangeAlerts();
  c.UpdateMultiAlerts();
  assert.equal(c.alerts.length, 1);
});

test("zone changes queue the last closed candle independently for every monitored timeframe", () => {
  const c = runtime(1, 5);
  c.MultiAlertStates.push({
    timeframe: 1, handle: 44, observedBar: 600, pendingBar: 0, pendingExitBar: 0,
    lastEntryAlertBar: 0, lastExitAlertBar: 0,
  });
  c.series[1] = [500, 600];
  c.bars.push(200);
  c.series[5] = c.bars;
  c.MultiAlertStates[0].handle = 43;
  c.QueueChartZoneChangeAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 100);
  assert.equal(c.MultiAlertStates[0].pendingExitBar, 100);
  assert.equal(c.MultiAlertStates[1].pendingBar, 500);
  assert.equal(c.MultiAlertStates[1].pendingExitBar, 500);
  assert.equal(c.MultiAlertStates[0].handle, -1);
  assert.equal(c.MultiAlertStates[1].handle, -1);
});

test("zone changes do not queue deselected timeframes", () => {
  const c = runtime(1, 5);
  c.IsMultiAlertTimeframeSelected = period => period === 1;
  c.MultiAlertStates[0].handle = 43;
  c.MultiAlertStates.push({
    timeframe: 1, handle: 44, observedBar: 600, pendingBar: 0, pendingExitBar: 0,
    lastEntryAlertBar: 0, lastExitAlertBar: 0,
  });
  c.series[1] = [500, 600];
  c.QueueChartZoneChangeAlerts();
  assert.equal(c.MultiAlertStates[0].pendingBar, 0);
  assert.equal(c.MultiAlertStates[0].handle, 43,
    "deselected readers are not invalidated or scheduled by a zone change");
  assert.equal(c.MultiAlertStates[1].pendingBar, 500);
  assert.equal(c.MultiAlertStates[1].handle, -1);
});
