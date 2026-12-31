const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const inlineModule = require("./inline-module");

const source = inlineModule("SilentWolfMultiAlerts").replace(/\r\n/g, "\n");
const warningStart = source.indexOf("void MultiAlertReaderWarning(");
const warningEnd = source.indexOf("\n#ifdef SW_ALERT_PUSH_SPLIT", warningStart);
assert(warningStart >= 0 && warningEnd > warningStart);
const warningCode = source.slice(warningStart, warningEnd)
  .replace("void MultiAlertReaderWarning(const int index, const bool exitRead, const string stage, const int error)",
    "function MultiAlertReaderWarning(index, exitRead, stage, error)")
  .replace(/\bdatetime\s+/g, "let ");
const diagnostic = {
  MultiAlertStates: [
    {timeframe: 1, handle: 10, readerWarningTime: 0, exitWarningTime: 0},
    {timeframe: 60, handle: 20, readerWarningTime: 0, exitWarningTime: 0},
  ],
  now: 100, messages: [],
  TimeLocal: () => diagnostic.now, EnumToString: String,
  BarsCalculated: handle => handle,
  Print: (...parts) => diagnostic.messages.push(parts.join("")),
};
vm.createContext(diagnostic);
vm.runInContext(warningCode, diagnostic);
diagnostic.MultiAlertReaderWarning(0, false, "lecture buffer achat", 4806);
diagnostic.MultiAlertReaderWarning(0, false, "ignored", 0);
diagnostic.MultiAlertReaderWarning(1, false, "lecture buffer vente", 4806);
diagnostic.MultiAlertReaderWarning(0, true, "sortie FI", 0);
assert.equal(diagnostic.messages.length, 3, "diagnostics are throttled per timeframe and alert type");
assert.match(diagnostic.messages[0], /lecture buffer achat.*barres calculées=10.*erreur=4806/);
assert.match(diagnostic.messages[1], /60.*lecture buffer vente/);
diagnostic.now = 160;
diagnostic.MultiAlertReaderWarning(0, false, "retry", 0);
assert.equal(diagnostic.messages.length, 4, "a persistent error is reported again after one minute");
const symbols = ["M1", "M2", "M3", "M4", "M5", "M6", "M10", "M12", "M15",
  "M20", "M30", "H1", "H2", "H3", "H4", "H6", "H8", "H12", "D1", "W1", "MN1"];
const configureStart = source.indexOf("bool SelectAllMultiAlertTimeframes()");
const initStart = source.indexOf("bool InitMultiAlerts()", configureStart);
const initEnd = source.indexOf("void ReleaseMultiAlerts()", initStart);
const initCode = source.slice(configureStart, initEnd)
  .replace("bool SelectAllMultiAlertTimeframes()", "function SelectAllMultiAlertTimeframes()")
  .replace("bool ConfigureMultiAlertTimeframes()", "function ConfigureMultiAlertTimeframes()")
  .replace("bool IsMultiAlertTimeframeSelected(const ENUM_TIMEFRAMES timeframe)",
    "function IsMultiAlertTimeframeSelected(timeframe)")
  .replace("bool InitMultiAlerts()", "function InitMultiAlerts()")
  .replace("string names[];", "let names = [];")
  .replace("string configured = InpAlertTimeframes;", "let configured = InpAlertTimeframes;")
  .replace("StringToUpper(configured);", "configured = configured.toUpperCase();")
  .replace('StringReplace(configured, " ", "");', 'configured = configured.replaceAll(" ", "");')
  .replace("StringTrimLeft(names[i]);", "names[i] = names[i].trimStart();")
  .replace("StringTrimRight(names[i]);", "names[i] = names[i].trimEnd();")
  .replace(/\b(?:ENUM_TIMEFRAMES|datetime|string|int|bool)\s+/g, "let ");
const init = {
  InpAlertTimeframes: "ALL", SelectedMultiAlertTimeframes: [], MultiAlertProgressDirty: false,
  MultiAlertStates: [], _Symbol: "EURUSD", INVALID_HANDLE: -1,
  ArraySize: a => a.length, Print: () => {},
  // Liste pilotée par le test : par défaut toutes les unités de temps
  // standard sont acceptées, comme la vraie fonction.
  unsupported: [],
  SwSupportsSignalTimeframe: period => !init.unsupported.includes(period),
  RestoreMultiAlertsCheckpoint: () => true,
  StringSplit: (s, sep, out) => { out.push(...s.split(String.fromCharCode(sep))); return out.length; },
  StringGetCharacter: s => s.charCodeAt(0),
  StringSubstr: (s, n, count) => s.slice(n, count === undefined ? undefined : n + count),
  EnumToString: period => `PERIOD_${symbols[period - 1]}`,
  ArrayResize: (a, n) => { while (a.length < n) a.push({}); a.length = n; return n; },
  iTime: () => 100,
};
symbols.forEach((s, i) => { init[`PERIOD_${s}`] = i + 1; });
init.SupportedMultiAlertTimeframes = symbols.map((_, i) => i + 1);
vm.createContext(init);
vm.runInContext(initCode, init);
assert.equal(init.ConfigureMultiAlertTimeframes(), true);
assert.equal(init.InitMultiAlerts(), true);
assert.deepEqual(init.MultiAlertStates.map(x => x.timeframe),
  symbols.map((_, i) => i + 1),
  "state slots preserve checkpoint compatibility across every standard timeframe");
assert.equal(init.SelectedMultiAlertTimeframes.length, symbols.length,
  "ALL retains every standard timeframe in the configured selection");
// Toutes les unités de temps standard sont éligibles aux alertes, H4, D1, W1 et
// MN1 comprises : l'éligibilité suit celle des signaux.
for (const name of symbols) {
  const period = init[`PERIOD_${name}`];
  assert.equal(init.IsMultiAlertTimeframeSelected(period), true,
    `${name} alert eligibility follows signal eligibility`);
}
init.InpAlertTimeframes = "m5, PERIOD_H1, M5";
assert.equal(init.ConfigureMultiAlertTimeframes(), true);
assert.deepEqual(Array.from(init.SelectedMultiAlertTimeframes), [5, 12],
  "comma-separated selections are case-insensitive, accept PERIOD_ names, and remove duplicates");
init.InpAlertTimeframes = "H4,H6,D1,W1,MN1";
assert.equal(init.ConfigureMultiAlertTimeframes(), true);
for (const name of ["H4", "H6", "D1", "W1", "MN1"])
  assert.equal(init.IsMultiAlertTimeframeSelected(init[`PERIOD_${name}`]), true,
    `${name} is selectable like any other timeframe`);
// L'éligibilité reste déléguée à SwSupportsSignalTimeframe : une unité qu'il
// refuse ne crée pas de lecteur et ses alertes en attente sont abandonnées.
init.unsupported = [init.PERIOD_H4, init.PERIOD_MN1];
assert.equal(init.IsMultiAlertTimeframeSelected(init.PERIOD_H4), false,
  "a timeframe refused for signals is refused for alerts");
init.MultiAlertStates = [];
init.RestoreMultiAlertsCheckpoint = () => {
  for (const state of init.MultiAlertStates) {
    state.pendingBar = 50;
    state.pendingExitBar = 60;
  }
  return true;
};
assert.equal(init.InitMultiAlerts(), true);
for (const name of ["H4", "MN1"]) {
  const state = init.MultiAlertStates.find(x => x.timeframe === init[`PERIOD_${name}`]);
  assert.equal(state.pendingBar, 0, `${name} pending entry is discarded`);
  assert.equal(state.pendingExitBar, 0, `${name} pending exit is discarded`);
  assert.equal(state.handle, -1, `${name} creates no reader`);
}
assert.equal(init.MultiAlertStates.find(x => x.timeframe === init.PERIOD_H6).pendingBar, 50,
  "an allowed explicitly selected timeframe retains its pending entries");
init.unsupported = [];
init.RestoreMultiAlertsCheckpoint = () => true;
init.InpAlertTimeframes = "M5,BOGUS";
assert.equal(init.ConfigureMultiAlertTimeframes(), false, "unknown timeframes are rejected");
assert.deepEqual(Array.from(init.SelectedMultiAlertTimeframes), [], "invalid input never leaves a partial selection");
init.InpAlertTimeframes = "";
assert.equal(init.ConfigureMultiAlertTimeframes(), true, "an empty setting safely means ALL");
assert.equal(init.SelectedMultiAlertTimeframes.length, symbols.length);
init.InpAlertTimeframes = "M5,M15";
assert.equal(init.ConfigureMultiAlertTimeframes(), true);
init.MultiAlertStates = [];
init.MultiAlertProgressDirty = false;
assert.equal(init.InitMultiAlerts(), true);
assert.deepEqual(Array.from(init.MultiAlertStates.slice(0, 2).map(x => x.observedBar)), [100, 100]);
assert.equal(init.MultiAlertProgressDirty, true,
  "inactive TF checkpoints are advanced so re-enabling them does not replay stale alerts");
init.MultiAlertStates = [];
init.ArrayResize = () => -1;
assert.equal(init.InitMultiAlerts(), false, "allocation errors are reported");

const queueStart = source.indexOf("#else\nbool EnqueueMultiAlert") + "#else\n".length;
const queueEnd = source.indexOf("\n#endif\nstring MultiAlertResumeKey(", queueStart);
const start = source.indexOf("void UpdateMultiAlerts()");
assert(queueStart > 0 && queueEnd > queueStart && start >= 0);
const updateEnd = source.indexOf("\nvoid QueueChartZoneChangeAlerts()", start);
const updateCode = source.slice(start, updateEnd)
  .replace("void UpdateMultiAlerts()", "function UpdateMultiAlerts()")
  .replace("double warmup[1];", "let warmup = [];")
  .replace(/\b(?:ENUM_TIMEFRAMES|datetime|int|bool)\s+/g, "let ");
// The fallback queue (no SW_ALERT_PUSH_SPLIT) holds no preprocessor branch of
// its own: its body is used as is.
function buildBody() {
  const text = source.slice(queueStart, queueEnd).replace(/\r\n/g, "\n");
  assert(!text.includes("#ifdef"), "the fallback queue must stay free of nested branches");
  return text
    .replace("bool EnqueueMultiAlert", "function EnqueueMultiAlert")
    .replace("void RemoveMultiAlert", "function RemoveMultiAlert")
    .replace("void DrainMultiAlerts()", "function DrainMultiAlerts()")
    .replace("void UpdateMultiAlerts()", "function UpdateMultiAlerts()")
    .replace(/\(const (?:string|int) /g, "(")
    .replace(/\bconst (?:int|ulong) /g, "let ")
    .replace(/\(ulong\)/g, "")
    .replace(/\bulong /g, "let ")
    .replace(/\bstring /g, "let ")
    .replace("double exitReady[1], exitValue[1];", "let exitReady = [], exitValue = [];")
    .replace("double ready[1], buy[1], sell[1];", "let ready = [], buy = [], sell = [];")
    .replace(/\b(?:ENUM_TIMEFRAMES|datetime|int|bool)\s+/g, "let ");
}
const body = buildBody();
const context = {
  MultiAlertStates: [
    { timeframe: 5, handle: -1, observedBar: 0, pendingBar: 0, pendingExitBar: 0 },
    { timeframe: 15, handle: -1, observedBar: 0, pendingBar: 0, pendingExitBar: 0 },
  ],
  SelectedMultiAlertTimeframes: [5], timeCalls: [], createCalls: [],
  MultiAlertParameters: [1], _Symbol: "EURUSD", INVALID_HANDLE: -1,
  MQL_TESTER: 1, EMPTY_VALUE: Infinity, now: 100, ready: 1,
  buy: Infinity, sell: Infinity, readOk: true, alerts: [], warnings: [],
  failedBuffer: -1,
  ArraySize: a => a.length, MQLInfoInteger: () => false,
  iTime: (_, period) => { context.timeCalls.push(period); return context.now; }, iBarShift: () => 1,
  PrepareMultiAlertParameters: () => true, ResetLastError: () => {}, GetLastError: () => 4806,
  IndicatorCreate: (_, period) => { context.createCalls.push(period); return 42; }, IND_CUSTOM: 1,
  CopyBuffer: (_, buffer, shift, count, result) => {
    if (!context.readOk || buffer === context.failedBuffer) return -1;
    result[0] = buffer === 4 ? 1 : buffer === 3 ? Infinity : buffer === 2 ? context.ready : buffer === 0 ? context.buy : context.sell;
    return 1;
  },
  MathIsValidNumber: Number.isFinite, EnumToString: () => "PERIOD_M5",
  MultiAlertWarning: text => context.warnings.push(text),
  MultiAlertReaderWarning: (i, exit, stage, error) =>
    context.warnings.push(`${i}:${exit}:${stage}:${error}`),
  StringFormat: (_, side, symbol, tf) => `${side} ${symbol} ${tf}`,
  RaiseAlert: message => context.alerts.push(message),
  MultiAlertQueue: [], MultiAlertSentTicks: [], tick: 10000, step: 2000,
  GetTickCount64: () => (context.tick += context.step), MULTI_ALERT_QUEUE_MAX: 64,
  MULTI_ALERT_MAX_PER_MINUTE: 8, MULTI_ALERT_MIN_GAP_MS: 1000,
  IsMultiAlertTimeframeSelected: period => context.SelectedMultiAlertTimeframes.includes(period),
  SaveMultiAlertsCheckpoint: () => true,
  ArrayResize: (a, n) => { while (a.length < n) a.push({}); a.length = n; return n; },
  Print: (...parts) => context.warnings.push(parts.join("")),
};
vm.createContext(context);
vm.runInContext(body, context);
vm.runInContext(updateCode, context);
context.UpdateMultiAlerts();
assert.deepEqual(context.timeCalls, [5], "disabled timeframes do not trigger even a series-time read");
assert.deepEqual(context.createCalls, [5], "only selected timeframes allocate internal readers");

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const indicator = fs.readFileSync(path, "utf8");
  assert.doesNotMatch(indicator, /\bvoid EnqueueMultiAlert\(/,
    "the queue declaration must agree with its boolean result");
  assert.match(indicator, /#property indicator_buffers\s+5/);
  assert.match(indicator, /#property indicator_plots\s+5/);
  for (const [index, buffer] of [[2, "SignalReadyBuffer"], [3, "ForceExitBuffer"], [4, "ForceExitReadyBuffer"]])
    assert.match(indicator, new RegExp(`SetIndexBuffer\\(${index}, ${buffer}, INDICATOR_DATA\\)`));
  for (let plot = 1; plot <= 5; ++plot)
    assert.match(indicator, new RegExp(`#property indicator_type${plot}\\s+DRAW_NONE`));
  assert.match(indicator, /for\(int plot = 2; plot < 5; \+\+plot\)[\s\S]*?ResetLastError\(\);[\s\S]*?PlotIndexSetInteger\(plot, PLOT_SHOW_DATA, false\)/);
  assert.match(indicator, /SwInitHandles\(\);/);
  const inputs = [...indicator.matchAll(/^input\s+(?:\w+)\s+(\w+)\s*=/gm)].map(m => m[1]);
  assert.equal(inputs[0], "InpInternalBufferOnly");
  assert(!inputs.includes("InpInternalSourceChartId"));
  assert(!inputs.includes("InpZoneHistoryKey"));
  assert(inputs.includes("InpAlertTimeframes"));
  assert(inputs.includes("InpInternalVisualAlerts"));
  assert(inputs.includes("InpElderEmaPeriod"));
  assert(!inputs.includes("InpPiercingBeforeHarami"));
  assert(!inputs.includes("InpStructureBreakMode"));
  assert(!inputs.some(name => name.indexOf("InpSMV") === 0),
    "les paramètres Smart Money Vision sont retirés");
  const elder = inputs.indexOf("InpElderEmaPeriod");
  assert.deepEqual(inputs.slice(elder, elder + 4), ["InpElderEmaPeriod", "InpForceIndexShortPeriod", "InpForceIndexTrendPeriod", "InpInternalReplayFrom"]);
  assert.match(indicator, /input string InpAlertTimeframes\s*=\s*"ALL"/);
  assert.match(indicator, /if\(InpInternalBufferOnly\)\s*return INIT_SUCCEEDED;[\s\S]*?if\(!InitMultiAlerts\(\)\)/);
  const onInit = indicator.slice(indicator.indexOf("int OnInit()"), indicator.indexOf("int OnCalculate("));
  const onCalculate = indicator.slice(indicator.indexOf("int OnCalculate("), indicator.indexOf("void OnChartEvent("));
  assert.match(onInit, /if\(!ConfigureMultiAlertTimeframes\(\)\)[\s\S]*?SelectAllMultiAlertTimeframes\(\)/,
    "invalid filter settings safely fall back to all alert timeframes");
  assert.doesNotMatch(onCalculate, /InpAlertTimeframes|IsMultiAlertTimeframeSelected/,
    "the multi-timeframe alert filter cannot gate chart signal calculation or display");
  assert.match(onInit, /SwInitHandles\(\);/,
    "internal readers initialize the same signal indicators");
  assert.equal((onCalculate.match(/if\(!InpInternalBufferOnly\)\s*\{[^{}]*SwRefreshInfo\(\);[^{}]*\}/g) || []).length, 2,
    "internal readers do not compute visual-only RSI, EMA and divergence information");
  assert.match(onCalculate, /if\(!InpInternalBufferOnly\)\s*\{[^{}]*SwRead\(SwRsi7\[0\]/,
    "internal readers do not fetch RSI for a message they do not send");
  assert.match(indicator, /void OnTimer\(\)\s*\{\s*UpdateMultiAlerts\(\);/);
  assert.match(source, /if\(!IsMultiAlertTimeframeSelected\(period\)\)\s*continue;/,
    "unselected timeframes do not run their alert readers");
}

// Visual inputs, including Elder Ray, must be copied to each internal reader.
const prepareStart = source.indexOf("bool PrepareMultiAlertParameters()");
const prepareEnd = source.indexOf("\nbool ProcessMultiAlertCursor(", prepareStart);
assert(prepareStart >= 0 && prepareEnd > prepareStart);
const prepareCode = source.slice(prepareStart, prepareEnd)
  .replace(/^#.*$/gm, "")
  .replace(/SW_READER_INT\((.*?), (TYPE_\w+)\)/g,
    "MultiAlertParameters[index].type = $2; MultiAlertParameters[index++].integer_value = $1;")
  .replace(/SW_READER_DOUBLE\((.*?)\)/g,
    "MultiAlertParameters[index].type = TYPE_DOUBLE; MultiAlertParameters[index++].double_value = $1;")
  .replace(/SW_READER_STRING\((.*?)\)/g,
    "MultiAlertParameters[index].type = TYPE_STRING; MultiAlertParameters[index++].string_value = $1;")
  .replace("bool PrepareMultiAlertParameters()", "function PrepareMultiAlertParameters()")
  .replace(/\bconst int\s+/g, "const ")
  .replace(/\b(?:int|bool|string)\s+/g, "let ")
  .replace(/StringReplace\(path, .*?\);/, 'path = path.replaceAll("/", String.fromCharCode(92));')
  .replace("StringToLower(lower);", "lower = lower.toLowerCase();");
const indicatorSource = fs.readFileSync("MQL5/Indicators/Forex/silentwolfforex.mq5", "utf8");
const parameterInputs = [...indicatorSource
  .matchAll(/^input\s+(?!group)(\w+)\s+(\w+)/gm)];
const readerCalls = [...source.slice(prepareStart, prepareEnd).matchAll(/^\s+SW_READER_(?:INT|DOUBLE|STRING)\(([^,\n)]+)/gm)].map(m => m[1]);
const declaredSlots = [...indicatorSource.matchAll(/^input\s+(?:group\s+"[^"]*"|(\w+)\s+(\w+)\s*=)/gm)]
  .map(m => m[1] ? {type: m[1], name: m[2]} : {type: "string", name: '""'});
const expectedCalls = declaredSlots.slice(0, declaredSlots.findIndex(slot => slot.name === "InpInternalReplayFrom") + 1)
  .map(slot => slot.name === "InpInternalBufferOnly" || slot.name === "InpInternalVisualAlerts" ? "true"
    : slot.name);
assert.deepEqual(readerCalls.slice(1), expectedCalls,
  "reader inputs preserve the declared order and use the visual parameters");
assert.equal(readerCalls.at(-1), "InpInternalReplayFrom");
const prepare = {
  MultiAlertParameters: [], IND_CUSTOM: 3, INVALID_HANDLE: -1,
  MQL_PROGRAM_PATH: 1, MQLInfoString: () => "C:\\Terminal\\MQL5\\Indicators\\SWT Indices\\silentwolfindices.ex5",
  ArraySize: value => value.length,
  ArrayResize: (value, size) => { while (value.length < size) value.push({}); value.length = size; return size; },
  MultiAlertWarning: () => {}, ChartID: () => 123,
  StringFind: (text, part) => text.indexOf(part),
  StringSubstr: (text, start) => text.slice(start), StringLen: text => text.length,
  ...Object.fromEntries(["TYPE_STRING", "TYPE_DATETIME", "TYPE_INT", "TYPE_LONG", "TYPE_DOUBLE", "TYPE_BOOL"].map(type => [type, type])),
};
for (const [, , name] of parameterInputs) prepare[name] = 7;
prepare.InpAlertTimeframes = "M15,H1";
prepare.InpForceIndexShortPeriod = 2;
prepare.InpForceIndexTrendPeriod = 13;
vm.createContext(prepare);
vm.runInContext(prepareCode, prepare);
assert.equal(prepare.PrepareMultiAlertParameters(), true);
assert.equal(prepare.MultiAlertParameters.length, expectedCalls.length + 1);
assert.equal(prepare.MultiAlertParameters[0].string_value, "SWT Indices\\silentwolfindices.ex5");
assert.equal(prepare.MultiAlertParameters[1].integer_value, true);
const slot = name => declaredSlots.findIndex(item => item.name === name) + 1;
assert.equal(prepare.MultiAlertParameters[slot("InpAlertTimeframes")].string_value, "M15,H1");
assert.equal(prepare.MultiAlertParameters[slot("InpInternalVisualAlerts")].integer_value, true);
assert.equal(prepare.MultiAlertParameters[slot("InpForceIndexShortPeriod") - 1].string_value, "",
  "the Force Index input group consumes an IndicatorCreate slot");
assert.deepEqual(Array.from(prepare.MultiAlertParameters.slice(slot("InpForceIndexShortPeriod"), slot("InpForceIndexTrendPeriod") + 1), p => p.integer_value), [2, 13],
  "internal readers inherit the visual Force Index periods");
const inputTypes = declaredSlots.slice(0, expectedCalls.length).map(({type}) =>
  type.startsWith("ENUM_") ? "TYPE_INT" : `TYPE_${type.toUpperCase()}`);
assert.deepEqual(Array.from(prepare.MultiAlertParameters.slice(1), p => p.type), inputTypes,
  "every reader argument uses the type declared by the indicator");
const syntheticInputs = [...fs.readFileSync("MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5", "utf8")
  .matchAll(/^input\s+(?!group)(\w+)\s+(\w+)/gm)];
const internalInputCount = parameterInputs.findIndex(m => m[2] === "InpInternalReplayFrom") + 1;
assert.deepEqual(syntheticInputs.slice(0, internalInputCount).map(m => m.slice(1)),
  parameterInputs.slice(0, internalInputCount).map(m => m.slice(1)),
  "both indicators expose the same internal reader inputs");
prepare.MultiAlertParameters.length = 0;
prepare.MQLInfoString = () => "C:\\other\\silentwolfindices.ex5";
assert.equal(prepare.PrepareMultiAlertParameters(), false, "an unknown indicator path is not guessed");

// Simultaneous multi-TF signals are paced instead of bursting into SendNotification.
context.alerts.length = 0;
context.tick = 100000;
context.step = 0;
for (let i = 0; i < 12; ++i) context.EnqueueMultiAlert(`m${i}`);
context.DrainMultiAlerts();
context.DrainMultiAlerts();
assert.deepEqual(context.alerts, ["m0"], "no burst: minimum gap between sends");
for (let i = 1; i < 12; ++i) { context.tick += 1000; context.DrainMultiAlerts(); }
assert.equal(context.alerts.length, 8, "per-minute cap holds the rest in memory");
assert.equal(context.MultiAlertQueue.length, 4);
context.tick += 60000;
context.DrainMultiAlerts();
assert.equal(context.alerts.at(-1), "m8", "queued alerts are sent in order once the window clears");
for (let i = 0; i < 70; ++i) context.EnqueueMultiAlert(`q${i}`);
assert.equal(context.MultiAlertQueue.length, 64, "queue is bounded");
assert.match(context.warnings.at(-1), /saturée/);

// Exercise the actual split-mode state machine with a shared durable-store stub.
const splitStart = source.indexOf("bool PersistStagedMultiAlert", source.indexOf("bool MultiAlertSave()"));
const splitEnd = source.indexOf("\n#else\nbool EnqueueMultiAlert", splitStart);
assert(splitStart > 0 && splitEnd > splitStart);
const splitCode = source.slice(splitStart, splitEnd)
  .replace("bool PersistStagedMultiAlert(const int stagingIndex)",
    "function PersistStagedMultiAlert(stagingIndex)")
  .replace("bool EnqueueMultiAlert", "function EnqueueMultiAlert")
  .replace("bool MultiAlertOldQueuedMessage(const string message, const datetime serverNow)",
    "function MultiAlertOldQueuedMessage(message, serverNow)")
  .replace("void DrainMultiAlerts()", "function DrainMultiAlerts()")
  .replace(/\(const string /g, "(")
  .replace(/\bMultiAlertPush item = MultiAlertQueue\[index\];/, "let item = {...MultiAlertQueue[index]};")
  .replace(/\b(?:datetime|int|bool|string)\s+/g, "let ");
function splitRuntime(store) {
  const r = {
    MultiAlertQueue: [], MultiAlertStaging: [], MultiAlertSentTimes: [],
    now: 1000, pushes: [], channels: [], logs: [], results: [], error: 4515,
    InpEnablePush: true, INVALID_HANDLE: -1, TERMINAL_NOTIFICATIONS_ENABLED: 1, MQL_TESTER: 2,
    MULTI_ALERT_QUEUE_MAX: 64, MULTI_ALERT_MAX_PER_MINUTE: 8,
    MULTI_ALERT_MAX_ATTEMPTS: 8, MULTI_ALERT_MAX_AGE_SECONDS: 900,
    ArraySize: a => a.length,
    ArrayResize: (a, n) => { while (a.length < n) a.push({}); a.length = n; return n; },
    MathMin: Math.min, StringSubstr: (s, a, n) => n === undefined ? s.slice(a) : s.slice(a, a + n),
    TimeLocal: () => r.now, ResetLastError: () => {}, GetLastError: () => r.error,
    TimeTradeServer: () => r.serverNow || 0,
    StringFind: (s, part) => s.indexOf(part), StringLen: s => s.length,
    StringToTime: s => s === "2026.12.16 07:20" ? 100 : s === "2026.12.17 09:45" ? 1900 : 0,
    TimeToString: time => time === 100 ? "2026.12.16 07:20" : "2026.12.17 09:45",
    TIME_DATE: 1, TIME_MINUTES: 2,
    MQLInfoInteger: () => r.tester === true,
    TerminalInfoInteger: () => r.enabled !== false,
    RaiseAlertWithoutPush: m => r.channels.push(m),
    MultiAlertWarning: m => r.logs.push(m), Print: (...p) => r.logs.push(p.join("")),
    MultiAlertLock: () => { if (store.locked) return -1; store.locked = true; return 1; },
    FileClose: () => { store.locked = false; },
    MultiAlertLoad: () => {
      if (store.corrupt) return false;
      r.MultiAlertQueue = structuredClone(store.queue);
      r.MultiAlertSentTimes = structuredClone(store.times);
      return true;
    },
    MultiAlertSave: () => {
      if (store.failBefore) return false;
      store.queue = structuredClone(r.MultiAlertQueue);
      store.times = structuredClone(r.MultiAlertSentTimes);
      if (store.failAfter) return false;
      return true;
    },
    SendNotification: m => {
      assert(store.locked, "reservation and send share the lock");
      r.pushes.push(m);
      if (store.crash) throw new Error("crash");
      return r.results.length ? r.results.shift() : true;
    },
  };
  vm.createContext(r);
  vm.runInContext(splitCode, r);
  return r;
}
const store = {queue: [], times: [], locked: false};
const a = splitRuntime(store), b = splitRuntime(store);
assert.equal(a.MultiAlertOldQueuedMessage("ENTRÉE achat : TEST, clôture 2026.12.16 07:20", 2000), true);
// Le préfixe testé est celui que SwReadEmaAlertSignal écrit réellement.
// « EMA : » ne correspondait à aucun message, si bien que les alertes EMA
// échappaient au filtre de péremption. L'assertion de source plus bas
// interdit aux deux de diverger à nouveau.
assert.equal(a.MultiAlertOldQueuedMessage(
  "EMA alignées + marubozu : TEST, clôture 2026.12.16 07:20", 2000), true);
assert.equal(a.MultiAlertOldQueuedMessage("EMA : TEST, clôture 2026.12.16 07:20", 2000), false,
  "un préfixe qui n'existe pas ne doit pas être reconnu");
assert.equal(a.MultiAlertOldQueuedMessage("ENTRÉE achat : TEST, clôture 2026.12.17 09:45", 2000), false);
assert.equal(a.MultiAlertOldQueuedMessage("ENTRÉE achat : TEST, clôture 2026.12.16 07:20", 0), false);
const distinctStore = {queue: [], times: [], locked: false};
const distinct = splitRuntime(distinctStore);
distinct.EnqueueMultiAlert("ENTRÉE achat : même figure, clôture 2026.12.16 07:20");
distinct.EnqueueMultiAlert("ENTRÉE achat : même figure, clôture 2026.12.17 09:45");
assert.equal(distinctStore.queue.length, 2, "distinct close times prevent signal deduplication");
distinct.serverNow = 2000;
distinct.DrainMultiAlerts();
assert.equal(distinctStore.queue.length, 1, "an old enriched signal expires from its close time");
assert.deepEqual(distinct.pushes, []);
a.EnqueueMultiAlert("a");
a.results = [false];
a.DrainMultiAlerts();
assert.deepEqual(a.channels, ["a"]);
assert.equal(store.queue.length, 1, "failed push is persisted for retry");
b.now += 4;
b.DrainMultiAlerts();
assert.deepEqual(b.pushes, [], "retry observes persisted backoff");
b.now++;
b.DrainMultiAlerts();
assert.deepEqual(b.pushes, ["a"], "another chart resumes the queued retry");
assert.deepEqual(b.channels, [], "other channels are not replayed");
assert.equal(store.queue.length, 0);

a.now = b.now;
store.locked = true;
assert.equal(a.EnqueueMultiAlert("b"), false);
assert.equal(a.MultiAlertStaging.length, 1, "contention retains local staging");
store.locked = false;
assert.equal(a.EnqueueMultiAlert("b"), true, "the pending cursor can retry persistence");
assert.equal(a.MultiAlertStaging.length, 0);
assert.equal(store.queue.length, 1, "shared rate limit prevents an immediate send");
b.now++;
b.DrainMultiAlerts();
assert.deepEqual(b.pushes, ["a", "b"]);

// An ambiguous save cannot result in staging being written twice.
a.now += 10;
store.failAfter = true;
assert.equal(a.EnqueueMultiAlert("uncertain"), false);
assert.equal(a.MultiAlertStaging.length, 1, "an ambiguous save retains its staging record");
store.failAfter = false;
assert.equal(a.EnqueueMultiAlert("uncertain"), true);
assert.equal(a.MultiAlertStaging.length, 0, "a confirmed saved copy removes staging without duplicating it");
 a.DrainMultiAlerts();
assert.equal(a.pushes.filter(x => x === "uncertain").length, 1);

// The durable reservation comes before the external call; crash does not replay it.
a.now += 10;
a.EnqueueMultiAlert("crash");
store.crash = true;
assert.throws(() => a.DrainMultiAlerts(), /crash/);
store.crash = false;
store.locked = false;
b.now = a.now + 1;
b.DrainMultiAlerts();
assert(!b.pushes.includes("crash"));
assert.deepEqual(a.channels.filter(x => x === "crash"), ["crash"]);

const paced = {queue: [], times: [], locked: false};
const p = splitRuntime(paced), q = splitRuntime(paced);
p.now = 2000;
for (let i = 0; i < 9; i++) p.EnqueueMultiAlert(`paced${i}`);
for (let i = 0; i < 9; i++) {
  p.now = q.now = 2000 + i;
  (i % 2 ? q : p).DrainMultiAlerts();
}
assert.equal(p.pushes.length + q.pushes.length, 8, "shared eight-per-minute cap");
assert.equal(paced.queue.length, 1);
q.now = 2060;
q.DrainMultiAlerts();
assert.equal(paced.queue.length, 0);
q.now = 2000;
q.EnqueueMultiAlert("clock");
q.DrainMultiAlerts();
assert.equal(paced.queue.length, 1, "backward clock movement fails closed");

const unavailable = {queue: [], times: [], locked: false};
const u = splitRuntime(unavailable);
for (let i = 0; i < u.MULTI_ALERT_QUEUE_MAX; ++i)
  assert.equal(u.EnqueueMultiAlert(`held${i}`), true);
assert.equal(u.EnqueueMultiAlert("overflow"), false);
assert(!u.channels.includes("overflow"), "a rejected staging entry cannot emit a duplicate local alert");
u.MultiAlertStaging.length = 0;
unavailable.queue = [];
unavailable.times = [];
u.MultiAlertQueue = [];
u.MultiAlertSentTimes = [];
u.channels.length = 0;
u.InpEnablePush = false;
u.EnqueueMultiAlert("channels only");
u.DrainMultiAlerts();
assert.deepEqual(u.channels, ["channels only"]);
assert.equal(unavailable.queue.length, 0);
u.InpEnablePush = true;
u.EnqueueMultiAlert("disabled terminal");
u.enabled = false;
u.DrainMultiAlerts();
assert.equal(unavailable.queue.length, 1, "temporarily disabled notifications leave the push queued");
assert.deepEqual(u.pushes, []);
u.enabled = true;
u.now++;
u.DrainMultiAlerts();
assert.deepEqual(u.pushes, ["disabled terminal"], "the queued push is sent after notifications return");
assert.equal(unavailable.queue.length, 0);
unavailable.failBefore = true;
assert.equal(u.EnqueueMultiAlert("persist fails"), false);
assert.deepEqual(u.pushes, ["disabled terminal"], "failed persistence does not send");
assert.equal(u.MultiAlertStaging.length, 1, "failed persistence retains the alert for retry");
unavailable.failBefore = false;
u.now++;
assert.equal(u.EnqueueMultiAlert("persist fails"), true);
u.DrainMultiAlerts();
assert.deepEqual(u.pushes, ["disabled terminal", "persist fails"],
  "the retained alert is sent after storage recovers");
assert.equal(u.MultiAlertStaging.length, 0);
unavailable.corrupt = true;
assert.equal(u.EnqueueMultiAlert("corrupt"), false);
u.DrainMultiAlerts();
assert.deepEqual(u.pushes, ["disabled terminal", "persist fails"], "unreadable store blocks delivery");
assert.equal(u.MultiAlertStaging.length, 1);
unavailable.corrupt = false;
assert.equal(u.EnqueueMultiAlert("corrupt"), true);
u.tester = true;
u.DrainMultiAlerts();
assert.equal(unavailable.queue.length, 1, "tester never consumes the live store");
u.MultiAlertStaging.length = 0;
u.EnqueueMultiAlert("tester");
assert.deepEqual(u.channels.slice(-1), ["tester"], "tester keeps the other channels");
assert.equal(u.MultiAlertStaging.length, 0, "tester does not accumulate unsendable pushes");
assert(u.logs.some(x => /testeur MT5/.test(x)));

const expiredStore = {queue: [], times: [], locked: false};
const expired = splitRuntime(expiredStore);
expired.EnqueueMultiAlert("obsolete");
expired.now += expired.MULTI_ALERT_MAX_AGE_SECONDS + 1;
expired.DrainMultiAlerts();
assert.equal(expiredStore.queue.length, 0, "expired pushes are deliberately dropped");
assert(expired.logs.some(x => /push expiré/.test(x)));
const replayStore = {queue: [], times: [], locked: false};
const replay = splitRuntime(replayStore);
replay.EnqueueMultiAlert("ENTRÉE achat : TEST, clôture 2026.12.16 07:20");
replay.serverNow = 2000;
replay.DrainMultiAlerts();
assert.equal(replayStore.queue.length, 0, "an old event already persisted is removed");
assert.deepEqual(replay.pushes, [], "a newly queued stale event is not sent");
replay.EnqueueMultiAlert("ENTRÉE achat : TEST, clôture 2026.12.17 09:45");
replay.DrainMultiAlerts();
assert.equal(replay.pushes.length, 1, "recent persisted events remain eligible");

// Current-TF and liquidity dispatchers enter the same store as multi-TF.
for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const indicator = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  const dispatcher = indicator.match(/void RaiseAlert\(const string message\)\s*\{[^}]*\}/)[0]
    .replace("void RaiseAlert(const string message)", "function RaiseAlert(message)");
  const shared = {queue: [], times: [], locked: false};
  const visual = splitRuntime(shared), monitor = splitRuntime(shared);
  vm.runInContext(dispatcher, visual);
  visual.results = [false];
  visual.RaiseAlert("current");
  visual.RaiseAlert("liquidity");
  monitor.EnqueueMultiAlert("multi-tf");
  monitor.DrainMultiAlerts();
  assert.deepEqual(visual.channels, ["current", "liquidity"]);
  assert.deepEqual(monitor.channels, ["multi-tf"]);
  assert.deepEqual(visual.pushes, ["current"], "all alert types share the send gap");
  assert.equal(shared.queue.length, 3);
  monitor.now += 1;
  monitor.DrainMultiAlerts();
  assert.deepEqual(monitor.pushes, ["liquidity"]);
  monitor.now += 1;
  monitor.DrainMultiAlerts();
  assert.deepEqual(monitor.pushes, ["liquidity", "multi-tf"]);
  monitor.now += 3;
  monitor.DrainMultiAlerts();
  assert.deepEqual(monitor.pushes, ["liquidity", "multi-tf", "current"]);
  assert.deepEqual(visual.channels, ["current", "liquidity"], "retry never replays other channels");
}

// Run the MQL snapshot encoder/parser with JS adapters for output parameters.
let snapshotCode = source.slice(source.indexOf("uint MultiAlertChecksum"),
  source.indexOf("bool MultiAlertRead("));
snapshotCode = snapshotCode.slice(0, snapshotCode.indexOf("bool MultiAlertNumber"))
  + snapshotCode.slice(snapshotCode.indexOf("string MultiAlertSnapshot"));
snapshotCode = snapshotCode
  .replace(/(?:uint|string|bool) (MultiAlertChecksum|MultiAlertEncode|MultiAlertSnapshot|MultiAlertParse)\(/g, "function $1(")
  .replace(/\(const (?:string|long) /g, "(")
  .replace("long &generation", "generation")
  .replace(/string fields\[\];/, "let fields = [];")
  .replace("== '|'", "== 124")
  .replace(/\((?:uint|long|int|datetime)\)/g, "")
  .replace(/\b(?:ulong|long|int|string)\s+/g, "let ")
  .replace("!MultiAlertNumber(StringSubstr(text, last + 1), checksum)",
    "!parseNum(StringSubstr(text, last + 1), v => checksum = v)")
  .replace(/!MultiAlertNumber\(fields\[pos\+\+\], (\w+)\)/g, "!parseNum(fields[pos++], v => $1 = v)")
  .replace("!MultiAlertDecode(fields[pos++], MultiAlertQueue[i].message)",
    "!decode(fields[pos++], v => MultiAlertQueue[i].message = v)");
const codec = {
  MultiAlertQueue: [{message: "É📈", attempts: 2, created: 1000, next: 1015}],
  MultiAlertSentTimes: [999, 1000], MULTI_ALERT_MAX_PER_MINUTE: 8,
  MULTI_ALERT_QUEUE_MAX: 64, MULTI_ALERT_MAX_ATTEMPTS: 8,
  ArraySize: a => a.length,
  ArrayResize: (a, n) => { while (a.length < n) a.push({}); a.length = n; return n; },
  StringLen: s => s.length, StringGetCharacter: (s, i) => s.charCodeAt(i),
  IntegerToString: String, StringSubstr: (s, start, n) => s.slice(start, n === undefined ? undefined : start + n),
  StringFormat: (_, n) => n.toString(16).toUpperCase().padStart(4, "0"),
  StringSplit: (s, _, out) => { out.push(...s.split("|")); return out.length; },
  parseNum: (s, set) => { if (!/^(0|[1-9]\d{0,17})$/.test(s)) return false; set(Number(s)); return true; },
  decode: (s, set) => {
    if (!/^(?:[0-9A-F]{4}){1,255}$/.test(s)) return false;
    const units = s.match(/.{4}/g).map(x => parseInt(x, 16));
    if (units.includes(0)) return false;
    set(String.fromCharCode(...units)); return true;
  },
};
vm.createContext(codec);
vm.runInContext(snapshotCode, codec);
const snapshot = codec.MultiAlertSnapshot(7);
codec.MultiAlertQueue = [];
codec.MultiAlertSentTimes = [];
assert.equal(codec.MultiAlertParse(snapshot, 0), true);
assert.equal(codec.MultiAlertQueue[0].message, "É📈");
assert.equal(codec.MultiAlertQueue[0].attempts, 2);
assert.deepEqual(codec.MultiAlertSentTimes, [999, 1000]);
assert.equal(codec.MultiAlertParse(snapshot.slice(0, -1), 0), false, "torn write is rejected");
assert.equal(codec.MultiAlertParse(snapshot.replace("1015", "1016"), 0), false, "checksum detects mutation");

// Exercise the real load decisions, adapting MQL output arguments to callbacks.
let loadCode = source.slice(source.indexOf("bool MultiAlertFileState("), source.indexOf("bool MultiAlertSave()\n{"));
loadCode = loadCode
  .replace("bool MultiAlertFileState(const string path, bool &exists)", "function MultiAlertFileState(path, setExists)")
  .replace("exists = FileIsExist(path);", "let exists = FileIsExist(path); setExists(exists);")
  .replace("bool MultiAlertSave();", "")
  .replace("bool MultiAlertLoad()", "function MultiAlertLoad()")
  .replace(/\b(?:bool|string|long)\s+/g, "let ")
  .replace(/MultiAlertFileState\((MULTI_ALERT_FILE[01]), (exists[01])\)/g, "MultiAlertFileState($1, v => $2 = v)")
  .replace(/MultiAlertRead\((MULTI_ALERT_FILE[01]), ([ab])\)/g, "MultiAlertRead($1, v => $2 = v)")
  .replace(/MultiAlertParse\((a|b), (ga|gb)\)/g, "MultiAlertParse($1, v => $2 = v)")
  .replace("MultiAlertParse(ga > gb ? a : b, ignored)", "MultiAlertParse(ga > gb ? a : b, v => ignored = v)");
function storageRuntime(files = {}) {
  const s = {
    files, error: 0, errors: {}, warnings: [], MultiAlertQueue: [], MultiAlertSentTimes: [],
    MULTI_ALERT_FILE0: "0", MULTI_ALERT_FILE1: "1",
    MultiAlertStorageObserved: false, MultiAlertObservedGeneration: 0, MultiAlertGeneration: 0,
    ResetLastError: () => { s.error = 0; }, GetLastError: () => s.error,
    FileIsExist: path => {
      if (Object.hasOwn(s.errors, path)) { s.error = s.errors[path]; return false; }
      if (!Object.hasOwn(s.files, path)) { s.error = 5019; return false; }
      return true;
    },
    MultiAlertRead: (path, set) => { if (s.files[path] === "bad") return false; set(s.files[path]); return true; },
    MultiAlertParse: (text, set) => { if (!/^[1-9]\d*$/.test(text)) return false; set(Number(text)); return true; },
    MultiAlertSave: () => {
      const generation = ++s.MultiAlertGeneration;
      s.files[generation % 2 ? "1" : "0"] = String(generation);
      s.MultiAlertStorageObserved = true;
      s.MultiAlertObservedGeneration = generation;
      return true;
    },
    MultiAlertWarning: message => s.warnings.push(message),
    ArrayResize: (a, n) => { a.length = n; return n; },
  };
  vm.createContext(s);
  vm.runInContext(loadCode, s);
  return s;
}
const fresh = storageRuntime();
assert.equal(fresh.MultiAlertLoad(), true);
assert.deepEqual(fresh.files, {"0": "2", "1": "1"}, "initialization creates both copies");
delete fresh.files["0"];
assert.equal(fresh.MultiAlertLoad(), false, "missing newer copy never rolls back");
assert.equal(storageRuntime({"1": "1"}).MultiAlertLoad(), false, "a missing copy blocks even after restart");
const disappeared = storageRuntime({"0": "2", "1": "3"});
assert.equal(disappeared.MultiAlertLoad(), true);
delete disappeared.files["0"];
delete disappeared.files["1"];
assert.equal(disappeared.MultiAlertLoad(), false, "both copies disappearing after observation block");
const rollback = storageRuntime({"0": "4", "1": "3"});
assert.equal(rollback.MultiAlertLoad(), true);
rollback.files["0"] = "2";
rollback.files["1"] = "1";
assert.equal(rollback.MultiAlertLoad(), false, "observed generation cannot go backwards");
for (const code of [0, 5004, 5018]) {
  for (const path of ["0", "1"]) {
    const inaccessible = storageRuntime({"0": "2", "1": "1"});
    inaccessible.errors[path] = code;
    assert.equal(inaccessible.MultiAlertLoad(), false, `access error ${code} on ${path} is not absence`);
  }
}
assert.equal(storageRuntime({"0": "2", "1": "bad"}).MultiAlertLoad(), false);
assert.equal(storageRuntime({"0": "4", "1": "1"}).MultiAlertLoad(), false, "nonconsecutive snapshots block");
assert.match(source, /if\(!MultiAlertSave\(\)\)[\s\S]*?SendNotification\(item\.message\)/);

// LE FILTRE DE PÉREMPTION ET LE MESSAGE D'ALERTE EMA DOIVENT PARLER DU MÊME
// PRÉFIXE. Le filtre testait « EMA : », qui n'existe dans aucun message : les
// alertes EMA échappaient donc à la péremption de quinze minutes, et une
// alerte restée dans la file pouvait être envoyée pour une bougie close depuis
// longtemps. Les deux fichiers sont relus ici pour qu'ils ne puissent plus
// diverger en silence.
const emaSource = fs.readFileSync("MQL5/Include/SilentWolf/SilentWolfEmaAlerts.mqh", "utf8");
const emaPrefix = /SwEmaAlertPendingMessage = StringFormat\("([^%"]+)/.exec(emaSource);
assert(emaPrefix, "le message d'alerte EMA doit être construit par StringFormat");
const stalePrefix = /StringFind\(message, "(EMA[^"]*)"\) != 0/.exec(source);
assert(stalePrefix, "le filtre de péremption doit tester un préfixe EMA");
assert(emaPrefix[1].startsWith(stalePrefix[1]),
  `le filtre teste "${stalePrefix[1]}" alors que le message commence par "${emaPrefix[1]}"`);
