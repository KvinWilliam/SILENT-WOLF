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
    StructuralCachedRates: 0, StructuralCachedBarTime: 0, StructuralCachedPoint: 0,
    HistoricalSignalGapIndex: 0, SignalReadFailureSerial: 0, IndicatorDataPending: false,
    CandidateRejection: 0, CandidatePatternFound: false,
    DelayedZoneConfirmationTime: 0, DelayedZoneReleaseTime: 0,
    InpZigZagDepth: 12, InpZigZagBackstep: 3,
    _Point: 0.01, EMPTY_VALUE: Number.MAX_VALUE,
    MathMax: Math.max, MathMin: Math.min, MathIsValidNumber: Number.isFinite,
    ArrayResize: (a, n) => { a.length = n; return n; },
    ArrayInitialize: (a, value) => a.fill(value),
    ArraySize: a => a.length, Print: () => {}, PrintFormat: () => {},
    TimeLocal: () => 0, SwHistoryWarningAt: 0, SwHistoryWarned: false,
    SwUsableHistoryCachedRates: 0, SwUsableHistoryCachedLimit: 0,
    TimeToString: value => String(value), DoubleToString: value => String(value),
    _Digits: 2, TIME_DATE: 1, TIME_MINUTES: 2,
    ReportDataIssue: m => ctx.issues.push(m), issues: [],
  };
  vm.createContext(ctx);
  // SwUsableHistoryLimit renvoie un int : sa signature n'est pas traduite par
  // translate(), qui ne connaît que les fonctions bool.
  vm.runInContext(extract(source, "SwUsableHistoryLimit")
    .replace(/int SwUsableHistoryLimit\([\s\S]*?\)\n\{/,
      "function SwUsableHistoryLimit(rates_total, time, high, low, close)\n{")
    .replace(/\b(?:int|double|datetime|bool)\s+/g, "let "), ctx);
  vm.runInContext(translate(extract(source, "BuildStructuralSwings")) + "\n" +
    translate(direction), ctx);
  // OnCalculate remet SwUsableHistoryCachedRates a zero au debut de chaque
  // passe ; le harnais fait de meme, sinon la memorisation du balayage de
  // validite traverserait les scenarios, ce que la production ne fait jamais.
  const build = ctx.BuildStructuralSwings;
  ctx.BuildStructuralSwings = (...args) => {
    ctx.SwUsableHistoryCachedRates = 0;
    return build(...args);
  };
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
  // Le réglage « Deviation » du ZigZag de MetaQuotes N'EST PLUS PORTÉ : il ne
  // pouvait pas changer la sortie, et ce n'était pas un défaut du portage. Un
  // pivot n'est inscrit que si la bougie courante EST l'extrême de sa fenêtre,
  // auquel cas l'écart testé vaut zéro, jamais supérieur à une déviation
  // positive ou nulle ; le test ne pouvait donc que sauter la boucle de
  // dégroupement, et cette boucle sautée n'efface jamais un pivot de moins
  // (démonstration dans le commentaire de BuildStructuralSwings).
  //
  // L'assertion ci-dessous est ce qui ÉTABLIT cette équivalence : la
  // transcription de référence, elle, garde le paramètre, et le portage qui
  // l'a perdu doit rendre exactement la même sortie pour TOUTE valeur de
  // déviation, y compris zéro — le seul cas où le test du ZigZag original
  // mord le plus souvent — et pour chaque Backstep admissible.
  for (const backstep of [0, 1, 2, 3, 5, 11]) {
    ctx.InpZigZagBackstep = backstep;
    const reference = run(walk).events;
    for (const deviation of [0, 1, 5, 50, 4000, 100000]) {
      assert.deepEqual(run(walk).events, referenceZigZag(walk, 12, deviation, backstep, 0.01),
        `la sortie du portage est celle de la référence à Deviation ${deviation}`);
      assert.deepEqual(referenceZigZag(walk, 12, deviation, backstep, 0.01), reference,
        `Deviation ${deviation} ne change rien à la référence avec Backstep ${backstep}`);
    }
  }
  ctx.InpZigZagBackstep = 3;
  ctx.InpZigZagBackstep = 0;
  const noBackstep = run(walk).events;
  assert.deepEqual(noBackstep, referenceZigZag(walk, 12, 5, 0, 0.01));
  assert.notDeepEqual(noBackstep, full.events, "le dégroupement Backstep change le découpage");
  ctx.InpZigZagBackstep = 3;

  assert.doesNotMatch(source, /InpZigZagDeviation/,
    "le réglage Deviation, sans effet possible, n'existe plus dans le portage");

  // Paramètres hors domaine : refus explicite, pas de série silencieusement fausse.
  ctx.InpZigZagDepth = 1;
  assert.equal(run(walk).ok, false, "une fenêtre de moins de deux bougies est refusée");
  assert.deepEqual(ctx.issues, ["paramètres ZigZag invalides"]);
  ctx.InpZigZagDepth = 12;
  ctx.InpZigZagBackstep = 12;
  assert.equal(run(walk).ok, false, "un dégroupement au moins égal à la fenêtre est refusé");
  ctx.InpZigZagBackstep = 3;

  // Données incohérentes : UNE bougie aberrante BORNE l'historique exploitable,
  // elle ne supprime plus toute la structure. La partie plus récente qu'elle
  // est reconstruite normalement ; la partie plus ancienne est perdue. Avant,
  // une seule bougie corrompue n'importe où faisait renvoyer false
  // indéfiniment, donc AUCUN signal de forme 1 sur l'unité de temps.
  //
  // Référence : la même série privée de sa partie ancienne. La troncature doit
  // donner exactement ce que donnerait l'historique tronqué, sans effet de
  // bord sur la fenêtre Lowest/Highest ni sur le dégroupement.
  const truncated = run(walk.slice(61)).events
    .map(([bar, dir, extreme]) => [bar + 61, dir, extreme + 61]);
  const broken = walk.map(b => [...b]);
  broken[60] = [walk[60][1] - 1, walk[60][1], walk[60][1]];
  const brokenRun = run(broken);
  assert.equal(brokenRun.ok, true,
    "un high inférieur au low borne l'historique au lieu de tout refuser");
  assert.deepEqual(ctx.issues, [], "une troncature n'est pas une attente de données");
  assert.deepEqual(brokenRun.events, truncated,
    "la structure tronquée est celle de l'historique exploitable seul");
  assert(brokenRun.events.every(([bar, , extreme]) => bar > 60 && extreme > 60),
    "aucune libération ne peut s'appuyer sur la bougie aberrante ou plus ancienne");
  // 0.0 sert de sentinelle « pas d'extrême » au port ZigZag : un prix nul borne
  // donc l'historique de la même façon.
  const zero = walk.map(b => [...b]);
  zero[60] = [0, 0, 0];
  assert.deepEqual(run(zero).events, truncated, "un prix nul borne aussi l'historique");

  // Seule une bougie CLOSE LA PLUS RÉCENTE aberrante rend la série inutilisable :
  // il ne reste alors rien à reconstruire, et l'attente de données reste signalée.
  const brokenLast = walk.map(b => [...b]);
  brokenLast[walk.length - 1] = [walk.at(-1)[1] - 1, walk.at(-1)[1], walk.at(-1)[1]];
  assert.equal(run(brokenLast).ok, false,
    "une dernière bougie close aberrante ne laisse aucun historique exploitable");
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
  // Les continuations et les quatre tableaux de tendance qu'elles lisaient
  // ont été retirés : la structure publiée se limite à la direction et à
  // l'indice de l'extrême, dont le non-repeignage est vérifié plus haut.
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

  // --- Memorisation du balayage de validite de l'historique -------------
  // BuildSessionVwap et BuildStructuralSwings balayaient tout l'historique
  // chacun de leur cote, deux fois par bougie nouvelle. Le balayage est
  // desormais memorise pour la passe en cours, et OnCalculate remet le cache
  // a zero au debut de chaque passe : c'est cette remise a zero qui rend la
  // memorisation sure, donc elle est verifiee dans la source elle-meme.
  {
    const memo = makeContext();
    const n = 12;
    const time = Array.from({ length: n }, (_, i) => 100 + n - i);
    const h = Array.from({ length: n }, () => 10);
    const l = Array.from({ length: n }, () => 8);
    const c = Array.from({ length: n }, () => 9);

    assert.equal(memo.SwUsableHistoryLimit(n, time, h, l, c), n,
      "un historique entierement valide n'est pas borne");
    assert.equal(memo.SwUsableHistoryCachedRates, n, "le resultat est memorise");
    assert.equal(memo.SwUsableHistoryCachedLimit, n);

    // Meme passe, meme rates_total : le second appelant reutilise le resultat
    // sans rebalayer. On le prouve en corrompant la serie sans remettre le
    // cache a zero : la valeur memorisee est rendue telle quelle.
    l[3] = -1;
    assert.equal(memo.SwUsableHistoryLimit(n, time, h, l, c), n,
      "dans une meme passe, le balayage n'est pas refait");

    // Nouvelle passe : le balayage reprend et voit la bougie invalide.
    memo.SwUsableHistoryCachedRates = 0;
    assert.equal(memo.SwUsableHistoryLimit(n, time, h, l, c), 3,
      "apres remise a zero, la bougie invalide borne l'historique");
    assert.equal(memo.SwUsableHistoryCachedLimit, 3);

    // Un nombre de bougies different ne peut jamais lire le cache, meme sans
    // remise a zero : la cle porte sur rates_total. On le prouve avec une
    // valeur memorisee qui differe du balayage reel.
    memo.SwUsableHistoryCachedRates = 0;
    l[3] = 8;
    assert.equal(memo.SwUsableHistoryLimit(n, time, h, l, c), n);
    assert.equal(memo.SwUsableHistoryCachedLimit, n, "cache : borne 12 sur 12 bougies");
    l[3] = -1;
    assert.equal(memo.SwUsableHistoryLimit(6, time, h, l, c), 3,
      "un rates_total different rebalaye au lieu de rendre la borne memorisee");
    memo.SwUsableHistoryCachedRates = 0;
    l[3] = 8;
    assert.equal(memo.SwUsableHistoryLimit(n, time, h, l, c), n,
      "une serie redevenue valide n'est plus bornee");
  }
  assert.match(source,
    /ArraySetAsSeries\(spread, true\);\n(?:\s*\/\/[^\n]*\n)*\s*SwUsableHistoryCachedRates = 0;/,
    "OnCalculate remet la borne d'historique a zero au debut de chaque passe");
  assert.match(extract(source, "SwUsableHistoryLimit"),
    /if\(rates_total > 0 && SwUsableHistoryCachedRates == rates_total\)\n\s*return SwUsableHistoryCachedLimit;/,
    "le balayage lit le cache avant de parcourir l'historique");
}
