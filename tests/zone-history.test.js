const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, type, name) {
  const start = source.indexOf(`${type} ${name}(`);
  assert(start >= 0, `${name} missing`);
  const open = source.indexOf("{", start);
  let depth = 1, end = open + 1;
  for (; depth && end < source.length; end++) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
  }
  assert.equal(depth, 0);
  return source.slice(start, end);
}

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  const valid = extract(source, "bool", "ZoneHistoryRecordValid")
    .replace("bool ZoneHistoryRecordValid(const ZoneHistoryRecord &record)",
      "function ZoneHistoryRecordValid(record)");
  const apply = extract(source, "bool", "ApplyZoneHistoryRecord")
    .replace("bool ApplyZoneHistoryRecord(const ZoneHistoryRecord &record, ChartZone &zones[])",
      "function ApplyZoneHistoryRecord(record, zones)")
    .replace("ChartZone zone;", "let zone = {};")
    .replace(/\(datetime\)/g, "")
    .replace(/\bint\s+/g, "let ");
  const replay = extract(source, "bool", "ApplyZoneHistoryUntil")
    .replace("bool ApplyZoneHistoryUntil(const datetime exclusiveTime)",
      "function ApplyZoneHistoryUntil(exclusiveTime)");
  const logs = [];
  const ctx = {
    ZONE_HISTORY_UPSERT: 1, ZONE_HISTORY_DELETE: 2, ZONE_HISTORY_RESET: 3,
    MathIsValidNumber: Number.isFinite, ArraySize: a => a.length,
    resizeFails: false, ZoneHistoryAppliedIndex: 0, ZoneHistoryEvents: [], ChartZones: [],
    ArrayResize: (a, n) => {
      if (ctx.resizeFails && n > a.length) return -1;
      a.length = n;
      return n;
    },
    FindZoneById: (zones, id) => zones.findIndex(zone => zone.id === id),
    GetLastError: () => 4004, Print: (...args) => logs.push(args.join("")),
  };
  vm.createContext(ctx);
  vm.runInContext([valid, apply, replay].join("\n"), ctx);
  const record = { version: 1, kind: 1, eventTime: 100, id: 1,
    start: 10, end: 20, low: 10, high: 12, direction: 1 };
  assert.equal(ctx.ZoneHistoryRecordValid(record), true);
  assert.equal(ctx.ZoneHistoryRecordValid({ ...record, id: 0 }), false);
  assert.equal(ctx.ZoneHistoryRecordValid({ ...record, kind: 2, id: 0 }), false);
  assert.equal(ctx.ZoneHistoryRecordValid({ ...record, kind: 2 }), true);
  assert.equal(ctx.ZoneHistoryRecordValid({ ...record, kind: 3, id: 0 }), true);
  ctx.ZoneHistoryEvents.push(record);
  ctx.resizeFails = true;
  assert.equal(ctx.ApplyZoneHistoryUntil(101), false);
  assert.equal(ctx.ZoneHistoryAppliedIndex, 0, "failed event must remain pending");
  assert.match(logs[0], /mémoire insuffisante/);
  ctx.resizeFails = false;
  assert.equal(ctx.ApplyZoneHistoryUntil(101), true);
  assert.equal(ctx.ZoneHistoryAppliedIndex, 1);
  assert.equal(ctx.ChartZones[0].id, 1);
  assert.match(extract(source, "int", "OnCalculate"),
    /if\(!ApplyZoneHistoryUntil\(confirmationCloseTime\)\)[\s\S]*?SignalsDirty = true;[\s\S]*?SignalReadyBuffer\[1\] = 0\.0;[\s\S]*?return 0;/);
  assert.match(extract(source, "bool", "RefreshZonesIfChanged"),
    /previous\[i\]\.id != LiveChartZones\[i\]\.id/);
  assert.match(extract(source, "bool", "LoadZoneHistory"), /if\(!ApplyZoneHistoryRecord\(record, ZoneHistoryCurrentZones\)\)/);
  const missingGuard = extract(source, "bool", "LoadZoneHistory").slice(0,
    extract(source, "bool", "LoadZoneHistory").indexOf("   ArrayResize(ZoneHistoryEvents, 0);"))
    .replace("bool LoadZoneHistory()", "function CheckMissingHistory()")
    .replace(/\b(?:string|bool)\s+/g, "let ") + " return true;\n}";
  const history = {
    ZoneHistorySeenFile: true, ZoneHistoryLoaded: true, FILE_COMMON: 1,
    exists: false, messages: [],
    ZoneHistoryPath: () => "history.bin",
    FileIsExist: () => history.exists,
    Print: text => history.messages.push(text),
  };
  vm.createContext(history);
  vm.runInContext(missingGuard, history);
  assert.equal(history.CheckMissingHistory(), false);
  assert.equal(history.ZoneHistoryLoaded, false);
  assert.match(history.messages[0], /journal des zones disparu/);
  history.exists = true;
  assert.equal(history.CheckMissingHistory(), true);
  history.exists = false;
  history.ZoneHistorySeenFile = false;
  assert.equal(history.CheckMissingHistory(), true, "first startup permits an absent archive");
  const reload = extract(source, "bool", "ReloadZoneHistoryIfChanged")
    .replace("bool ReloadZoneHistoryIfChanged()", "function ReloadZoneHistoryIfChanged()")
    .replace(/\b(?:string|bool|long|ulong)\s+/g, "let ")
    .replace(/\(ulong\)/g, "");
  const reloadCtx = {
    ZoneHistorySeenFile: true, ZoneHistoryLoaded: true, ZoneHistoryFileBytes: 0,
    FILE_COMMON: 1, FILE_SIZE: 2, exists: false, size: 0, loads: 0,
    ZoneHistoryPath: () => "history.bin",
    FileIsExist: () => reloadCtx.exists,
    FileGetInteger: () => reloadCtx.size,
    LoadZoneHistory: () => { reloadCtx.loads++; return false; },
    Print: () => {}, GetLastError: () => 1,
  };
  vm.createContext(reloadCtx);
  vm.runInContext(reload, reloadCtx);
  assert.equal(reloadCtx.ReloadZoneHistoryIfChanged(), false, "missing empty file must be detected");
  assert.equal(reloadCtx.loads, 1);
  reloadCtx.exists = true;
  reloadCtx.size = -1;
  assert.equal(reloadCtx.ReloadZoneHistoryIfChanged(), false);
  assert.equal(reloadCtx.ZoneHistoryLoaded, false, "file size errors must block signals");
  assert.match(extract(source, "bool", "AppendZoneHistoryRecord"), /if\(!ApplyZoneHistoryRecord\(record, ZoneHistoryCurrentZones\)\)/);
  console.log(`${path}: zone history cases passed`);
}
