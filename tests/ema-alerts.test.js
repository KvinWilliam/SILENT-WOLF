const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");
const util = require("node:util");

const source = fs.readFileSync("MQL5/Include/SilentWolf/SilentWolfEmaAlerts.mqh", "utf8")
  .replace(/\r\n/g, "\n");
const code = source
  .replace("bool SwReadEmaAlertSignal(int &direction)", "function SwReadEmaAlertSignal()")
  .replace("   direction = 0;\n   int side", "   resultDirection = 0;\n   int side")
  // La direction n'est plus affectée sous un if : le filtre de taille est
  // passé entre les deux, et l'affectation est revenue au niveau de la
  // fonction. L'indentation attendue change donc de six espaces à trois.
  .replace("   direction = side;\n   return true;\n}", "   resultDirection = side;\n   return true;\n}")
  .replace("MqlRates bars[];", "let bars = [];")
  .replace("double high[3], low[3];", "let high = [], low = [];")
  .replace("if(CopyRates(_Symbol, _Period, 1, 2, bars) != 2)",
    "if((bars = CopyRates()) === null || bars.length !== 2)")
  .replace("void SwUpdateEmaAlerts()", "function SwUpdateEmaAlerts()")
  // Le filtre de taille ecrit sa raison dans un parametre de sortie, que JS ne
  // sait pas rendre. Le bouchon la depose dans rangeRejectionOut.
  .replace(/   ENUM_REJECTION_REASON rangeRejection;\n   if\(!PassesMinRangeFilter\([\s\S]*?rangeRejection, true\)\)\n      return rangeRejection != REJECT_DATA;/,
    "   if (!PassesMinRangeFilter()) return rangeRejectionOut !== REJECT_DATA;")
  .replace("   int direction = 0;\n   if(!SwReadEmaAlertSignal(direction)",
    "   let direction = 0;\n   if(!(SwReadEmaAlertSignal() && (direction = resultDirection, true))")
  .replace(/\b(?:datetime|int|string|bool|ENUM_REJECTION_REASON)\s+/g, "var ");

function runtime() {
  const c = {
    SwEma: [0, 1, 2], INVALID_HANDLE: -1, SwNextHandleRetry: 100,
    _Symbol: "EURUSD", _Period: 1, TIME_DATE: 1, TIME_MINUTES: 2,
    current: 200, closed: 100, accepted: true, messages: [], warnings: [],
    resultDirection: 0,
    // 1 alignées à la hausse, -1 à la baisse, 0 non alignées. `alignment`
    // vaut pour la bougie close, `alignmentBefore` pour la précédente.
    alignment: 1, alignmentBefore: 0, alignmentFails: false, marubozu: true, rates: [],
    // Convergence complète sur la bougie du marubozu : VWAP, Force Index,
    // Elder Ray, divergence RSI. null = donnée indisponible.
    converges: true, CandidateRejection: 0, REJECT_DATA: 7, REJECT_RANGE: 6,
    // Filtre de taille InpMinRangeAtr, applique par la forme 2 du signal.
    // true = amplitude suffisante, false = insuffisante, null = ATR
    // indisponible, cas ou l'alerte doit retenter plutot que de se perdre.
    minRange: true, rangeRejectionOut: 0,
    Bars: () => 500,
    PassesMinRangeFilter: () => {
      c.rangeRejectionOut = c.minRange === null ? c.REJECT_DATA
        : (c.minRange ? 0 : c.REJECT_RANGE);
      return c.minRange === true;
    },
    SwEntryConvergence: (direction, index, high, low, contextOnly) => {
      if (c.converges === null) { c.CandidateRejection = c.REJECT_DATA; return false; }
      return c.converges && direction === c.alignment;
    },
    SwEmaAlignment: (direction, shift) => c.alignmentFails ? -1
      : (direction === (shift === 1 ? c.alignment : c.alignmentBefore) ? 1 : 0),
    SwIsMarubozuGeometry: (open, high, low, close, direction) =>
      c.marubozu && direction === c.alignment,
    MathIsValidNumber: Number.isFinite,
    ArraySetAsSeries: () => {},
    CopyRates: () => c.rates,
    iTime: (_symbol, _period, shift) => shift === 1 ? c.closed : c.current,
    TimeLocal: () => 10, SwInitHandles: () => {},
    MultiAlertWarning: message => c.warnings.push(message),
    StringFormat: util.format, SwTimeframeName: () => "M5",
    TimeToString: time => String(time),
    EnqueueMultiAlert: message => { c.messages.push(message); return c.accepted; },
  };
  c.rates = [{ open: 100.8, high: 110.0, low: 100.0, close: 109.2 },
    { open: 100.0, high: 100.9, low: 99.8, close: 100.5 }];
  vm.createContext(c);
  vm.runInContext(code, c);
  return c;
}

// Avance d'une bougie close et relance le cycle d'alerte.
function nextBar(c) {
  c.closed += 100;
  c.current += 100;
  c.SwUpdateEmaAlerts();
}

test("EMA alert fires only on aligned EMAs plus a marubozu", () => {
  const c = runtime();
  c.SwUpdateEmaAlerts();
  assert.equal(c.messages.length, 0, "la première bougie observée sert de référence");
  assert.equal(c.SwEmaAlertBar, 100);

  nextBar(c);
  assert.equal(c.messages.length, 1, "EMA alignées et marubozu déclenchent");
  assert.match(c.messages[0], /EMA alignées \+ marubozu : EURUSD \(M5\), HAUSSIER, clôture 300/);
  c.SwUpdateEmaAlerts();
  assert.equal(c.messages.length, 1, "la même bougie n'est pas réévaluée");

  // Alignées, mais pas de marubozu.
  c.marubozu = false;
  nextBar(c);
  assert.equal(c.messages.length, 1, "des EMA alignées seules ne déclenchent pas");

  // Marubozu, mais EMA non alignées.
  c.marubozu = true;
  c.alignment = 0;
  nextBar(c);
  assert.equal(c.messages.length, 1, "un marubozu seul ne déclenche pas");

  // Un marubozu de sens opposé à l'alignement ne déclenche pas non plus.
  c.alignment = 1;
  c.SwIsMarubozuGeometry = (open, high, low, close, direction) => direction === -1;
  nextBar(c);
  assert.equal(c.messages.length, 1, "un marubozu de sens opposé ne déclenche pas");

  // Filtres d'entrée discordants sur la bougie du marubozu.
  c.SwIsMarubozuGeometry = () => true;
  c.converges = false;
  nextBar(c);
  assert.equal(c.messages.length, 1,
    "les filtres d'entrée doivent concorder sur la bougie du marubozu");
  c.converges = true;

  // Alignement déjà en place sur la bougie précédente : ce n'est plus neuf.
  c.SwIsMarubozuGeometry = () => true;
  c.alignmentBefore = 1;
  nextBar(c);
  assert.equal(c.messages.length, 1, "un alignement déjà en place ne déclenche pas");
  c.alignmentBefore = 0;

  // MEME FILTRE DE TAILLE QUE LE SIGNAL. L'alerte ne l'appliquait pas : dès
  // que InpMinRangeAtr dépassait zéro, elle annonçait un marubozu que la
  // forme 2 refusait pour amplitude insuffisante, alors qu'elle prétend
  // décrire exactement sa condition.
  c.minRange = false;
  nextBar(c);
  assert.equal(c.messages.length, 1,
    "une amplitude sous InpMinRangeAtr ne déclenche pas, comme pour le signal");
  assert.equal(c.SwEmaAlertBar, 800,
    "une amplitude insuffisante est une décision : la bougie est consommée");
  c.minRange = true;

  // Vente : symétrique.
  c.alignment = -1;
  nextBar(c);
  assert.equal(c.messages.length, 2);
  assert.match(c.messages[1], /EMA alignées \+ marubozu : EURUSD \(M5\), BAISSIER, clôture 1000/);
});

test("EMA alert retries missing data and a full notification queue", () => {
  const c = runtime();
  c.SwUpdateEmaAlerts();
  assert.equal(c.SwEmaAlertBar, 100);

  // Lecture EMA impossible : rien n'est consommé, la bougie reste à traiter.
  c.alignmentFails = true;
  nextBar(c);
  assert.equal(c.SwEmaAlertBar, 100);
  assert.match(c.warnings.at(-1), /données EMA indisponibles/);

  // Convergence indisponible : relance, la bougie n'est pas consommée.
  c.alignmentFails = false;
  c.converges = null;
  c.SwUpdateEmaAlerts();
  assert.equal(c.SwEmaAlertBar, 100);
  assert.match(c.warnings.at(-1), /données EMA indisponibles/);
  c.converges = true;

  // ATR du filtre de taille indisponible : même traitement que la
  // convergence, la bougie n'est pas consommée et l'alerte est retentée,
  // au lieu d'être perdue.
  c.minRange = null;
  c.SwUpdateEmaAlerts();
  assert.equal(c.SwEmaAlertBar, 100, "un ATR indisponible fait retenter l'alerte");
  assert.match(c.warnings.at(-1), /données EMA indisponibles/);
  c.minRange = true;

  // Historique OHLC indisponible : même traitement.
  c.rates = [];
  c.SwUpdateEmaAlerts();
  assert.equal(c.SwEmaAlertBar, 100);
  assert.match(c.warnings.at(-1), /données EMA indisponibles/);

  // File saturée : le message exact est conservé puis rejoué à l'identique.
  c.rates = [{ open: 100.8, high: 110.0, low: 100.0, close: 109.2 },
    { open: 100.0, high: 100.9, low: 99.8, close: 100.5 }];
  c.accepted = false;
  c.SwUpdateEmaAlerts();
  assert.equal(c.SwEmaAlertBar, 100);
  const pending = c.SwEmaAlertPendingMessage;
  assert(pending);
  c.SwUpdateEmaAlerts();
  assert.equal(c.messages.at(-1), pending, "le message identique est rejoué");
  c.accepted = true;
  c.SwUpdateEmaAlerts();
  assert.equal(c.SwEmaAlertBar, 200);
  assert.equal(c.SwEmaAlertPendingMessage, "");
  const count = c.messages.length;
  c.SwUpdateEmaAlerts();
  assert.equal(c.messages.length, count, "une alerte acceptée n'est pas réémise");

  // Bougies indisponibles : avertissement, sans consommer la bougie.
  c.closed = 0;
  c.SwUpdateEmaAlerts();
  assert.match(c.warnings.at(-1), /bougies EMA indisponibles/);
});

test("the EMA alert no longer fires on a slope change alone", () => {
  assert.doesNotMatch(source, /HAUSSIER", 100|slopes\[/,
    "l'ancien état par pente n'est plus construit");
  assert.match(source, /SwEmaAlignment\(1, 1\)/);
  assert.match(source, /SwEmaAlignment\(-1, 1\)/);
  assert.match(source, /int before = SwEmaAlignment\(side, 2\);/,
    "l'alignement doit être neuf");
  assert.match(source, /bool aligned = SwEntryConvergence\(side, 1, high, low, true\);/,
    "les filtres d'entrée sont exigés sur la bougie du marubozu");
  assert.match(source, /SwIsMarubozuGeometry\(bars\[0\]\.open, bars\[0\]\.high, bars\[0\]\.low, bars\[0\]\.close, side\)/);
});

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const indicator = fs.readFileSync(path, "utf8");
  assert.match(indicator, /#include "\.\.\/\.\.\/Include\/SilentWolf\/SilentWolfEmaAlerts\.mqh"/);
  assert.match(indicator, /void OnTimer\(\)\s*\{\s*UpdateMultiAlerts\(\);\s*SwUpdateEmaAlerts\(\);/);
}
