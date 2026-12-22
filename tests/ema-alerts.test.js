const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");
const util = require("node:util");

const source = fs.readFileSync("MQL5/Include/SilentWolf/SilentWolfEmaAlerts.mqh", "utf8")
  .replace(/\r\n/g, "\n");
const code = source
  .replace("bool SwReadEmaAlertState(string &state)", "function SwReadEmaAlertState()")
  .replace("double values[3], previous;", "let values = [], previous;")
  .replace("string slopes[3];", "let slopes = [];")
  .replace("!SwRead(SwEma[i], 1, values[i])", "((temp = read(SwEma[i], 1)) === null || (values[i] = temp, false))")
  .replace("!SwRead(SwEma[i], 2, previous)", "((temp = read(SwEma[i], 2)) === null || (previous = temp, false))")
  .replace("state = StringFormat(", "state = StringFormat(")
  .replace("   return true;\n}\n\nvoid SwUpdateEmaAlerts()", "   resultState = state;\n   return true;\n}\n\nfunction SwUpdateEmaAlerts()")
  .replace("if(!SwReadEmaAlertState(state)", "if(!(SwReadEmaAlertState() && (state = resultState, true))")
  .replace(/\b(?:datetime|int|string)\s+/g, "var ");

function runtime() {
  const c = {
    SwEma: [0, 1, 2], INVALID_HANDLE: -1, SwNextHandleRetry: 100,
    _Symbol: "EURUSD", _Period: 1, TIME_DATE: 1, TIME_MINUTES: 2,
    values: [103, 102, 101], previous: [102, 101, 100],
    current: 200, closed: 100, accepted: true, messages: [], warnings: [],
    temp: 0, resultState: "", moving: false, missing: -1,
    read: (handle, shift) => handle === c.missing ? null :
      (shift === 1 ? c.values[handle] : c.previous[handle]),
    iTime: (_symbol, _period, shift) => shift === 1 ? c.closed : c.current,
    TimeLocal: () => 10, SwInitHandles: () => {},
    MultiAlertWarning: message => c.warnings.push(message),
    StringFormat: util.format, SwTimeframeName: () => "M5",
    TimeToString: time => String(time),
    EnqueueMultiAlert: message => { c.messages.push(message); return c.accepted; },
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  return c;
}

test("EMA alert tracks slopes and filter only after a baseline", () => {
  const c = runtime();
  c.SwUpdateEmaAlerts();
  assert.equal(c.messages.length, 0);
  assert.match(c.SwEmaAlertState, /50 HAUSSIER, 100 HAUSSIER, 200 HAUSSIER, filtre HAUSSIER/);
  c.SwUpdateEmaAlerts();
  assert.equal(c.messages.length, 0, "same candle is not checked twice");
  c.closed = 200; c.current = 300;
  c.values = [104, 103, 102]; c.previous = [103, 102, 101];
  c.SwUpdateEmaAlerts();
  assert.equal(c.messages.length, 0, "price changes with unchanged EMA state are not alerts");
  c.closed = 300; c.current = 400;
  c.values = [103, 104, 102]; c.previous = [102, 103, 101];
  c.SwUpdateEmaAlerts();
  assert.match(c.messages[0], /50 HAUSSIER, 100 HAUSSIER, 200 HAUSSIER, filtre NON ALIGNE/,
    "loss of ordering alerts even if all slopes stay bullish");
  c.closed = 400; c.current = 500;
  c.previous = [105, 102, 101];
  c.SwUpdateEmaAlerts();
  assert.match(c.messages[1], /50 BAISSIER, 100 HAUSSIER, 200 HAUSSIER, filtre NON ALIGNE, clôture 500/);
  c.SwUpdateEmaAlerts();
  assert.equal(c.messages.length, 2);
  c.closed = 500; c.current = 600;
  c.values = [101, 102, 103]; c.previous = [102, 103, 104];
  c.SwUpdateEmaAlerts();
  assert.match(c.messages[2], /filtre BAISSIER/);
  c.closed = 600; c.current = 700;
  c.previous = [101, 103, 104];
  c.SwUpdateEmaAlerts();
  assert.match(c.messages[3], /50 PLAT.*filtre NON ALIGNE/);
});

test("EMA alert retries missing data and a full notification queue", () => {
  const c = runtime();
  c.SwUpdateEmaAlerts();
  c.closed = 200; c.current = 300; c.missing = 1;
  c.SwUpdateEmaAlerts();
  assert.equal(c.SwEmaAlertBar, 100);
  assert.match(c.warnings.at(-1), /données EMA indisponibles/);
  c.missing = -1; c.accepted = false;
  c.previous = [104, 101, 100];
  c.SwUpdateEmaAlerts();
  assert.equal(c.SwEmaAlertBar, 100);
  const pending = c.SwEmaAlertPendingMessage;
  assert(pending);
  c.SwUpdateEmaAlerts();
  assert.equal(c.messages.at(-1), pending, "failed persistence retries the identical message");
  c.accepted = true;
  c.SwUpdateEmaAlerts();
  assert.equal(c.SwEmaAlertBar, 200);
  assert.equal(c.SwEmaAlertPendingMessage, "");
  const count = c.messages.length;
  c.SwUpdateEmaAlerts();
  assert.equal(c.messages.length, count, "accepted warning is not emitted again");
});

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const indicator = fs.readFileSync(path, "utf8");
  assert.match(indicator, /#include "\.\.\/\.\.\/Include\/SilentWolf\/SilentWolfEmaAlerts\.mqh"/);
  assert.match(indicator, /void OnTimer\(\)\s*\{\s*UpdateMultiAlerts\(\);\s*SwUpdateEmaAlerts\(\);/);
}
