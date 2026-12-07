const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const source = fs.readFileSync("MQL5/Indicators/SilentWolfMultiAlerts.mqh", "utf8");
const initStart = source.indexOf("bool InitMultiAlerts()");
const initEnd = source.indexOf("void ReleaseMultiAlerts()", initStart);
const initCode = source.slice(initStart, initEnd)
  .replace("bool InitMultiAlerts()", "function InitMultiAlerts()")
  .replace(/ENUM_TIMEFRAMES supported\[\] = \{([\s\S]*?)\};/, "let supported = [$1];")
  .replace("string names[];", "let names = [];")
  .replace(/StringTrimLeft\(names\[i\]\);/, "names[i] = names[i].trimStart();")
  .replace(/StringTrimRight\(names\[i\]\);/, "names[i] = names[i].trimEnd();")
  .replace(/StringToUpper\(names\[i\]\);/, "names[i] = names[i].toUpperCase();")
  .replace(/StringReplace\(configured, ("[^"]+"), ("[^"]+")\);/g,
    "configured = configured.split($1).join($2);")
  .replace(/\b(?:ENUM_TIMEFRAMES|string|int|bool)\s+/g, "let ");
const symbols = ["M1", "M2", "M3", "M4", "M5", "M6", "M10", "M12", "M15",
  "M20", "M30", "H1", "H2", "H3", "H4", "H6", "H8", "H12", "D1", "W1", "MN1"];
const init = {
  InpAlertTimeframes: "M5, m15 / H1;M5", MultiAlertStates: [], PERIOD_CURRENT: 0,
  INVALID_HANDLE: -1, _Period: 12, ArraySize: a => a.length, Print: () => {},
  StringSplit: (s, sep, out) => { out.push(...s.split(sep)); return out.length; },
  StringSubstr: (s, n) => s.slice(n), EnumToString: period => `PERIOD_${symbols[period - 1]}`,
  ArrayResize: (a, n) => { while (a.length < n) a.push({}); a.length = n; return n; },
};
symbols.forEach((s, i) => { init[`PERIOD_${s}`] = i + 1; });
vm.createContext(init);
vm.runInContext(initCode, init);
assert.equal(init.InitMultiAlerts(), true);
assert.deepEqual(init.MultiAlertStates.map(x => x.timeframe), [5, 9], "H1 chart monitors M5 and M15 without duplicates");
init.MultiAlertStates = [];
init.InpAlertTimeframes = "M5,BOGUS";
assert.equal(init.InitMultiAlerts(), false, "unsupported TFs are rejected");

const start = source.indexOf("void UpdateMultiAlerts()");
assert(start >= 0);
const body = source.slice(start)
  .replace("void UpdateMultiAlerts()", "function UpdateMultiAlerts()")
  .replace("double ready[1], buy[1], sell[1];", "let ready = [], buy = [], sell = [];")
  .replace(/\b(?:ENUM_TIMEFRAMES|datetime|int|bool)\s+/g, "let ");
const context = {
  MultiAlertStates: [{ timeframe: 5, handle: -1, observedBar: 0, pendingBar: 0 }],
  MultiAlertParameters: [1], _Symbol: "EURUSD", INVALID_HANDLE: -1,
  MQL_TESTER: 1, EMPTY_VALUE: Infinity, now: 100, ready: 1,
  buy: Infinity, sell: Infinity, readOk: true, alerts: [], warnings: [],
  ArraySize: a => a.length, MQLInfoInteger: () => false,
  iTime: () => context.now, iBarShift: () => 1,
  PrepareMultiAlertParameters: () => true, ResetLastError: () => {},
  IndicatorCreate: () => 42, IND_CUSTOM: 1,
  CopyBuffer: (_, buffer, shift, count, result) => {
    if (!context.readOk) return -1;
    result[0] = buffer === 7 ? context.ready : buffer === 0 ? context.buy : context.sell;
    return 1;
  },
  MathIsValidNumber: Number.isFinite, EnumToString: () => "PERIOD_M5",
  MultiAlertWarning: text => context.warnings.push(text),
  StringFormat: (_, side, symbol, tf) => `${side} ${symbol} ${tf}`,
  RaiseAlert: message => context.alerts.push(message),
};
vm.createContext(context);
vm.runInContext(body, context);

context.buy = 1;
context.UpdateMultiAlerts();
assert.deepEqual(context.alerts, [], "startup never replays an old signal");
assert.equal(context.MultiAlertStates[0].handle, 42, "reader is warmed before the next bar");
context.now = 200;
context.ready = 0;
context.UpdateMultiAlerts();
assert.equal(context.MultiAlertStates[0].pendingBar, 200);
context.ready = 1;
context.UpdateMultiAlerts();
context.UpdateMultiAlerts();
assert.deepEqual(context.alerts, ["achat EURUSD PERIOD_M5"], "pending signal is sent once");
context.now = 300;
context.buy = Infinity;
context.sell = 2;
context.readOk = false;
context.UpdateMultiAlerts();
context.readOk = true;
context.UpdateMultiAlerts();
assert.deepEqual(context.alerts, ["achat EURUSD PERIOD_M5", "vente EURUSD PERIOD_M5"]);
context.now = 400;
context.buy = 1;
context.sell = 2;
context.UpdateMultiAlerts();
assert.equal(context.alerts.length, 2, "contradictory buffers cannot generate an alert");
assert.match(context.warnings.at(-1), /contradictoires/);
context.now = 500;
context.buy = context.sell = Infinity;
context.UpdateMultiAlerts();
assert(context.warnings.some(w => /non évaluée/.test(w)), "a missed pending bar is reported");
context.now = 600;
context.buy = NaN;
context.UpdateMultiAlerts();
assert.equal(context.MultiAlertStates[0].pendingBar, 600, "invalid values remain pending");
assert.match(context.warnings.at(-1), /buffer invalide/);
context.buy = context.sell = Infinity;
context.UpdateMultiAlerts();
assert.equal(context.MultiAlertStates[0].pendingBar, 0, "a completed bar without a signal is consumed");

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const indicator = fs.readFileSync(path, "utf8");
  const inputs = [...indicator.matchAll(/^input\s+(?:\w+)\s+(\w+)\s*=/gm)].map(m => m[1]);
  assert.equal(inputs[0], "InpInternalBufferOnly");
  assert.equal(inputs[1], "InpInternalSourceChartId");
  assert.equal(inputs[36], "InpZoneHistoryKey");
  assert.equal(inputs[37], "InpAlertTimeframes");
  assert.equal(inputs[38], "InpInternalVisualAlerts");
  assert.match(indicator, /input string InpAlertTimeframes\s*=\s*"M5,M15,M30,H1,H4"/);
  assert.match(indicator, /if\(InpInternalBufferOnly\)\s*return INIT_SUCCEEDED;[\s\S]*?if\(!InitMultiAlerts\(\)\)/);
  assert.match(indicator, /if\(zonesChanged\)\s*ReleaseMultiAlerts\(\);/);
  assert.match(indicator, /if\(zonesReady && !ZoneHistoryObservationFailed\)\s*UpdateMultiAlerts\(\);/);
}
