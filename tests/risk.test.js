// Verifie les calculs de risque et de money management de l'Expert Advisor,
// ainsi que le contrat qui le lie aux indicateurs (numeros de buffers et
// liste des parametres transmis aux instances lectrices).
//
// Comme pour les autres tests du depot, ce sont des simulations des
// expressions MQL5 hors terminal : elles ne remplacent ni la compilation dans
// MetaEditor, ni un essai en direct sur MT5.
const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");

const RISK = "MQL5/Include/SilentWolf/SilentWolfRisk.mqh";
const MONEY = "MQL5/Include/SilentWolf/SilentWolfMoneyManager.mqh";
const EXPERT = "MQL5/Experts/SilentWolf/SilentWolfTrader.mq5";
const INDICATORS = [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
];

function read(path) {
  return fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
}

// Les interdictions portent sur le CODE : un commentaire qui cite OrderSend
// pour expliquer pourquoi il est interdit ne doit pas declencher le garde-fou.
function stripComments(source) {
  return source.replace(/\/\*[\s\S]*?\*\//g, "").replace(/\/\/[^\n]*/g, "");
}

// Extrait une fonction par son nom et la traduit vers le sous-ensemble de
// JavaScript utilise par les autres tests du depot.
function extract(source, name) {
  const start = source.search(new RegExp("\\b(?:string|bool|int|double|void) " + name + "\\("));
  assert(start >= 0, name + " manquante");
  const open = source.indexOf("{", start);
  let depth = 1;
  let end = open + 1;
  for (; depth && end < source.length; end++) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
  }
  assert.equal(depth, 0, name + " : accolades desequilibrees");
  return source.slice(start, end);
}

function translate(code) {
  return code
    .replace(/\b(?:string|bool|int|double|void)\s+(\w+)\(([\s\S]*?)\)\s*\n?\s*\{/,
      (_, name, args) => "function " + name + "(" +
        args.replace(/\bconst\s+/g, "")
          .replace(/\b(?:int|double|string|bool|long)\s*&?\s*/g, "")
          .replace(/\s+/g, " ").trim() + ")\n{")
    .replace(/\((?:double|int|long)\)/g, "")
    .replace(/\b(?:bool|string|int|double|long)\s+(?=\w+\s*=)/g, "let ");
}

const sandbox = {
  MathIsValidNumber: Number.isFinite,
  MathAbs: Math.abs,
  MathMin: Math.min,
  MathMax: Math.max,
  MathFloor: Math.floor,
  MathCeil: Math.ceil,
  MathRound: Math.round,
  NormalizeDouble: (value, digits) => Number(value.toFixed(digits)),
  StringFormat: (format, ...args) => {
    let index = 0;
    return format.replace(/%I64[du]|%(?:\.(\d+))?([dfsu%])/g, (match, precision, kind) => {
      if (match === "%%") return "%";
      const value = args[index++];
      if (match.startsWith("%I64")) return String(value);
      if (kind === "d" || kind === "u") return String(Math.trunc(value));
      if (kind === "f") return Number(value).toFixed(precision === undefined ? 6 : Number(precision));
      return String(value);
    });
  },
};
vm.createContext(sandbox);

const riskSource = read(RISK);
const moneySource = read(MONEY);
for (const name of ["SwVolumeDigits", "SwNormalizedVolume", "SwLossPerLot", "SwRiskAmount",
                    "SwPositionVolume", "SwVolumeRisk", "SwPriceToTick", "SwStopToTick",
                    "SwTargetToTick", "SwTargetAtR", "SwBreakEvenStop",
                    "SwTrailingStop", "SwStopImproves", "SwRespectsStopsLevel"])
  vm.runInContext(translate(extract(riskSource, name)), sandbox);
for (const name of ["SwLossPercent", "SwPeriodStartBalance", "SwRiskVeto"])
  vm.runInContext(translate(extract(moneySource, name)), sandbox);

// SwRMultiple renvoie son resultat par reference ; le parametre de sortie est
// remplace par un objet pour pouvoir l'observer depuis JavaScript.
vm.runInContext(translate(extract(riskSource, "SwRMultiple"))
  .replace(/\bmultiple\b(?=\s*=)/g, "out.v")
  .replace(/\(entry, stop, direction, price, multiple\)/, "(entry, stop, direction, price, out)"),
  sandbox);
const rMultiple = (entry, stop, direction, price) => {
  const out = { v: 0 };
  const ok = sandbox.SwRMultiple(entry, stop, direction, price, out);
  return ok ? out.v : null;
};

test("le volume est arrondi vers le bas et jamais remonte au lot minimum", () => {
  assert.equal(sandbox.SwVolumeDigits(0.01), 2);
  assert.equal(sandbox.SwVolumeDigits(0.1), 1);
  assert.equal(sandbox.SwVolumeDigits(1.0), 0);

  // 0.37 au pas de 0.1 doit donner 0.3, pas 0.4 : arrondir au pas superieur
  // depasserait le risque autorise.
  assert.equal(sandbox.SwNormalizedVolume(0.37, 0.1, 10, 0.1), 0.3);
  assert.equal(sandbox.SwNormalizedVolume(0.03, 0.01, 10, 0.01), 0.03,
    "le pas de 0.01 ne doit pas perdre un cran par erreur de virgule flottante");
  assert.equal(sandbox.SwNormalizedVolume(0.07, 0.01, 10, 0.01), 0.07);
  assert.equal(sandbox.SwNormalizedVolume(25, 0.01, 10, 0.01), 10, "le maximum borne le volume");

  // Sous le lot minimum : refus, et surtout pas le lot minimum.
  assert.equal(sandbox.SwNormalizedVolume(0.004, 0.01, 10, 0.01), 0);
  assert.equal(sandbox.SwNormalizedVolume(0.0, 0.01, 10, 0.01), 0);
  for (const bad of [[NaN, 0.01, 10, 0.01], [1, 0, 10, 0.01], [1, 0.01, 10, 0],
                     [1, 0.5, 0.1, 0.01]])
    assert.equal(sandbox.SwNormalizedVolume(...bad), 0, "une propriete invalide refuse le volume");
});

test("le volume suit le risque demande et la distance au stop", () => {
  // 10 000 de base, 1 % = 100 risques. Stop a 50 points, tick 0.00001,
  // valeur de tick 1.0 pour 1 lot : 50 points = 500 ticks = 500 par lot.
  assert.equal(sandbox.SwRiskAmount(10000, 1), 100);
  assert.equal(sandbox.SwLossPerLot(0.00050, 0.00001, 1.0), 50);
  assert.equal(sandbox.SwPositionVolume(100, 0.00050, 0.00001, 1.0, 0.01, 100, 0.01), 2.0);

  // Un stop deux fois plus loin divise le volume par deux : le montant risque
  // reste le meme.
  assert.equal(sandbox.SwPositionVolume(100, 0.00100, 0.00001, 1.0, 0.01, 100, 0.01), 1.0);

  // Le risque reellement engage se calcule sur le volume arrondi, pas sur le
  // montant theorique.
  const volume = sandbox.SwPositionVolume(100, 0.00077, 0.00001, 1.0, 0.01, 100, 0.01);
  assert.equal(volume, 1.29);
  assert.ok(sandbox.SwVolumeRisk(volume, 0.00077, 0.00001, 1.0) <= 100 + 1e-9,
    "le risque engage ne depasse jamais le risque demande");

  assert.equal(sandbox.SwPositionVolume(0, 0.0005, 0.00001, 1, 0.01, 100, 0.01), 0);
  assert.equal(sandbox.SwPositionVolume(100, 0, 0.00001, 1, 0.01, 100, 0.01), 0);
  assert.equal(sandbox.SwLossPerLot(0.0005, 0, 1), 0, "une taille de tick absente refuse le calcul");
});

test("R, cible et stops suivent le sens du trade", () => {
  assert.equal(rMultiple(100, 90, 1, 120), 2);
  assert.equal(rMultiple(100, 90, 1, 95), -0.5, "un prix sous l'entree donne un R negatif");
  assert.equal(rMultiple(100, 110, -1, 80), 2);
  assert.equal(rMultiple(100, 110, 1, 120), null, "un stop au-dessus de l'entree n'est pas un achat");
  assert.equal(rMultiple(100, 100, 1, 120), null, "un stop sur l'entree n'a pas de R");

  // 2R depuis 100 avec un stop a 90 : 120, arrondi au tick favorable.
  assert.equal(sandbox.SwTargetAtR(100, 90, 1, 2, 1), 120);
  assert.equal(sandbox.SwTargetAtR(100, 110, -1, 2, 1), 80);
  // 2R tombe entre deux ticks : l'arrondi va vers l'exterieur pour atteindre
  // au moins le multiple demande, comme ContextTargetPrice.
  assert.ok(sandbox.SwTargetAtR(100, 97.45, 1, 2, 0.1) >= 105.1);
  assert.equal(sandbox.SwTargetAtR(100, 90, 0, 2, 1), 0, "un sens nul ne produit pas de cible");
  assert.equal(sandbox.SwTargetAtR(100, 90, 1, 0, 1), 0);

  assert.equal(sandbox.SwBreakEvenStop(100, 1, 10, 0.1), 101);
  assert.equal(sandbox.SwBreakEvenStop(100, -1, 10, 0.1), 99);
  assert.equal(sandbox.SwBreakEvenStop(100, 1, 0, 0.1), 100, "sans decalage, le point mort est l'entree");

  // Stop suiveur a 1R derriere un prix a 3R : 100 + (3-1) x 10 = 120.
  assert.equal(sandbox.SwTrailingStop(100, 90, 1, 130, 1), 120);
  assert.equal(sandbox.SwTrailingStop(100, 110, -1, 70, 1), 80);
  assert.equal(sandbox.SwTrailingStop(100, 90, 1, 130, 0), 0);
});

test("un stop ne recule jamais", () => {
  assert.equal(sandbox.SwStopImproves(90, 95, 1, 0.1), true);
  assert.equal(sandbox.SwStopImproves(95, 90, 1, 0.1), false, "reculer le stop d'un achat est refuse");
  assert.equal(sandbox.SwStopImproves(110, 105, -1, 0.1), true);
  assert.equal(sandbox.SwStopImproves(105, 110, -1, 0.1), false);
  assert.equal(sandbox.SwStopImproves(95, 95.05, 1, 0.1), false,
    "un gain inferieur a un tick ne justifie pas une modification");
  assert.equal(sandbox.SwStopImproves(0, 95, 1, 0.1), true, "une position sans stop est toujours amelioree");
  assert.equal(sandbox.SwStopImproves(90, 0, 1, 0.1), false);
});

test("la distance minimale du courtier est respectee", () => {
  // 50 points a 0.1 par point : 5.0 d'ecart minimum.
  assert.equal(sandbox.SwRespectsStopsLevel(100, 94, 50, 0.1), true);
  assert.equal(sandbox.SwRespectsStopsLevel(100, 96, 50, 0.1), false);
  assert.equal(sandbox.SwRespectsStopsLevel(100, 95, 50, 0.1), true, "la limite exacte est acceptee");
  assert.equal(sandbox.SwRespectsStopsLevel(100, 99.99, 0, 0.1), true,
    "un courtier sans minimum accepte tout niveau");
  assert.equal(sandbox.SwRespectsStopsLevel(100, 0, 50, 0.1), false, "un niveau absent est refuse");
});

test("les plafonds de perte se mesurent sur le solde de debut de periode", () => {
  assert.equal(sandbox.SwPeriodStartBalance(9700, -300), 10000);
  assert.equal(sandbox.SwLossPercent(-300, 10000), 3);
  assert.equal(sandbox.SwLossPercent(300, 10000), 0, "un gain n'est pas une perte");
  assert.equal(sandbox.SwLossPercent(-300, 0), 0, "sans solde de reference, aucun pourcentage");
});

test("le money management refuse pour la raison la plus grave d'abord", () => {
  const allow = () => sandbox.SwRiskVeto(0, 3, 0, 6, 0, 4, 0, 5, 0, 1, 0, 1, 5, 0);
  assert.equal(allow(), "", "sans aucune limite atteinte, l'entree est autorisee");

  // Une position sans stop rend le risque total incalculable : priorite absolue.
  assert.match(sandbox.SwRiskVeto(9, 3, 0, 6, 0, 4, 0, 5, 0, 1, 0, 1, 5, 2), /sans stop/);

  assert.match(sandbox.SwRiskVeto(3, 3, 0, 6, 0, 4, 0, 5, 0, 1, 0, 1, 5, 0), /perte du jour/);
  assert.match(sandbox.SwRiskVeto(0, 3, 6, 6, 0, 4, 0, 5, 0, 1, 0, 1, 5, 0), /perte de la semaine/);
  assert.match(sandbox.SwRiskVeto(0, 3, 0, 6, 4, 4, 0, 5, 0, 1, 0, 1, 5, 0), /consecutives/);
  assert.match(sandbox.SwRiskVeto(0, 3, 0, 6, 0, 4, 5, 5, 0, 1, 0, 1, 5, 0), /positions ouvertes/);
  assert.match(sandbox.SwRiskVeto(0, 3, 0, 6, 0, 4, 0, 5, 1, 1, 0, 1, 5, 0), /ce symbole/);
  assert.match(sandbox.SwRiskVeto(0, 3, 0, 6, 0, 4, 0, 5, 0, 1, 4.5, 1, 5, 0), /risque cumule/);

  // Une limite a 0 est desactivee et ne refuse jamais.
  assert.equal(sandbox.SwRiskVeto(50, 0, 50, 0, 20, 0, 20, 0, 20, 0, 50, 10, 0, 0), "");
  // Le risque cumule est compare limite comprise : 4 + 1 = 5 passe, 4.5 + 1 non.
  assert.equal(sandbox.SwRiskVeto(0, 3, 0, 6, 0, 4, 0, 5, 0, 1, 4, 1, 5, 0), "");
});

test("le contrat entre l'EA et les indicateurs est verrouille", () => {
  const expert = read(EXPERT);

  // Les numeros de buffers de l'EA doivent etre ceux des indicateurs.
  const buffers = [[0, "BullishBuffer", "SW_BUFFER_BULLISH"], [1, "BearishBuffer", "SW_BUFFER_BEARISH"],
                   [2, "SignalReadyBuffer", "SW_BUFFER_READY"], [3, "ForceExitBuffer", "SW_BUFFER_EXIT"],
                   [4, "ForceExitReadyBuffer", "SW_BUFFER_EXIT_READY"],
                   [5, "SignalEntryBuffer", "SW_BUFFER_ENTRY"], [6, "SignalStopBuffer", "SW_BUFFER_STOP"],
                   [7, "SignalTargetBuffer", "SW_BUFFER_TARGET"],
                   [8, "SignalDirectionBuffer", "SW_BUFFER_DIRECTION"]];
  for (const [index, buffer, macro] of buffers) {
    assert.match(expert, new RegExp(`#define ${macro}\\s+${index}\\b`));
    for (const path of INDICATORS)
      assert.match(read(path), new RegExp(`SetIndexBuffer\\(${index}, ${buffer}, INDICATOR_DATA\\)`));
  }

  // OrderSend et consorts sont interdits aux indicateurs, SetIndexBuffer aux EA.
  for (const path of INDICATORS)
    assert.doesNotMatch(stripComments(read(path)),
      /\bOrderSend\s*\(|\bOrderCheck\s*\(|\bOrderCalcMargin\s*\(|\bOrderCalcProfit\s*\(/,
      path + " : fonctions de trading interdites dans un indicateur");
  assert.doesNotMatch(stripComments(expert),
    /\bSetIndexBuffer\s*\(|\bPlotIndexSetDouble\s*\(|\bIndicatorSetString\s*\(/,
    "les fonctions d'indicateur sont interdites dans un Expert Advisor");

  // Le mode par defaut ne doit jamais envoyer d'ordre sans action de l'utilisateur.
  assert.match(expert, /input ENUM_SW_TRADE_MODE InpTradeMode\s*=\s*SW_TRADE_SIMULATION;/);
});

test("les parametres transmis aux lecteurs gardent l'ordre et les types du module d'alertes", () => {
  const expert = read(EXPERT);
  const reader = read("MQL5/Include/SilentWolf/SilentWolfMultiAlerts.mqh");

  // 43 entrees, comme PrepareMultiAlertParameters.
  assert.match(reader, /ArrayResize\(MultiAlertParameters, 43\) != 43/);
  assert.match(expert, /#define SW_READER_PARAM_COUNT 43/);

  // La ligne #define contient elle aussi un appel de la forme MACRO(value,
  // datatype) : elle est ecartee, sinon la liste est decalee de trois rangs.
  const kinds = (source, prefix) =>
    source.split("\n")
      .filter(line => !line.trim().startsWith("#define"))
      .join("\n")
      .matchAll(new RegExp(`${prefix}_(STRING|DOUBLE|INT)\\(([^\\n]*?)\\)`, "g"));

  const describe = matches => [...matches].map(match => match[1] === "INT"
    ? "INT:" + match[2].split(",").pop().trim()
    : match[1]);

  const readerKinds = describe(kinds(reader, "SW_READER"));
  const expertKinds = describe(kinds(expert, "SW_PARAM"));
  assert.equal(readerKinds.length, 43, "la liste du module d'alertes doit tenir 43 entrees");
  assert.equal(expertKinds.length, 43, "la liste de l'EA doit tenir 43 entrees");
  assert.deepEqual(expertKinds, readerKinds,
    "l'ordre ou les types des parametres ont diverge : les valeurs tomberaient sur les"
    + " mauvais parametres de l'indicateur, sans erreur visible");

  // L'EA ne doit pas rallumer les canaux d'alerte de ses instances lectrices :
  // l'instance du graphique les emet deja.
  const alertFlags = expertKinds.slice(12, 17);
  assert.deepEqual(alertFlags, ["INT:TYPE_BOOL", "STRING", "INT:TYPE_BOOL", "INT:TYPE_BOOL", "INT:TYPE_BOOL"]);
  assert.match(expert, /SW_PARAM_INT\(false, TYPE_BOOL\)\s+\/\/ 15 InpEnablePush/);
  assert.match(expert, /SW_PARAM_INT\(false, TYPE_BOOL\)\s+\/\/ 34 InpShowTable/);
});

test("les enumerations relayees par l'EA gardent les valeurs des indicateurs", () => {
  // L'EA redeclare ces enumerations (celles des indicateurs ne lui sont pas
  // visibles) et les transmet par leur VALEUR ENTIERE. Une divergence
  // selectionnerait un autre mode de stop ou un autre ancrage de VWAP, sans
  // aucune erreur a la compilation ni a l'execution.
  const expert = read(EXPERT);
  const mapping = [
    ["SW_STOP_BUFFER_FIXED_POINTS", "STOP_BUFFER_FIXED_POINTS", 0],
    ["SW_STOP_BUFFER_ATR", "STOP_BUFFER_ATR", 1],
    ["SW_VWAP_AUTO", "SW_VWAP_ANCHOR_AUTO", 0],
    ["SW_VWAP_DAY", "SW_VWAP_ANCHOR_DAILY", 1],
    ["SW_VWAP_WEEK", "SW_VWAP_ANCHOR_WEEKLY", 2],
    ["SW_VWAP_MONTH", "SW_VWAP_ANCHOR_MONTHLY", 3],
    ["SW_VWAP_YEAR", "SW_VWAP_ANCHOR_YEARLY", 4],
  ];
  for (const [expertName, indicatorName, value] of mapping) {
    assert.match(expert, new RegExp(`${expertName}\\s*=\\s*${value}\\b`),
      `${expertName} doit valoir ${value} dans l'EA`);
    for (const path of INDICATORS)
      assert.match(read(path), new RegExp(`${indicatorName}\\s*=\\s*${value}\\b`),
        `${indicatorName} doit valoir ${value} dans ${path}`);
  }
});

// IndicatorCreate mappe ses parametres par POSITION dans l'ordre de declaration
// des input de l'indicateur, intitules de groupe compris. L'EA envoie la meme
// liste de 43 valeurs aux deux variantes et se replie de l'une sur l'autre quand
// l'une n'est pas installee : les 42 positions qui suivent le chemin doivent donc
// rester identiques dans les deux fichiers. Ajouter un input a une seule des deux
// variantes, dans ces 42 positions, decalerait silencieusement tous les reglages
// suivants - y compris pour les lecteurs d'alertes multi-TF existants.
test("les deux indicateurs declarent les memes 42 premieres positions d'input", () => {
  const positions = (source) => {
    const out = [];
    for (const line of source.split("\n")) {
      const group = line.match(/^\s*input\s+group\s+"([^"]*)"/);
      if (group) { out.push("GROUP " + group[1]); continue; }
      const value = line.match(/^\s*input\s+.*?(\w+)\s*=/);
      if (value) out.push(value[1]);
    }
    return out;
  };

  const [forex, indices] = INDICATORS.map((path) => positions(read(path)));
  const transmitted = 42; // SW_READER_PARAM_COUNT moins le chemin en position 0

  assert(forex.length >= transmitted && indices.length >= transmitted,
    "chaque indicateur doit declarer au moins 42 positions d'input");
  for (let i = 0; i < transmitted; ++i)
    assert.equal(forex[i], indices[i],
      "position " + (i + 1) + " : « " + forex[i] + " » cote Forex contre « " +
      indices[i] + " » cote indices ; le repli de variante et les lecteurs" +
      " multi-TF transmettraient les reglages au mauvais parametre");

  // Le repli lui-meme doit rester en place dans l'EA.
  const expert = stripComments(read(EXPERT));
  assert.match(expert, /repli = |fallback = INVALID_HANDLE;/,
    "l'EA doit tenter l'autre variante quand la premiere est indisponible");
  assert.match(expert, /Feeds\[i\]\.indices = !Feeds\[i\]\.indices;/,
    "le repli doit enregistrer la variante reellement utilisee");
});

test("les prix sont ramenes sur le pas de cotation, en s'ecartant de la reference", () => {
  // Indice synthetique au pas de 0.25 : NormalizeDouble(x, 2) laisserait 1234.13,
  // qui n'est pas sur la grille et serait refuse par le serveur.
  assert.equal(sandbox.SwStopToTick(1234.13, 1, 0.25), 1234.0,
    "stop d'achat : vers le bas, jamais plus serre que calcule");
  assert.equal(sandbox.SwStopToTick(1234.13, -1, 0.25), 1234.25,
    "stop de vente : vers le haut, jamais plus serre que calcule");
  assert.equal(sandbox.SwTargetToTick(1234.13, 1, 0.25), 1234.25,
    "cible d'achat : vers le haut, jamais rapprochee sous le R annonce");
  assert.equal(sandbox.SwTargetToTick(1234.13, -1, 0.25), 1234.0,
    "cible de vente : vers le bas");

  // Un prix deja sur la grille ne doit pas sauter d'un cran a cause de la
  // representation flottante.
  for (const direction of [1, -1]) {
    assert.equal(sandbox.SwStopToTick(1.19500, direction, 0.00001), 1.195);
    assert.equal(sandbox.SwTargetToTick(1.19500, direction, 0.00001), 1.195);
    assert.equal(sandbox.SwStopToTick(1234.25, direction, 0.25), 1234.25);
  }

  // Parametre inexploitable : le prix est rendu tel quel, pas remplace par 0.
  for (const bad of [[1.2345, 0, 0.001], [1.2345, 1, 0], [1.2345, 1, -1], [NaN, 1, 0.001]])
    assert.equal(sandbox.SwPriceToTick(...bad), bad[0],
      "un parametre invalide laisse le prix inchange");

  // SwTargetAtR reste sur la grille et conserve exactement le multiple demande
  // quand la distance tombe juste.
  assert.equal(sandbox.SwTargetAtR(100.0, 99.0, 1, 2.0, 0.25), 102.0);
  assert.equal(sandbox.SwTargetAtR(100.0, 101.0, -1, 2.0, 0.25), 98.0);
});

// Garde-fous des defauts corriges lors de l'audit : ils verrouillent la forme
// du code, pas son comportement a l'execution, que seul MT5 peut etablir.
test("les correctifs de l'audit restent en place", () => {
  const expert = read(EXPERT);
  const code = stripComments(expert);

  // 1. Series de pertes : un curseur temporel strict sautait les clotures
  //    ex aequo et arretait le parcours trop tot.
  assert.match(code, /DEAL_TIME_MSC/,
    "la cle de tri des clotures doit etre en millisecondes");
  assert.match(code, /consumed\[best\] = true;/,
    "le parcours des clotures doit marquer chaque position traitee");
  assert.doesNotMatch(code, /positionClose\[j\] < cursor/,
    "le curseur temporel strict ne doit pas revenir");

  // 2. EMPTY_VALUE vaut DBL_MAX : un niveau absent franchirait les controles
  //    de signe et partirait au serveur.
  assert.match(code, /bool SwUsableLevel\(const double value\)/);
  assert.match(code, /SwUsableLevel\(entry\) && SwUsableLevel\(stop\) && SwUsableLevel\(target\)/,
    "les trois niveaux doivent etre valides avant toute prise de position");

  // 3. Une sortie FI sur une unite de temps ne doit pas fermer la position
  //    ouverte par une autre.
  assert.match(code, /int SwClosePositions\([^)]*const string timeframeScope\)/,
    "SwClosePositions doit accepter une portee par unite de temps");
  assert.match(code, /"SW " \+ SwTimeframeLabel\(timeframe\)\);/,
    "la sortie FI doit passer sa propre unite de temps en portee");

  // 4. Le stop est ramene sur la grille avant de servir au dimensionnement.
  const plan = expert.slice(expert.indexOf("bool SwBuildPlan"));
  const stopToTick = plan.indexOf("SwStopToTick(signalStop");
  const distance = plan.indexOf("double stopDistance = MathAbs(price - stop);");
  assert(stopToTick >= 0 && distance > stopToTick,
    "le stop doit etre aligne sur le pas de cotation avant le calcul de la distance");
  assert.doesNotMatch(code, /NormalizeDouble\(candidate, digits\)/,
    "NormalizeDouble seul ne suffit pas la ou tickSize n'est pas egal a point");

  // 5. Le panneau doit poser son fond opaque AVANT les libelles : l'ordre de
  //    creation fixe l'ordre d'affichage, et sans fond le texte est illisible
  //    sur le fond blanc par defaut de MetaTrader 5.
  const panel = code.slice(code.indexOf("void SwDrawPanel"));
  const backdrop = panel.indexOf("SwPanelBackdrop(");
  const firstLabel = panel.indexOf("SwPanelLabel(");
  assert(backdrop >= 0 && firstLabel > backdrop,
    "le fond du panneau doit etre dessine avant le premier libelle");
  assert.match(code, /OBJ_RECTANGLE_LABEL/,
    "le fond du panneau doit etre un OBJ_RECTANGLE_LABEL");

  // 6. Print() n'ecrit que dans le journal des Expert Advisors, distinct du
  //    journal du terminal : sans Alert, l'utilisateur ne voit que
  //    « initializing ... failed with code N », sans la cause. Chaque abandon
  //    d'OnInit doit donc etre precede d'un SwFatal.
  assert.match(code, /void SwFatal\(const string message\)[\s\S]{0,200}?Alert\(/,
    "SwFatal doit afficher le message dans une fenetre, pas seulement le journaliser");
  const init = code.slice(code.indexOf("int OnInit()"), code.indexOf("void OnDeinit"));
  const initLines = init.split("\n");
  const silent = initLines.filter((line, i) =>
    /return INIT_(FAILED|PARAMETERS_INCORRECT);/.test(line) &&
    !initLines.slice(Math.max(0, i - 12), i).join("\n").includes("SwFatal("));
  assert.equal(silent.length, 0,
    "tout abandon d'OnInit doit etre annonce par SwFatal : " + silent.join(" | "));

  // 7. Un stop porte au point mort ne risque plus rien, mais MathAbs(open - stop)
  //    y valait 0, donc un risque nul, donc une position comptee « sans stop » -
  //    et le veto refusait alors toute nouvelle entree. L'inventaire doit mesurer
  //    une exposition SIGNEE.
  const inventory = code.slice(code.indexOf("void SwPositionInventory"));
  const body = inventory.slice(0, inventory.indexOf("\n}"));
  assert.match(body, /double exposure = positionDirection \* \(open - stop\);/,
    "l'inventaire doit mesurer une exposition signee");
  assert.doesNotMatch(body, /MathAbs\(open - stop\)/,
    "MathAbs comptait le point mort comme un risque incalculable");
  assert.equal(sandbox.SwVolumeRisk(1.0, 0.0, 0.00001, 1.0), 0,
    "une distance nulle ne represente aucun risque");

  // 8. Un stop d'origine illisible ne doit pas relancer l'historique a chaque
  //    tick : l'echec est mis en cache avec une relecture differee.
  assert.match(code, /datetime TrackedRetry\[\];/,
    "l'echec de lecture du stop d'origine doit etre mis en cache");
  assert.match(code, /if\(TimeCurrent\(\) < TrackedRetry\[slot\]\)\s*\n\s*return -1;/,
    "la relecture du stop d'origine doit etre differee");

  // 9. InpInternalBufferOnly doit valoir true en position 2. L'indicateur sort
  //    d'OnInit juste apres l'avoir lu : une instance lectrice ne cree donc ni
  //    ses 21 sous-lecteurs multi-TF, ni minuteur, ni dessin, ni alerte. A
  //    false, chacune des 64 sources de l'EA deviendrait une instance complete.
  const builder = code.slice(code.indexOf("bool SwBuildReaderParameters"));
  const firstTwo = builder.slice(0, builder.indexOf("SW_PARAM_DOUBLE(InpWickBodyRatio)"));
  assert.match(firstTwo, /SW_PARAM_STRING\(indicatorPath\)[\s\S]*SW_PARAM_INT\(true, TYPE_BOOL\)/,
    "position 1 = chemin, position 2 = InpInternalBufferOnly a true");

  // 10. Hors signal, les trois buffers de niveaux ne sont pas lus : chaque
  //     CopyBuffer force le calcul de l'instance lectrice.
  const poll = code.slice(code.indexOf("void SwPollFeed"));
  assert.match(poll, /else if\(direction != 1\.0 && direction != -1\.0\)/,
    "l'absence de signal doit court-circuiter la lecture des niveaux");

  // 11. L'EA doit pouvoir lire l'indicateur deja pose sur le graphique, par son
  //     nom court, AVANT de tenter un chemin de fichier.
  assert.match(code, /ChartIndicatorGet\(0, w, shortName\)/,
    "l'EA doit recuperer le handle par nom court, sans chemin");
  const onInit = code.slice(code.indexOf("int OnInit()"));
  const byName = onInit.indexOf("SwChartIndicatorHandle(foundName)");
  const byPath = onInit.indexOf("IndicatorCreate(Feeds[i].symbol");
  assert(byName >= 0 && byPath > byName,
    "la lecture du graphique doit etre tentee avant IndicatorCreate");
});

// Les niveaux doivent etre publies par l'instance du GRAPHIQUE aussi, sinon
// ChartIndicatorGet ne sert a rien : l'instance posee par l'utilisateur tourne
// avec InpInternalBufferOnly a false.
test("les indicateurs publient leurs niveaux dans les deux modes", () => {
  for (const path of INDICATORS) {
    const source = stripComments(read(path));
    assert.match(source, /void SwPublishSignalLevels\(/,
      path + " : la publication des niveaux doit etre une fonction a part");

    // Dans la boucle de signal, l'appel a SwPublishSignalLevels doit exister
    // dans la branche « sinon » de InpInternalBufferOnly.
    const site = source.slice(source.indexOf("bool accepted = FindConfirmedSignal"));
    const block = site.slice(0, site.indexOf("if(fullRecalculation && CandidatePatternFound)"));
    assert.match(block, /if\(InpInternalBufferOnly\)\s*\n\s*SwPublishReplayBar\(/,
      path + " : le mode lecteur garde SwPublishReplayBar");
    assert.match(block, /else\s*\n\s*SwPublishSignalLevels\(/,
      path + " : le mode graphique doit publier ses niveaux");
  }
});
