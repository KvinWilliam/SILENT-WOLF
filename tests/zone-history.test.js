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
  assert.match(extract(source, "bool", "LoadZoneHistory"), /if\(!ApplyZoneHistoryRecord\(record, zones\)\)/);
  assert.match(extract(source, "bool", "AppendZoneHistoryRecordLocked"), /if\(!ApplyZoneHistoryRecord\(record, ZoneHistoryCurrentZones\)\)/);
  const historicalMatch = extract(source, "bool", "IsPatternInAnyZone")
    .replace(/bool IsPatternInAnyZone\([\s\S]*?\)\n\{/,
      "function IsPatternInAnyZone(pinBarIndex, patternLength, direction, time, open, high, low, close)\n{")
    .replace("ChartZone historicalZones[];", "let historicalZones = [];")
    .replace("double fusedHigh, fusedLow;", "let fusedHigh, fusedLow;")
    .replace("PatternExtremes(pinBarIndex, first, high, low, fusedHigh, fusedLow);",
      "fusedHigh = Math.max(...high.slice(pinBarIndex, first + 1)); fusedLow = Math.min(...low.slice(pinBarIndex, first + 1));")
    .replace(/\b(?:int|double|datetime|bool)\s+/g, "let ");
  Object.assign(ctx, {
    MathMin: Math.min, MathMax: Math.max,
    SignalBarEndTime: t => t + 10,
    PriceRangesOverlap: (a, b, c, d) => a <= d && c <= b,
    InpExtendZonesRight: true, InpZoneMatchMode: 2,
    ZONE_DIRECTIONAL_WICK_OVERLAP: 1, ZONE_BODY_OR_WICK_OVERLAP: 2,
    ZONE_BODY_OVERLAP: 3, ZONE_WICK_OVERLAP: 4, ZONE_BODY_AND_WICK_OVERLAP: 5,
    ReportDataIssue: () => { ctx.failed = true; },
    DelayedZoneConfirmationTime: 0, DelayedZoneReleaseTime: 0,
    DelayedObservationStart: 1, StructuralReleaseOverride: -1,
    InpInternalBufferOnly: true, InpInternalVisualAlerts: false, InpAlertOnZoneChange: false, LiveChartZones: [],
    PatternZoneCache1: [], PatternZoneCache2: [], PatternZoneCache3: [], PatternZoneCache4: [], PatternZoneCache5: [],
    DelayedPatternZoneCache1: [], DelayedPatternZoneCache2: [], DelayedPatternZoneCache3: [], DelayedPatternZoneCache4: [], DelayedPatternZoneCache5: [],
    patternStates: [{ cursor: 0, lastTime: 0 }, { cursor: 0, lastTime: 0 },
      { cursor: 0, lastTime: 0 }, { cursor: 0, lastTime: 0 }, { cursor: 0, lastTime: 0 }],
    delayedStates: [{ cursor: 0, lastTime: 0 }, { cursor: 0, lastTime: 0 },
      { cursor: 0, lastTime: 0 }, { cursor: 0, lastTime: 0 }, { cursor: 0, lastTime: 0 }],
    ArrayCopy: (dest, src) => { dest.splice(0, dest.length, ...src.map(z => ({ ...z }))); return src.length; },
  });
  const advance = extract(source, "bool", "AdvancePatternZoneCache")
    .replace(/bool AdvancePatternZoneCache\([\s\S]*?\)\n\{/,
      "function AdvancePatternZoneCache(snapshotTime, zones, state)\n{")
    .replace(/\bcursor\b/g, "state.cursor").replace(/\blastTime\b/g, "state.lastTime");
  let zonesAt = extract(source, "bool", "PatternZonesAt")
    .replace(/bool PatternZonesAt\([\s\S]*?\)\n\{/,
      "function PatternZonesAt(length, snapshotTime, result)\n{")
    .replace("int cursor = 0;\n      datetime lastTime = 0;", "let delayedState = { cursor: 0, lastTime: 0 };")
    .replace("result, cursor, lastTime", "result, delayedState")
    .replace(/DelayedPatternZoneCursor([12345]), DelayedPatternZoneTime[12345]/g,
      (_, n) => `delayedStates[${Number(n) - 1}]`)
    .replace(/PatternZoneCursor([12345]), PatternZoneTime[12345]/g,
      (_, n) => `patternStates[${Number(n) - 1}]`)
    .replace(/\bint\s+/g, "let ");
  vm.runInContext(advance + "\n" + zonesAt, ctx);
  const unchanged = extract(source, "bool", "ZoneUnchangedThroughRelease")
    .replace(/bool ZoneUnchangedThroughRelease\([\s\S]*?\)\n\{/,
      "function ZoneUnchangedThroughRelease(zoneId, patternStart, releaseTime)\n{")
    .replace("(last - first) / 2", "Math.floor((last - first) / 2)")
    .replace(/\bint\s+/g, "let ");
  const confirmationMatch = extract(source, "bool", "ZoneMatchesAtConfirmation")
    .replace(/bool ZoneMatchesAtConfirmation\([\s\S]*?\)\n\{/,
      "function ZoneMatchesAtConfirmation(zone, patternStart, confirmationTime)\n{")
    .replace("(last - first) / 2", "Math.floor((last - first) / 2)")
    .replace(/\bint\s+/g, "let ");
  vm.runInContext(unchanged + "\n" + confirmationMatch, ctx);
  vm.runInContext(historicalMatch, ctx);
  const resetCaches = () => {
    ctx.PatternZoneCache1.length = ctx.PatternZoneCache2.length = ctx.PatternZoneCache3.length = 0;
    ctx.DelayedPatternZoneCache1.length = ctx.DelayedPatternZoneCache2.length = ctx.DelayedPatternZoneCache3.length = 0;
    for (const n of [4, 5]) {
      ctx[`PatternZoneCache${n}`].length = 0;
      ctx[`DelayedPatternZoneCache${n}`].length = 0;
    }
    for (const state of ctx.patternStates) Object.assign(state, { cursor: 0, lastTime: 0 });
    for (const state of ctx.delayedStates) Object.assign(state, { cursor: 0, lastTime: 0 });
  };
  const match = length => { resetCaches(); return ctx.IsPatternInAnyZone(2, length, 1, [140, 130, 120, 110],
    [0, 0, 11, 11], [0, 0, 12, 12], [0, 0, 10, 10], [0, 0, 11, 11]);
  };
  ctx.ZoneHistoryEvents = [{ ...record, eventTime: 121 }];
  assert.equal(match(1), false, "zone created during or after the pattern cannot validate it");
  ctx.ZoneHistoryEvents = [{ ...record, eventTime: 100, low: 20, high: 22 },
    { ...record, eventTime: 115 }];
  assert.equal(match(1), true, "modification before the pattern is visible");
  assert.equal(match(2), false, "later modification cannot validate the older candle of a pair");
  ctx.ZoneHistoryEvents = [{ ...record, eventTime: 100 },
    { ...record, kind: 2, eventTime: 115 }];
  assert.equal(match(1), false, "deletion before the pattern removes the zone");
  assert.equal(match(2), true, "deletion after the pattern starts does not rewrite its history");
  ctx.InpInternalBufferOnly = false;
  assert.equal(match(2), false, "a deleted rectangle no longer validates the visible signal");
  ctx.LiveChartZones = [{ ...record }];
  assert.equal(match(2), true, "a matching live rectangle preserves the visible signal");
  ctx.LiveChartZones = [{ ...record, id: 2 }];
  assert.equal(match(2), false, "an unrelated rectangle must not revive the signal");
  ctx.LiveChartZones = [{ ...record, low: 20, high: 22 }];
  assert.equal(match(2), false, "a moved rectangle cannot validate the original pattern");
  ctx.InpInternalBufferOnly = true;
  ctx.LiveChartZones = [];
  assert.equal(match(2), true, "internal reader historical replay remains unchanged");
  ctx.InpInternalVisualAlerts = true;
  assert.equal(match(2), false, "a zone deleted before confirmation cannot validate the alert");
  ctx.ZoneHistoryEvents = [{ ...record, eventTime: 100 }, { ...record, kind: 2, eventTime: 145 }];
  assert.equal(match(2), true, "deletion after confirmation does not erase the alert");
  ctx.ZoneHistoryEvents = [{ ...record, eventTime: 100 }, { ...record, high: 13, eventTime: 130 }];
  assert.equal(match(2), false, "a modified zone at confirmation cannot validate the alert");
  ctx.ZoneHistoryEvents.push({ ...record, eventTime: 135 });
  assert.equal(match(2), true, "the original zone restored before confirmation validates the alert");
  ctx.ZoneHistoryEvents.push({ ...record, kind: 3, eventTime: 136, id: 0 });
  assert.equal(match(2), false, "a reset before confirmation removes the zone");
  ctx.ZoneHistoryEvents.push({ ...record, eventTime: 137 });
  assert.equal(match(2), true, "a zone recreated after the reset is evaluated at confirmation");
  ctx.ZoneHistoryEvents = [{ ...record, eventTime: 100 }, { ...record, high: 13, eventTime: 130 }];
  ctx.LiveChartZones = [{ ...record }];
  ctx.InpAlertOnZoneChange = true;
  assert.equal(match(2), true, "enabled zone-change reevaluation can use a restored live rectangle");
  ctx.InpAlertOnZoneChange = false;
  assert.equal(match(2), false, "disabled zone-change reevaluation does not use a restored rectangle");
  ctx.InpInternalVisualAlerts = false;
  assert.match(extract(source, "int", "OnCalculate"),
    /DisplayedSignalIndex\(latestSignalIndex,\s*\(fullRecalculation && \(!InpInternalBufferOnly \|\| InpInternalVisualAlerts\)\)\s*\|\| \(HistoricalSignalGapIndex > 0 && previousShift > HistoricalSignalGapIndex\)\s*\? -1 : previousShift,\s*scanOldestIndex\)/,
    "graphical recalculation and missing newer history must not restore a stale signal");
  ctx.resizeFails = true;
  assert.equal(match(2), false);
  assert.equal(ctx.failed, true, "history allocation failure blocks matching");
  ctx.resizeFails = false;
  const delayed = extract(source, "bool", "FindDelayedStructuralSignal")
    .replace(/bool FindDelayedStructuralSignal\([\s\S]*?\)\n\{/,
      "function FindDelayedStructuralSignal(releaseIndex, rates_total, time, open, high, low, close)\n{ let direction, patternIndex, patternLength, patternName;")
    .replace(/\b(?:int|datetime|double|bool)\s+/g, "let ");
  ctx.StructuralDirection = [0, 1, 0, 0, 0, 0];
  ctx.StructuralExtremeIndex = [-1, 4, -1, -1, -1, -1];
  ctx.FindConfirmedSignal = (confirmation, rates, time, open, high, low, close) =>
    confirmation === 3 && ctx.IsPatternInAnyZone(4, 1, 1, time, open, high, low, close);
  vm.runInContext(delayed, ctx);
  const bars = [160, 150, 140, 130, 120, 110];
  const o = [11, 11, 11, 11, 11, 11];
  const h = [12, 12, 12, 12, 12, 12], l = [10, 10, 10, 10, 10, 10];
  const delayedMarker = events => {
    ctx.ZoneHistoryEvents = events;
    resetCaches();
    return ctx.FindDelayedStructuralSignal(1, bars.length, bars, o, h, l, o);
  };
  const stable = { ...record, eventTime: 100 };
  const modified = { ...record, eventTime: 145, high: 13 };
  assert.equal(delayedMarker([stable]), true, "stable zone produces the marker at release");
  ctx.DelayedObservationStart = 120;
  assert.equal(delayedMarker([stable]), false, "same-second or older unobserved patterns are blocked");
  ctx.DelayedObservationStart = 1;
  assert.equal(delayedMarker([{ ...record, eventTime: 145 }]), false,
    "creation between confirmations cannot produce a marker");
  assert.equal(delayedMarker([stable, { ...record, eventTime: 125 }]), false,
    "modification after the pattern but before initial confirmation cannot produce a marker");
  assert.equal(delayedMarker([stable, modified]), false, "modified zone cannot produce a marker");
  assert.equal(delayedMarker([stable, { ...record, kind: 2, eventTime: 145 }]), false,
    "deleted zone cannot produce a marker");
  assert.equal(delayedMarker([stable, { ...record, kind: 2, eventTime: 145 },
    { ...record, eventTime: 145 }]), false, "same-second recreation cannot restore identity");
  assert.equal(delayedMarker([stable, { ...record, eventTime: 160 }]), false,
    "an event in the release second is ambiguous");
  assert.equal(delayedMarker([{ ...record, eventTime: 120 }]), false,
    "an event in the pattern-start second is ambiguous");
  assert.equal(delayedMarker([stable, { ...record, eventTime: 140 }]), false,
    "an event in the initial-confirmation second is ambiguous");
  assert.equal(delayedMarker([stable, { ...record, kind: 3, id: 0, eventTime: 145 }]), false,
    "a reset destroys continuity");
  assert.equal(delayedMarker([stable, { ...record, id: 2, eventTime: 145 }]), true,
    "a different zone can change without invalidating the stable matched zone");
  assert.equal(ctx.DelayedZoneConfirmationTime, 0);
  assert.equal(ctx.DelayedZoneReleaseTime, 0, "delayed snapshot context is restored");
  resetCaches();
  ctx.ZoneHistoryEvents = [{ ...record, eventTime: 100 },
    { ...record, eventTime: 110, low: 20, high: 22 }];
  const replayApply = ctx.ApplyZoneHistoryRecord;
  let applied = 0;
  ctx.ApplyZoneHistoryRecord = (...args) => { applied++; return replayApply(...args); };
  let snapshot = [];
  assert.equal(ctx.PatternZonesAt(1, 105, snapshot), true);
  assert.equal(snapshot[0].low, 10);
  snapshot = [];
  assert.equal(ctx.PatternZonesAt(1, 110, snapshot), true);
  assert.equal(snapshot[0].low, 10, "same-second event remains excluded");
  snapshot = [];
  assert.equal(ctx.PatternZonesAt(1, 111, snapshot), true);
  assert.equal(snapshot[0].low, 20);
  for (let t = 112; t < 300; t++) assert.equal(ctx.PatternZonesAt(1, t, []), true);
  assert.equal(applied, 2, "chronological snapshots apply each archived event only once");
  snapshot = [];
  assert.equal(ctx.PatternZonesAt(1, 105, snapshot), true);
  assert.equal(snapshot[0].low, 10, "backward queries safely restart their cache");
  ctx.DelayedZoneConfirmationTime = 1;
  snapshot = [];
  assert.equal(ctx.PatternZonesAt(1, 105, snapshot), true);
  assert.equal(snapshot[0].low, 10, "delayed queries do not reuse a newer ordinary snapshot");
  ctx.DelayedZoneConfirmationTime = 0;
  resetCaches();
  ctx.ZoneHistoryEvents.push({ ...record, id: 2, eventTime: 120 });
  ctx.ApplyZoneHistoryRecord = (event, zones) =>
    event.eventTime === 120 ? false : replayApply(event, zones);
  assert.equal(ctx.PatternZonesAt(1, 150, []), false);
  snapshot = [];
  assert.equal(ctx.PatternZonesAt(1, 105, snapshot), true);
  assert.equal(snapshot[0].low, 10, "failed partial replay cannot leak a later event into a backward query");
  ctx.ApplyZoneHistoryRecord = replayApply;
  const bruteSnapshot = (events, time) => {
    const zones = new Map();
    for (const event of events) {
      if (event.eventTime >= time) break;
      if (event.kind === 3) zones.clear();
      else if (event.kind === 2) zones.delete(event.id);
      else zones.set(event.id, {
        id: event.id, start: event.start, end: event.end, low: event.low,
        high: event.high, direction: event.direction,
      });
    }
    return [...zones.values()].sort((a, b) => a.id - b.id);
  };
  const normalize = zones => JSON.parse(JSON.stringify(zones)).sort((a, b) => a.id - b.id);
  const makeEvents = n => Array.from({ length: n }, (_, i) => ({
    ...record, eventTime: 1000 + Math.floor(i / 2), id: 1 + (i % 17),
    kind: i % 53 === 0 ? 3 : (i % 7 === 0 ? 2 : 1),
    low: 10 + (i % 5), high: 20 + (i % 5), direction: i % 2 ? 1 : -1,
  }));
  const measured = [];
  for (const n of [128, 256, 512]) {
    resetCaches();
    ctx.ZoneHistoryEvents = makeEvents(n);
    ctx.DelayedZoneConfirmationTime = 1;
    let cachedApplications = 0, bruteApplications = 0;
    ctx.ApplyZoneHistoryRecord = (...args) => { cachedApplications++; return replayApply(...args); };
    for (let step = 1; step <= n; step++) {
      const time = 1000 + step;
      for (let length = 1; length <= 5; length++) {
        const out = [];
        assert.equal(ctx.PatternZonesAt(length, time, out), true);
        assert.deepEqual(normalize(out), bruteSnapshot(ctx.ZoneHistoryEvents, time),
          `delayed replay equals brute force at length ${length}, time ${time}`);
        bruteApplications += ctx.ZoneHistoryEvents.filter(event => event.eventTime < time).length;
      }
    }
    assert.equal(cachedApplications, 5 * n, "each delayed cache processes each event once");
    measured.push({ n, cachedApplications, bruteApplications });
  }
  assert.equal(measured[2].cachedApplications, 4 * measured[0].cachedApplications);
  assert(measured[2].bruteApplications > 15 * measured[0].bruteApplications,
    "brute-force replay grows quadratically while cached replay grows linearly");
  console.log(`${path}: events ${measured.map(x => `${x.n}:${x.cachedApplications}/${x.bruteApplications}`).join(" ")} (cache/brute)`);
  resetCaches();
  ctx.ZoneHistoryEvents = makeEvents(150);
  let seed = 0x12345678;
  for (let i = 0; i < 600; i++) {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    const time = 990 + (seed % 100);
    const length = 1 + ((seed >>> 9) % 5);
    ctx.DelayedZoneConfirmationTime = (seed & 0x1000) ? 1 : 0;
    const out = [{ id: 999 }];
    assert.equal(ctx.PatternZonesAt(length, time, out), true);
    assert.deepEqual(normalize(out), bruteSnapshot(ctx.ZoneHistoryEvents, time),
      "mixed forward/backward ordinary and delayed snapshots match brute force");
  }
  ctx.DelayedZoneConfirmationTime = 1;
  resetCaches();
  ctx.ZoneHistoryEvents = [{ ...record, eventTime: 100 },
    { ...record, eventTime: 110, low: 20, high: 22 },
    { ...record, id: 2, eventTime: 120 }];
  ctx.ApplyZoneHistoryRecord = (event, zones) =>
    event.eventTime === 120 ? false : replayApply(event, zones);
  assert.equal(ctx.PatternZonesAt(2, 150, []), false);
  snapshot = [];
  assert.equal(ctx.PatternZonesAt(2, 105, snapshot), true);
  assert.equal(snapshot[0].low, 10, "a failed late replay cannot leak future state on rewind");
  ctx.ApplyZoneHistoryRecord = replayApply;
  const realCopy = ctx.ArrayCopy;
  ctx.ArrayCopy = () => -1;
  assert.equal(ctx.PatternZonesAt(2, 115, []), false, "copy failure fails closed");
  ctx.ArrayCopy = realCopy;
  snapshot = [];
  assert.equal(ctx.PatternZonesAt(2, 115, snapshot), true);
  assert.equal(snapshot[0].low, 20, "copy failure leaves a retryable cache");
  ctx.DelayedZoneConfirmationTime = 0;
  const cacheReset = extract(source, "void", "ResetPatternZoneCaches");
  for (const length of [1, 2, 3, 4, 5]) {
    assert(cacheReset.includes(`ArrayResize(DelayedPatternZoneCache${length}, 0)`));
    assert(cacheReset.includes(`DelayedPatternZoneCursor${length} = 0`));
    assert(cacheReset.includes(`DelayedPatternZoneTime${length} = 0`));
  }
  const calculate = extract(source, "int", "OnCalculate");
  assert.match(calculate, /ResetZoneHistoryReplay\(\);\s*ResetPatternZoneCaches\(\);/,
    "a full replay clears ordinary and delayed caches after archive refresh");
  assert.match(calculate, /if\(FindDelayedStructuralSignal\([\s\S]*?\)\)\s*\{\s*LatestDelayedRelease = confirmationCloseTime;/,
    "the marker state is set only after delayed validation succeeds");
  assert.match(extract(source, "void", "OnChartEvent"), /AppendZoneHistoryRecord\(kind, barrier\)/,
    "observed zone events must be journaled even if the rectangle is recreated unchanged");
  const marker = extract(source, "void", "UpdateDelayedStructuralMarker");
  assert.match(marker, /if\(!ObjectMove[\s\S]*?Print\(/);
  assert.match(marker, /if\(!ObjectSetString[\s\S]*?Print\(/);
  assert.match(marker, /!ObjectCreate[\s\S]*?Print\(/);
  const markerJs = marker.replace("void UpdateDelayedStructuralMarker()", "function UpdateDelayedStructuralMarker()")
    .replace(/\b(?:string|bool)\s+/g, "let ");
  const gui = {
    LatestDelayedRelease: 160, LatestDelayedExtremeTime: 110, LatestDelayedDirection: 1, LatestDelayedPrice: 11,
    LatestDelayedName: "pattern", LatestDelayedPattern: 120, SignalsDirty: false,
    OBJ_ARROW: 1, OBJPROP_ARROWCODE: 2, OBJPROP_COLOR: 3, OBJPROP_SELECTABLE: 4,
    OBJPROP_HIDDEN: 5, OBJPROP_TOOLTIP: 6, clrDodgerBlue: 7,
    TimeToString: String, GetLastError: () => 99, logs: [], present: false, fail: "",
    Print: (...args) => gui.logs.push(args.join("")),
    ObjectFind: () => gui.present ? 0 : -1,
    ObjectCreate: (chart, name, type, window, time, price) => { if (gui.fail === "create") return false; gui.present = true; gui.position = [time, price]; return true; },
    ObjectMove: (chart, name, point, time, price) => { if (gui.fail === "move") return false; gui.position = [time, price]; return true; },
    ObjectSetInteger: (chart, name, prop) => gui.fail !== `integer-${prop}`,
    ObjectSetString: (chart, name, prop, text) => { gui.tooltip = text; return gui.fail !== "tooltip"; },
    ObjectDelete: () => { if (gui.fail === "delete") return false; gui.present = false; return true; },
  };
  vm.createContext(gui);
  vm.runInContext(markerJs, gui);
  gui.UpdateDelayedStructuralMarker();
  assert.deepEqual(gui.position, [110, 11], "marker is anchored at the structural extreme");
  assert.match(gui.tooltip, /confirmation 160/, "actual release time remains visible");
  assert.match(calculate, /int delayedExtreme = StructuralExtremeIndex\[i\];[\s\S]*?LatestDelayedExtremeTime = time\[delayedExtreme\];[\s\S]*?low\[delayedExtreme\] - AdaptiveArrowOffset\(high\[delayedExtreme\] - low\[delayedExtreme\]\)[\s\S]*?high\[delayedExtreme\] \+ AdaptiveArrowOffset\(high\[delayedExtreme\] - low\[delayedExtreme\]\)/);
  const offsetCode = extract(source, "double", "AdaptiveArrowOffset")
    .replace(/double AdaptiveArrowOffset\([\s\S]*?\)\n\{/,
      "function AdaptiveArrowOffset(candleRange)\n{")
    .replace(/\bdouble\s+/g, "let ");
  const assignStart = calculate.indexOf("LatestDelayedRelease = confirmationCloseTime;");
  const assignEnd = calculate.indexOf("LatestDelayedName = delayedName;", assignStart)
    + "LatestDelayedName = delayedName;".length;
  const assignCode = calculate.slice(assignStart, assignEnd).replace(/\bint\s+/g, "let ");
  const delayedAssignment = {
    confirmationCloseTime: 160, delayedPatternIndex: 2, i: 1,
    StructuralExtremeIndex: [0, 3], time: [180, 140, 120, 110],
    high: [0, 0, 12, 14], low: [0, 0, 8, 6],
    InpArrowOffsetRangeRatio: 0.1, _Point: 0.1, _Symbol: "X",
    SYMBOL_TRADE_TICK_SIZE: 1, SymbolInfoDouble: () => 0.1, MathMax: Math.max,
    delayedName: "pattern", delayedDirection: 1,
    LatestDelayedRelease: 0, LatestDelayedPattern: 0, LatestDelayedExtremeTime: 0,
    LatestDelayedPrice: 0, LatestDelayedDirection: 0, LatestDelayedName: "",
  };
  vm.createContext(delayedAssignment);
  vm.runInContext(offsetCode, delayedAssignment);
  assert.equal(delayedAssignment.AdaptiveArrowOffset(10), 1,
    "arrow offset scales with candle range");
  assert.equal(delayedAssignment.AdaptiveArrowOffset(0.5), 0.1,
    "arrow offset never falls below one tick");
  vm.runInContext(assignCode, delayedAssignment);
  assert.equal(delayedAssignment.LatestDelayedExtremeTime, 110);
  assert.equal(delayedAssignment.LatestDelayedPrice, 5.2, "buy marks structural low with adaptive offset");
  assert.equal(delayedAssignment.LatestDelayedRelease, 160);
  delayedAssignment.delayedDirection = -1;
  vm.runInContext(assignCode.replace("let delayedExtreme", "delayedExtreme"), delayedAssignment);
  assert.equal(delayedAssignment.LatestDelayedPrice, 14.8, "sell marks structural high with adaptive offset");
  assert.doesNotMatch(assignCode, /Buffer|Trade\./, "informational marker does not publish an order");
  for (const fail of ["create", "move", "integer-2", "integer-3", "integer-4", "integer-5", "tooltip"]) {
    Object.assign(gui, { fail, present: false, SignalsDirty: false, logs: [] });
    gui.UpdateDelayedStructuralMarker();
    assert.equal(gui.present, false, `${fail}: no partially updated marker remains`);
    assert.equal(gui.SignalsDirty, true, `${fail}: update is retried`);
    assert(gui.logs.length > 0, `${fail}: failure is reported`);
  }
  Object.assign(gui, { fail: "delete", present: true, LatestDelayedRelease: 0,
    SignalsDirty: false, logs: [] });
  gui.UpdateDelayedStructuralMarker();
  assert.equal(gui.SignalsDirty, true);
  assert(gui.logs.length > 0, "marker deletion failure is reported and retried");
  console.log(`${path}: zone history cases passed`);
}
