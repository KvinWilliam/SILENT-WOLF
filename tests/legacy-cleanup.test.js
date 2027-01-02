const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const inlineModule = require("./inline-module");

const source = inlineModule("SilentWolfLegacyCleanup");
const code = source.replace(/^#.*$/gm, "")
  .replace(/bool SwDeleteLegacyOverlays\(const string autoPrefix, const string equalPrefix,\s*const string swingPrefix, const string periodPrefix\)/,
    "function SwDeleteLegacyOverlays(autoPrefix, equalPrefix, swingPrefix, periodPrefix)")
  .replace(/bool SwDeleteDrawingToolObjects\(\)/, "function SwDeleteDrawingToolObjects()")
  .replace(/\b(?:string|int|bool|long|ushort)\s+/g, "let ")
  .replace(/ObjectGetInteger\(0, name, OBJPROP_TYPE, 0, type\)/g,
    "(type = read(name, 'type'), type !== undefined)")
  .replace(/ObjectGetInteger\(0, name, OBJPROP_HIDDEN, 0, hidden\)/g,
    "(hidden = read(name, 'hidden'), hidden !== undefined)")
  .replace(/ObjectGetInteger\(0, name, OBJPROP_SELECTABLE, 0, selectable\)/g,
    "(selectable = read(name, 'selectable'), selectable !== undefined)");
const objects = new Map();
const ctx = {
  OBJ_TREND: 1, OBJ_ARROW: 2, OBJ_HLINE: 3, OBJ_RECTANGLE: 4, OBJ_BUTTON: 5,
  StringFind: (s, part) => s.indexOf(part),
  ObjectsTotal: () => objects.size, ObjectName: (_, i) => [...objects.keys()][i],
  ObjectFind: (_, name) => (objects.has(name) ? 0 : -1),
  IntegerToString: value => String(value),
  ShortToString: code => String.fromCharCode(code),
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

// Outil de dessin « ligne haussière / baissière » retiré : ses boutons et ses
// lignes sont effacés, et rien d'autre. Les noms testés sont exactement ceux
// que l'outil produisait.
objects.clear();
add("MT5_DRAWING_TOOLS_BUTTON_1", 5, 1, 0);
add("MT5_DRAWING_TOOLS_BUTTON_2", 5, 1, 0);
add("MT5_DRAWING_TOOLS_BUTTON_4", 5, 1, 0);
add("Ligne_Haussi\u00e8re_1700000000_1", 1, 0, 1);
add("Ligne_Baissi\u00e8re_1700000000_2", 1, 0, 1);
add("MT5_DRAWING_TOOLS_SHAPE_1700000000_3", 1, 0, 1);
// Ni une ligne de l'utilisateur, ni un objet d'un autre type portant par
// hasard le même préfixe.
add("Trendline 12345", 1, 0, 1);
add("Ligne_Haussi\u00e8re_texte", 2, 0, 1);
add("SilentWolfPatternArrowForex", 2, 1, 0);
assert.equal(ctx.SwDeleteDrawingToolObjects(), true);
assert.deepEqual([...objects.keys()], [
  "Trendline 12345", "Ligne_Haussi\u00e8re_texte", "SilentWolfPatternArrowForex",
], "seuls les boutons et les lignes de l'outil retiré sont supprimés");

// Un objet illisible n'est pas supprimé et le balayage continue.
objects.clear();
add("Ligne_Baissi\u00e8re_1700000000_9", 1, 0, 1);
objects.get("Ligne_Baissi\u00e8re_1700000000_9").type = undefined;
add("Ligne_Haussi\u00e8re_1700000000_10", 1, 0, 1);
assert.equal(ctx.SwDeleteDrawingToolObjects(), false);
assert.deepEqual([...objects.keys()], ["Ligne_Baissi\u00e8re_1700000000_9"],
  "la ligne illisible survit, la suivante est quand même traitée");

for (const market of ["Forex", "Indices"]) {
  const path = market === "Forex"
    ? "MQL5/Indicators/Forex/silentwolfforex.mq5"
    : "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5";
  const indicator = fs.readFileSync(path, "utf8");
  assert.doesNotMatch(indicator, /SwCalculateSidewaysRange|SwDrawCurrentStructureRange|LatestSidewaysRange|StructuralRangeReady/);
  assert.doesNotMatch(indicator, /InpBullishZonePrefix|InpBearishZonePrefix/);
  // L'outil de dessin et ses paramètres n'existent plus du tout.
  assert.doesNotMatch(indicator,
    /DrawingInit|DrawingDeinit|DrawingChartEvent|SnapPoint|SnapObject|CreateToolButton|UpdateButtonStates|DrawSelectedTool|ToolFromButton|ButtonName|ToolLabel|ShapePrefix|ToolColor|Trendline1Color|Trendline3Color|MagnetDistancePixels|TOOL_COUNT|BULL_LINE|BEAR_LINE/,
    `${path} : l'outil de dessin doit avoir disparu`);
  // Son nettoyage est appelé au chargement, et un échec ne refuse plus
  // l'initialisation : un objet résiduel est inerte, un refus prive le
  // graphique de tous ses signaux.
  assert.match(indicator, /if\(!SwDeleteDrawingToolObjects\(\)\)\n      Print\(/,
    `${path} : le nettoyage doit être appelé et son échec seulement journalisé`);
  assert.doesNotMatch(indicator, /if\(!SwDeleteLegacyOverlays\([\s\S]{0,200}?return INIT_FAILED;/,
    `${path} : un nettoyage incomplet ne doit plus refuser l'initialisation`);
}
