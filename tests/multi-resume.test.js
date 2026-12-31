const assert = require("node:assert/strict");
const vm = require("node:vm");
const test = require("node:test");
const inlineModule = require("./inline-module");

const source = inlineModule("SilentWolfMultiAlerts").replace(/\r\n/g, "\n");
const start = source.indexOf("string MultiAlertResumeKey(");
const end = source.indexOf("\nbool SelectAllMultiAlertTimeframes()", start);
assert(start >= 0 && end > start);

// GlobalVariableGet écrit dans un paramètre de sortie, ce que JavaScript ne
// sait pas faire : chaque appel est transposé en lecture avec affectation.
// La clé peut contenir des parenthèses, d'où le découpage équilibré plutôt
// qu'une expression régulière par appel.
function translateReads(text) {
  const token = "GlobalVariableGet(";
  let out = "";
  let index = 0;
  for (;;) {
    const at = text.indexOf(token, index);
    if (at < 0) return out + text.slice(index);
    out += text.slice(index, at);
    let depth = 1, cursor = at + token.length, split = -1;
    for (; depth > 0; cursor++) {
      const ch = text[cursor];
      if (ch === "(") depth++;
      else if (ch === ")") depth--;
      else if (ch === "," && depth === 1) split = cursor;
    }
    assert(split > 0, "GlobalVariableGet attend deux arguments");
    const key = text.slice(at + token.length, split).trim();
    const target = text.slice(split + 1, cursor - 1).trim();
    out += `read(${key}, value => ${target} = value)`;
    index = cursor;
  }
}

const code = translateReads(source.slice(start, end)
  // Les déclarations anticipées n'ont pas d'équivalent : en JavaScript les
  // fonctions sont hissées.
  .replace("bool MultiAlertRestoreSentMarkers();\n\n", "")
  // MultiAlertCheckpointSlot rend deux valeurs par paramètres de sortie : elle
  // est transposée en objet retourné, et ses deux appels suivent.
  .replace("bool MultiAlertCheckpointSlot(const string marker, int &writeSlot, string &activeSuffix)",
    "function MultiAlertCheckpointSlot(marker)")
  .replace("   writeSlot = 0;\n   activeSuffix = \"\";\n   if(!GlobalVariableCheck(marker))\n      return true;",
    "   let chosen = { slot: 0, active: \"\" };\n   if(!GlobalVariableCheck(marker))\n      return chosen;")
  .replace("   writeSlot = activeSlot == 0.0 ? 1 : 0;\n   activeSuffix = IntegerToString((int)activeSlot);\n   return true;",
    "   chosen.slot = activeSlot == 0.0 ? 1 : 0;\n   chosen.active = IntegerToString(activeSlot);\n   return chosen;")
  .replace(`   int slot = 0;
   string unusedActive = "";
   if(!MultiAlertCheckpointSlot(marker, slot, unusedActive))
      return false;`,
  `   let chosenSlot = MultiAlertCheckpointSlot(marker);
   if(!chosenSlot)
      return false;
   let slot = chosenSlot.slot;`)
  .replace(`   int sentSlot = 0;
   string sentActive = "";
   if(!MultiAlertCheckpointSlot(sentMarker, sentSlot, sentActive))
      return false;`,
  `   let chosenSent = MultiAlertCheckpointSlot(sentMarker);
   if(!chosenSent)
      return false;
   let sentSlot = chosenSent.slot;
   let sentActive = chosenSent.active;`)
  .replace("string MultiAlertResumeKey(const ENUM_TIMEFRAMES period, const string field)",
    "function MultiAlertResumeKey(period, field)")
  .replace("string MultiAlertResumePeriodKey(const ENUM_TIMEFRAMES period, const string field)",
    "function MultiAlertResumePeriodKey(period, field)")
  .replace("string MultiAlertResumeLegacyKey(const ENUM_TIMEFRAMES period, const string field)",
    "function MultiAlertResumeLegacyKey(period, field)")
  .replace("string MultiAlertSentKey(const ENUM_TIMEFRAMES period, const string field)",
    "function MultiAlertSentKey(period, field)")
  .replace("bool MultiAlertValidCursor(const double value)",
    "function MultiAlertValidCursor(value)")
  .replace("bool SaveMultiAlertsCheckpoint()", "function SaveMultiAlertsCheckpoint()")
  .replace("bool RestoreMultiAlertsCheckpoint()", "function RestoreMultiAlertsCheckpoint()")
  .replace("bool MultiAlertRestoreSentMarkers()", "function MultiAlertRestoreSentMarkers()")
  .replace(/string fields\[\] = \{([^}]+)\};/g, "let fields = [$1];")
  .replace(/string sentFields\[\] = \{([^}]+)\};/g, "let sentFields = [$1];")
  .replace(/double values\[5\];/g, "let values = [];")
  .replace(/double (sent|stored)\[2\];/g, "let $1 = [];")
  .replace(/\((?:int|double|datetime)\)/g, "")
  .replace(/\b(?:string|datetime|int|double|bool)\s+/g, "let "));
assert(!code.includes("GlobalVariableGet("), "toutes les lectures doivent être transposées");
assert(!/\blet \w+\[\]/.test(code), "aucune déclaration de tableau MQL ne doit subsister");

function runtime(store, symbol = "TEST", chartId = 42, period = 1) {
  const c = {
    MultiAlertStates: [], MultiAlertResumeRestored: false, PERIOD_CURRENT: 0, ACCOUNT_SERVER: 1, ACCOUNT_LOGIN: 2,
    MQL_PROGRAM_NAME: 3, _Symbol: symbol, _Period: period, InpZoneHistoryKey: "main",
    ArraySize: value => value.length, AccountInfoString: () => "broker",
    AccountInfoInteger: () => 1, MQLInfoString: () => "indicator",
    IntegerToString: String, ChartID: () => chartId, SwIdentityHash: s => s,
    StringFormat: (fmt, ...args) => fmt.includes("%I64d.")
      ? `${args[0]}:${args[1]}:${args[2]}:${args[3]}`
      : `${args[0]}:${args[1]}:${args[2]}`,
    MathIsValidNumber: Number.isFinite, MathFloor: Math.floor,
    TimeLocal: () => 1000, GetLastError: () => 5004,
    GlobalVariableCheck: key => store.has(key),
    GlobalVariableDel: key => store.delete(key),
    GlobalVariableSet: (key, value) => {
      if (c.failKey && key.endsWith(c.failKey)) return 0;
      store.set(key, value);
      return 1000;
    },
    GlobalVariablesFlush: () => { c.flushed = true; },
    Print: (...args) => c.logs.push(args.join("")), logs: [],
    read: (key, assign) => {
      if (!store.has(key)) return false;
      assign(store.get(key));
      return true;
    },
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  return c;
}

test("periodic checkpoints restore alert progress after a restart", () => {
  const store = new Map(), a = runtime(store);
  a.MultiAlertStates = [
    {timeframe: 1, observedBar: 400, pendingBar: 200, pendingExitBar: 300, lastEntryAlertBar: 100, lastExitAlertBar: 100},
    {timeframe: 5, observedBar: 500, pendingBar: 0, pendingExitBar: 0, lastEntryAlertBar: 0, lastExitAlertBar: 0},
  ];
  assert.equal(a.SaveMultiAlertsCheckpoint(), true);
  assert.equal(a.flushed, true);
  // Le même graphique, quel que soit son identifiant, retrouve sa progression :
  // la clé porte l'unité de temps du graphique, stable d'un redémarrage à
  // l'autre, et non un identifiant de graphique qui ne l'est pas.
  const b = runtime(store, "TEST", 99);
  b.MultiAlertStates = [{timeframe: 1}, {timeframe: 5}];
  assert.equal(b.RestoreMultiAlertsCheckpoint(), true);
  assert.deepEqual(b.MultiAlertStates, a.MultiAlertStates);
  assert.equal(store.has(b.MultiAlertResumePeriodKey(0, "checkpoint")), true);
  assert.equal(runtime(store, "OTHER").RestoreMultiAlertsCheckpoint(), true);
});

test("two charts of one symbol no longer overwrite each other's cursors", () => {
  const store = new Map();
  // DEUX GRAPHIQUES DU MÊME SYMBOLE. Les cinq valeurs étaient écrites sous une
  // clé indépendante du graphique : la seconde sauvegarde écrasait la première,
  // et la reprise repartait de l'état d'un graphique arbitraire. Le graphique
  // dont le curseur était le moins avancé perdait ses bougies en attente,
  // c'est-à-dire des alertes jamais émises, sans aucune trace.
  const m5 = runtime(store, "TEST", 42, 5);
  m5.MultiAlertStates = [{timeframe: 1, observedBar: 400, pendingBar: 200, pendingExitBar: 0,
    lastEntryAlertBar: 100, lastExitAlertBar: 0}];
  assert.equal(m5.SaveMultiAlertsCheckpoint(), true);
  const h1 = runtime(store, "TEST", 77, 60);
  h1.MultiAlertStates = [{timeframe: 1, observedBar: 900, pendingBar: 0, pendingExitBar: 0,
    lastEntryAlertBar: 0, lastExitAlertBar: 0}];
  assert.equal(h1.SaveMultiAlertsCheckpoint(), true);
  // Les marqueurs d'envoi, eux, restent COMMUNS et ne font que monter : une
  // bougie déjà alertée par l'autre graphique ne l'est pas deux fois, y compris
  // pendant que les deux tournent.
  assert.equal(h1.MultiAlertStates[0].lastEntryAlertBar, 100,
    "le marqueur d'envoi du M5 remonte dans l'état du H1");
  // Le magasin commun ne doit PAS réutiliser les noms de champs de l'ancien
  // checkpoint partagé : « sententry » y désignait déjà la même variable.
  assert.equal(store.has(m5.MultiAlertSentKey(1, "entry0")), true);
  assert.notEqual(m5.MultiAlertSentKey(1, "entry0"),
    m5.MultiAlertResumeKey(1, "sententry0"),
    "le magasin commun n'écrase pas les champs de l'ancien checkpoint partagé");
  const back = runtime(store, "TEST", 13, 5);
  back.MultiAlertStates = [{timeframe: 1}];
  assert.equal(back.RestoreMultiAlertsCheckpoint(), true);
  assert.equal(back.MultiAlertStates[0].observedBar, 400,
    "la sauvegarde du H1 n'a pas écrasé le curseur du M5");
  assert.equal(back.MultiAlertStates[0].pendingBar, 200,
    "la bougie en attente du M5 n'est plus perdue");
  assert.equal(back.MultiAlertStates[0].lastEntryAlertBar, 100);
  // Et le H1 garde les siens.
  const other = runtime(store, "TEST", 13, 60);
  other.MultiAlertStates = [{timeframe: 1}];
  assert.equal(other.RestoreMultiAlertsCheckpoint(), true);
  assert.equal(other.MultiAlertStates[0].observedBar, 900);
});

test("the shared checkpoint migrates without losing pending alerts", () => {
  const store = new Map(), old = runtime(store);
  const fields = ["observed", "entry", "exit", "sententry", "sentexit"];
  const values = [400, 200, 300, 100, 100];
  store.set(old.MultiAlertResumeKey(0, "checkpoint"), 0);
  fields.forEach((field, index) => {
    store.set(old.MultiAlertResumeKey(1, `${field}0`), values[index]);
  });
  old.MultiAlertStates = [{timeframe: 1}];
  assert.equal(old.RestoreMultiAlertsCheckpoint(), true);
  assert.deepEqual(old.MultiAlertStates[0], {
    timeframe: 1, observedBar: 400, pendingBar: 200, pendingExitBar: 300,
    lastEntryAlertBar: 100, lastExitAlertBar: 100,
  });
  assert.equal(old.SaveMultiAlertsCheckpoint(), true);
  assert.equal(store.has(old.MultiAlertResumePeriodKey(0, "checkpoint")), true,
    "la sauvegarde passe sous la clé du graphique");
  const again = runtime(store);
  again.MultiAlertStates = [{timeframe: 1}];
  assert.equal(again.RestoreMultiAlertsCheckpoint(), true);
  assert.deepEqual(again.MultiAlertStates, old.MultiAlertStates);
});

test("legacy chart-bound snapshots remain readable during upgrade", () => {
  const store = new Map(), old = runtime(store);
  store.set(old.MultiAlertResumeLegacyKey(0, "saved"), 1000);
  const fields = ["observed", "entry", "exit", "sententry", "sentexit"];
  const values = [400, 200, 300, 100, 100];
  fields.forEach((field, index) => {
    store.set(old.MultiAlertResumeLegacyKey(1, field), values[index]);
  });
  const restored = runtime(store);
  restored.MultiAlertStates = [{timeframe: 1}];
  assert.equal(restored.RestoreMultiAlertsCheckpoint(), true);
  assert.deepEqual(restored.MultiAlertStates[0], {
    timeframe: 1, observedBar: 400, pendingBar: 200, pendingExitBar: 300,
    lastEntryAlertBar: 100, lastExitAlertBar: 100,
  });
});

test("checkpoint writes retain the last complete generation on failure", () => {
  const store = new Map(), a = runtime(store);
  a.MultiAlertStates = [{timeframe: 1, observedBar: 400, pendingBar: 200, pendingExitBar: 300, lastEntryAlertBar: 0, lastExitAlertBar: 0}];
  assert.equal(a.SaveMultiAlertsCheckpoint(), true);
  a.MultiAlertStates[0].pendingBar = 250;
  a.failKey = ":1:entry1";
  assert.equal(a.SaveMultiAlertsCheckpoint(), false);
  assert.equal(store.get(a.MultiAlertResumePeriodKey(0, "checkpoint")), 0,
    "a failed inactive-slot write leaves the previous checkpoint selected");
  assert(a.logs.some(x => x.includes("sauvegarde")));
  a.failKey = null;
  assert.equal(a.SaveMultiAlertsCheckpoint(), true);
  store.set(a.MultiAlertResumePeriodKey(1, "entry1"), NaN);
  const b = runtime(store);
  b.MultiAlertStates = [{timeframe: 1}];
  assert.equal(b.RestoreMultiAlertsCheckpoint(), false);
  assert.equal(store.has(b.MultiAlertResumePeriodKey(0, "checkpoint")), true,
    "failed recovery preserves the checkpoint marker");
});
