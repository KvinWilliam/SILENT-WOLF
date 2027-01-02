// Vérifie numériquement le VWAP de séance et la géométrie marubozu, sans
// terminal. La compilation dans MetaEditor reste nécessaire pour valider les
// indicateurs complets.
const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:bool|string|int|double|long|void) ${name}\\(`));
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

const EMPTY = Infinity;
const DAY = 86400;

// Référence indépendante : VWAP = somme(prix typique x volume) / somme(volume),
// cumulée depuis la première bougie du jour serveur.
function referenceVwap(time, high, low, close, volume) {
  const out = new Array(time.length).fill(EMPTY);
  let day = null, priceVolume = 0, total = 0;
  for (let bar = time.length - 1; bar >= 1; bar--) {
    const barDay = Math.trunc(time[bar] / DAY);
    if (day === null || barDay !== day) {
      day = barDay;
      priceVolume = 0;
      total = 0;
    }
    if (volume[bar] > 0) {
      priceVolume += ((high[bar] + low[bar] + close[bar]) / 3) * volume[bar];
      total += volume[bar];
    }
    if (total > 0) out[bar] = priceVolume / total;
  }
  return out;
}

// Contexte commun aux deux tests de VWAP : les trois fonctions d'ancrage et le
// constructeur de la serie, transpiles ensemble.
function vwapContext(source) {
  const code = [
    extract(source, "SwVwapAnchorMode"),
    extract(source, "SwVwapAnchorKey"),
    extract(source, "SwUsableHistoryLimit"),
    extract(source, "BuildSessionVwap"),
  ].join("\n")
    .replace(/int SwUsableHistoryLimit\([\s\S]*?\)\n\{/,
      "function SwUsableHistoryLimit(rates_total, time, high, low, close)\n{")
    .replace("int SwVwapAnchorMode()", "function SwVwapAnchorMode()")
    .replace(/long SwVwapAnchorKey\([^)]*\)/, "function SwVwapAnchorKey(barTime, mode)")
    .replace(/bool BuildSessionVwap\([\s\S]*?\)\n\{/,
      "function BuildSessionVwap(rates_total, time, high, low, close, tick_volume, fullRecalculation)\n{")
    .replace("(int)InpVwapAnchor", "InpVwapAnchor")
    // En MQL5 la division de deux entiers est entière ; en JS elle ne l'est pas.
    .replace("(long)barTime / 86400", "Math.trunc(barTime / 86400)")
    .replace("return (day + 4) / 7;", "return Math.trunc((day + 4) / 7);")
    // Les transtypages (long) restants n'ont pas d'équivalent en JS.
    .replace(/\(long\)/g, "")
    .replace("MqlDateTime parts;", "let parts = {};")
    .replace("(double)tick_volume[bar]", "tick_volume[bar]")
    .replace(/\b(?:bool|int|double|long|datetime)\s+/g, "let ");
  const c = {
    EMPTY_VALUE: EMPTY, MathIsValidNumber: Number.isFinite,
    SwVwapValue: [], SwVwapClose: [],
    SwVwapCachedRates: 0, SwVwapCachedBarTime: 0, SwVwapCachedAnchor: -1,
    SW_VWAP_ANCHOR_AUTO: 0, SW_VWAP_ANCHOR_DAILY: 1,
    SW_VWAP_ANCHOR_WEEKLY: 2, SW_VWAP_ANCHOR_MONTHLY: 3, SW_VWAP_ANCHOR_YEARLY: 4,
    // Ancrage journalier explicite : les tests de serie restent comparables au
    // comportement historique, independamment de l'unite de temps.
    InpVwapAnchor: 1, _Period: 5, periodSeconds: 300,
    PeriodSeconds: () => c.periodSeconds,
    TimeToStruct: (value, parts) => {
      if (!Number.isFinite(value)) return false;
      const d = new Date(value * 1000);
      parts.year = d.getUTCFullYear();
      parts.mon = d.getUTCMonth() + 1;
      return true;
    },
    issues: [],
    prints: [],
    ReportDataIssue: context => c.issues.push(context),
    PrintFormat: (...args) => c.prints.push(args),
    TimeLocal: () => 0, SwHistoryWarningAt: 0, SwHistoryWarned: false,
    SwUsableHistoryCachedRates: 0, SwUsableHistoryCachedLimit: 0,
    TimeToString: value => String(value), DoubleToString: value => String(value),
    _Digits: 2, TIME_DATE: 1, TIME_MINUTES: 2,
    ArraySize: value => value.length,
    ArrayResize: (value, size) => { value.length = size; return size; },
    ArrayInitialize: (value, fill) => { value.fill(fill); return value.length; },
  };
  vm.createContext(c);
  vm.runInContext(code, c);
  // OnCalculate remet SwUsableHistoryCachedRates a zero au debut de chaque
  // passe ; le harnais fait de meme, sinon la memorisation du balayage de
  // validite traverserait les scenarios.
  const build = c.BuildSessionVwap;
  c.BuildSessionVwap = (...args) => {
    c.SwUsableHistoryCachedRates = 0;
    return build(...args);
  };
  return c;
}

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");

  test(`${path}: the session VWAP resets on each server day`, () => {
    const c = vwapContext(source);

    // Deux jours serveur consécutifs, la bougie 3 étant la dernière de la veille.
    const time = [DAY + 4 * 3600, DAY + 3 * 3600, DAY + 2 * 3600, DAY - 3600, DAY - 7200];
    const high = [12, 11, 10, 22, 21];
    const low = [10, 9, 8, 20, 19];
    const close = [11, 10, 9, 21, 20];
    const volume = [5, 4, 3, 2, 1];
    assert.equal(c.BuildSessionVwap(5, time, high, low, close, volume, true), true);
    const expected = referenceVwap(time, high, low, close, volume);
    assert.deepEqual(c.SwVwapValue, expected,
      "each closed candle carries the volume-weighted mean of its own day");
    assert.equal(c.SwVwapValue[0], EMPTY, "the forming candle is never filtered");
    assert.deepEqual(c.SwVwapClose.slice(1), close.slice(1),
      "the confirmation close is stored next to the VWAP");

    // La veille et le jour courant ne se mélangent pas.
    assert.equal(c.SwVwapValue[4], (21 + 19 + 20) / 3, "the first candle of a day is its own VWAP");
    assert.equal(c.SwVwapValue[2], (10 + 8 + 9) / 3, "the new day restarts the accumulation");
    assert(c.SwVwapValue[1] > c.SwVwapValue[2],
      "a higher second candle pulls the running VWAP up");

    // Une bougie sans aucun tick ne fausse pas le cumul.
    const noVolume = [5, 4, 3, 2, 0];
    assert.equal(c.BuildSessionVwap(5, time, high, low, close, noVolume, true), true);
    assert.equal(c.SwVwapValue[4], EMPTY,
      "a day that has not traded yet yields no VWAP, so the signal is retried");
    assert.deepEqual(c.SwVwapValue, referenceVwap(time, high, low, close, noVolume));

    // Le cache évite de reconstruire tant que les bougies n'ont pas bougé.
    assert.equal(c.SwVwapCachedRates, 5);
    assert.equal(c.SwVwapCachedBarTime, time[1]);
    c.SwVwapValue[2] = -1;
    assert.equal(c.BuildSessionVwap(5, time, high, low, close, noVolume, false), true);
    assert.equal(c.SwVwapValue[2], -1, "an unchanged bar set is not recomputed");
    assert.equal(c.BuildSessionVwap(5, time, high, low, close, noVolume, true), true);
    assert.notEqual(c.SwVwapValue[2], -1,
      "a full recalculation rebuilds the series, since a revised history is not notified");
    c.SwVwapValue[2] = -1;
    c.SwVwapCachedBarTime = 0;
    assert.equal(c.BuildSessionVwap(5, time, high, low, close, noVolume, false), true);
    assert.notEqual(c.SwVwapValue[2], -1, "a new closed candle also rebuilds the series");

    // Données incohérentes : UNE bougie aberrante BORNE l'historique exploitable
    // au lieu de supprimer tout le VWAP de l'unité de temps. La bougie fautive
    // et tout ce qui est plus ancien restent à EMPTY_VALUE, donc sans signal ;
    // les bougies plus récentes gardent leur VWAP. Avant, une seule bougie
    // corrompue n'importe où faisait renvoyer false indéfiniment, et le filtre
    // VWAP étant obligatoire, plus aucun signal n'était publié.
    for (const broken of [
      { field: "high", value: 7 },
      { field: "close", value: 50 },
      { field: "time", value: 0 },
      { field: "low", value: 0 },
    ]) {
      const series = { time: [...time], high: [...high], low: [...low], close: [...close] };
      series[broken.field][2] = broken.value;
      c.SwVwapCachedBarTime = 0;
      c.issues = [];
      c.prints = [];
      c.SwHistoryWarned = false;
      assert.equal(c.BuildSessionVwap(5, series.time, series.high, series.low,
        series.close, volume, true), true,
      `invalid ${broken.field} must only bound the usable history`);
      assert.deepEqual(c.issues, [], "une troncature n'est pas une attente de données");
      assert.equal(c.prints.length, 1, "la bougie fautive est nommée dans le journal");
      assert.deepEqual(c.SwVwapValue.slice(2), [EMPTY, EMPTY, EMPTY],
        "la bougie aberrante et les plus anciennes n'ont pas de VWAP");
      // Les deux bougies récentes gardent exactement le VWAP de leur séance,
      // calculé sur elles seules.
      assert.deepEqual(c.SwVwapValue.slice(0, 2),
        referenceVwap(time.slice(0, 2), high.slice(0, 2), low.slice(0, 2),
          close.slice(0, 2), volume.slice(0, 2)));
    }
    // Le journal est limité à une ligne par minute : un recalcul complet
    // rebalaie l'historique, et la bougie fautive y reste.
    c.prints = [];
    c.SwVwapCachedBarTime = 0;
    const stillBroken = [...high];
    stillBroken[2] = 7;
    assert.equal(c.BuildSessionVwap(5, time, stillBroken, low, close, volume, true), true);
    assert.deepEqual(c.prints, [], "la même minute ne répète pas l'avertissement");

    // Seule la bougie close la plus récente rend la série inutilisable.
    const brokenLast = [...high];
    brokenLast[1] = low[1] - 1;
    c.SwVwapCachedBarTime = 0;
    c.issues = [];
    assert.equal(c.BuildSessionVwap(5, time, brokenLast, low, close, volume, true), false,
      "a broken last closed candle leaves no usable history");
    assert.deepEqual(c.issues, ["données VWAP invalides"]);
    c.SwVwapCachedBarTime = 0;
    assert.equal(c.BuildSessionVwap(1, time, high, low, close, volume, true), false,
      "a single candle cannot carry a session VWAP");
  });

  test(`${path}: the VWAP anchor follows the trader's horizon`, () => {
    const c = vwapContext(source);

    // AUTO : l'indicateur ne connaît pas le style du trader, il le déduit de
    // l'unité de temps du graphique. Bornes identiques à celles du code.
    c.InpVwapAnchor = 0;
    for (const [seconds, expected, why] of [
      [60, 1, "M1, scalping : ancrage journalier"],
      [900, 1, "M15, scalping : ancrage journalier"],
      [3600, 1, "H1, intraday : ancrage journalier"],
      [7200, 2, "H2, swing court : ancrage hebdomadaire"],
      [10800, 2, "H3, swing court : ancrage hebdomadaire"],
      [21600, 3, "H6, swing : ancrage mensuel"],
      [43200, 3, "H12, swing : ancrage mensuel"],
      [86400, 3, "D1, swing : ancrage mensuel"],
      [604800, 4, "W1, position : ancrage annuel"],
      [2592000, 4, "MN1, position : ancrage annuel"],
      [0, 1, "période inconnue : repli sur l'ancrage journalier"],
    ]) {
      c.periodSeconds = seconds;
      assert.equal(c.SwVwapAnchorMode(), expected, why);
    }

    // Une valeur manuelle l'emporte toujours sur l'unité de temps.
    c.periodSeconds = 60;
    for (const forced of [1, 2, 3, 4]) {
      c.InpVwapAnchor = forced;
      assert.equal(c.SwVwapAnchorMode(), forced, "le réglage manuel prime sur AUTO");
    }

    // Bornes des trois ancrages. Jours de la semaine vérifiés numériquement :
    // 2026-01-04 et 2026-01-11 sont des dimanches, 2026-01-10 un samedi.
    const at = (y, m, d, h = 12) => Date.UTC(y, m - 1, d, h) / 1000;
    assert.equal(c.SwVwapAnchorKey(at(2026, 1, 8, 1), 1), c.SwVwapAnchorKey(at(2026, 1, 8, 23), 1),
      "deux bougies du même jour partagent l'ancrage journalier");
    assert.notEqual(c.SwVwapAnchorKey(at(2026, 1, 8), 1), c.SwVwapAnchorKey(at(2026, 1, 9), 1),
      "le jour suivant remet le cumul à zéro");
    assert.equal(c.SwVwapAnchorKey(at(2026, 1, 4), 2), c.SwVwapAnchorKey(at(2026, 1, 10), 2),
      "du dimanche au samedi, une seule semaine");
    assert.notEqual(c.SwVwapAnchorKey(at(2026, 1, 10), 2), c.SwVwapAnchorKey(at(2026, 1, 11), 2),
      "le dimanche ouvre la semaine, comme l'ouverture hebdomadaire du Forex");
    assert.equal(c.SwVwapAnchorKey(at(2026, 3, 1), 3), c.SwVwapAnchorKey(at(2026, 3, 31), 3),
      "tout le mois partage l'ancrage mensuel");
    assert.notEqual(c.SwVwapAnchorKey(at(2026, 3, 31), 3), c.SwVwapAnchorKey(at(2026, 4, 1), 3),
      "le mois suivant remet le cumul à zéro");
    assert.equal(c.SwVwapAnchorKey(at(2026, 1, 1), 4), c.SwVwapAnchorKey(at(2026, 12, 31), 4),
      "toute l'année partage l'ancrage annuel");
    assert.notEqual(c.SwVwapAnchorKey(at(2026, 12, 31), 4), c.SwVwapAnchorKey(at(2027, 1, 1), 4),
      "l'année suivante remet le cumul à zéro");
    assert.notEqual(c.SwVwapAnchorKey(at(2026, 3, 15), 3), c.SwVwapAnchorKey(at(2026, 4, 15), 3));
    assert.equal(c.SwVwapAnchorKey(at(2026, 3, 15), 4), c.SwVwapAnchorKey(at(2026, 4, 15), 4),
      "deux mois différents de la même année partagent l'ancrage annuel");

    // Même série, trois ancrages. Les bougies 4 et 3 sont la veille : seul
    // l'ancrage journalier les sépare des trois autres.
    const time = [at(2026, 1, 9, 3), at(2026, 1, 9, 2), at(2026, 1, 9, 1),
                  at(2026, 1, 8, 23), at(2026, 1, 8, 22)];
    const high = [12, 11, 10, 22, 21];
    const low = [10, 9, 8, 20, 19];
    const close = [11, 10, 9, 21, 20];
    const volume = [5, 4, 3, 2, 1];
    const run = anchor => {
      c.InpVwapAnchor = anchor;
      c.SwVwapCachedRates = 0;
      c.SwVwapCachedBarTime = 0;
      c.SwVwapCachedAnchor = -1;
      assert.equal(c.BuildSessionVwap(5, time, high, low, close, volume, true), true);
      return [...c.SwVwapValue];
    };
    const daily = run(1), weekly = run(2), monthly = run(3), yearly = run(4);
    assert.equal(daily[2], (10 + 8 + 9) / 3,
      "en journalier, la première bougie du jour est son propre VWAP");
    assert.notEqual(weekly[2], daily[2],
      "en hebdomadaire, le cumul de la veille se poursuit");
    assert.deepEqual(monthly, weekly,
      "ces bougies tiennent dans la même semaine et le même mois, les séries coïncident");
    assert.deepEqual(yearly, monthly,
      "et dans la même année, donc l'ancrage annuel ne change rien ici non plus");

    // Changer d'ancrage invalide le cache : sans cela la série resterait celle
    // de l'ancrage précédent.
    c.InpVwapAnchor = 1;
    assert.equal(c.BuildSessionVwap(5, time, high, low, close, volume, false), true);
    assert.deepEqual(c.SwVwapValue, daily,
      "un changement d'ancrage reconstruit la série même sans recalcul complet");
    assert.equal(c.SwVwapCachedAnchor, 1);
  });

  test(`${path}: a marubozu has a dominant body and negligible wicks`, () => {
    const code = [
      extract(source, "SwIsMarubozuGeometry")
        .replace(/bool SwIsMarubozuGeometry\([\s\S]*?\)\n\{/,
          "function SwIsMarubozuGeometry(openPrice, highPrice, lowPrice, closePrice, direction)\n{"),
      extract(source, "IsMarubozuCandle")
        .replace(/bool IsMarubozuCandle\([\s\S]*?\)\n\{/,
          "function IsMarubozuCandle(i, patternLength, direction, open, high, low, close)\n{")
        .replace("PatternExtremes(i, first, high, low, fusedHigh, fusedLow);",
          "fusedHigh = Math.max(...high.slice(i, first + 1));"
          + " fusedLow = Math.min(...low.slice(i, first + 1));"),
    ].join("\n")
      .replace(/\b(?:bool|int|double)\s+/g, "let ");
    const c = {
      InpMarubozuBodyRatio: 0.80, InpMarubozuWickRatio: 0.10,
      MathAbs: Math.abs, MathMax: Math.max, MathMin: Math.min,
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    // Amplitude 10 : corps 8.4, mèches 0.8 chacune.
    const bull = { open: [100.8], high: [110.0], low: [100.0], close: [109.2] };
    const run = (candle, direction, length = 1) =>
      c.IsMarubozuCandle(0, length, direction, candle.open, candle.high,
        candle.low, candle.close);
    assert.equal(run(bull, 1), true, "a clean bullish marubozu is accepted for a buy");
    assert.equal(run(bull, -1), false, "a bullish body never validates a sell");
    const bear = { open: [109.2], high: [110.0], low: [100.0], close: [100.8] };
    assert.equal(run(bear, -1), true, "the sell side is symmetric");
    assert.equal(run(bear, 1), false);

    // Corps trop petit : 7.0 / 10 < 0.80.
    assert.equal(run({ open: [101.5], high: [110.0], low: [100.0], close: [108.5] }, 1), false,
      "a body under InpMarubozuBodyRatio is not a marubozu");
    // Corps conforme (8.0) mais mèche haute de 2.0 > 1.0.
    assert.equal(run({ open: [100.0], high: [110.0], low: [100.0], close: [108.0] }, 1), false,
      "a wick over InpMarubozuWickRatio is not a marubozu");
    // Doji et amplitude nulle.
    assert.equal(run({ open: [105.0], high: [110.0], low: [100.0], close: [105.0] }, 1), false);
    assert.equal(run({ open: [100.0], high: [100.0], low: [100.0], close: [100.0] }, 1), false,
      "a zero range cannot be measured");
    assert.equal(run(bull, 0), false, "an undecided direction is refused");
    assert.equal(run(bull, 1, 0), false, "a pattern must hold at least one candle");

    // Les seuils restent pilotés par les entrées.
    c.InpMarubozuBodyRatio = 0.95;
    assert.equal(run(bull, 1), false, "a stricter body threshold rejects the same candle");
    c.InpMarubozuBodyRatio = 0.80;
    c.InpMarubozuWickRatio = 0.05;
    assert.equal(run(bull, 1), false, "a stricter wick threshold rejects the same candle");

    // HORS BORNES, LES DEUX SEUILS NE REFUSENT PLUS RIEN : ils dérivent en
    // silence. C'est ce que la validation d'OnInit interdit désormais ; ils
    // étaient les seuls rapports de géométrie sans borne.
    c.InpMarubozuWickRatio = 0.10;
    c.InpMarubozuBodyRatio = -1.0;
    // Corps de 2.0 sur une amplitude de 10, mèches de 4.0 : un toupie, pas un
    // marubozu. Le test de corps ne peut plus le refuser.
    const spinningTop = { open: [104.0], high: [110.0], low: [100.0], close: [106.0] };
    assert.equal(
      c.SwIsMarubozuGeometry(spinningTop.open[0], spinningTop.high[0],
        spinningTop.low[0], spinningTop.close[0], 1), false,
      "ici c'est la borne de mèche qui sauve, pas celle de corps");
    // Sans la borne de mèche non plus, le même toupie passerait.
    c.InpMarubozuWickRatio = 1.0;
    assert.equal(
      c.SwIsMarubozuGeometry(spinningTop.open[0], spinningTop.high[0],
        spinningTop.low[0], spinningTop.close[0], 1), true,
      "un corps négatif rend le test de corps toujours vrai");
    c.InpMarubozuBodyRatio = 0.80;
    c.InpMarubozuWickRatio = -0.10;
    assert.equal(run(bull, 1), false,
      "une mèche négative refuse jusqu'au marubozu parfait");
    c.InpMarubozuBodyRatio = 1.5;
    c.InpMarubozuWickRatio = 0.10;
    assert.equal(run(bull, 1), false,
      "un corps au-dessus de 1 ne peut jamais être atteint");

    // Les quatre valeurs ci-dessus sont refusées à l'initialisation. Elles
    // étaient acceptées, et le filtre s'annulait ou se bloquait sans le dire.
    const init = source.slice(source.indexOf("int OnInit()"),
      source.indexOf("int OnCalculate("));
    assert.match(init,
      /\|\| InpMarubozuBodyRatio <= 0\.0 \|\| InpMarubozuBodyRatio > 1\.0\s*\n\s*\|\| InpMarubozuWickRatio < 0\.0 \|\| InpMarubozuWickRatio > 1\.0/,
      "les deux seuils du marubozu sont bornés comme les autres rapports");
  });

  test(`${path}: EMA alignment separates a misalignment from an unreadable buffer`, () => {
    const code = extract(source, "SwEmaAlignment")
      .replace(/int SwEmaAlignment\([\s\S]*?\)\n\{/, "function SwEmaAlignment(direction, shift)\n{ let temp, temp2;")
      .replace(/\b(?:bool|int|double)\s+/g, "let ")
      // SwRead2 lit la valeur du décalage et la précédente en un seul appel.
      .replace(/SwRead2\(([^,]+),\s*([^,]+),\s*(\w+),\s*(\w+)\)/g,
        "((temp = read($1, $2)), (temp2 = read($1, ($2) + 1)),"
        + " temp === null || temp2 === null ? false : ($3 = temp, $4 = temp2, true))");
    const c = {
      SwEma: [0, 1, 2], values: [[103, 102], [102, 101], [101, 100]], missing: -1,
      read: (handle, shift) => handle === c.missing ? null : c.values[handle][shift - 1],
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    assert.equal(c.SwEmaAlignment(1, 1), 1, "rising and correctly ordered EMAs are aligned");
    assert.equal(c.SwEmaAlignment(-1, 1), 0, "the same EMAs are not aligned for a sell");
    c.values = [[101, 102], [102, 103], [103, 104]];
    assert.equal(c.SwEmaAlignment(-1, 1), 1, "the sell side is symmetric");
    c.values = [[102, 101], [103, 102], [101, 100]];
    assert.equal(c.SwEmaAlignment(1, 1), 0, "a wrong order is a misalignment, not a failure");
    c.values = [[103, 104], [102, 101], [101, 100]];
    assert.equal(c.SwEmaAlignment(1, 1), 0, "a single falling EMA breaks the alignment");
    c.values = [[103, 102], [102, 101], [101, 100]];
    c.missing = 1;
    assert.equal(c.SwEmaAlignment(1, 1), -1, "an unreadable EMA is retried, not rejected");
    c.missing = -1;
    assert.equal(c.SwEmaAlignment(0, 1), 0, "an undecided direction is refused");
  });
}
