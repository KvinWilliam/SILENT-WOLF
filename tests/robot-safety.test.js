const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const source = fs.readFileSync("MQL5/Experts/SWRobots.mq5", "utf8").replace(/\r\n/g, "\n");

function extract(name, type) {
  const start = source.indexOf(`${type} ${name}(`);
  assert.notEqual(start, -1, name);
  const open = source.indexOf("{", start);
  let end = open + 1, depth = 1;
  while (depth) {
    assert.ok(end < source.length, name);
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
    end++;
  }
  return source.slice(start, end);
}

test("position management runs before potentially costly history scans", () => {
  const code = extract("RunCycle", "void")
    .replace("void RunCycle()", "function RunCycle()")
    .replace(/\b(?:bool|int)\s+/g, "let ");
  const calls = [];
  const c = {
    ready: true, LegacyStateManagementOnly: false, TimeframeCount: 2,
    ConnectedAndReady: () => { calls.push("connection"); return c.ready; },
    CancelPendingOrdersWhenPaused: () => calls.push("cancel"),
    ManageOpenPositions: () => calls.push("manage"),
    CaptureMissedSignalHistory: () => calls.push("history"),
    SyncActiveSignalMarker: () => calls.push("marker"),
    PollClosedBar: i => calls.push(`poll${i}`),
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  c.RunCycle();
  assert.deepEqual(calls, ["connection", "cancel", "manage", "history", "marker", "poll0", "poll1"]);
  calls.length = 0;
  c.ready = false;
  c.RunCycle();
  assert.deepEqual(calls, ["connection", "history", "marker"], "offline bookkeeping still runs");
  calls.length = 0;
  c.ready = true;
  c.LegacyStateManagementOnly = true;
  c.RunCycle();
  assert.deepEqual(calls, ["connection", "cancel", "manage", "history", "marker"],
    "legacy state keeps position management but disables new signal processing");
});

test("legacy instance state enables management-only mode without copying ambiguous keys", () => {
  const fn = extract("HasLegacyInstanceState", "bool")
    .replace("bool HasLegacyInstanceState()", "function HasLegacyInstanceState()")
    .replace(/\b(?:int|string)\s+/g, "let ");
  const c = {
    keys: [],
    GlobalVariablesTotal: () => c.keys.length,
    GlobalVariableName: i => c.keys[i],
    LegacyInstancePrefix: () => "I.123.77.42.",
    StringFind: (s, prefix) => s.indexOf(prefix),
  };
  vm.createContext(c);
  vm.runInContext(fn, c);
  assert.equal(c.HasLegacyInstanceState(), false);
  for (const key of ["I.123.77.42.5.LAST", "I.123.77.42.15.P.READY",
    "I.123.77.42.0.MISSED.READY", "I.123.77.42.50.LAST"]) {
    c.keys = [key];
    assert.equal(c.HasLegacyInstanceState(), true, key);
  }
  c.keys = ["I2.scope.77.42.5.LAST", "I.123.77.420.5.LAST"];
  assert.equal(c.HasLegacyInstanceState(), false);
  const init = extract("OnInit", "int");
  assert.ok(init.indexOf("HasLegacyInstanceState()") < init.indexOf("SaveLastProcessedSignalTime(i)"));
  assert.match(init, /LegacyStateManagementOnly = HasLegacyInstanceState\(\)/);
  assert.match(init, /mode gestion seule activé/);
  const migration = init.slice(init.indexOf("LegacyStateManagementOnly ="),
    init.indexOf("if(!EnsureSignalJournalDirectory())"));
  assert.doesNotMatch(migration, /return INIT_FAILED;/);
  assert.match(extract("RunCycle", "void"), /if\(!ready \|\| LegacyStateManagementOnly\)\s*return;/);
});

test("persistent keys and both locks use the server and account scope", () => {
  const scope = extract("AccountScope", "string");
  assert.match(scope, /ACCOUNT_SERVER/);
  assert.match(scope, /ACCOUNT_LOGIN/);
  for (const name of ["InstanceKey", "PositionStateKey", "TradeLockKey", "PortfolioRiskLockKey"]) {
    assert.match(extract(name, "string"), /AccountScope\(\)/, name);
  }
  const restore = extract("RestorePositionState", "bool");
  assert.match(restore, /ReadSignalJournal\([\s\S]*?record\.positionId == positionId/);
  assert.match(restore, /HistorySelectByPosition\(positionId\)/);
  assert.match(restore, /CopySignalStateToPosition\(/);
  assert.match(extract("ValidJournalRecord", "bool"), /record\.server\[i\] != serverChar/);
});

test("account scope separates same login across servers and different accounts", () => {
  const code = extract("AccountScope", "string")
    .replace("string AccountScope()", "function AccountScope()")
    .replace(/\bstring\s+/g, "let ")
    .replace("ulong hash = 1469598103934665603;", "let hash = 1469598103934665603n;")
    .replace("hash = hash * 10 + 7;", "hash = BigInt.asUintN(64, hash * 10n + 7n);")
    .replace(/\bint i\b/g, "let i")
    .replace("hash = (hash ^ (ulong)StringGetCharacter(identity, i)) * 1099511628211;",
      "hash = BigInt.asUintN(64, (hash ^ BigInt(StringGetCharacter(identity, i))) * 1099511628211n);");
  const c = {
    server: "broker-a", login: 123,
    ACCOUNT_SERVER: 1, ACCOUNT_LOGIN: 2,
    AccountInfoString: () => c.server, AccountInfoInteger: () => c.login,
    IntegerToString: String, StringLen: s => s.length, StringGetCharacter: (s, i) => s.charCodeAt(i),
    CompactUnsigned: value => value.toString(36).toUpperCase(),
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  const original = c.AccountScope();
  c.server = "broker-b";
  assert.notEqual(c.AccountScope(), original);
  c.server = "broker-a";
  c.login = 124;
  assert.notEqual(c.AccountScope(), original);
  c.login = 123;
  assert.equal(c.AccountScope(), original);
});

test("partial eligibility uses the actual broker-aligned remaining volume", () => {
  const normalize = extract("NormalizeVolumeDown", "double")
    .replace("double NormalizeVolumeDown(const double volume)", "function NormalizeVolumeDown(volume)")
    .replace(/\bdouble\s+/g, "let ");
  const partialTarget = extract("PartialTargetVolume", "double")
    .replace("double PartialTargetVolume(const double volume)", "function PartialTargetVolume(volume)")
    .replace(/\bdouble\s+/g, "let ");
  const valid = extract("HasValidPartialVolume", "bool")
    .replace("bool HasValidPartialVolume(const double volume)", "function HasValidPartialVolume(volume)")
    .replace(/\bdouble\s+/g, "let ");
  const c = {
    step: 0.01, minimum: 0.01, InpTp1ClosePercent: 50,
    SYMBOL_VOLUME_MIN: 1, SYMBOL_VOLUME_STEP: 2,
    SymbolInfoDouble: (_, prop) => prop === 1 ? c.minimum : c.step,
    _Symbol: "EURUSD", MathIsValidNumber: Number.isFinite,
    MathFloor: Math.floor, MathCeil: Math.ceil, MathMax: Math.max, MathMin: Math.min,
    MathAbs: Math.abs, MathRound: Math.round,
    NormalizeDouble: (v, digits) => Number(v.toFixed(digits)),
  };
  vm.createContext(c);
  vm.runInContext(normalize + "\n" + partialTarget + "\n" + valid, c);
  assert.equal(c.HasValidPartialVolume(0.03), true);
  assert.equal(c.NormalizeVolumeDown(0.03 * 0.5), 0.01);
  assert.equal(c.PartialTargetVolume(0.03), 0.01, "ties keep the smaller closure");
  c.InpTp1ClosePercent = 60;
  assert.equal(c.PartialTargetVolume(0.03), 0.02, "the closest tradable volume is chosen");
  c.InpTp1ClosePercent = 99;
  assert.equal(c.PartialTargetVolume(0.03), 0.02, "a minimum tradable position remains");
  c.InpTp1ClosePercent = 1;
  assert.equal(c.PartialTargetVolume(0.03), 0.01, "the closure respects the minimum");
  c.InpTp1ClosePercent = NaN;
  assert.equal(c.PartialTargetVolume(0.03), 0);
  c.InpTp1ClosePercent = 50;
  assert.equal(c.HasValidPartialVolume(0.01), false);
  assert.equal(c.HasValidPartialVolume(0.025), false);
  c.minimum = 0;
  assert.equal(c.HasValidPartialVolume(0.03), false);
  c.minimum = 0.01;
  c.step = 0;
  assert.equal(c.HasValidPartialVolume(0.03), false);
  c.step = 0.01;
  for (let units = 2; units <= 30; units++) {
    for (let percent = 1; percent < 100; percent++) {
      c.InpTp1ClosePercent = percent;
      const target = c.PartialTargetVolume(units * c.step);
      const desired = units * c.step * percent / 100;
      for (let candidate = 1; candidate < units; candidate++)
        assert.ok(Math.abs(target - desired) <= Math.abs(candidate * c.step - desired) + 1e-10,
          `nearest valid volume: ${units} steps at ${percent}%`);
    }
  }
  const manage = extract("ManagePartialTarget", "void");
  assert.match(manage, /remaining = currentVolume - partialVolume/);
  assert.match(manage, /clôture TP1 impossible[\s\S]*?TP2 serveur conservé/);
});

test("server TP2 remains installed with diagnostic logs", () => {
  const order = extract("PlaceSignalOrderLocked", "bool");
  assert.match(order, /finalTarget = hasSecondTarget \? tp2 : tp1/);
  assert.match(order, /Trade\.BuyLimit\(volume, entry, _Symbol, stop, finalTarget/);
  assert.match(order, /Trade\.SellLimit\(volume, entry, _Symbol, stop, finalTarget/);
  assert.match(order, /TP2 reste sur le serveur et peut être exécuté en premier/);
  assert.match(order, /volume %.8f, entrée %/);
  assert.match(order, /ResultRetcodeDescription\(/);
  assert.match(extract("ReadSignalJournal", "bool"), /Print\([^;]*\bpath\b/);
  assert.match(extract("WriteSignalJournal", "bool"), /Print\([^;]*\bpath\b/);
});

test("Elder information does not gate order submission", () => {
  const order = extract("PlaceSignalOrderLocked", "bool");
  assert.match(order, /if\(!RefreshIndicatorConfiguration\(\)\)[\s\S]*?retryable = true;\s*return false;/);
  assert.doesNotMatch(order, /IndicatorConfig\[(?:40|43)\]|ElderSpreadAllowed/);
  assert.match(order, /entry >= tick\.ask[\s\S]*?entry <= tick\.bid/);
});

test("visual configuration copies Elder and existing alert fields, but not sessions", () => {
  const indicator = fs.readFileSync("MQL5/Indicators/Forex/silentwolfforex.mq5", "utf8");
  const schema = [...indicator.matchAll(/^input\s+(?!group)(\w+)\s+(\w+)/gm)]
    .slice(0, 39)
    .map(([, type]) => type.startsWith("ENUM_") ? "TYPE_INT" : `TYPE_${type.toUpperCase()}`);
  const types = ["TYPE_STRING", ...schema, "TYPE_BOOL", "TYPE_INT", "TYPE_INT", "TYPE_INT"];
  const param = type => ({ type, integer_value: 0, double_value: 0, string_value: "" });
  let code = extract("RefreshIndicatorConfiguration", "bool")
    .replace("bool RefreshIndicatorConfiguration()", "function RefreshIndicatorConfiguration()")
    .replace("MqlParam parameters[];", "let parameters = [];")
    .replace(/ENUM_DATATYPE types\[\] = \{([\s\S]*?)\};/, "let types = [$1];")
    .replace(/\bENUM_INDICATOR kind = IND_CUSTOM;/, "let kind = IND_CUSTOM;")
    .replace(/\b(?:int|string|bool|datetime)\s+/g, "let ")
    .replace(/StringReplace\(path, .*?\);/, 'path = path.replaceAll("/", String.fromCharCode(92));')
    .replace("StringToLower(lowerPath);", "lowerPath = lowerPath.toLowerCase();");
  const c = {
    SW_SOURCE_AUTO: 0, SW_SOURCE_FOREX: 1, SW_SOURCE_INDICES: 2, InpIndicatorSource: 0,
    INVALID_HANDLE: -1, IND_CUSTOM: 3, IndicatorConfig: [], LastIndicatorWarningTime: 0,
    visual: types.map(param), releases: 0,
    ChartIndicatorsTotal: () => 1, ChartIndicatorName: () => "silentwolfforex",
    ChartIndicatorGet: () => 10, IndicatorRelease: () => {},
    IndicatorParameters: (_, __, out) => {
      out.push(...c.visual.map(value => ({ ...value }))); return out.length;
    },
    ReleaseIndicatorHandles: () => c.releases++,
    ArraySize: value => value.length, ArrayResize: (value, size) => { value.length = size; return size; },
    ChartID: () => 123, TimeCurrent: () => 100, Print: () => {}, GetLastError: () => 0,
    StringFind: (text, part) => text.indexOf(part),
    StringSubstr: (text, start) => text.slice(start), StringLen: text => text.length,
    ...Object.fromEntries([...new Set(types)].map(type => [type, type])),
  };
  c.visual[0].string_value = "Indicators\\Forex\\silentwolfforex.ex5";
  c.visual[38].string_value = "M15,H1";
  for (const [i, value] of [[39, 0], [40, 1], [41, 17], [42, 4], [43, 25]])
    c.visual[i].integer_value = value;
  c.visual.push(param("TYPE_INT"));
  vm.createContext(c);
  vm.runInContext(code, c);
  assert.equal(c.RefreshIndicatorConfiguration(), true);
  assert.equal(c.IndicatorConfig.length, 44);
  assert.equal(c.IndicatorConfig[38].string_value, "M15,H1");
  assert.deepEqual(Array.from(c.IndicatorConfig.slice(39, 44), p => p.integer_value), [0, 1, 17, 4, 25]);
  const original = c.visual;
  c.visual = original.slice(0, 40).concat(["TYPE_INT", "TYPE_INT", "TYPE_BOOL", "TYPE_BOOL"].map(param));
  assert.equal(c.RefreshIndicatorConfiguration(), false);
  c.visual = original.slice(0, 43);
  assert.equal(c.RefreshIndicatorConfiguration(), false);
  c.visual = original;
  assert.equal(c.RefreshIndicatorConfiguration(), true);
  const releases = c.releases;
  c.visual[43].integer_value = 30;
  assert.equal(c.RefreshIndicatorConfiguration(), true);
  assert.equal(c.releases, releases + 1);
  assert.equal(c.IndicatorConfig[43].integer_value, 30);
});
