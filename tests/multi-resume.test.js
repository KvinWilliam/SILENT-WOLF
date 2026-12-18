const assert = require("node:assert/strict");
const vm = require("node:vm");
const test = require("node:test");
const inlineModule = require("./inline-module");

const source = inlineModule("SilentWolfMultiAlerts").replace(/\r\n/g, "\n");
const start = source.indexOf("string MultiAlertResumeKey(");
const end = source.indexOf("\nbool SelectAllMultiAlertTimeframes()", start);
assert(start >= 0 && end > start);
const code = source.slice(start, end)
  .replace("string MultiAlertResumeKey(const ENUM_TIMEFRAMES period, const string field)",
    "function MultiAlertResumeKey(period, field)")
  .replace("string MultiAlertResumePeriodKey(const ENUM_TIMEFRAMES period, const string field)",
    "function MultiAlertResumePeriodKey(period, field)")
  .replace("string MultiAlertResumeLegacyKey(const ENUM_TIMEFRAMES period, const string field)",
    "function MultiAlertResumeLegacyKey(period, field)")
  .replace("bool SaveMultiAlertsCheckpoint()", "function SaveMultiAlertsCheckpoint()")
  .replace("bool RestoreMultiAlertsCheckpoint()", "function RestoreMultiAlertsCheckpoint()")
  .replace(/string fields\[\] = \{([^}]+)\};/g, "let fields = [$1];")
  .replace(/double values\[5\];/g, "let values = [];")
  .replace(/GlobalVariableGet\(marker, saved\)/g, "read(marker, value => saved = value)")
  .replace(/GlobalVariableGet\(marker, activeSlot\)/g, "read(marker, value => activeSlot = value)")
  .replace(/GlobalVariableGet\(stateKey, values\[j\]\)/g,
    "read(stateKey, value => values[j] = value)")
  .replace(/GlobalVariableGet\(MultiAlertResumeKey\(MultiAlertStates\[i\]\.timeframe,\s*fields\[j\](?:\s*\+\s*suffix)?\),\s*values\[j\]\)/g,
    "read(MultiAlertResumeKey(MultiAlertStates[i].timeframe, fields[j] + (typeof suffix === 'undefined' ? '' : suffix)), value => values[j] = value)")
  .replace(/\((?:int|double|datetime)\)/g, "")
  .replace(/\b(?:string|datetime|int|double|bool)\s+/g, "let ");

function runtime(store, symbol = "TEST", chartId = 42) {
  const c = {
    MultiAlertStates: [], MultiAlertResumeRestored: false, PERIOD_CURRENT: 0, ACCOUNT_SERVER: 1, ACCOUNT_LOGIN: 2,
    MQL_PROGRAM_NAME: 3, _Symbol: symbol, _Period: 1, InpZoneHistoryKey: "main",
    ArraySize: value => value.length, AccountInfoString: () => "broker",
    AccountInfoInteger: () => 1, MQLInfoString: () => "indicator",
    IntegerToString: String, ChartID: () => chartId, ZoneHistoryHash: s => s,
    StringFormat: (fmt, ...args) => fmt.includes("%I64d.")
      ? `${args[0]}:${args[1]}:${args[2]}:${args[3]}`
      : `${args[0]}:${args[1]}:${args[2]}`,
    MathIsValidNumber: Number.isFinite, MathFloor: Math.floor,
    TimeLocal: () => 1000, GetLastError: () => 5004,
    GlobalVariableCheck: key => store.has(key),
    GlobalVariableDel: key => store.delete(key),
    GlobalVariableSet: (key, value) => {
      if (c.failKey && key.endsWith(c.failKey)) return 0;
      store.set(key, value);
      return 1000;
    },
    GlobalVariablesFlush: () => { c.flushed = true; },
    Print: (...args) => c.logs.push(args.join("")), logs: [],
    read: (key, assign) => {
      if (!store.has(key)) return false;
      assign(store.get(key));
      return true;
    },
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  return c;
}

test("periodic checkpoints restore alert progress after a restart", () => {
  const store = new Map(), a = runtime(store);
  a.MultiAlertStates = [
    {timeframe: 1, observedBar: 400, pendingBar: 200, pendingExitBar: 300, lastEntryAlertBar: 100, lastExitAlertBar: 100},
    {timeframe: 5, observedBar: 500, pendingBar: 0, pendingExitBar: 0, lastEntryAlertBar: 0, lastExitAlertBar: 0},
  ];
  assert.equal(a.SaveMultiAlertsCheckpoint(), true);
  assert.equal(a.flushed, true);
  const b = runtime(store, "TEST", 99);
  b._Period = 5;
  b.MultiAlertStates = [{timeframe: 1}, {timeframe: 5}];
  assert.equal(b.RestoreMultiAlertsCheckpoint(), true);
  assert.deepEqual(b.MultiAlertStates, a.MultiAlertStates);
  assert.equal(store.has(b.MultiAlertResumeKey(0, "checkpoint")), true);
  assert.equal(runtime(store, "OTHER").RestoreMultiAlertsCheckpoint(), true);
});

test("the previous chart-timeframe checkpoint migrates without losing pending alerts", () => {
  const store = new Map(), old = runtime(store);
  const fields = ["observed", "entry", "exit", "sententry", "sentexit"];
  const values = [400, 200, 300, 100, 100];
  store.set(old.MultiAlertResumePeriodKey(0, "checkpoint"), 0);
  fields.forEach((field, index) => {
    store.set(old.MultiAlertResumePeriodKey(1, `${field}0`), values[index]);
  });
  old.MultiAlertStates = [{timeframe: 1}];
  assert.equal(old.RestoreMultiAlertsCheckpoint(), true);
  assert.deepEqual(old.MultiAlertStates[0], {
    timeframe: 1, observedBar: 400, pendingBar: 200, pendingExitBar: 300,
    lastEntryAlertBar: 100, lastExitAlertBar: 100,
  });
  assert.equal(old.SaveMultiAlertsCheckpoint(), true);
  assert.equal(store.has(old.MultiAlertResumePeriodKey(0, "checkpoint")), false);
  const switched = runtime(store);
  switched._Period = 5;
  switched.MultiAlertStates = [{timeframe: 1}];
  assert.equal(switched.RestoreMultiAlertsCheckpoint(), true);
  assert.deepEqual(switched.MultiAlertStates, old.MultiAlertStates);
});

test("legacy chart-bound snapshots remain readable during upgrade", () => {
  const store = new Map(), old = runtime(store);
  store.set(old.MultiAlertResumeLegacyKey(0, "saved"), 1000);
  const fields = ["observed", "entry", "exit", "sententry", "sentexit"];
  const values = [400, 200, 300, 100, 100];
  fields.forEach((field, index) => {
    store.set(old.MultiAlertResumeLegacyKey(1, field), values[index]);
  });
  const restored = runtime(store);
  restored.MultiAlertStates = [{timeframe: 1}];
  assert.equal(restored.RestoreMultiAlertsCheckpoint(), true);
  assert.deepEqual(restored.MultiAlertStates[0], {
    timeframe: 1, observedBar: 400, pendingBar: 200, pendingExitBar: 300,
    lastEntryAlertBar: 100, lastExitAlertBar: 100,
  });
});

test("checkpoint writes retain the last complete generation on failure", () => {
  const store = new Map(), a = runtime(store);
  a.MultiAlertStates = [{timeframe: 1, observedBar: 400, pendingBar: 200, pendingExitBar: 300, lastEntryAlertBar: 0, lastExitAlertBar: 0}];
  assert.equal(a.SaveMultiAlertsCheckpoint(), true);
  a.MultiAlertStates[0].pendingBar = 250;
  a.failKey = ":1:entry1";
  assert.equal(a.SaveMultiAlertsCheckpoint(), false);
  assert.equal(store.get(a.MultiAlertResumeKey(0, "checkpoint")), 0,
    "a failed inactive-slot write leaves the previous checkpoint selected");
  assert(a.logs.some(x => x.includes("sauvegarde")));
  a.failKey = null;
  assert.equal(a.SaveMultiAlertsCheckpoint(), true);
  store.set(a.MultiAlertResumeKey(1, "entry1"), NaN);
  const b = runtime(store);
  b.MultiAlertStates = [{timeframe: 1}];
  assert.equal(b.RestoreMultiAlertsCheckpoint(), false);
  assert.equal(store.has(b.MultiAlertResumeKey(0, "checkpoint")), true,
    "failed recovery preserves the checkpoint marker");
});
