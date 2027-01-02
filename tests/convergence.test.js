const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:bool|string|int|double) ${name}\\(`));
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

function translateReads(code) {
  // SwRead2 lit deux valeurs consécutives en un appel : la plus récente au
  // décalage donné, la précédente juste avant. Traduit avant SwRead, dont le
  // motif est un préfixe du sien.
  return code
    .replace(/SwRead2\(([^,]+),\s*([^,]+),\s*(\w+),\s*(\w+)\)/g,
      "((temp = read($1, $2)), (temp2 = read($1, ($2) + 1)),"
      + " temp === null || temp2 === null ? false : ($3 = temp, $4 = temp2, true))")
    .replace(/SwRead\(([^,]+),\s*([^,]+),\s*(\w+)\)/g,
      "((temp = read($1, $2)), temp === null ? false : ($3 = temp, true))");
}

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  test(`${path}: signal convergence uses the confirmation bar`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    let code = [
      extract(source, "SwEmaAlignment")
        .replace(/int SwEmaAlignment\([\s\S]*?\)\n\{/,
          "function SwEmaAlignment(direction, shift)\n{ let temp, temp2;"),
      extract(source, "SwEntryConvergence")
        .replace(/bool SwEntryConvergence\([\s\S]*?\)\n\{/,
          "function SwEntryConvergence(direction, confirmationIndex, high, low, contextOnly = false)\n{ let temp, temp2;"),
    ].join("\n")
      .replace(/\bconst int\b/g, "let")
      .replace(/\b(?:int|double|string)\s+/g, "let ");
    code = translateReads(code);
    const c = {
      EMPTY_VALUE: Infinity, MathIsValidNumber: Number.isFinite,
      vwap: 100, vwapClose: 101,
      SwSessionVwapAt: () => c.vwap, SwSessionVwapCloseAt: () => c.vwapClose,
      INVALID_HANDLE: -1, SwForceIndex: [1, 2], SwEma: [3, 4, 5],
      SwElderEma: 6, SwRsi7: [7], SwRsi14: [8], SwNextHandleRetry: 0,
      _Symbol: "X", _Period: 1, REJECT_DATA: 6, REJECT_FORCE: 8,
      CandidateRejection: 0, now: 10, failures: [], direction: 1,
      forces: [2, 3], slopes: [1, 1, 1], emaValues: [103, 102, 101],
      divergences: ["AUCUN", "AUCUN"],
      TimeLocal: () => c.now, SwInitHandles: () => {}, BarsCalculated: () => 1000,
      ReportDataIssue: context => c.failures.push(context),
      ReportSignalReadFailure: (context, shift) => c.failures.push([context, shift]),
      SwConvergenceDataFailure: (context, shift, contextOnly, initialization) => {
        c.failures.push(initialization ? context : [context, shift, ...(contextOnly ? ["context"] : [])]);
      },
      read: (handle, shift) => {
        c.reads.push([handle, shift]);
        if (handle === c.missing) return null;
        if (handle <= 2) return c.forces[handle - 1];
        if (handle <= 5) return shift === 4 ? c.emaValues[handle - 3]
          : c.emaValues[handle - 3] - c.slopes[handle - 3];
        return shift === 4 ? 101 : 100;
      },
      reads: [], SwElderDirection: () => c.direction,
      ArraySetAsSeries: () => {}, ArraySize: a => a.length,
      // SwEntryConvergence ne copie plus rien : la borne des 104 bougies de
      // divergence porte sur les séries reçues. Un historique trop court reste
      // un REFUS définitif, pas une attente, la relance n'y changeant rien.
      Bars: () => 100000,
      SwDivergenceFor: handle => c.divergences[handle - 7],
      StringFind: (text, part) => text.indexOf(part),
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    // 4 + 104 = 108 : l'indice de confirmation plus les 104 bougies de la
    // divergence. C'est exactement la borne que SwEntryConvergence exige.
    const series = n => Array.from({ length: n }, (_, i) => 100 + (i % 3));
    const longHigh = series(108), longLow = series(108);
    const run = direction => c.SwEntryConvergence(direction, 4, longHigh, longLow);
    assert.equal(run(1), true, "no RSI divergence is neutral");
    assert.deepEqual(c.reads.slice(0, 2), [[1, 4], [2, 4]]);
    assert(c.reads.some(([handle, shift]) => handle === 5 && shift === 5),
      "EMA slope uses this confirmation and its previous bar");
    c.vwapClose = 99;
    assert.equal(run(1), false, "a close below the session VWAP blocks a buy");
    c.vwapClose = 100;
    assert.equal(run(1), false, "a close exactly on the VWAP is not an alignment");
    c.vwap = Infinity;
    c.vwapClose = 101;
    assert.equal(run(1), false, "an unavailable VWAP is a data failure, not a plain rejection");
    assert.deepEqual(c.failures.at(-1), ["VWAP de séance", 4]);
    c.vwap = 100;
    assert.equal(run(1), true, "a close above the session VWAP allows a buy again");
    c.divergences = ["HAUSSIER", "AUCUN"];
    assert.equal(run(1), true, "an aligned divergence strengthens rather than blocks");
    c.divergences = ["HAUSSIER", "BAISSIER"];
    assert.equal(run(1), false, "an opposite divergence prevents convergence");
    c.divergences = ["AUCUN", "INDECIS"];
    assert.equal(run(1), false);
    c.divergences = ["n/d", "AUCUN"];
    assert.equal(run(1), false, "unknown divergence is not treated as absent");
    assert.deepEqual(c.failures.at(-1), ["divergence RSI de confirmation", 4]);
    c.divergences = ["AUCUN", "AUCUN"];
    for (const forces of [[0, 1], [1, 0], [1, -1], [-1, 1]]) {
      c.forces = forces;
      assert.equal(run(1), false, `both FI signs are required: ${forces}`);
    }
    c.forces = [1, 1];
    for (const emaValues of [[102, 103, 101], [103, 101, 102], [103, 103, 101], [103, 101, 101]]) {
      c.emaValues = emaValues;
      assert.equal(run(1), false, `buy requires strict EMA ordering: ${emaValues}`);
    }
    c.emaValues = [103, 102, 101];
    for (const slopes of [[0, 1, 1], [1, -1, 1], [1, 1, 0]]) {
      c.slopes = slopes;
      assert.equal(run(1), false, `all EMA slopes are required: ${slopes}`);
    }
    c.slopes = [-1, -1, -1];
    c.emaValues = [101, 102, 103];
    c.forces = [-1, -1];
    c.direction = -1;
    c.divergences = ["BAISSIER", "AUCUN"];
    c.vwapClose = 99;
    assert.equal(run(-1), true, "sell is symmetric");
    for (const emaValues of [[102, 101, 103], [101, 103, 102], [101, 101, 103], [101, 103, 103]]) {
      c.emaValues = emaValues;
      assert.equal(run(-1), false, `sell requires strict EMA ordering: ${emaValues}`);
    }
    c.emaValues = [101, 102, 103];
    c.direction = 0;
    assert.equal(run(-1), false, "indecisive Elder Ray does not confirm");
    c.direction = -1;
    c.missing = 2;
    assert.equal(run(-1), false, "missing indicator data blocks the signal");
    assert.deepEqual(c.failures.at(-1), ["Force Index de confirmation", 4]);
    c.missing = undefined;
    c.missing = 4;
    assert.equal(run(-1), false, "missing EMA blocks the signal");
    assert.deepEqual(c.failures.at(-1), ["EMA de confirmation", 4]);
    assert.equal(c.SwEntryConvergence(-1, 4, longHigh, longLow, true), false);
    assert.deepEqual(c.failures.at(-1), ["EMA de confirmation", 4, "context"]);
    c.missing = undefined;
    // Séries trop courtes pour les 104 bougies de divergence : REFUS, et
    // toujours aucune attente signalée. Le trou permanent que cette attente
    // posait laissait unknownInitialStatus vrai pour toujours quand
    // l'expiration est désactivée, et chaque nouvelle bougie recalculait alors
    // tout l'historique.
    c.failures = [];
    const shortSeries = series(107);
    assert.equal(c.SwEntryConvergence(-1, 4, shortSeries, shortSeries), false,
      "une série trop courte refuse le signal");
    assert.equal(c.CandidateRejection, c.REJECT_DATA);
    assert.deepEqual(c.failures, [],
      "une série trop courte n'est pas une attente de données");
    // Une bougie de moins suffit à repasser : la borne est bien 4 + 104.
    assert.equal(run(-1), true, "108 bougies suffisent");
    // La divergence n'est plus lue par un CopyRates : SwEntryConvergence ne
    // copie plus rien, et la borne porte sur les séries, pas sur Bars().
    // Commentaires retirés : ils citent le CopyRates supprimé pour expliquer
    // pourquoi il l'a été.
    const body = extract(source, "SwEntryConvergence").replace(/\/\/[^\n]*/g, "");
    assert.doesNotMatch(body, /CopyRates|MqlRates/,
      "SwEntryConvergence ne copie plus 104 bougies par candidat");
    assert.match(body,
      /if\(ArraySize\(high\) < confirmationIndex \+ count\n\s*\|\| ArraySize\(low\) < confirmationIndex \+ count\)/);
    assert.match(body,
      /SwDivergenceFor\(SwRsi7\[0\], high, low, confirmationIndex,\n\s*confirmationIndex, count\)/);
    // Second passage des filtres sur la bougie de confirmation, hors marubozu :
    // pour un marubozu ce serait le même appel que sur sa propre bougie.
    //
    // LE CONTRÔLE NE DOIT PAS DÉPENDRE DE applyStopCheck. Ce drapeau ne décide
    // que du contrôle « stop déjà touché » ; tant qu'il conditionnait aussi la
    // convergence, la recherche de SORTIE CONTRAIRE (applyStopCheck faux) ne
    // passait aucun filtre d'entrée, et une pin bar purement géométrique
    // suffisait à clore le suivi d'un signal.
    assert.match(source, /\n   if\(!marubozu && !SwEntryConvergence\(direction, confirmationIndex, high, low\)\)\n      return false;/);
    assert.doesNotMatch(source, /applyStopCheck[^\n]*\n?[^\n]*SwEntryConvergence/,
      "la convergence ne doit plus être conditionnée par applyStopCheck");
    assert.match(source, /SwInitHandles\(\);[\s\S]*?if\(InpInternalBufferOnly\)\s*return INIT_SUCCEEDED;/);
    assert.doesNotMatch(source, /\b(?:IsPatternInAnyZone|InpZoneHistoryKey|TOOL_RECTANGLE_BULL)\b/);
    assert.match(source, /OBJ_RECTANGLE_LABEL/, "panel backgrounds remain");
  });

  test(`${path}: market stage reads the regime, not the last signal`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    const start = source.indexOf("void SwRefreshMarketStage()");
    // SwRefreshMarketGaps suit immédiatement : sans cette borne, les deux
    // fonctions seraient extraites ensemble.
    const end = source.indexOf("\nvoid SwRefreshMarketGaps()", start);
    assert(start >= 0 && end > start);
    const code = source.slice(start, end)
      .replace("void SwRefreshMarketStage()", "function SwRefreshMarketStage()")
      .replace(/\b(?:datetime|bool|double|int)\s+/g, "let ");
    // Le stade ne connaît ni Force Index, ni Elder Ray, ni divergence RSI :
    // trois mesures d'UNE bougie, qui feraient osciller le régime sans qu'il
    // bouge. Il n'appelle donc plus SwEntryConvergence du tout — l'ancienne
    // rubrique STATUT l'appelait une à deux fois par bougie, chaque appel
    // valant un CopyRates de 104 bougies et deux balayages de divergence.
    assert.doesNotMatch(code, /SwEntryConvergence|SwForceIndex|SwElderEma|CopyRates|SwInitHandles/,
      "le stade de marché ne lit que les EMA et le VWAP");
    const c = {
      LatestSignalTime: 50, InpShowTable: true,
      SwMarketStage: "n/d", SwMarketStageReady: false, SwMarketStageBar: 0,
      EMPTY_VALUE: Number.MAX_VALUE, MathIsValidNumber: Number.isFinite,
      _Symbol: "X", _Period: 1, barTime: 100,
      emaSide: 1, vwap: 10, vwapClose: 11, calls: [], issues: [],
      iTime: () => (c.moving && c.calls.length > 0 ? c.barTime + 1 : c.barTime),
      ReportContextIssue: message => c.issues.push(message),
      SwEmaAlignment: (direction, shift) => {
        c.calls.push([direction, shift]);
        if (c.emaSide === "unavailable") return -1;
        return direction === c.emaSide ? 1 : 0;
      },
      SwSessionVwapAt: () => c.vwap,
      SwSessionVwapCloseAt: () => c.vwapClose,
    };
    vm.createContext(c);
    vm.runInContext(code, c);

    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "HAUSSIER");
    assert.deepEqual(c.calls, [[1, 1]],
      "l'empilement haussier confirmé n'évalue pas le sens opposé");
    c.SwRefreshMarketStage();
    assert.equal(c.calls.length, 1, "la même bougie close est mise en cache");

    // EMA empilées à la hausse mais clôture sous le VWAP : les deux mesures ne
    // concordent pas, donc pas de stade directionnel.
    c.barTime++;
    c.vwapClose = 9;
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "CONSOLIDATION (RANGE)");

    c.barTime++;
    c.emaSide = -1;
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "BAISSIER");
    assert.deepEqual(c.calls.slice(-2), [[1, 1], [-1, 1]],
      "le sens opposé n'est évalué qu'après l'échec du sens haussier");

    // Clôture exactement sur le VWAP : aucun sens validé, comme pour le filtre
    // d'entrée.
    c.barTime++;
    c.vwapClose = 10;
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "CONSOLIDATION (RANGE)");

    // EMA ni empilées à la hausse ni à la baisse : range, quel que soit le VWAP.
    c.barTime++;
    c.emaSide = 0;
    c.vwapClose = 11;
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "CONSOLIDATION (RANGE)");

    // Données indisponibles : « n/d » et relance, jamais un stade inventé.
    c.barTime++;
    c.emaSide = "unavailable";
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "n/d");
    assert.equal(c.SwMarketStageReady, false);
    assert.equal(c.issues.at(-1), "EMA du stade de marché");
    c.emaSide = 1;
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "HAUSSIER", "une donnée absente est retentée");

    c.barTime++;
    c.vwap = Number.MAX_VALUE;
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "n/d");
    assert.equal(c.issues.at(-1), "VWAP du stade de marché");
    c.vwap = 10;

    // Une bougie qui s'ouvre pendant la lecture mêlerait deux bougies.
    c.barTime++;
    c.calls = [];
    c.moving = true;
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "n/d", "une bougie close qui bouge n'est pas publiée");
    assert.equal(c.issues.at(-1), "bougie du stade de marché modifiée");
    c.moving = false;

    // Pas de bougie close du tout.
    c.barTime = 0;
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "n/d");
    assert.equal(c.issues.at(-1), "bougie du stade de marché");
    c.barTime = 200;

    // Le stade ne dépend d'AUCUN signal : le panneau de marché l'affiche même
    // quand il n'y en a jamais eu. L'ancienne borne sur LatestSignalTime ne
    // tenait qu'à sa seule destination d'alors, le panneau des signaux, lui-même
    // retiré du graphique dans ce cas.
    assert.doesNotMatch(code, /LatestSignalTime/,
      "le stade de marché ne lit plus l'heure du dernier signal");
    Object.assign(c, { LatestSignalTime: 0, InpShowTable: true });
    c.barTime++;
    c.calls = [];
    c.issues = [];
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "HAUSSIER", "sans signal, le stade est calculé");
    assert.equal(c.SwMarketStageReady, true);
    assert.deepEqual(c.calls, [[1, 1]]);
    assert.deepEqual(c.issues, []);

    // Panneaux masqués : là, rien n'est calculé et aucune relance n'est armée.
    c.InpShowTable = false;
    c.barTime++;
    c.calls = [];
    c.issues = [];
    c.SwRefreshMarketStage();
    assert.equal(c.SwMarketStage, "n/d");
    assert.equal(c.SwMarketStageReady, false);
    assert.deepEqual(c.calls, []);
    assert.deepEqual(c.issues, []);
  });

  test(`${path}: status data failures stay separate from signal failures`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    const start = source.indexOf("void SwConvergenceDataFailure(");
    const end = source.indexOf("\nbool SwEntryConvergence(", start);
    assert(start >= 0 && end > start);
    const code = source.slice(start, end)
      .replace(/void SwConvergenceDataFailure\([\s\S]*?\)\n\{/,
        "function SwConvergenceDataFailure(context, index, contextOnly, initialization = false)\n{");
    const calls = [];
    const c = {
      ReportContextIssue: context => calls.push(["context", context]),
      ReportDataIssue: context => calls.push(["signal initialization", context]),
      ReportSignalReadFailure: (context, index) => calls.push(["signal", context, index]),
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    c.SwConvergenceDataFailure("ema", 1, true);
    c.SwConvergenceDataFailure("ema", 1, true, true);
    c.SwConvergenceDataFailure("ema", 1, false);
    c.SwConvergenceDataFailure("ema", 1, false, true);
    assert.deepEqual(calls, [
      ["context", "ema"], ["context", "ema"],
      ["signal", "ema", 1], ["signal initialization", "ema"],
    ]);
  });

  test(`${path}: RSI divergence distinguishes absence from missing data`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    let code = [
      extract(source, "SwDivergencePivot")
        .replace(/bool SwDivergencePivot\([\s\S]*?\)\n\{/,
          "function SwDivergencePivot(high, low, shift, isHigh)\n{"),
      extract(source, "SwDivergenceFor")
        .replace(/string SwDivergenceFor\([\s\S]*?\)\n\{/,
          "function SwDivergenceFor(handle, high, low, priceOffset, rsiShift, count)"
          + "\n{ let temp, temp2;"),
    ].join("\n").replace(/\b(?:int|double|bool)\s+/g, "let ")
      // double rsi[];  ->  let rsi = [];
      .replace(/let (\w+)\[\];/g, "let $1 = [];")
      // SwRsiAt a un paramètre de sortie, comme SwRead.
      .replace(/SwRsiAt\((\w+),\s*([^,]+),\s*(\w+)\)/g,
        "((temp = rsiAt($1, $2)), temp === null ? false : ($3 = temp, true))");
    code = translateReads(code);
    const c = {
      EMPTY_VALUE: Infinity, ArraySize: value => value.length,
      INVALID_HANDLE: -1,
      values: {}, unavailable: false,
      ArraySetAsSeries: () => true,
      // Le bloc est indexé en série : out[i] vaut le décalage start + i.
      // C'est précisément ce que ce test éprouve, les valeurs attendues
      // ci-dessous étant posées à des décalages absolus.
      CopyBuffer: (_handle, _buffer, start, count, out) => {
        if (c.unavailable) return 0;
        for (let i = 0; i < count; i++) out[i] = c.values[start + i] ?? Infinity;
        return count;
      },
      rsiAt: (rsi, index) => {
        const value = rsi[index];
        return value === undefined || !Number.isFinite(value) ? null : value;
      },
    };
    vm.createContext(c);
    vm.runInContext(code, c);
    // Les prix arrivent maintenant en deux séries. priceOffset = 0 : le bloc
    // commence à la bougie de référence, comme pour la rubrique du panneau ;
    // rsiShift reste 1, le décalage de cette bougie sur le graphique.
    const COUNT = 104;
    const high = Array.from({ length: COUNT }, () => 10);
    const low = Array.from({ length: COUNT }, () => 5);
    const div = (handle = 7, shift = 1, offset = 0, h = high, l = low) =>
      c.SwDivergenceFor(handle, h, l, offset, shift, COUNT);
    c.values[1] = 50;
    assert.equal(div(), "AUCUN", "no pivot pair means no divergence");
    delete c.values[1];
    assert.equal(div(), "n/d", "missing RSI is not neutral");
    c.values[1] = 50;
    high[10] = 12;
    high[30] = 11;
    c.values[11] = 40;
    c.values[31] = 50;
    assert.equal(div(), "BAISSIER");
    low[15] = 3;
    low[35] = 4;
    c.values[16] = 40;
    c.values[36] = 30;
    assert.equal(div(), "INDECIS");
    delete c.values[36];
    assert.equal(div(), "n/d");
    c.values[36] = 30;
    assert.equal(div(), "INDECIS", "bloc complet, lecture rétablie");
    // Un bloc plus court que demandé est une donnée manquante, pas une
    // absence de divergence.
    c.unavailable = true;
    assert.equal(div(), "n/d", "un bloc incomplet n'est pas neutre");
    c.unavailable = false;
    // Une valeur aberrante HORS des pivots utilisés ne doit rien invalider.
    c.values[50] = Number.NaN;
    assert.equal(div(), "INDECIS",
      "un RSI aberrant ailleurs dans le bloc n'invalide pas la divergence");
    assert.equal(div(-1), "n/d", "un handle invalide est refusé");
    assert.equal(div(7, -1), "n/d", "un décalage négatif est refusé");

    // priceOffset > 0 : c'est le cas du calcul de signal, où les séries sont
    // celles du graphique entier. Les mêmes prix décalés de `offset`, avec les
    // mêmes RSI, doivent rendre le même verdict : c'est l'arithmétique
    // priceOffset + i qui est éprouvée ici, pas la détection elle-même.
    for (const offset of [1, 4, 37]) {
      const shiftedHigh = [...Array.from({ length: offset }, () => 10), ...high];
      const shiftedLow = [...Array.from({ length: offset }, () => 5), ...low];
      assert.equal(div(7, 1, offset, shiftedHigh, shiftedLow), "INDECIS",
        `offset ${offset} : même verdict que sans décalage`);
      // Une série d'un élément trop courte est refusée, jamais lue hors bornes.
      assert.equal(
        div(7, 1, offset, shiftedHigh.slice(0, offset + COUNT - 1), shiftedLow),
        "n/d", `offset ${offset} : série trop courte refusée`);
    }
    assert.equal(div(7, 1, -1), "n/d", "un priceOffset négatif est refusé");
    assert.equal(c.SwDivergenceFor(7, high, low, 0, 1, 4), "n/d",
      "un bloc de moins de cinq bougies ne peut pas porter de pivot");

    // La rubrique du panneau et le calcul de signal lisent les mêmes prix, mais
    // la première copie son propre bloc : elle doit le faire en deux séries.
    const at = extract(source, "SwDivergenceAt").replace(/\/\/[^\n]*/g, "");
    assert.doesNotMatch(at, /CopyRates|MqlRates/,
      "la rubrique de divergence ne copie plus de MqlRates");
    assert.match(at, /CopyHigh\(_Symbol, _Period, shift, count, high\) != count/);
    assert.match(at, /SwDivergenceFor\(SwRsi7\[0\], high, low, 0, shift, count\)/);
  });
}
