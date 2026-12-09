const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const source = fs.readFileSync("MQL5/Experts/SWRobots.mq5", "utf8").replace(/\r\n/g, "\n");

function extract(name, type) {
  const start = source.indexOf(`${type} ${name}(`);
  assert.notEqual(start, -1, `${name} missing`);
  const open = source.indexOf("{", start);
  let end = open + 1, depth = 1;
  while (depth && end < source.length) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
    end++;
  }
  assert.equal(depth, 0);
  return source.slice(start, end);
}

function makeCheck() {
  let code = extract("SignalAlreadySubmitted", "ENUM_SW_SUBMISSION_CHECK")
    .replace("ENUM_SW_SUBMISSION_CHECK SignalAlreadySubmitted(const datetime signalTime, const ENUM_TIMEFRAMES timeframe)",
      "function SignalAlreadySubmitted(signalTime, timeframe)")
    .replace("SwJournalRecord record;", "let record = {};")
    .replace(/\((?:long|int|ulong)\)/g, "")
    .replace(/\b(?:datetime|string|int|long|ulong|bool)\s+/g, "let ")
    .replace(/(OrderGetInteger|OrderGetString)\((ORDER_\w+), (\w+)\)/g,
      "$1($2, value => $3 = value)")
    .replace(/(History(?:Order|Deal)Get(?:Integer|String))\((order|deal), (\w+), (\w+)\)/g,
      "$1($2, $3, value => $4 = value)");
  const context = {
    SW_SUBMISSION_UNKNOWN: 0, SW_SUBMISSION_ABSENT: 1, SW_SUBMISSION_PRESENT: 2,
    SW_ERROR_FILE_NOT_FOUND: 5019, InpMagicNumber: 77, _Symbol: "EURUSD",
    ORDER_MAGIC: "magic", ORDER_SYMBOL: "symbol", ORDER_COMMENT: "comment", ORDER_STATE: "state",
    DEAL_MAGIC: "magic", DEAL_SYMBOL: "symbol", DEAL_COMMENT: "comment", DEAL_ENTRY: "entry",
    ORDER_STATE_REJECTED: 9, DEAL_ENTRY_IN: 1,
    now: 200, historyOK: true, fileError: 5019, journal: null, journalRead: true,
    active: [], orders: [], deals: [], fail: "", messages: [], error: 0,
    TimeCurrent() { return context.now; },
    ResetLastError() { context.error = 0; },
    GetLastError() { return context.error; },
    HistorySelect() { return context.historyOK; },
    SignalComment: (time, tf) => `SWR:${time}:${tf}`,
    SignalJournalPath: () => "journal",
    FileIsExist() { context.error = context.fileError; return context.journal !== null; },
    ReadSignalJournal(_, result) {
      if (!context.journalRead) return false;
      Object.assign(result, context.journal);
      return true;
    },
    OrdersTotal: () => context.active.length,
    OrderGetTicket: i => context.active[i].ticket,
    HistoryOrdersTotal: () => context.orders.length,
    HistoryOrderGetTicket: i => context.orders[i].ticket,
    HistoryDealsTotal: () => context.deals.length,
    HistoryDealGetTicket: i => context.deals[i].ticket,
    Print: (...args) => context.messages.push(args.join("")),
  };
  function get(kind, item, property, assign) {
    if (context.fail === `${kind}.${property}`) return false;
    assign(item[property]);
    return true;
  }
  context.OrderGetInteger = context.OrderGetString = (p, assign) =>
    get("active", context.active[0], p, assign);
  context.HistoryOrderGetInteger = context.HistoryOrderGetString = (ticket, p, assign) =>
    get("order", context.orders.find(x => x.ticket === ticket), p, assign);
  context.HistoryDealGetInteger = context.HistoryDealGetString = (ticket, p, assign) =>
    get("deal", context.deals.find(x => x.ticket === ticket), p, assign);
  vm.createContext(context);
  vm.runInContext(code, context);
  return context;
}

test("unknown history, time and journal never become absent", () => {
  for (const change of [
    c => { c.now = 0; },
    c => { c.now = 99; },
    c => { c.historyOK = false; },
    c => { c.fileError = 5001; },
    c => { c.journal = {}; c.journalRead = false; },
    c => { c.journal = { signalTime: 101, timeframe: 5, positionId: 0 }; },
    c => { c.journal = { signalTime: 100, timeframe: 15, positionId: 0 }; },
  ]) {
    const c = makeCheck();
    change(c);
    assert.equal(c.SignalAlreadySubmitted(100, 5), c.SW_SUBMISSION_UNKNOWN);
    assert.ok(c.messages.length > 0);
  }
  const c = makeCheck();
  assert.equal(c.SignalAlreadySubmitted(0, 5), c.SW_SUBMISSION_UNKNOWN);
  assert.equal(c.SignalAlreadySubmitted(100, 5), c.SW_SUBMISSION_ABSENT);
  c.journal = { signalTime: 100, timeframe: 5, positionId: 4 };
  assert.equal(c.SignalAlreadySubmitted(100, 5), c.SW_SUBMISSION_PRESENT);
});

test("unreadable relevant order or deal properties fail closed", () => {
  const row = { ticket: 1, magic: 77, symbol: "EURUSD", comment: "SWR:100:5", state: 1, entry: 1 };
  for (const [collection, kind, props] of [
    ["active", "active", ["magic", "symbol", "comment"]],
    ["orders", "order", ["magic", "symbol", "comment", "state"]],
    ["deals", "deal", ["magic", "symbol", "comment", "entry"]],
  ]) {
    for (const prop of props) {
      const c = makeCheck();
      c[collection] = [{ ...row }];
      c.fail = `${kind}.${prop}`;
      assert.equal(c.SignalAlreadySubmitted(100, 5), c.SW_SUBMISSION_UNKNOWN, c.fail);
      assert.ok(c.messages.length > 0, c.fail);
    }
    const c = makeCheck();
    c[collection] = [{ ...row, ticket: 0 }];
    assert.equal(c.SignalAlreadySubmitted(100, 5), c.SW_SUBMISSION_UNKNOWN, kind);
    c[collection][0].ticket = 1;
    assert.equal(c.SignalAlreadySubmitted(100, 5), c.SW_SUBMISSION_PRESENT, kind);
  }
  const c = makeCheck();
  c.orders = [{ ...row, state: c.ORDER_STATE_REJECTED }];
  assert.equal(c.SignalAlreadySubmitted(100, 5), c.SW_SUBMISSION_ABSENT);
  c.orders[0].magic = 10;
  c.fail = "order.comment";
  assert.equal(c.SignalAlreadySubmitted(100, 5), c.SW_SUBMISSION_ABSENT);
});

test("pending and locked order paths retry unknown without processing or sending", () => {
  const pending = extract("ProcessPendingSignal", "void");
  assert.match(pending, /SW_SUBMISSION_UNKNOWN\)\s*\{\s*SchedulePendingSignalRetry\([^;]+;\s*return;/);
  assert.ok(pending.indexOf("SignalAlreadySubmitted(") < pending.indexOf("MarkSignalProcessed("));
  assert.ok(pending.indexOf("serverNow <= 0 || serverNow < pendingBarTime") < pending.indexOf("MarkSignalProcessed("));
  assert.match(pending, /signalDay <= 0 \|\| serverDay <= 0[\s\S]*?SchedulePendingSignalRetry\([^;]+;\s*return;/);
  const locked = extract("PlaceSignalOrderLocked", "bool");
  assert.match(locked, /SW_SUBMISSION_UNKNOWN\)\s*\{\s*retryable = true;\s*return false;/);
  assert.ok(locked.indexOf("SignalAlreadySubmitted(") < locked.indexOf("Trade.BuyLimit("));
  const capture = extract("CaptureMissedSignalHistory", "void");
  assert.match(capture, /SW_SUBMISSION_UNKNOWN\)\s*\{\s*retryRead = true;\s*break;/);
  assert.match(capture, /if\(!retryRead\)\s*TimeframeStates\[stateIndex\]\.missedScanEnabled = false;/);

  const pendingPrefix = pending.slice(0, pending.indexOf("   if(signalDay < serverDay)")) + '   return "continue";\n}';
  const pendingCode = pendingPrefix
    .replace("void ProcessPendingSignal(const int stateIndex)", "function ProcessPendingSignal(stateIndex)")
    .replace(/\b(?:ENUM_TIMEFRAMES|ENUM_SW_SUBMISSION_CHECK|datetime)\s+/g, "let ");
  const c = {
    SW_SUBMISSION_UNKNOWN: 0, SW_SUBMISSION_ABSENT: 1, SW_SUBMISSION_PRESENT: 2,
    TimeframeStates: [{ timeframe: 5, pendingSignalBarTime: 100, nextSignalReadAttemptMs: 0 }],
    result: 0, serverNow: 200, day: 1, retries: 0, processed: 0, messages: [],
    GetTickCount64: () => 10,
    SignalAlreadySubmitted: () => c.result,
    SchedulePendingSignalRetry: () => c.retries++,
    MarkSignalProcessed: () => c.processed++,
    TimeTradeServer: () => c.serverNow,
    TimeframeBarEndTime: () => 110,
    ServerDayStart: () => c.day,
    Print: (...args) => c.messages.push(args.join("")),
  };
  vm.createContext(c);
  vm.runInContext(pendingCode, c);
  assert.equal(c.ProcessPendingSignal(0), undefined);
  assert.equal(c.retries, 1);
  assert.equal(c.processed, 0);
  c.result = c.SW_SUBMISSION_ABSENT;
  for (const badTime of [0, 99]) {
    c.serverNow = badTime;
    c.ProcessPendingSignal(0);
    assert.equal(c.processed, 0);
  }
  c.serverNow = 200;
  c.day = 0;
  c.ProcessPendingSignal(0);
  assert.equal(c.processed, 0);
  assert.equal(c.retries, 4);
  c.day = 1;
  assert.equal(c.ProcessPendingSignal(0), "continue");
  c.result = c.SW_SUBMISSION_PRESENT;
  c.ProcessPendingSignal(0);
  assert.equal(c.processed, 1);
});

test("missed signal scan retains its cutoff while historical bars are unavailable", () => {
  const capture = extract("CaptureMissedSignalHistory", "void");
  const prefix = capture.slice(0, capture.indexOf("      int count =")) + "   }\n}";
  const code = prefix
    .replace("void CaptureMissedSignalHistory(const bool force = false)", "function CaptureMissedSignalHistory(force = false)")
    .replace(/static\s+/g, "")
    .replace(/\bconst\s+(?=(?:ulong|int|datetime|ENUM_TIMEFRAMES)\b)/g, "")
    .replace(/\b(?:ulong|int|datetime|ENUM_TIMEFRAMES)\s+/g, "let ");
  const c = {
    TimeframeStates: [{ timeframe: 5, missedScanEnabled: true, missedScanAfterTime: 100 }],
    TimeframeCount: 1, now: 1000, shift: -1, messages: [], _Symbol: "EURUSD",
    GetTickCount64: () => c.now, TerminalInfoInteger: () => true,
    TERMINAL_CONNECTED: 1, EnsureIndicatorHandle: () => true,
    iBarShift: () => c.shift, EnumToString: () => "M5",
    Print: (...args) => c.messages.push(args.join("")),
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  c.CaptureMissedSignalHistory(true);
  assert.equal(c.TimeframeStates[0].missedScanEnabled, true);
  assert.ok(c.messages.length > 0);
  c.shift = 2;
  c.CaptureMissedSignalHistory(true);
  assert.equal(c.TimeframeStates[0].missedScanEnabled, false);
});

test("first startup refuses to adopt an unavailable closed bar", () => {
  const init = extract("OnInit", "int");
  assert.match(init, /lastProcessedSignalTime = iTime\(_Symbol, timeframe, 1\);[\s\S]*?lastProcessedSignalTime <= 0[\s\S]*?return INIT_FAILED;[\s\S]*?SaveLastProcessedSignalTime/);
  assert.match(init, /GlobalVariableGet\(lastKey\);[\s\S]*?lastProcessedSignalTime <= 0[\s\S]*?return INIT_FAILED;/);
});

test("zone journal lock rejects stale or uncertain versions", () => {
  const code = extract("OpenSignalZoneHistory", "int")
    .replace("int OpenSignalZoneHistory(const double expectedVersion, bool &retryable)", "function OpenSignalZoneHistory(expectedVersion)")
    .replace(/\(double\)\(ulong\)expectedVersion/g, "Math.trunc(expectedVersion)")
    .replace(/\(ulong\)/g, "")
    .replace(/\b(?:string|int|ulong)\s+/g, "let ");
  const c = {
    INVALID_HANDLE: -1, SW_ZONE_KEY_PARAMETER: 37, _Symbol: "EURUSD",
    IndicatorConfig: Array.from({ length: 38 }, () => ({ string_value: "key" })),
    FILE_READ: 1, FILE_BIN: 2, FILE_COMMON: 4, ArraySize: value => value.length,
    MathIsValidNumber: Number.isFinite, SwZoneCoordinationPath: (symbol, key) => `${symbol}.${key}`,
    unblocked: true, failOpen: false, failSize: false, size: 96, error: 0, closed: 0,
    SwZoneHistoryUnblocked: () => c.unblocked,
    FileOpen: (path, flags) => {
      assert.equal(path, "EURUSD.key");
      assert.equal(flags, 7, "the journal must be opened exclusively without creating it");
      return c.failOpen ? -1 : 7;
    },
    ResetLastError: () => { c.error = 0; },
    GetLastError: () => c.error,
    FileSize: () => { if (c.failSize) c.error = 5001; return c.size; },
    FileClose: () => { c.closed++; }, Print() {},
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  assert.equal(c.OpenSignalZoneHistory(96), 7);
  assert.equal(c.OpenSignalZoneHistory(95), -1);
  assert.equal(c.retryable, false, "a changed journal invalidates rather than retries the old signal");
  assert.equal(c.closed, 1, "mismatched journal releases the lock");
  c.failSize = true;
  assert.equal(c.OpenSignalZoneHistory(96), -1);
  assert.equal(c.retryable, true, "an unreadable journal is retried");
  c.failSize = false;
  c.failOpen = true;
  assert.equal(c.OpenSignalZoneHistory(96), -1);
  c.failOpen = false;
  c.unblocked = false;
  assert.equal(c.OpenSignalZoneHistory(96), -1);
  assert.equal(c.retryable, true, "pending observations are retried");
  assert.equal(c.OpenSignalZoneHistory(-1), -1);
  assert.equal(c.OpenSignalZoneHistory(1.5), -1);
  assert.equal(c.OpenSignalZoneHistory(9007199254740992), -1);
  let checks = 0;
  c.SwZoneHistoryUnblocked = () => ++checks === 1;
  const closes = c.closed;
  assert.equal(c.OpenSignalZoneHistory(96), -1);
  assert.equal(c.retryable, true);
  assert.equal(c.closed, closes + 1, "a marker appearing after opening releases the lock");
  const pending = extract("ProcessPendingSignal", "void");
  assert.match(pending, /SW_BUFFER_ZONE_VERSION[\s\S]*SW_BUFFER_ZONE_VERSION[\s\S]*finalVersion != zoneVersion/);
  assert.match(pending, /pendingZoneVersion = zoneVersion/);
  const submit = extract("PlaceSignalOrderLocked", "bool");
  assert.ok(submit.indexOf("OpenSignalZoneHistory(zoneVersion, retryable)") < submit.indexOf("Trade.BuyLimit("));
  assert.ok(submit.indexOf("FileClose(zoneFile)", submit.indexOf("Trade.BuyLimit(")) > submit.indexOf("Trade.SellLimit("));
});

test("zone key parameter follows the indicator input layout", () => {
  for (const path of [
    "MQL5/Indicators/Forex/silentwolfforex.mq5",
    "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
  ]) {
    const indicator = fs.readFileSync(path, "utf8");
    const inputs = [...indicator.matchAll(/^input\s+\w+\s+(\w+)/gm)].map(match => match[1]);
    assert.equal(inputs.indexOf("InpZoneHistoryKey") + 1, 37, path);
    assert.match(indicator, /SignalZoneVersionBuffer\[1\] = \(double\)ZoneHistoryFileBytes;\s*SignalReadyBuffer\[1\]/);
  }
});

test("the source indicator must confirm the same ready zone version", () => {
  const code = extract("VisualZoneHistoryReady", "bool")
    .replace("bool VisualZoneHistoryReady(const double expectedVersion)", "function VisualZoneHistoryReady(expectedVersion)")
    .replace(/\b(?:string|int|double|bool)\s+/g, "let ")
    .replace(/ReadSignalBuffer\(handle, (SW_BUFFER_\w+), 1, (\w+)\)/g,
      "ReadSignalBuffer(handle, $1, value => $2 = value)");
  const c = {
    SW_BUFFER_READY: 7, SW_BUFFER_ZONE_VERSION: 8, SW_BUFFER_ZONE_WRITER: 9, EMPTY_VALUE: Infinity,
    INVALID_HANDLE: -1, names: ["silentwolfforex"], ready: 1, version: 96, writer: 1, released: 0,
    ChartIndicatorsTotal: () => c.names.length,
    ChartIndicatorName: (_, __, i) => c.names[i],
    ChartIndicatorGet: () => 10,
    ReadSignalBuffer: (_, buffer, assign) => { assign(buffer === 7 ? c.ready : buffer === 8 ? c.version : c.writer); return true; },
    IndicatorRelease: () => { c.released++; },
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  assert.equal(c.VisualZoneHistoryReady(96), true);
  c.ready = 0;
  assert.equal(c.VisualZoneHistoryReady(96), false);
  c.ready = 1;
  c.version = 97;
  assert.equal(c.VisualZoneHistoryReady(96), false);
  c.version = 96;
  c.writer = 0;
  assert.equal(c.VisualZoneHistoryReady(96), false, "an unowned or older source must not permit trading");
  c.names.push("silentwolfindices");
  assert.equal(c.VisualZoneHistoryReady(96), false);
  assert.equal(c.released, 4);
});

test("pending zone version survives restart and missing legacy versions fail closed", () => {
  const save = extract("SavePendingSignal", "bool")
    .replace("bool SavePendingSignal(const int stateIndex)", "function SavePendingSignal(stateIndex)")
    .replace(/\(double\)/g, "")
    .replace(/\b(?:string|bool)\s+/g, "let ");
  const restore = extract("RestorePendingSignal", "bool")
    .replace("bool RestorePendingSignal(const int stateIndex)", "function RestorePendingSignal(stateIndex)")
    .replace(/GlobalVariableGet\((PendingSignalKey\(stateIndex, "\w+"\)), (\w+)\)/g,
      "GlobalVariableGet($1, value => $2 = value)")
    .replace(/\(double\)\(datetime\)signalTime/g, "Math.trunc(signalTime)")
    .replace(/\((?:datetime|int)\)/g, "")
    .replace(/\b(?:string|double|datetime)\s+/g, "let ");
  const vars = new Map();
  const c = {
    EMPTY_VALUE: Number.MAX_VALUE, MathIsValidNumber: Number.isFinite,
    TimeframeStates: [{ timeframe: 5, pendingSignalBarTime: 100, pendingSignalDirection: 1,
      pendingEntry: 100, pendingStop: 98, pendingTp1: 104, pendingTp2: 106,
      pendingForce: 80, pendingZoneVersion: 96, lastProcessedSignalTime: 90 }],
    PendingSignalKey: (_, field) => field,
    GlobalVariableCheck: key => vars.has(key),
    GlobalVariableSet: (key, value) => { vars.set(key, value); return 1; },
    GlobalVariableGet: (key, assign) => {
      if (assign === undefined) return vars.get(key);
      if (!vars.has(key)) return false;
      assign(vars.get(key)); return true;
    },
    GlobalVariablesFlush() {}, EnumToString: String, Print() {},
  };
  vm.createContext(c);
  vm.runInContext(save + "\n" + restore, c);
  assert.equal(c.SavePendingSignal(0), true);
  c.TimeframeStates[0].pendingZoneVersion = -1;
  assert.equal(c.RestorePendingSignal(0), true);
  assert.equal(c.TimeframeStates[0].pendingZoneVersion, 96);
  vars.delete("ZONE");
  assert.equal(c.RestorePendingSignal(0), true);
  assert.equal(c.TimeframeStates[0].pendingZoneVersion, -1,
    "old prepared signals have no trusted zone version");
});
