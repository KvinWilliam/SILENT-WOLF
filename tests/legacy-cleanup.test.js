const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const inlineModule = require("./inline-module");

const source = inlineModule("SilentWolfLegacyCleanup");
const code = source.replace(/^#.*$/gm, "")
  .replace(/bool SwIsLegacySMVName\(const string name, const string prefix\)/,
    "function SwIsLegacySMVName(name, prefix)")
  .replace(/bool SwDeleteLegacyOverlays\(const string autoPrefix, const string equalPrefix,\s*const string swingPrefix, const string periodPrefix\)/,
    "function SwDeleteLegacyOverlays(autoPrefix, equalPrefix, swingPrefix, periodPrefix)")
  .replace(/\b(?:string|int|bool|long|ushort)\s+/g, "let ")
  .replace(/'([0-9A-F])'/g, (_, ch) => String(ch.charCodeAt(0)))
  .replace(/ObjectGetInteger\(0, name, OBJPROP_TYPE, 0, type\)/g,
    "(type = read(name, 'type'), type !== undefined)")
  .replace(/ObjectGetInteger\(0, name, OBJPROP_HIDDEN, 0, hidden\)/g,
    "(hidden = read(name, 'hidden'), hidden !== undefined)")
  .replace(/ObjectGetInteger\(0, name, OBJPROP_SELECTABLE, 0, selectable\)/g,
    "(selectable = read(name, 'selectable'), selectable !== undefined)");
const objects = new Map();
const ctx = {
  InpBullishZonePrefix: "SWV_42_test_ABCD1234_",
  InpBearishZonePrefix: "Bear_",
  OBJ_TREND: 1, OBJ_ARROW: 2, OBJ_HLINE: 3, OBJ_RECTANGLE: 4,
  ChartID: () => 42, MQL_PROGRAM_NAME: 0, MQLInfoString: () => "test",
  StringFormat: (_, id) => String(id), StringFind: (s, part) => s.indexOf(part),
  StringSubstr: (s, start, len) => len === undefined ? s.slice(start) : s.slice(start, start + len),
  StringLen: s => s.length, StringGetCharacter: (s, i) => s.charCodeAt(i),
  ObjectsTotal: () => objects.size, ObjectName: (_, i) => [...objects.keys()][i],
  read: (name, field) => objects.get(name)?.[field],
  ObjectDelete: (_, name) => objects.delete(name), Print: () => {}, GetLastError: () => 1,
};
vm.createContext(ctx);
vm.runInContext(code, ctx);

const add = (name, type, hidden = 1, selectable = 0) =>
  objects.set(name, { type, hidden, selectable });
add("Auto_SwingH", 1);
add("Equal_EQH", 1);
add("Swing_H", 2);
add("Period_0_H", 3);
add("SWV_42_test_1234ABCD_Zone", 4);
add("SWV_42_test_1234ABCD_IDM", 1);
add("SWV_42_test_ABCD1234_Zone", 4); // custom manual-zone prefix
add("SWV_42_test_notahash_Zone", 4);
add("SWV_42_test_9876ABCD_Zone", 4, 0, 1);
add("Auto_user_rectangle", 4);
add("Bear_manual", 4);
add("SilentWolfCurrentStructureRangeForex", 4);
add("SilentWolfCurrentStructureRangeIndices", 4, 0, 1);
assert.equal(ctx.SwDeleteLegacyOverlays("Auto_", "Equal_", "Swing_", "Period_"), true);
assert.deepEqual([...objects.keys()], [
  "SWV_42_test_ABCD1234_Zone", "SWV_42_test_notahash_Zone",
  "SWV_42_test_9876ABCD_Zone", "Auto_user_rectangle", "Bear_manual",
  "SilentWolfCurrentStructureRangeIndices",
]);
assert(!objects.has("SilentWolfCurrentStructureRangeForex"), "the obsolete hidden range is removed");
assert(objects.has("SilentWolfCurrentStructureRangeIndices"), "a selectable rectangle is preserved");
add("Auto_broken", 1);
objects.get("Auto_broken").hidden = undefined;
assert.equal(ctx.SwDeleteLegacyOverlays("Auto_", "Equal_", "Swing_", "Period_"), false);
assert(objects.has("Auto_broken"), "unreadable objects are not deleted");

for (const market of ["Forex", "Indices"]) {
  const path = market === "Forex"
    ? "MQL5/Indicators/Forex/silentwolfforex.mq5"
    : "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5";
  const indicator = fs.readFileSync(path, "utf8");
  assert.doesNotMatch(indicator, /SwCalculateSidewaysRange|SwDrawCurrentStructureRange|LatestSidewaysRange|StructuralRangeReady/);
  const begin = indicator.indexOf("   bool manualZone = ", indicator.indexOf("void OnChartEvent("));
  const end = indicator.indexOf("   if(!InpInternalBufferOnly)", begin);
  assert(begin >= 0 && end > begin);
  const handler = indicator.slice(begin, end).replace("bool manualZone", "let manualZone");
  const eventContext = {
    AutoLiquidityPrefix: `SilentWolfAutoLiquidity${market}_`,
    InpBullishZonePrefix: `SilentWolfLiquidity${market}_`,
    InpBearishZonePrefix: "Bear_",
    StringFind: (text, prefix) => text.indexOf(prefix),
  };
  vm.createContext(eventContext);
  vm.runInContext(`function forwarded(sparam) { ${handler} return true; }`, eventContext);
  assert.equal(eventContext.forwarded(`SilentWolfLiquidity${market}_manual`), true);
  assert.equal(eventContext.forwarded(`SilentWolfAutoLiquidity${market}_SwingH`), undefined);
  assert.equal(eventContext.forwarded("Bear_manual"), true);
}
