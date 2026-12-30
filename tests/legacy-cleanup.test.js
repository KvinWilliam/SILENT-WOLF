const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const inlineModule = require("./inline-module");

const source = inlineModule("SilentWolfLegacyCleanup");
const code = source.replace(/^#.*$/gm, "")
  .replace(/bool SwDeleteLegacyOverlays\(const string autoPrefix, const string equalPrefix,\s*const string swingPrefix, const string periodPrefix\)/,
    "function SwDeleteLegacyOverlays(autoPrefix, equalPrefix, swingPrefix, periodPrefix)")
  .replace(/\b(?:string|int|bool|long|ushort)\s+/g, "let ")
  .replace(/ObjectGetInteger\(0, name, OBJPROP_TYPE, 0, type\)/g,
    "(type = read(name, 'type'), type !== undefined)")
  .replace(/ObjectGetInteger\(0, name, OBJPROP_HIDDEN, 0, hidden\)/g,
    "(hidden = read(name, 'hidden'), hidden !== undefined)")
  .replace(/ObjectGetInteger\(0, name, OBJPROP_SELECTABLE, 0, selectable\)/g,
    "(selectable = read(name, 'selectable'), selectable !== undefined)");
const objects = new Map();
const ctx = {
  OBJ_TREND: 1, OBJ_ARROW: 2, OBJ_HLINE: 3, OBJ_RECTANGLE: 4,
  StringFind: (s, part) => s.indexOf(part),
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
add("Auto_user_rectangle", 4);
add("Bear_manual", 4);
// Objets Smart Money Vision et ancien range de structure : le nettoyage ne
// les connaît plus, ils ne sont donc plus supprimés.
add("SWV_42_test_1234ABCD_Zone", 4);
add("SWV_42_test_1234ABCD_IDM", 1);
add("SilentWolfCurrentStructureRangeForex", 4);
assert.equal(ctx.SwDeleteLegacyOverlays("Auto_", "Equal_", "Swing_", "Period_"), true);
assert.deepEqual([...objects.keys()], [
  "Auto_user_rectangle", "Bear_manual",
  "SWV_42_test_1234ABCD_Zone", "SWV_42_test_1234ABCD_IDM",
  "SilentWolfCurrentStructureRangeForex",
], "seuls les anciens tracés de liquidité, de swing et de période sont supprimés");
add("Auto_broken", 1);
objects.get("Auto_broken").hidden = undefined;
assert.equal(ctx.SwDeleteLegacyOverlays("Auto_", "Equal_", "Swing_", "Period_"), false);
assert(objects.has("Auto_broken"), "unreadable objects are not deleted");

assert.doesNotMatch(source, /SMV|SWV_|StructureRange/,
  "plus aucune trace de Smart Money Vision ni du range de structure");

for (const market of ["Forex", "Indices"]) {
  const path = market === "Forex"
    ? "MQL5/Indicators/Forex/silentwolfforex.mq5"
    : "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5";
  const indicator = fs.readFileSync(path, "utf8");
  assert.doesNotMatch(indicator, /SwCalculateSidewaysRange|SwDrawCurrentStructureRange|LatestSidewaysRange|StructuralRangeReady/);
  assert.doesNotMatch(indicator, /InpBullishZonePrefix|InpBearishZonePrefix/);
}
