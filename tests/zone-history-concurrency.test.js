const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const inlineModule = require("./inline-module");

const helper = inlineModule("SilentWolfZoneCoordination");

function extract(source, name) {
  const start = source.search(new RegExp(`(?:bool|int|void) ${name}\\(`));
  assert(start >= 0, name);
  const open = source.indexOf("{", start);
  let end = open + 1, depth = 1;
  while (depth) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
    end++;
  }
  return source.slice(start, end);
}

{
  const code = extract(helper, "SwZoneHistoryUnblocked")
    .replace("bool SwZoneHistoryUnblocked(const string path)", "function SwZoneHistoryUnblocked(path)")
    .replace(/\b(?:string|long|int)\s+/g, "let ");
  const c = {
    INVALID_HANDLE: -1, FILE_COMMON: 8, error: 0, searchError: 0,
    matches: false, closed: 0,
    ResetLastError: () => { c.error = 0; }, GetLastError: () => c.error,
    FileFindFirst: (path, _, flags) => {
      assert.equal(path, "journal.pending.*");
      assert.equal(flags, 8);
      c.error = c.searchError;
      return c.matches ? 1 : -1;
    },
    FileFindClose: () => { c.closed++; }, Print() {},
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  assert.equal(c.SwZoneHistoryUnblocked("journal"), true);
  c.searchError = 5019;
  assert.equal(c.SwZoneHistoryUnblocked("journal"), true);
  c.searchError = 5004;
  assert.equal(c.SwZoneHistoryUnblocked("journal"), true, "no match reported as 5004 by some terminals");
  c.searchError = 5001;
  assert.equal(c.SwZoneHistoryUnblocked("journal"), false, "an uncertain search fails closed");
  c.matches = true;
  assert.equal(c.SwZoneHistoryUnblocked("journal"), false, "a marker blocks readers");
  assert.equal(c.closed, 1);
}

{
  const code = extract(helper, "SwAcquireZoneWriter")
    .replace("int SwAcquireZoneWriter(const string path)", "function SwAcquireZoneWriter(path)")
    .replace(/\bint\s+/g, "let ");
  const locked = new Set();
  const c = {
    INVALID_HANDLE: -1, FILE_READ: 1, FILE_WRITE: 2, FILE_BIN: 4, FILE_COMMON: 8,
    ResetLastError() {}, GetLastError: () => 5004, Print() {},
    FileOpen: (path, flags) => {
      assert.equal(flags, 15, "writer ownership must be exclusive and common to terminals");
      if (locked.has(path)) return -1;
      locked.add(path);
      return path;
    },
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  assert.equal(c.SwAcquireZoneWriter("journal"), "journal.writer");
  assert.equal(c.SwAcquireZoneWriter("journal"), -1, "another source cannot own the same key");
  assert.equal(c.SwAcquireZoneWriter("other"), "other.writer", "different keys stay independent");
  locked.delete("journal.writer");
  assert.equal(c.SwAcquireZoneWriter("journal"), "journal.writer", "ownership can be reacquired after release");
}

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const source = fs.readFileSync(path, "utf8");
  const init = extract(source, "OnInit");
  const deinit = extract(source, "OnDeinit");
  assert.match(init, /ZoneHistoryWriterPath = ZoneHistoryPath\(\);\s*ZoneHistoryWriter = SwAcquireZoneWriter\(ZoneHistoryWriterPath\);\s*if\(ZoneHistoryWriter == INVALID_HANDLE\)\s*return INIT_FAILED;/);
  assert.match(deinit, /if\(InpInternalBufferOnly\)[\s\S]*?return;[\s\S]*?if\(ZoneHistoryWriter == INVALID_HANDLE\)\s*return;/);
  assert.match(deinit, /FileClose\(ZoneHistoryWriter\)/);
  {
    const code = extract(source, "EnsureZoneWriterIdentity")
      .replace("bool EnsureZoneWriterIdentity()", "function EnsureZoneWriterIdentity()");
    const c = {
      InpInternalBufferOnly: false, ZoneHistoryWriter: 1, INVALID_HANDLE: -1,
      ZoneHistoryWriterPath: "account-a", path: "account-a",
      ZoneHistoryObservationFailed: false, ACCOUNT_LOGIN: 1, ACCOUNT_SERVER: 2,
      ZoneHistoryPath: () => c.path, AccountInfoInteger: () => 10,
      AccountInfoString: () => "broker", Print() {},
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    assert.equal(c.EnsureZoneWriterIdentity(), true);
    c.path = "account-b";
    assert.equal(c.EnsureZoneWriterIdentity(), false);
    assert.equal(c.ZoneHistoryObservationFailed, true, "account changes cannot reuse another writer lease");
  }
  {
    const timer = extract(source, "OnTimer");
    const prefix = timer.slice(0, timer.indexOf("   if(zonesReady && !ZoneHistoryObservationFailed)")) + "}";
    const code = prefix.replace("void OnTimer()", "function OnTimer()")
      .replace("FlushPendingZoneHistoryEvents()", "pendingReady")
      .replace("RefreshZonesIfChanged(zonesChanged)", "(zonesChanged = changed, zonesReadyResult)")
      .replace(/\bbool\s+/g, "let ");
    const c = {
      pendingReady: true, changed: false, zonesReadyResult: true,
      SignalsDirty: false, SignalReadyBuffer: [0, 1],
      ArraySize: value => value.length, DrainMultiAlerts() {}, ReleaseMultiAlerts() {},
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    c.OnTimer();
    assert.equal(c.SignalReadyBuffer[1], 1, `${path}: unchanged zones remain ready`);
    c.changed = true;
    c.OnTimer();
    assert.equal(c.SignalReadyBuffer[1], 0, `${path}: zone changes invalidate readiness`);
    assert.equal(c.SignalsDirty, true);
  }
  const names = ["OpenZoneHistory", "CloseZoneHistory", "SameZoneHistoryRecord", "LoadZoneHistory",
    "EnsurePendingZoneHistoryMarker", "AppendZoneHistoryRecordLocked",
    "AppendZoneHistoryRecord", "FlushPendingZoneHistoryEvents",
    "SynchronizeZoneHistoryLocked", "RefreshChartZones"];
  const code = names.map(name => extract(source, name)).join("\n")
    .replace(/(?:bool|int) (\w+)\(([^)]*)\)/g, (_, name, args) =>
      `function ${name}(${args.replace(/\b(?:const|int|bool|datetime|ZoneHistoryRecord|ChartZone)\s*/g, "").replace(/&/g, "")})`)
    .replace(/\b(?:ZoneHistoryRecord|ChartZone) (\w+)\[\];/g, "let $1 = [];")
    .replace(/\b(?:ZoneHistoryRecord|ChartZone) (\w+);/g, "let $1 = {};")
    .replace(/\b(?:int|uint|ulong|long|datetime|bool|string|ChartZone)\s+/g, "let ")
    .replace(/\((?:int|long|ulong|datetime)\)/g, "")
    .replace(/sizeof\(ZoneHistoryRecord\)/g, "1");
  const open = extract(source, "OpenZoneHistory");
  assert.match(open, /FileOpen\(path, FILE_READ \| FILE_WRITE \| FILE_BIN \| FILE_COMMON\)/);
  assert.doesNotMatch(open, /FILE_SHARE_(?:READ|WRITE)/);
  assert.doesNotMatch(source, /FILE_SHARE_(?:READ|WRITE)/);
  const refreshLocked = extract(source, "RefreshChartZonesLocked");
  assert.match(refreshLocked, /ObjectsTotal\(/);
  assert.match(refreshLocked, /SynchronizeZoneHistoryLocked\(file\)/);

  const disk = { records: [], exists: false, locked: false, error: 0, modified: 1,
    markers: new Set(), nextId: 0 };
  function instance() {
    const c = {
      INVALID_HANDLE: -1, FILE_READ: 1, FILE_WRITE: 2, FILE_BIN: 4, FILE_COMMON: 8,
      TERMINAL_DATA_PATH: 4,
      SEEK_SET: 0, SEEK_END: 2, FILE_MODIFY_DATE: 3,
      ZONE_HISTORY_UPSERT: 1, ZONE_HISTORY_DELETE: 2,
      ZONE_HISTORY_RESET: 3, ZoneHistorySeenFile: false, ZoneHistoryLoaded: false,
      ZoneHistoryObservationFailed: false, ZoneHistoryFileBytes: 0,
      ZoneHistoryModifyDate: 0, ZoneHistoryLastFullValidationMs: 0,
      ZONE_HISTORY_FULL_VALIDATION_MS: 60000, MAX_PENDING_ZONE_HISTORY_EVENTS: 1024,
      PendingZoneHistoryKinds: [], PendingZoneHistoryEvents: [], PendingZoneHistoryTimes: [],
      PendingZoneHistoryMarker: "",
      ZoneHistoryAppliedIndex: 0, ZoneHistoryFirstUpsertTime: 0,
      ZoneHistorySessionStarted: false, ZoneHistoryEvents: [], ZoneHistoryCurrentZones: [],
      LiveChartZones: [], now: 100, nowMs: 1000, applies: 0, reads: 0, Print() {},
      ZoneHistoryPath: () => "journal", ZoneHistoryHash: () => 1,
      EnsureZoneWriterIdentity: () => true,
      TerminalInfoString: () => "terminal", ChartID: () => 1, IntegerToString: String,
      GetMicrosecondCount: () => ++disk.nextId,
      SwZoneHistoryUnblocked: () => disk.markers.size === 0,
      FileIsExist: path => path === "journal" ? disk.exists : disk.markers.has(path),
      FileDelete: path => disk.markers.delete(path), FolderCreate() {}, GetLastError: () => disk.error,
      ResetLastError: () => { disk.error = 0; },
      GetTickCount64: () => c.nowMs, FileGetInteger: () => {
        if (disk.dateError) disk.error = 8;
        return disk.modified;
      },
      FileOpen: path => {
        if (path !== "journal") {
          if (disk.markerOpenError) { disk.error = 8; return -1; }
          disk.markers.add(path);
          return { marker: true };
        }
        if (disk.locked) return -1;
        disk.locked = disk.exists = true;
        return { pos: 0 };
      },
      FileClose: f => { if (!f.marker) disk.locked = false; if (disk.closeError) disk.error = 7; },
      FileSize: () => {
        if (disk.sizeError) disk.error = 5;
        return disk.records.length;
      },
      FileSeek: (f, _, origin) => {
        if (disk.seekError) return false;
        f.pos = origin === 2 ? disk.records.length : 0;
        if (origin === 2 && disk.onSeek) {
          const hook = disk.onSeek;
          disk.onSeek = null;
          hook();
        }
        return true;
      },
      FileReadStruct: (f, record) => {
        if (!disk.records[f.pos]) return 0;
        c.reads++;
        Object.assign(record, disk.records[f.pos++]);
        return 1;
      },
      FileWriteStruct: (f, record) => {
        if (disk.writeError) return 0;
        disk.records[f.pos++] = { ...record };
        disk.modified++;
        return 1;
      },
      FileFlush: f => { if (!f.marker && disk.flushError) disk.error = 6; },
      ZeroMemory: o => { for (const key of Object.keys(o)) delete o[key]; },
      TimeTradeServer: () => c.now, MathMax: Math.max,
      ArraySize: a => a.length,
      ArrayResize: (a, n) => { a.length = n; return n; },
      ArrayCopy: (dest, src) => { src.forEach((v, i) => { dest[i] = { ...v }; }); return src.length; },
      ZoneHistoryRecordValid: r => r.version === 1 && r.eventTime > 0 &&
        [1, 2, 3].includes(r.kind) && (r.kind === 3 || r.id > 0),
      ApplyZoneHistoryRecord: (record, zones) => {
        c.applies++;
        if (c.failApply) return false;
        if (record.kind === 3) zones.length = 0;
        else {
          const i = zones.findIndex(z => z.id === record.id);
          if (record.kind === 2) { if (i >= 0) zones.splice(i, 1); }
          else if (i < 0) zones.push({ ...record });
          else zones[i] = { ...record };
        }
        return true;
      },
      FindZoneById: (zones, id) => zones.findIndex(z => z.id === id),
      RefreshChartZonesLocked: file => {
        assert.equal(disk.locked, true, "the chart snapshot is taken under the journal lock");
        return c.SynchronizeZoneHistoryLocked(file);
      },
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    c.ReloadZoneHistoryIfChanged = () => {
      const file = c.OpenZoneHistory();
      if (file === c.INVALID_HANDLE) return false;
      const ok = c.SwZoneHistoryUnblocked(c.ZoneHistoryPath()) && c.LoadZoneHistory(file)
        && c.SwZoneHistoryUnblocked(c.ZoneHistoryPath());
      return c.CloseZoneHistory(file, ok);
    };
    return c;
  }
  const zone = id => ({ id, start: 10, end: 20, low: 10, high: 12, direction: 1 });
  const a = instance(), b = instance();
  disk.onSeek = () => assert.equal(b.ReloadZoneHistoryIfChanged(), false,
    "a competing terminal must fail before entering the write");
  assert.equal(a.AppendZoneHistoryRecord(1, zone(1)), true);
  b.now = 100;
  assert.equal(b.AppendZoneHistoryRecord(1, zone(2)), true);
  assert.deepEqual(disk.records.map(r => [r.id, r.eventTime]), [[1, 100], [2, 100]],
    "the second writer reloads the committed tail before writing its event");
  assert.equal(b.ZoneHistoryEvents.length, 2);
  a.ZoneHistoryAppliedIndex = 1;
  assert.equal(a.ReloadZoneHistoryIfChanged(), true);
  assert.equal(a.ZoneHistoryEvents.length, 2);
  a.ZoneHistoryAppliedIndex = 1;
  const appliesBeforeUnchanged = a.applies, readsBeforeUnchanged = a.reads;
  assert.equal(a.ReloadZoneHistoryIfChanged(), true);
  assert.equal(a.ZoneHistoryAppliedIndex, 1, "an unchanged reload preserves replay state");
  assert.equal(a.applies, appliesBeforeUnchanged, "unchanged history is checked but never replayed");
  assert.equal(a.reads - readsBeforeUnchanged, 0,
    "unchanged journal metadata avoids rescanning cached records");
  const readsBeforePeriodic = a.reads;
  a.nowMs += 60000;
  assert.equal(a.ReloadZoneHistoryIfChanged(), true);
  assert.equal(a.reads - readsBeforePeriodic, 2,
    "periodic full validation still checks the entire journal");

  const incremental = instance();
  assert.equal(incremental.ReloadZoneHistoryIfChanged(), true);
  disk.records.push({ version: 1, kind: 1, eventTime: 101, ...zone(3) });
  disk.modified++;
  disk.records[0].id = 8;
  disk.modified++;
  assert.equal(incremental.ReloadZoneHistoryIfChanged(), false,
    "an appended tail cannot hide a modified prefix");
  assert.equal(incremental.ZoneHistoryEvents.length, 2, "failed validation leaves the cache unchanged");
  assert.deepEqual(Array.from(incremental.ZoneHistoryCurrentZones, z => z.id), [1, 2]);
  disk.records[0].id = 1;
  incremental.failApply = true;
  assert.equal(incremental.ReloadZoneHistoryIfChanged(), false);
  assert.equal(incremental.ZoneHistoryEvents.length, 2, "failed tail replay leaves the cache unchanged");
  assert.deepEqual(Array.from(incremental.ZoneHistoryCurrentZones, z => z.id), [1, 2]);
  incremental.failApply = false;
  const beforeTail = incremental.applies;
  assert.equal(incremental.ReloadZoneHistoryIfChanged(), true);
  assert.equal(incremental.applies - beforeTail, 1, "only new records are replayed");
  assert.deepEqual(Array.from(incremental.ZoneHistoryCurrentZones, z => z.id), [1, 2, 3]);
  disk.records.pop();

  disk.locked = true;
  assert.equal(a.ReloadZoneHistoryIfChanged(), false, "readers also respect the lock");
  disk.locked = false;
  disk.records[0].id = 8;
  disk.modified++;
  assert.equal(a.ReloadZoneHistoryIfChanged(), false, "same-size prefix replacement fails closed");
  disk.records[0].id = 1;
  disk.modified++;
  assert.equal(a.ReloadZoneHistoryIfChanged(), true);
  disk.records.pop();
  assert.equal(a.ReloadZoneHistoryIfChanged(), false, "truncation fails closed");
  disk.records.push({ version: 1, kind: 1, eventTime: 99, ...zone(2) });
  disk.modified++;
  assert.equal(a.ReloadZoneHistoryIfChanged(), false, "out-of-order records fail closed");
  disk.records[1].eventTime = 100;
  disk.modified++;
  assert.equal(a.ReloadZoneHistoryIfChanged(), true);
  const dateCheck = instance();
  assert.equal(dateCheck.ReloadZoneHistoryIfChanged(), true);
  disk.records[0].id = 8;
  disk.modified++;
  assert.equal(dateCheck.ReloadZoneHistoryIfChanged(), false,
    "same-size rewrites are detected when the modification date changes");
  disk.records[0].id = 1;
  disk.modified++;
  assert.equal(dateCheck.ReloadZoneHistoryIfChanged(), true);
  disk.exists = false;
  assert.equal(a.AppendZoneHistoryRecord(1, zone(3)), false, "a missing known journal is not recreated");
  disk.exists = true;
  disk.sizeError = true;
  assert.equal(a.ReloadZoneHistoryIfChanged(), false);
  disk.sizeError = false;
  disk.dateError = true;
  assert.equal(a.ReloadZoneHistoryIfChanged(), false);
  disk.dateError = false;
  disk.flushError = true;
  assert.equal(a.AppendZoneHistoryRecord(1, zone(3)), false);
  assert.equal(a.ZoneHistoryObservationFailed, true, "uncertain writes permanently block observations");
  disk.flushError = false;
  const retry = instance();
  disk.markers.clear();
  disk.locked = true;
  assert.equal(retry.AppendZoneHistoryRecord(1, zone(5)), false,
    "a temporarily unavailable writer keeps its event queued");
  retry.now = 101;
  assert.equal(retry.AppendZoneHistoryRecord(1, zone(5)), false);
  assert.equal(retry.ZoneHistoryObservationFailed, false);
  assert.equal(retry.PendingZoneHistoryEvents.length, 2,
    "separate observations are not merged");
  assert.equal(retry.RefreshChartZones(), false, "refresh cannot bypass the pending queue");
  disk.locked = false;
  const otherReader = instance();
  assert.equal(otherReader.ReloadZoneHistoryIfChanged(), false,
    "another instance is blocked while the observed event is pending");
  retry.now = 105;
  assert.equal(retry.FlushPendingZoneHistoryEvents(), true);
  assert.equal(retry.PendingZoneHistoryEvents.length, 0);
  assert.deepEqual(disk.records.slice(-2).map(r => [r.id, r.eventTime]), [[5, 100], [5, 101]],
    "retry retains the observation times");
  assert.equal(otherReader.ReloadZoneHistoryIfChanged(), true,
    "the other instance resumes only after the event is recorded");

  const delayed = instance(), competing = instance();
  disk.locked = true;
  delayed.now = 102;
  assert.equal(delayed.AppendZoneHistoryRecord(1, zone(6)), false);
  disk.locked = false;
  competing.now = 103;
  assert.equal(competing.AppendZoneHistoryRecord(1, zone(7)), true);
  assert.equal(delayed.FlushPendingZoneHistoryEvents(), false);
  assert.equal(delayed.ZoneHistoryObservationFailed, true,
    "an out-of-order delayed event fails closed instead of changing its time");
  assert.equal(otherReader.ReloadZoneHistoryIfChanged(), false,
    "an unrecoverable ordering failure leaves the shared marker in place");
  disk.markers.clear();

  const c = instance();
  c.LiveChartZones = [zone(4)];
  assert.equal(c.RefreshChartZones(), true);
  assert.deepEqual(disk.records.slice(-2).map(r => r.kind), [3, 1],
    "session reset and reconciliation form one locked transaction");
  assert.equal(disk.locked, false);
  const d = instance();
  disk.seekError = true;
  assert.equal(d.AppendZoneHistoryRecord(1, zone(5)), false);
  assert.equal(d.ZoneHistoryLoaded, false);
  assert.equal(disk.locked, false, "errors release the lock");
  disk.seekError = false;
  disk.writeError = true;
  assert.equal(d.AppendZoneHistoryRecord(1, zone(5)), false);
  assert.equal(d.ZoneHistoryObservationFailed, true, "failed writes block further observations");
  disk.writeError = false;
  const e = instance();
  e.now = 0;
  assert.equal(e.AppendZoneHistoryRecord(1, zone(5)), false);
  assert.equal(e.ZoneHistoryObservationFailed, true, "an unknown observation time cannot be journaled");
  const f = instance();
  disk.closeError = true;
  assert.equal(f.ReloadZoneHistoryIfChanged(), false);
  assert.equal(f.ZoneHistoryObservationFailed, true, "an uncertain close blocks observations");
  disk.closeError = false;
  const markerFailure = instance();
  disk.markerOpenError = true;
  assert.equal(markerFailure.AppendZoneHistoryRecord(1, zone(6)), false);
  assert.equal(markerFailure.ZoneHistoryObservationFailed, true,
    "the sole source fails closed when it cannot create a marker");
  assert.equal(markerFailure.RefreshChartZones(), false);
  disk.markerOpenError = false;
  const timer = extract(source, "OnTimer");
  assert.match(timer, /FlushPendingZoneHistoryEvents\(\)\s*&&\s*RefreshZonesIfChanged/);
  assert.match(timer, /if\(!zonesReady \|\| zonesChanged\)\s*ReleaseMultiAlerts\(\)/);
  disk.records.length = 0;
  disk.exists = false;
  disk.locked = false;
  disk.modified = 1;
  disk.markers.clear();
  disk.error = 0;
  const appendOnly = instance();
  assert.equal(appendOnly.AppendZoneHistoryRecord(1, zone(1)), true);
  let cachedReads = appendOnly.reads;
  assert.equal(appendOnly.AppendZoneHistoryRecord(1, zone(2)), true);
  assert.equal(appendOnly.AppendZoneHistoryRecord(1, zone(3)), true);
  assert.equal(appendOnly.reads, cachedReads,
    "sequential writes reuse the validated prefix instead of rereading the whole archive");
  assert.equal(appendOnly.ZoneHistoryEvents.length, 3);
  appendOnly.nowMs += 60000;
  assert.equal(appendOnly.ReloadZoneHistoryIfChanged(), true);
  assert.equal(appendOnly.reads - cachedReads, 3,
    "the periodic integrity pass still validates every archived event");
  console.log(`${path}: concurrent journal cases passed`);
}
