// Exercise the shared alert dispatcher with simulated terminal responses.
const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  const alertInclude = '#include "../../Include/SilentWolf/SilentWolfMultiAlerts.mqh"';
  assert.equal(source.split(alertInclude).length - 1, 1);
  assert.equal((source.replace(alertInclude, "").match(/\bRaiseAlert\(message\);/g) || []).length, 0,
    "entry notifications are dispatched by the replay reader");
  const exitStart = source.indexOf("if(LastExitProcessedBarTime != time[confirmationIndex])");
  const entryStart = source.indexOf("// P3 (a) + C-R1", exitStart);
  assert(exitStart >= 0 && entryStart > exitStart);
  assert.match(source.slice(entryStart), /if\(!IndicatorDataPending && currentBarEntrySignal/);
  let exitBlock = source.slice(exitStart, entryStart);
  assert(!exitBlock.includes("RaiseAlert("));
  assert.match(source.slice(entryStart), /MultiAlertChartEntryMessage = StringFormat\("ENTRÉE/);
  exitBlock = exitBlock.replace(
    /FindConfirmedSignal\(confirmationIndex, rates_total,[\s\S]*?alertStopPrice\)/,
    "((direction = exitDirection), confirmedPatternResult)");
  assert(!exitBlock.includes("FindConfirmedSignal("));
  exitBlock = exitBlock.replace(/\b(?:int|string|double|bool)\s+/g, "let ");
  const exitContext = {
    LastExitProcessedBarTime: 0, time: [0, 100], confirmationIndex: 1,
    ActiveSignalDirection: 1, ActiveSignalTime: 50, exitDirection: -1,
    confirmedPatternResult: true, IndicatorDataPending: true,
  };
  vm.runInNewContext(exitBlock, exitContext);
  assert.equal(exitContext.ActiveSignalDirection, 1);
  assert.equal(exitContext.LastExitProcessedBarTime, 0);
  exitContext.IndicatorDataPending = false;
  vm.runInNewContext(exitBlock, exitContext);
  assert.equal(exitContext.ActiveSignalDirection, 0);
  assert.equal(exitContext.ActiveSignalTime, 0);
  assert.equal(exitContext.LastExitProcessedBarTime, 100);
  exitContext.ActiveSignalDirection = 1;
  exitContext.ActiveSignalTime = 50;
  vm.runInNewContext(exitBlock, exitContext);
  assert.equal(exitContext.ActiveSignalDirection, 1);

  const alertStart = source.indexOf("if(!IndicatorDataPending && currentBarEntrySignal", entryStart);
  const alertEnd = source.indexOf("\n   if(latestSignalIndex >= 1 && !InpInternalBufferOnly)", alertStart);
  assert(alertStart >= 0 && alertEnd > alertStart);
  const alertBlock = source.slice(alertStart, alertEnd)
    .replace(/\(ENUM_TIMEFRAMES\)/g, "")
    .replace(/\b(?:int|string|double|bool)\s+/g, "let ");
  const alertContext = {
    IndicatorDataPending: false, ContextDataPending: true, currentBarEntrySignal: true,
    EntryAlertArmedBarTime: 100, LastEntryAlertBarTime: 0,
    LastExitProcessedBarTime: 0, time: [0, 100], confirmationIndex: 1,
    LatestSignalTime: 100, LatestSignalStatus: "n/d (HISTORIQUE)",
    LatestSignalDirection: 1, ActiveSignalDirection: 0, ActiveSignalTime: 0,
    InpInternalBufferOnly: false, currentBarEntryDirection: 1,
    InpAlertOnZoneChange: false, newBar: false, firstCalculation: false,
    MultiAlertChartEntryTime: 0, MultiAlertChartEntryDirection: 0, MultiAlertChartEntryMessage: "",
    currentBarEntryName: "Marteau", currentBarEntryPatternIndex: 2,
    EMPTY_VALUE: Infinity, SwRsi7: [0], SwRsi14: [1], _Symbol: "TEST", _Period: 1,
    SwLatestDiv7: "AUCUN", SwLatestDiv14: "AUCUN",
    SwRead: () => false, SignalCanBeTracked: () => false,
    SignalDisplayName: name => name, IsRsiStrengthened: () => false,
    DoubleToString: String, EnumToString: () => "PERIOD_M1",
    StringFormat: () => "entry", messages: [],
    RaiseAlert: message => alertContext.messages.push(message),
  };
  vm.runInNewContext(alertBlock, alertContext);
  vm.runInNewContext(alertBlock, alertContext);
  assert.equal(alertContext.MultiAlertChartEntryMessage, "entry",
    "an informational-context failure does not suppress a valid entry message");
  assert.equal(alertContext.MultiAlertChartEntryTime, 100);
  alertContext.IndicatorDataPending = true;
  alertContext.EntryAlertArmedBarTime = alertContext.time[1] = 200;
  vm.runInNewContext(alertBlock, alertContext);
  assert.equal(alertContext.MultiAlertChartEntryTime, 100,
    "a required signal-data failure does not prepare an alert");

  const start = source.indexOf("void RaiseAlert(");
  assert(start >= 0);
  const open = source.indexOf("{", start);
  let depth = 1, end = open + 1;
  for (; depth && end < source.length; end++) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
  }
  assert.equal(depth, 0);
  const body = source.slice(start, end)
    .replace("void RaiseAlert(const string message)", "function RaiseAlert(message)")
    .replace(/\bdatetime\s+/g, "let ");
  const context = {
    calls: [],
    EnqueueMultiAlert: message => context.calls.push(["enqueue", message]),
    DrainMultiAlerts: () => context.calls.push(["drain"]),
  };
  vm.createContext(context);
  vm.runInContext(body, context);
  context.RaiseAlert("entry");
  assert.deepEqual(context.calls, [["enqueue", "entry"], ["drain"]]);
  assert(!body.includes("SendNotification"));
  assert(!body.includes("RaiseAlertWithoutPush"));
  console.log(path + ": alert cases passed");
}
