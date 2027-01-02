const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");
const util = require("node:util");

// La journalisation existe pour MESURER si les écarts EMA/VWAP séparent les
// signaux qui atteignent leur TP de ceux qui touchent leur stop, avant d'en
// faire un filtre. Ce qui est éprouvé ici, c'est qu'aucun signal ne disparaît
// sans ligne, qu'aucune ligne n'est écrite sur des données incomplètes, et que
// les écarts décrivent bien la bougie de confirmation du signal.

const source = fs.readFileSync("MQL5/Include/SilentWolf/SilentWolfJournal.mqh", "utf8")
  .replace(/\r\n/g, "\n");

function extract(name) {
  const start = source.search(new RegExp(`\\b(?:bool|string|int|double|void) ${name}\\(`));
  assert(start >= 0, name);
  const open = source.indexOf("{", start);
  let end = open + 1, depth = 1;
  for (; depth && end < source.length; end++) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
  }
  assert.equal(depth, 0, name);
  return source.slice(start, end);
}

const NAMES = ["SwJournalOutcomeToken", "SwJournalOutcomeIsFinal", "SwJournalField",
  "SwJournalFileName", "SwJournalStateKey", "SwJournalAlreadyWritten",
  "SwJournalCapture", "SwJournalPrice", "SwJournalWrite",
  "SwJournalUpdate", "SwJournalFlush"];

function translate(code) {
  return code
    .replace(/\b(?:bool|string|int|double|void)\s+(\w+)\(([^)]*)\)/,
      (_, name, args) => "function " + name + "(" +
        args.replace(/\bconst\s+/g, "")
          .replace(/\b(?:int|double|string|datetime)\s*&?\s*/g, "") + ")")
    // Les conversions explicites de MQL5 n'ont pas d'équivalent en JS.
    .replace(/\((?:int|long|double|datetime|string|uint|ulong)\)\s*/g, "")
    // SwGapsAt rend quatre valeurs par paramètre de sortie, ce que JS ne sait
    // pas faire : le bouchon rend un objet, comme dans market-panel.test.js.
    .replace("double beam, extension, vwapGap, atr;\n"
      + "   if(!SwGapsAt(shift, beam, extension, vwapGap, atr))\n      return false;",
      "const gaps = SwGapsAt(shift);\n   if(!gaps) return false;\n"
      + "   const beam = gaps.beamAtr, extension = gaps.extensionAtr,"
      + " vwapGap = gaps.vwapAtr, atr = gaps.atr;")
    .replace(/StringReplace\((\w+), ("(?:[^"\\]|\\.)*"), ("(?:[^"\\]|\\.)*")\);/g,
      "$1 = $1.split($2).join($3);")
    .replace("if(!GlobalVariableGet(SwJournalStateKey(), lastWritten))\n      return false;",
      "const read = GlobalVariableGet(SwJournalStateKey(), lastWritten);\n"
      + "   if(!read) return false;\n   lastWritten = read.value;")
    .replace(/\b(?:bool|string|int|double|datetime)\s+/g, "let ");
}

function journal(shared) {
  if (shared === undefined) shared = { files: {}, globals: {} };
  const c = {
    // Réglages
    InpJournalSignals: true, InpInternalBufferOnly: false,
    // État du signal courant, tel que l'indicateur le publie
    LatestSignalTime: 0, LatestSignalStatus: "--", LatestSignalDirection: 1,
    // Prix auquel l'issue du dernier signal s'est jouée. Entrée 1,25 et stop
    // 1,20 : le risque vaut 0,05, donc 1,35 fait +2 R et 1,20 fait -1 R.
    LatestSignalExitPrice: 1.35,
    LatestSignalName: "Pin bar", LatestEntry1Price: 1.25, LatestStopPrice: 1.2,
    LatestTakeProfit1: 1.30, LatestTakeProfit2: 1.35, LatestTakeProfit3: 1.40,
    LatestMaxTargetReached: 3,
    SwMarketStage: "HAUSSIER", SwLatestDiv7: "AUCUN", SwLatestDiv14: "HAUSSIER",
    // État interne du journal
    SwJournalHasPending: false, SwJournalSignalTime: 0, SwJournalDirection: 0,
    SwJournalPatternName: "", SwJournalEntry: 0, SwJournalStop: 0,
    SwJournalTakeProfit: 0, SwJournalTakeProfit2: 0, SwJournalTakeProfit3: 0,
    SwJournalMaxTargetReached: 0, SwJournalAtr: 0, SwJournalBeamAtr: 0,
    SwJournalExtensionAtr: 0, SwJournalVwapAtr: 0, SwJournalOrder: "",
    SwJournalSlopes: "", SwJournalStage: "", SwJournalDiv7: "", SwJournalDiv14: "",
    SwJournalWriteFailed: false,
    // Plateforme
    _Symbol: "EURUSD", _Period: 240, _Digits: 5,
    EMPTY_VALUE: Number.MAX_VALUE, INVALID_HANDLE: -1,
    TIME_DATE: 1, TIME_MINUTES: 2, SEEK_END: 2,
    FILE_READ: 1, FILE_WRITE: 2, FILE_CSV: 4, FILE_ANSI: 8,
    MathIsValidNumber: Number.isFinite,
    StringFormat: util.format,
    DoubleToString: (value, digits) => value.toFixed(digits),
    IntegerToString: value => String(value),
    TimeToString: (time, flags) => `${time}`,
    TimeCurrent: () => 9999,
    GetLastError: () => 5004,
    prints: [],
    Print: (...parts) => c.prints.push(parts.join("")),
    SwTimeframeName: () => "H4",
    // La bougie de confirmation du signal est à `barShift` du bord droit.
    barShift: 4,
    iBarShift: () => c.barShift,
    iTime: (_symbol, _period, shift) =>
      (shift === c.barShift ? c.LatestSignalTime : 777),
    // Écarts : le décalage demandé est enregistré, pour vérifier qu'ils sont
    // lus sur la bougie DU SIGNAL et non sur la dernière close.
    gapShifts: [], gapsReadable: true,
    SwGapsAt: shift => {
      c.gapShifts.push(shift);
      return c.gapsReadable
        ? { beamAtr: 1.8532, extensionAtr: 0.4249, vwapAtr: -0.1807, atr: 0.0042 }
        : null;
    },
    orderShifts: [], slopeShifts: [],
    SwEmaOrderAt: shift => { c.orderShifts.push(shift); return "HAUSSIER (50>100>200)"; },
    SwTrendAt: shift => { c.slopeShifts.push(shift); return "50: HAUSSIER - 100: HAUSSIER - 200: HAUSSIER"; },
    // Variables globales du terminal : elles SURVIVENT au rechargement de
    // l'indicateur, contrairement à tout le reste de l'état du journal.
    globals: shared.globals, globalGets: 0, globalSetFails: false,
    GlobalVariableGet: (name, out) => {
      c.globalGets++;
      if (c.globals[name] === undefined) return false;
      return { value: c.globals[name] };
    },
    GlobalVariableSet: (name, value) => {
      if (c.globalSetFails) return 0;
      c.globals[name] = value;
      return 1;
    },
    // Fichier simulé : nom -> lignes, chaque ligne étant le tableau des colonnes.
    files: shared.files, openName: "", openFails: false, seekFails: false, opens: 0,
    FileOpen: name => {
      if (c.openFails) return c.INVALID_HANDLE;
      if (c.files[name] === undefined) c.files[name] = [];
      c.openName = name;
      c.opens++;
      return 7;
    },
    FileSeek: () => !c.seekFails,
    FileTell: () => (c.files[c.openName].length > 0 ? 1 : 0),
    FileWrite: (handle, ...columns) => { c.files[c.openName].push(columns); return 1; },
    FileClose: () => {},
  };
  vm.createContext(c);
  for (const name of NAMES)
    vm.runInContext(translate(extract(name)), c);
  c.rows = () => c.files["SilentWolf_journal_EURUSD_H4.csv"] || [];
  return c;
}

test("outcome tokens are stable ASCII, independent of the displayed labels", () => {
  const c = journal();
  assert.deepEqual([
    "TP3 ATTEINT (FINAL)", "TP1 ATTEINT", "TP2 ATTEINT",
    "STOP TOUCHÉ", "ORDRE INTRABAR INCONNU", "PÉRIMÉ",
    "SORTIE CONTRAIRE", "ACTIF", "ACTIF (TP n/d)", "n/d (ASK)",
    "n/d (HISTORIQUE)", "n/d (STOP)", "--", "libellé inconnu",
  ].map(c.SwJournalOutcomeToken), [
    "TP3_ATTEINT", "TP1_JALON", "TP2_JALON",
    "STOP_TOUCHE", "INTRABAR_INCONNU", "PERIME",
    "SORTIE_CONTRAIRE", "ACTIF", "ACTIF", "NON_RESOLU_ASK",
    "HISTORIQUE", "STOP_INVALIDE", "INDETERMINE", "INDETERMINE",
  ]);
  // Une issue finale ne changera plus. NON_RESOLU_ASK n'en est PAS une : une
  // vente non résolue peut encore devenir PERIME.
  for (const token of ["TP3_ATTEINT", "STOP_TOUCHE", "INTRABAR_INCONNU", "PERIME",
    "SORTIE_CONTRAIRE"])
    assert.equal(c.SwJournalOutcomeIsFinal(token), true, token);
  // LES JALONS N'EN SONT PAS : un signal au TP1 court encore, et peut finir
  // au stop. Les tenir pour finals ecrirait son issue trop tot et, pire,
  // bloquerait l'ecriture de l'issue reelle, la cle de deduplication etant
  // posee sur l'heure du signal.
  for (const token of ["ACTIF", "TP1_JALON", "TP2_JALON", "NON_RESOLU_ASK",
    "HISTORIQUE", "STOP_INVALIDE", "INDETERMINE"])
    assert.equal(c.SwJournalOutcomeIsFinal(token), false, token);

  // Un « ; » dans une valeur décalerait toutes les colonnes suivantes.
  assert.equal(c.SwJournalField("a;b"), "a,b");
  assert.equal(c.SwJournalField("a\nb\rc"), "a b c");
  assert.equal(c.SwJournalField("HAUSSIER"), "HAUSSIER");
});

test("nothing is written while the signal is still running", () => {
  const c = journal();
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "ACTIF";
  c.SwJournalUpdate();
  assert.equal(c.SwJournalHasPending, true, "le signal est capturé dès sa parution");
  assert.deepEqual(c.rows(), [], "mais rien n'est écrit tant qu'il court");
  c.SwJournalUpdate();
  c.SwJournalUpdate();
  assert.deepEqual(c.rows(), [], "ni aux passages suivants");
  assert.equal(c.opens, 0, "le fichier n'est même pas ouvert");

  // Les écarts, l'ordre et les pentes sont lus sur la bougie DU SIGNAL.
  assert.deepEqual(c.gapShifts, [4]);
  assert.deepEqual(c.orderShifts, [4]);
  assert.deepEqual(c.slopeShifts, [4]);
});

test("a resolved outcome writes exactly one line, with a header once", () => {
  const c = journal();
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "ACTIF";
  // Le jalon vaut ENCORE 0 a la capture : il ne grandira qu'ensuite. S'il
  // etait fige ici, la ligne ecrirait 0 au lieu de 3.
  c.LatestMaxTargetReached = 0;
  c.SwJournalUpdate();
  c.LatestSignalStatus = "TP3 ATTEINT (FINAL)";
  c.LatestMaxTargetReached = 3;
  c.SwJournalUpdate();
  const rows = c.rows();
  assert.equal(rows.length, 2, "un en-tête puis une ligne");
  assert.equal(rows[0][0], "heure_signal");
  assert.equal(rows[0].length, rows[1].length,
    "autant de colonnes dans l'en-tête que dans les données");
  assert.equal(rows[0].length, 26);
  const line = Object.fromEntries(rows[0].map((name, i) => [name, rows[1][i]]));
  assert.equal(line.issue, "TP3_ATTEINT");
  // Trois prix de cible, et le jalon le plus haut franchi. Ce dernier est un
  // FAIT distinct de l'issue : un signal peut avoir franchi TP1 puis toucher
  // le stop, auquel cas l'issue dit STOP_TOUCHE et tp_atteint dit 1.
  assert.equal(line.tp1, "1.30000");
  assert.equal(line.tp2, "1.35000");
  assert.equal(line.tp3, "1.40000");
  assert.equal(line.tp_atteint, "3");
  assert.equal(line.motif, "issue_finale");
  assert.equal(line.sens, "ACHAT");
  assert.equal(line.symbole, "EURUSD");
  assert.equal(line.periode, "H4");
  assert.equal(line.figure, "Pin bar");
  assert.equal(line.faisceau_ema_atr, "1.8532");
  assert.equal(line.extension_ema50_atr, "0.4249");
  assert.equal(line.ecart_vwap_atr, "-0.1807");
  assert.equal(line.atr, "0.00420");
  assert.equal(line.entree, "1.25000");
  assert.equal(line.stade_marche, "HAUSSIER");
  assert.equal(line.divergence_rsi7, "AUCUN");
  assert.equal(line.divergence_rsi14, "HAUSSIER");
  assert.equal(line.age_bougies, "4");
  // Le prix de sortie et le R en découlent : c'est lui qui rend l'ESPÉRANCE
  // calculable, là où le taux de réussite seul ne suffit pas à juger un filtre.
  assert.equal(line.prix_sortie, "1.35000");
  assert.equal(line.r_realise, "2.000", "un TP à 2R rend +2 R, par construction");
  assert.equal(c.SwJournalHasPending, false, "le signal quitte le journal");

  // Un signal résolu n'est pas réécrit à chaque passage.
  c.SwJournalUpdate();
  c.SwJournalUpdate();
  assert.equal(c.rows().length, 2, "une issue finale n'est écrite qu'une fois");

  // Le signal suivant s'ajoute SANS nouvel en-tête.
  c.LatestSignalTime = 200;
  c.LatestSignalStatus = "ACTIF";
  c.SwJournalUpdate();
  c.LatestSignalStatus = "STOP TOUCHÉ";
  c.SwJournalUpdate();
  assert.equal(c.rows().length, 3, "une seule ligne de plus");
  assert.equal(c.rows()[2][rows[0].indexOf("issue")], "STOP_TOUCHE");

  // Un prix indisponible reste vide plutôt que d'écrire une valeur sentinelle.
  assert.equal(c.SwJournalPrice(c.EMPTY_VALUE), "");
  assert.equal(c.SwJournalPrice(Number.NaN), "");
  assert.equal(c.SwJournalPrice(1.5), "1.50000");
});

test("a milestone already crossed survives the stop that follows", () => {
  // LE CAS QUI COMPTE POUR L'ANALYSE : TP1 franchi, puis le stop touche.
  // L'issue est bien un stop et le R deduit vaut -1, parce que l'indicateur
  // IGNORE la part sortie au TP1. tp_atteint conserve le fait, ce qui permet
  // de recalculer le resultat sous n'importe quelle politique de sortie
  // partielle. Confondre les deux surestimerait les pertes.
  const c = journal();
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "TP1 ATTEINT";
  c.LatestMaxTargetReached = 1;
  c.SwJournalUpdate();
  assert.equal(c.rows().length, 0, "un jalon n'ecrit rien : le signal court");
  c.LatestSignalStatus = "STOP TOUCHÉ";
  c.LatestSignalExitPrice = 1.19;
  c.SwJournalUpdate();
  const rows = c.rows();
  assert.equal(rows.length, 2);
  const line = Object.fromEntries(rows[0].map((name, i) => [name, rows[1][i]]));
  assert.equal(line.issue, "STOP_TOUCHE");
  assert.equal(line.tp_atteint, "1");
  assert.equal(line.prix_sortie, "1.19000");
});

test("a superseded signal is not lost", () => {
  const c = journal();
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "ACTIF";
  c.SwJournalUpdate();
  // L'indicateur ne suit QUE le dernier signal : sans cette écriture, le
  // précédent disparaîtrait sans trace.
  c.LatestSignalTime = 200;
  c.SwJournalUpdate();
  const rows = c.rows();
  assert.equal(rows.length, 2, "l'en-tête et la ligne du signal remplacé");
  const header = rows[0];
  assert.equal(rows[1][header.indexOf("heure_signal")], "100");
  assert.equal(rows[1][header.indexOf("motif")], "remplace");
  assert.equal(rows[1][header.indexOf("issue")], "ACTIF");
  assert.equal(c.SwJournalHasPending, true, "le nouveau signal est capturé dans la foulée");
  assert.equal(c.SwJournalSignalTime, 200);
});

test("a sell never resolves, and the journal says so rather than guessing", () => {
  const c = journal();
  c.LatestSignalDirection = -1;
  c.LatestSignalTime = 100;
  // SignalStatus ne résout aucune vente : les OHLC Bid ne reconstituent pas le
  // chemin Ask. Elle ne doit donc pas être écrite comme si elle était tranchée.
  c.LatestSignalStatus = "n/d (ASK)";
  c.SwJournalUpdate();
  c.SwJournalUpdate();
  assert.deepEqual(c.rows(), [], "NON_RESOLU_ASK n'est pas une issue finale");
  c.LatestSignalStatus = "PÉRIMÉ";
  c.SwJournalUpdate();
  const rows = c.rows();
  assert.equal(rows.length, 2);
  assert.equal(rows[1][rows[0].indexOf("issue")], "PERIME");
  assert.equal(rows[1][rows[0].indexOf("sens")], "VENTE");
});

test("an unreadable confirmation bar is retried, never written half-empty", () => {
  const c = journal();
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "TP3 ATTEINT (FINAL)";
  c.gapsReadable = false;
  c.SwJournalUpdate();
  assert.equal(c.SwJournalHasPending, false);
  assert.deepEqual(c.rows(), [], "pas de ligne avec des écarts manquants");
  c.SwJournalUpdate();
  assert.deepEqual(c.rows(), [], "et toujours pas au passage suivant");
  assert.equal(c.gapShifts.length, 2, "mais la lecture est bien retentée");
  // Données revenues : le signal est capturé puis écrit.
  c.gapsReadable = true;
  c.SwJournalUpdate();
  assert.equal(c.rows().length, 2, "la donnée rétablie produit la ligne");

  // Bougie de confirmation introuvable : même traitement.
  const d = journal();
  d.LatestSignalTime = 100;
  d.LatestSignalStatus = "ACTIF";
  d.barShift = 0;
  d.SwJournalUpdate();
  assert.equal(d.SwJournalHasPending, false, "le décalage 0 n'est pas une bougie close");
  assert.deepEqual(d.rows(), []);
  assert.deepEqual(d.gapShifts, [], "aucun écart n'est même demandé");
});

test("removing the indicator flushes a running signal", () => {
  const c = journal();
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "ACTIF";
  c.SwJournalUpdate();
  c.SwJournalFlush();
  const rows = c.rows();
  assert.equal(rows.length, 2);
  assert.equal(rows[1][rows[0].indexOf("motif")], "arret");
  assert.equal(c.SwJournalHasPending, false);
  c.SwJournalFlush();
  assert.equal(c.rows().length, 2, "un second retrait n'écrit rien");
});

test("the journal is off by default and never runs for internal readers", () => {
  for (const [label, off] of [
    ["paramètre inactif", { InpJournalSignals: false }],
    ["lecteur interne", { InpInternalBufferOnly: true }],
  ]) {
    const c = journal();
    Object.assign(c, off);
    c.LatestSignalTime = 100;
    c.LatestSignalStatus = "TP3 ATTEINT (FINAL)";
    c.SwJournalUpdate();
    c.SwJournalFlush();
    assert.deepEqual(c.rows(), [], `${label} : aucune écriture`);
    assert.equal(c.opens, 0, `${label} : aucun fichier ouvert`);
    assert.deepEqual(c.gapShifts, [], `${label} : aucune lecture`);
  }
  // Le paramètre est bien INACTIF par défaut dans les deux indicateurs, et
  // déclaré APRÈS InpInternalReplayFrom : l'ordre des `input` est un contrat
  // positionnel avec MultiAlertParameters, que IndicatorCreate passe par rang.
  for (const path of [
    "MQL5/Indicators/Forex/silentwolfforex.mq5",
    "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
  ]) {
    const indicator = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    assert.match(indicator, /input bool\s+InpJournalSignals\s+= false;/,
      `${path} : journalisation inactive par défaut`);
    assert(indicator.indexOf("InpJournalSignals")
      > indicator.indexOf("input datetime InpInternalReplayFrom"),
      `${path} : déclaré après le dernier paramètre transmis aux lecteurs`);
    assert.match(indicator, /SwJournalUpdate\(\);/, `${path} : appelé par le minuteur`);
    assert.match(indicator, /EventKillTimer\(\);\n\s*SwJournalFlush\(\);/,
      `${path} : vidé au retrait de l'indicateur`);
  }
});

test("the exit price belongs to the signal being written, and only to a final one", () => {
  const col = (c, name) => {
    const rows = c.rows();
    return rows[rows.length - 1][rows[0].indexOf(name)];
  };

  // LE PIÈGE : quand un signal en remplace un autre, LatestSignalExitPrice
  // décrit DÉJÀ le nouveau. L'écrire attribuerait la sortie de l'un à l'autre.
  const c = journal();
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "ACTIF";
  c.SwJournalUpdate();
  c.LatestSignalTime = 200;
  c.LatestSignalExitPrice = 1.33;   // appartient au signal 200, pas au 100
  c.SwJournalUpdate();
  assert.equal(col(c, "motif"), "remplace");
  assert.equal(col(c, "prix_sortie"), "", "un signal remplacé n'a pas de sortie");
  assert.equal(col(c, "r_realise"), "");

  // Même règle à l'arrêt : le signal court encore.
  const d = journal();
  d.LatestSignalTime = 100;
  d.LatestSignalStatus = "ACTIF";
  d.SwJournalUpdate();
  d.LatestSignalExitPrice = 1.33;
  d.SwJournalFlush();
  assert.equal(col(d, "motif"), "arret");
  assert.equal(col(d, "prix_sortie"), "");
  assert.equal(col(d, "r_realise"), "");

  // Un stop touché vaut -1 R, par construction.
  const e = journal();
  e.LatestSignalTime = 100;
  e.LatestSignalStatus = "STOP TOUCHÉ";
  e.LatestSignalExitPrice = 1.2;
  e.SwJournalUpdate();
  assert.equal(col(e, "prix_sortie"), "1.20000");
  assert.equal(col(e, "r_realise"), "-1.000");

  // PERIME et SORTIE_CONTRAIRE : les deux issues dont le R n'était PAS
  // calculable avant cette colonne. Entrée 1,25, stop 1,20, risque 0,05.
  const f = journal();
  f.LatestSignalTime = 100;
  f.LatestSignalStatus = "PÉRIMÉ";
  f.LatestSignalExitPrice = 1.2635;
  f.SwJournalUpdate();
  assert.equal(col(f, "issue"), "PERIME");
  assert.equal(col(f, "r_realise"), "0.270", "(1,2635 - 1,25) / 0,05 = +0,27 R");

  // Une vente : le R est signé par le sens, pas par la direction du prix.
  const g = journal();
  g.LatestSignalDirection = -1;
  g.LatestEntry1Price = 1.25;
  g.LatestStopPrice = 1.3;
  g.LatestSignalTime = 100;
  g.LatestSignalStatus = "PÉRIMÉ";
  g.LatestSignalExitPrice = 1.15;
  g.SwJournalUpdate();
  assert.equal(col(g, "sens"), "VENTE");
  assert.equal(col(g, "r_realise"), "2.000", "une vente qui baisse gagne");

  // Issue finale SANS prix de sortie : l'ordre intrabar n'est pas décidable,
  // donc le R non plus. Ni zéro, ni une moyenne : rien.
  const h = journal();
  h.LatestSignalTime = 100;
  h.LatestSignalStatus = "ORDRE INTRABAR INCONNU";
  h.LatestSignalExitPrice = h.EMPTY_VALUE;
  h.SwJournalUpdate();
  assert.equal(col(h, "issue"), "INTRABAR_INCONNU");
  assert.equal(col(h, "prix_sortie"), "");
  assert.equal(col(h, "r_realise"), "");

  // Un stop invalide ne produit pas de R non plus : division par un risque nul.
  const i = journal();
  i.LatestStopPrice = 1.25;       // égal à l'entrée : risque nul
  i.LatestSignalTime = 100;
  i.LatestSignalStatus = "PÉRIMÉ";
  i.LatestSignalExitPrice = 1.3;
  i.SwJournalUpdate();
  assert.equal(col(i, "prix_sortie"), "1.30000");
  assert.equal(col(i, "r_realise"), "", "aucun R sans risque mesurable");
});

test("a signal already closed is never journalled twice", () => {
  const shared = { files: {}, globals: {} };
  const c = journal(shared);
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "ACTIF";
  c.SwJournalUpdate();
  c.LatestSignalStatus = "TP3 ATTEINT (FINAL)";
  c.SwJournalUpdate();
  assert.equal(c.rows().length, 2);
  assert.equal(shared.globals["SW.journal.EURUSD.H4"], 100,
    "l'avancement est conservé par symbole et par unité de temps");

  // RECHARGEMENT de l'indicateur : changement d'unité de temps, recompilation
  // ou redémarrage du terminal. Tout l'état interne repart de zéro, et le
  // dernier signal du graphique est toujours ce même signal, déjà résolu.
  const d = journal(shared);
  d.LatestSignalTime = 100;
  d.LatestSignalStatus = "TP3 ATTEINT (FINAL)";
  d.SwJournalUpdate();
  assert.equal(d.rows().length, 2, "aucune ligne de plus : le signal est déjà clos");
  assert.equal(d.SwJournalHasPending, false);
  assert.deepEqual(d.gapShifts, [], "et il n'est même pas relu");

  // Vérifié une fois par signal, pas à chaque passage du minuteur.
  const gets = d.globalGets;
  d.SwJournalUpdate();
  d.SwJournalUpdate();
  d.SwJournalUpdate();
  assert.equal(d.globalGets, gets, "la variable globale n'est plus interrogée");
  assert.equal(d.rows().length, 2);

  // Un signal PLUS RÉCENT n'est pas bloqué par celui qui précède.
  d.LatestSignalTime = 200;
  d.LatestSignalStatus = "ACTIF";
  d.SwJournalUpdate();
  assert.equal(d.SwJournalHasPending, true);
  d.LatestSignalStatus = "STOP TOUCHÉ";
  d.SwJournalUpdate();
  assert.equal(d.rows().length, 3);
  assert.equal(shared.globals["SW.journal.EURUSD.H4"], 200);
});

test("a signal still running at shutdown stays journallable", () => {
  const shared = { files: {}, globals: {} };
  const c = journal(shared);
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "ACTIF";
  c.SwJournalUpdate();
  c.SwJournalFlush();
  assert.equal(c.rows().length, 2);
  // « arret » n'enregistre RIEN : le signal court encore, et son issue réelle
  // doit encore pouvoir arriver au journal.
  assert.equal(shared.globals["SW.journal.EURUSD.H4"], undefined);

  const d = journal(shared);
  d.LatestSignalTime = 100;
  d.LatestSignalStatus = "TP3 ATTEINT (FINAL)";
  d.SwJournalUpdate();
  const rows = d.rows();
  assert.equal(rows.length, 3, "l'issue réelle est bien ajoutée après le redémarrage");
  assert.equal(rows[2][rows[0].indexOf("motif")], "issue_finale");
  assert.equal(shared.globals["SW.journal.EURUSD.H4"], 100);
  // D'où la règle d'analyse : ne garder que motif = issue_finale. La ligne
  // « arret » du même signal est vraie, mais ce n'est pas une issue.
  assert.equal(rows[1][rows[0].indexOf("motif")], "arret");
  assert.equal(rows[1][rows[0].indexOf("heure_signal")], "100");
  assert.equal(rows[2][rows[0].indexOf("heure_signal")], "100");
});

test("a superseded signal does not block the journal", () => {
  const shared = { files: {}, globals: {} };
  const c = journal(shared);
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "ACTIF";
  c.SwJournalUpdate();
  c.LatestSignalTime = 200;
  c.SwJournalUpdate();
  // « remplace » n'enregistre rien non plus : l'avancement ne note que des
  // issues finales, et 100 n'en a jamais eu.
  assert.equal(shared.globals["SW.journal.EURUSD.H4"], undefined);

  // Un échec d'enregistrement laisse la ligne écrite et le signale.
  const d = journal();
  d.globalSetFails = true;
  d.LatestSignalTime = 300;
  d.LatestSignalStatus = "TP3 ATTEINT (FINAL)";
  d.SwJournalUpdate();
  assert.equal(d.rows().length, 2, "la ligne est écrite malgré tout");
  assert.equal(d.prints.length, 1);
  assert.match(d.prints[0], /avancement du journal/);
});

test("a file that cannot be opened disables the journal once, with one trace", () => {
  const c = journal();
  c.openFails = true;
  c.LatestSignalTime = 100;
  c.LatestSignalStatus = "ACTIF";
  c.SwJournalUpdate();
  c.LatestSignalStatus = "TP3 ATTEINT (FINAL)";
  c.SwJournalUpdate();
  c.SwJournalUpdate();
  c.SwJournalUpdate();
  assert.equal(c.SwJournalWriteFailed, true);
  assert.equal(c.prints.length, 1,
    "une seule trace : un journal illisible ne doit pas inonder le journal MT5");
  assert.match(c.prints[0], /journal .* impossible a ouvrir/);

  // Même traitement si le positionnement en fin de fichier échoue.
  const d = journal();
  d.seekFails = true;
  d.LatestSignalTime = 100;
  d.LatestSignalStatus = "TP3 ATTEINT (FINAL)";
  d.SwJournalUpdate();
  d.SwJournalUpdate();
  assert.equal(d.SwJournalWriteFailed, true);
  assert.equal(d.prints.length, 1);
  assert.deepEqual(d.rows(), [], "aucune ligne écrite en aveugle");

  // Le garde-fou vit DANS SwJournalWrite, pas chez ses appelants : une fois le
  // journal en échec, aucun appelant ne peut le rouvrir. Aucun flux actuel ne
  // produit cet état avec un signal encore en attente — d'où le montage direct,
  // qui est exactement ce que protège un garde-fou défensif.
  const e = journal();
  e.SwJournalWriteFailed = true;
  e.SwJournalHasPending = true;
  e.SwJournalSignalTime = 100;
  e.LatestSignalStatus = "TP3 ATTEINT (FINAL)";
  assert.equal(e.SwJournalWrite("TP3_ATTEINT", "issue_finale"), false,
    "un journal en échec refuse d'écrire");
  e.SwJournalFlush();
  assert.equal(e.opens, 0, "et aucun appelant ne rouvre le fichier");
  assert.deepEqual(e.prints, [], "ni ne réémet de trace");
});
