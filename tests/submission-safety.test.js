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
