const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:bool|int) ${name}\\(`));
  assert(start >= 0);
  const open = source.indexOf("{", start);
  let depth = 1, end = open + 1;
  while (depth) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
    end++;
  }
  return source.slice(start, end);
}

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  function translate(code) {
    return code.replace(/\bbool\s+(\w+)\(([^)]*)\)/,
      (_, name, args) => `function ${name}(${args.replace(/\bconst\s+/g, "")
        .replace(/\b(?:int|double|datetime|bool)\s*&?\s*/g, "").replace(/\[\]/g, "")})`)
      .replace(/\b(?:int|double|datetime|bool|ulong|ENUM_REJECTION_REASON)\s+/g, "let ")
      // Tableaux locaux MQL5 : `let a[], b[];` n'est pas du JavaScript valide.
      .replace(/\blet (\w+)\[\], (\w+)\[\];/g, "let $1 = [], $2 = [];");
  }
  const direction = extract(source, "FindPatternSwingDirection")
    .replace("int &direction", "")
    .replace("const double &high[], const double &low[],\n                               )",
      "const double &high[], const double &low[])")
    .replace("direction = 0;", "int direction = 0;")
    .replace("return true;", "return direction;")
    .replace("return direction != 0;", "return direction;");
  function makeContext() {
  const ctx = {
    StructuralDirection: [], StructuralExtremeIndex: [],
    StructuralHighLatest: [], StructuralHighPrevious: [],
    StructuralLowLatest: [], StructuralLowPrevious: [], StructuralReleaseOverride: -1,
    StructuralCachedRates: 0, StructuralCachedBarTime: 0, StructuralCachedPoint: 0,
    HistoricalSignalGapIndex: 0, SignalReadFailureSerial: 0, IndicatorDataPending: false,
    CandidateRejection: 0, CandidatePatternFound: false,
    DelayedZoneConfirmationTime: 0, DelayedZoneReleaseTime: 0,
    InpZigZagDepth: 12, InpZigZagDeviation: 5, InpZigZagBackstep: 3,
    _Point: 0.01, EMPTY_VALUE: Number.MAX_VALUE,
    MathMax: Math.max, MathMin: Math.min, MathIsValidNumber: Number.isFinite,
    ArrayResize: (a, n) => { a.length = n; return n; },
    ArrayInitialize: (a, value) => a.fill(value),
    ArraySize: a => a.length, Print: () => {},
    ReportDataIssue: m => ctx.issues.push(m), issues: [],
  };
  vm.createContext(ctx);
  vm.runInContext(translate(extract(source, "BuildStructuralSwings")) + "\n" +
    translate(direction), ctx);
  return ctx;
  }
  const ctx = makeContext();

  // Implémentation de référence de ZigZag, transcrite depuis ZigZag.mq4
  // (« Copyright 2006-2014, MetaQuotes Software Corp. », miroir GitHub) en
  // indexation CHRONOLOGIQUE, à l'inverse de l'indexation série du portage
  // MQL5 : une erreur de transcription ne peut pas s'annuler des deux côtés.
  function referenceZigZag(bars, depth, deviation, backstep, point) {
    const n = bars.length;
    const high = bars.map(b => b[0]), low = bars.map(b => b[1]);
    const pivotHigh = new Array(n).fill(0), pivotLow = new Array(n).fill(0);
    const dev = deviation * point;
    let lastLowFound = 0, lastHighFound = 0;
    for (let k = 0; k < n; k++) {
      let lowest = low[k], highest = high[k];
      for (let w = Math.max(0, k - depth + 1); w < k; w++) {
        lowest = Math.min(lowest, low[w]);
        highest = Math.max(highest, high[w]);
      }
      let extremum = lowest;
      if (extremum === lastLowFound) extremum = 0;
      else {
        lastLowFound = extremum;
        if (low[k] - extremum > dev) extremum = 0;
        else for (let back = 1; back <= backstep; back++) {
          const pos = k - back;
          if (pos < 0) break;
          if (pivotLow[pos] !== 0 && pivotLow[pos] > extremum) pivotLow[pos] = 0;
        }
      }
      pivotLow[k] = low[k] === extremum ? extremum : 0;
      extremum = highest;
      if (extremum === lastHighFound) extremum = 0;
      else {
        lastHighFound = extremum;
        if (extremum - high[k] > dev) extremum = 0;
        else for (let back = 1; back <= backstep; back++) {
          const pos = k - back;
          if (pos < 0) break;
          if (pivotHigh[pos] !== 0 && pivotHigh[pos] < extremum) pivotHigh[pos] = 0;
        }
      }
      pivotHigh[k] = high[k] === extremum ? extremum : 0;
    }
    const events = [];
    let lookFor = 0, lastLowPos = -1, lastHighPos = -1, lowValue = 0, highValue = 0;
    // Les `backstep` dernières bougies ne sont pas figées : rien n'y est publié.
    for (let k = 0; k <= n - 1 - backstep; k++) {
      if (lookFor === 0) {
        if (pivotHigh[k] !== 0) { highValue = pivotHigh[k]; lastHighPos = k; lookFor = -1; }
        if (pivotLow[k] !== 0) { lowValue = pivotLow[k]; lastLowPos = k; lookFor = 1; }
      } else if (lookFor === 1) {
        if (pivotLow[k] !== 0 && pivotLow[k] < lowValue && pivotHigh[k] === 0) {
          lastLowPos = k; lowValue = pivotLow[k];
        }
        if (pivotHigh[k] !== 0 && pivotLow[k] === 0) {
          if (lastLowPos >= 0 && lastLowPos < k) events.push([k, 1, lastLowPos]);
          highValue = pivotHigh[k]; lastHighPos = k; lookFor = -1;
        }
      } else {
        if (pivotHigh[k] !== 0 && pivotHigh[k] > highValue && pivotLow[k] === 0) {
          lastHighPos = k; highValue = pivotHigh[k];
        }
        if (pivotLow[k] !== 0 && pivotHigh[k] === 0) {
          if (lastHighPos >= 0 && lastHighPos < k) events.push([k, -1, lastHighPos]);
          lowValue = pivotLow[k]; lastLowPos = k; lookFor = 1;
        }
      }
    }
    return events;
  }

  function run(bars, fullRecalculation = true, firstTime = 100) {
    const series = [...bars].reverse();
    const h = [0, ...series.map(b => b[0])];
    const l = [0, ...series.map(b => b[1])];
    const c = [0, ...series.map(b => b[2])];
    const time = [firstTime + bars.length, ...series.map((_, i) => firstTime + bars.length - i - 1)];
    ctx.issues = [];
    const ok = ctx.BuildStructuralSwings(h.length, time, h, l, c, fullRecalculation);
    const events = [];
    for (let i = h.length - 1; i >= 1; i--) {
      if (ctx.StructuralDirection[i])
        events.push([bars.length - i, ctx.StructuralDirection[i],
          bars.length - ctx.StructuralExtremeIndex[i]]);
    }
    return { ok, events, h, l, c };
  }

  assert.deepEqual(run([]).events, []);
  assert.deepEqual(run([[10, 9, 9.5]]).events, [], "une seule bougie close ne libère rien");

  // Marche aléatoire déterministe : générateur congruentiel interne, donc la
  // série de contrôle est reproductible d'une exécution à l'autre.
  let seed = 20251230;
  const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
  const walk = [];
  let price = 100;
  for (let k = 0; k < 120; k++) {
    price += (rnd() - 0.5) * 2;
    const hi = Number((price + rnd() * 0.6).toFixed(2));
    const lo = Number((price - rnd() * 0.6).toFixed(2));
    const cl = Number((lo + (hi - lo) * rnd()).toFixed(2));
    walk.push([hi, lo, Math.min(hi, Math.max(lo, cl))]);
  }

  const full = run(walk);
  assert.equal(full.ok, true);
  assert.deepEqual(full.events, referenceZigZag(walk, 12, 5, 3, 0.01),
    "le portage MQL5 reproduit l'algorithme ZigZag de référence");
  assert(full.events.length >= 6, "la série de contrôle produit assez de libérations");
  for (let n = 0; n < full.events.length; n++) {
    const [at, side, extreme] = full.events[n];
    assert(extreme < at, "l'extrême précède sa bougie de confirmation");
    assert(side === 1 || side === -1);
    if (n > 0)
      assert.notEqual(side, full.events[n - 1][1], "les côtés alternent");
  }

  // Non-repeignage : une libération déjà publiée ne bouge pas quand des bougies
  // plus récentes arrivent. C'est la différence voulue avec ZigZag, dont la
  // dernière jambe se redessine.
  // Un préfixe publie exactement le sous-ensemble déjà figé des libérations du
  // rejeu complet, aux mêmes valeurs : ni décalage, ni révision.
  for (let n = 2; n <= walk.length; n++)
    assert.deepEqual(run(walk.slice(0, n)).events,
      full.events.filter(([at]) => at <= n - 1 - ctx.InpZigZagBackstep),
      "un rejeu partiel reproduit exactement les libérations déjà publiées");
  assert(full.events.some(([at]) => at > walk.length - 1 - ctx.InpZigZagBackstep) === false,
    "le rejeu complet ne publie rien sur les bougies non figées");

  // Les trois paramètres agissent réellement sur le découpage.
  ctx.InpZigZagDepth = 4;
  const shallow = run(walk).events;
  assert.deepEqual(shallow, referenceZigZag(walk, 4, 5, 3, 0.01));
  assert.notDeepEqual(shallow, full.events, "la fenêtre Depth change le découpage");
  ctx.InpZigZagDepth = 12;
  // Deviation ne borne PAS l'amplitude d'une jambe, contrairement à ce que son
  // nom laisse croire : dans ZigZag il ne décide que du déclenchement du
  // dégroupement, car une bougie dont le low n'est pas le minimum de la fenêtre
  // est écartée de toute façon. Mesuré sur cette série : aucun effet, de 0 à
  // 4000 points. L'assertion vérifie donc le câblage du paramètre, pas un
  // filtrage qu'il n'opère pas.
  for (const deviation of [0, 50, 4000]) {
    ctx.InpZigZagDeviation = deviation;
    assert.deepEqual(run(walk).events, referenceZigZag(walk, 12, deviation, 3, 0.01),
      "Deviation est transmis et traité à l'identique");
  }
  ctx.InpZigZagDeviation = 5;
  ctx.InpZigZagBackstep = 0;
  const noBackstep = run(walk).events;
  assert.deepEqual(noBackstep, referenceZigZag(walk, 12, 5, 0, 0.01));
  assert.notDeepEqual(noBackstep, full.events, "le dégroupement Backstep change le découpage");
  ctx.InpZigZagBackstep = 3;

  // Paramètres hors domaine : refus explicite, pas de série silencieusement fausse.
  ctx.InpZigZagDepth = 1;
  assert.equal(run(walk).ok, false, "une fenêtre de moins de deux bougies est refusée");
  assert.deepEqual(ctx.issues, ["paramètres ZigZag invalides"]);
  ctx.InpZigZagDepth = 12;
  ctx.InpZigZagBackstep = 12;
  assert.equal(run(walk).ok, false, "un dégroupement au moins égal à la fenêtre est refusé");
  ctx.InpZigZagBackstep = 3;

  // Données incohérentes : refus, et 0.0 servant de sentinelle « pas d'extrême »,
  // un prix nul est refusé lui aussi.
  const broken = walk.map(b => [...b]);
  broken[60] = [walk[60][1] - 1, walk[60][1], walk[60][1]];
  assert.equal(run(broken).ok, false, "un high inférieur au low est refusé");
  assert.deepEqual(ctx.issues, ["données de structure invalides"]);
  const zero = walk.map(b => [...b]);
  zero[60] = [0, 0, 0];
  assert.equal(run(zero).ok, false, "un prix nul est refusé");
  assert.deepEqual(ctx.issues, ["données de structure invalides"]);

  // Cache : réutilisation sans recalcul complet, reconstruction avec.
  const reference = run(walk).events;
  ctx.StructuralDirection[1] = 7;
  run(walk, false);
  assert.equal(ctx.StructuralDirection[1], 7, "le cache réutilise la série en place");
  assert.deepEqual(run(walk, true).events, reference,
    "un recalcul complet reconstruit la série");

  // FindPatternSwingDirection lit les tableaux publiés : cas explicites, sans
  // dépendre du découpage ZigZag.
  const probe = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
  ctx.StructuralDirection = [0, 0, 0, 1, 0, 0, 0, 0, 0, 0];
  ctx.StructuralExtremeIndex = [-1, -1, -1, 4, -1, -1, -1, -1, -1, -1];
  assert.equal(ctx.FindPatternSwingDirection(4, 1, 10, probe, probe), 1,
    "la libération lue à la bougie de confirmation valide le pattern");
  assert.equal(ctx.FindPatternSwingDirection(5, 1, 10, probe, probe), false,
    "aucune libération exploitable pour ce pattern");
  ctx.StructuralDirection = [0, -1, 0, 0, 0];
  ctx.StructuralExtremeIndex = [-1, 3, -1, -1, -1];
  assert.equal(ctx.FindPatternSwingDirection(2, 2, 5, probe, probe), -1,
    "the older candle inside a two-candle pattern can contain the extreme");
  assert.equal(ctx.FindPatternSwingDirection(2, 1, 5, probe, probe), false,
    "an earlier candle's extreme cannot validate a one-candle pattern");
  ctx.StructuralDirection = [0, 0, -1, 0, 0];
  ctx.StructuralExtremeIndex = [-1, -1, 2, -1, -1];
  assert.equal(ctx.FindPatternSwingDirection(2, 2, 5, probe, probe), -1,
    "structure confirmed on the second pattern candle is available at follow-through");
  ctx.StructuralDirection = [0, 0, 0, -1, 0, 0];
  ctx.StructuralExtremeIndex = [-1, -1, -1, 4, -1, -1];
  assert.equal(ctx.FindPatternSwingDirection(2, 3, 6, [], []), -1,
    "three-candle pattern accepts a swing confirmed on its middle candle");
  vm.runInContext(translate(extract(source, "HasContinuationTrend")), ctx);
  // HasContinuationTrend lit les quatre tableaux publiés : cas explicites.
  for (let i = 0; i < 6; i++) {
    ctx.StructuralHighLatest[i] = ctx.EMPTY_VALUE;
    ctx.StructuralHighPrevious[i] = ctx.EMPTY_VALUE;
    ctx.StructuralLowLatest[i] = ctx.EMPTY_VALUE;
    ctx.StructuralLowPrevious[i] = ctx.EMPTY_VALUE;
  }
  ctx.StructuralHighLatest[1] = 11; ctx.StructuralHighPrevious[1] = 10;
  ctx.StructuralLowLatest[1] = 9; ctx.StructuralLowPrevious[1] = 8;
  assert.equal(ctx.HasContinuationTrend(1, 1), true, "HH and HL confirm an uptrend");
  assert.equal(ctx.HasContinuationTrend(-1, 1), false, "opposite trend is rejected");
  assert.equal(ctx.HasContinuationTrend(1, 2), false,
    "the current low is not known one candle earlier");

  // Les quatre tableaux publiés ne se révisent pas non plus : sur un préfixe,
  // la dernière bougie close porte la structure de la dernière bougie figée du
  // rejeu complet, aux mêmes valeurs.
  run(walk);
  const published = walk.map((_, k) => [
    ctx.StructuralHighLatest[walk.length - k], ctx.StructuralHighPrevious[walk.length - k],
    ctx.StructuralLowLatest[walk.length - k], ctx.StructuralLowPrevious[walk.length - k]]);
  for (let n = 2 + ctx.InpZigZagBackstep; n <= walk.length; n++) {
    run(walk.slice(0, n));
    assert.deepEqual([ctx.StructuralHighLatest[1], ctx.StructuralHighPrevious[1],
      ctx.StructuralLowLatest[1], ctx.StructuralLowPrevious[1]],
      published[n - 1 - ctx.InpZigZagBackstep],
      "la structure publiée ne dépend pas des bougies suivantes");
  }
  run(walk);
  ctx.StructuralHighLatest[1] = 9; ctx.StructuralHighPrevious[1] = 11;
  ctx.StructuralLowLatest[1] = 7; ctx.StructuralLowPrevious[1] = 8;
  assert.equal(ctx.HasContinuationTrend(-1, 1), true, "LH and LL confirm a downtrend");
  ctx.StructuralLowPrevious[1] = ctx.EMPTY_VALUE;
  assert.equal(ctx.HasContinuationTrend(-1, 1), false, "insufficient confirmed swings fail closed");
  ctx.StructuralLowPrevious[1] = 8;
  ctx.StructuralReleaseOverride = 1;
  assert.equal(ctx.HasContinuationTrend(-1, 4), true,
    "delayed evaluation uses trend at structural release, not initial confirmation");
  ctx.StructuralReleaseOverride = -1;
  // Une libération dont l'extrême tombe hors des bougies du pattern ne le
  // valide pas, qu'elle le précède ou le suive.
  ctx.StructuralDirection = [0, 0, 0, 0, 0, 1, 0, -1, 0, 0];
  ctx.StructuralExtremeIndex = [-1, -1, -1, -1, -1, 9, -1, 2, -1, -1];
  assert.equal(ctx.FindPatternSwingDirection(1, 1, 10, [], []), false,
    "aucune bougie de confirmation exploitable");
  assert.equal(ctx.FindPatternSwingDirection(8, 1, 10, [], []), false,
    "the ordinary entry path does not publish late confirmations retroactively");
  assert.equal(ctx.FindPatternSwingDirection(6, 1, 10, [], []), false,
    "late structural confirmation does not publish an unrelated immediately preceding pattern");

  let delayed = extract(source, "FindDelayedStructuralSignal")
    .replace(/\bint &direction,\s*int &patternIndex, int &patternLength,\s*string &patternName/, "")
    .replace("const double &close[], )", "const double &close[])")
    .replace("double unusedStop;", "double unusedStop; int direction, patternIndex, patternLength; string patternName;");
  ctx.calls = [];
  ctx.acceptConfirmation = -1;
  ctx.FindConfirmedSignal = (index) => {
    ctx.calls.push([index, ctx.StructuralDirection[index], ctx.StructuralExtremeIndex[index]]);
    return index === ctx.acceptConfirmation;
  };
  vm.runInContext(translate(delayed).replace(/\bstring\s+/g, "let "), ctx);
  ctx.StructuralDirection = [0, -1, 0, 1, 0, 0, 0, 0, 0, 0];
  ctx.StructuralExtremeIndex = [-1, 6, -1, 9, -1, -1, -1, -1, -1, -1];
  ctx.acceptConfirmation = 4;
  assert.equal(ctx.FindDelayedStructuralSignal(1, 10, [], [], [], [], []), true);
  assert.deepEqual(ctx.calls, [[5, -1, 6], [4, -1, 6]],
    "both possible pattern positions are tested at release using the matching extreme");
  assert.equal(ctx.StructuralDirection[5], 0);
  assert.equal(ctx.StructuralExtremeIndex[5], -1, "temporary swing overrides are restored");
  ctx.calls = [];
  ctx.StructuralExtremeIndex[1] = 7;
  ctx.acceptConfirmation = 4;
  assert.equal(ctx.FindDelayedStructuralSignal(1, 10, [10,9,8,7,6,5,4,3,2,1], [], [], [], []), false);
  assert.deepEqual(ctx.calls.map(call => call[0]), [6, 5],
    "delayed release excludes patterns longer than two candles");
  assert.equal(ctx.StructuralReleaseOverride, -1, "release override is restored");
  ctx.calls = [];
  ctx.acceptConfirmation = 2;
  assert.equal(ctx.FindDelayedStructuralSignal(1, 10, [10,9,8,7,6,5,4,3,2,1], [], [], [], []), false);
  assert.deepEqual(ctx.calls.map(call => call[0]), [6, 5],
    "a five-candle pattern cannot create a delayed marker");
  ctx.calls = [];
  ctx.acceptConfirmation = -1;
  assert.equal(ctx.FindDelayedStructuralSignal(1, 10, [], [], [], [], []), false,
    "a structural event alone cannot replace the original confirmation");
  ctx.calls = [];
  ctx.StructuralExtremeIndex[1] = 2;
  assert.equal(ctx.FindDelayedStructuralSignal(1, 10, [], [], [], [], []), false);
  assert.deepEqual(ctx.calls, [], "immediate confirmation is never republished as delayed");

  // La bougie en cours (indice 0) n'est jamais lue.
  const stable = run(walk);
  const snapshot = Array.from(ctx.StructuralDirection);
  stable.h[0] = 10000; stable.l[0] = -10000; stable.c[0] = 0;
  const times = Array.from({ length: stable.h.length }, (_, i) => 100 + walk.length - i);
  assert.equal(
    ctx.BuildStructuralSwings(stable.h.length, times, stable.h, stable.l, stable.c, true), true);
  assert.deepEqual(Array.from(ctx.StructuralDirection), snapshot,
    "la bougie en cours est ignorée");

  // Série longue et majoritairement plate : aucun horizon, aucune divergence.
  const long = [[100, 99, 99.5],
    ...Array.from({ length: 350 }, () => [99.9, 99.2, 99.6]),
    [99.5, 98.8, 98.9]];
  assert.deepEqual(run(long).events, referenceZigZag(long, 12, 5, 3, 0.01),
    "aucun horizon de 300 bougies");
  assert.equal(run([[10, 8, 9], [Number.MAX_VALUE, 8, 9]]).ok, false);

  assert.doesNotMatch(source, /\bIsDowLegExtreme\b/);
  assert.match(extract(source, "OnCalculate"),
    /BuildStructuralSwings\(rates_total, time, high, low, close, fullRecalculation\)/);
  const delayedFunction = extract(source, "FindDelayedStructuralSignal");
  assert.doesNotMatch(delayedFunction, /(?:Bullish|Bearish|SignalEntry|SignalStop|SignalTp1|SignalTp2)Buffer/);
  assert.match(source, /if\(!InpInternalBufferOnly\)\n\s*for\(int release = 1; release <= scanOldestIndex; \+\+release\)/,
    "delayed visual events are not published to internal reader instances");
  assert.match(source, /LatestDelayedName = delayedName;\n\s*break;/,
    "only the most recent delayed structure is kept, so the scan stops there");
}
