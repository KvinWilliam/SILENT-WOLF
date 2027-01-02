// Exercise the shared, self-contained MQL expressions without a running terminal.
// MetaEditor compilation is still required to validate the complete indicators.
const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const paths = [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
];

function extract(source, name) {
  const start = source.search(new RegExp("\\b(?:string|bool|int|double|long|void) " + name + "\\("));
  assert(start >= 0, name + " missing");
  const open = source.indexOf("{", start);
  let depth = 1;
  let end = open + 1;
  for (; depth && end < source.length; end++) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
  }
  assert.equal(depth, 0);
  return source.slice(start, end);
}

function translate(code) {
  return code
    .replace(/\b(?:string|bool|int|double|long|void)\s+(\w+)\(([^)]*)\)/,
      (_, name, args) => "function " + name + "(" +
        args.replace(/\bconst\s+/g, "")
          .replace(/\b(?:int|double|long|string|datetime|ENUM_TIMEFRAMES)\s*&?\s*/g, "")
          .replace(/\[\]/g, "") + ")")
    .replace(/\b(?:bool|string|int|double|long|datetime)\s+/g, "let ")
    .replace(/StringToUpper\((\w+)\);/g, "$1 = $1.toUpperCase();")
    // `double &exitPrice` sort par référence en MQL5 ; en JS, par un objet.
    .replace(/\bexitPrice = /g, "exitPrice.value = ")
    // `int &maxReached` sort aussi par reference, mais il est RELU dans le
    // corps, contrairement a exitPrice : chaque lecture passe par .value.
    .replace("let targets[3];", "const targets = [];")
    .replace(/\bmaxReached = /g, "maxReached.value = ")
    .replace("let barReached = maxReached;", "let barReached = maxReached.value;")
    .replace(/barReached > maxReached\)/g, "barReached > maxReached.value)")
    .replace(/maxReached >= 3\)/g, "maxReached.value >= 3)")
    .replace(/maxReached == ([12])\)/g, "maxReached.value == $1)")
    .replace(/\((?:int|double|long)\)/g, "")
    .replace(/FindConfirmedSignal\(bar,[\s\S]*?patternName, stop\)/,
      "((exitDirection = exits[bar] || 0), exitDirection !== 0)");
}

function runSelection(source, candidates, statuses, previousShift = -1, exits = {}, hasZones = true,
  oldestSignalIndex = 4, options = {}) {
  const start = source.indexOf("   for(int i = scanOldestIndex; i >= 1; --i)");
  const end = source.indexOf('   if(fullRecalculation)\n      PrintFormat("SilentWolf : patterns=', start);
  assert(start >= 0 && end > start);
  const selection = source.slice(start, end)
    .replace(/if\(!ApplyZoneHistoryUntil\(confirmationCloseTime\)\)\s*\{[\s\S]*?return 0;\s*\}/,
      "if (!ApplyZoneHistoryUntil(confirmationCloseTime)) throw new Error('zone history unavailable');")
    .replace(/bool accepted = FindConfirmedSignal\([\s\S]*?patternLength, patternName, signalStopPrice\);/,
      `bool accepted = (([direction, patternIndex, patternLength, patternName, signalStopPrice] =
        candidates[i] || [0, 0, 0, "", 0]), !!candidates[i]);
        if (missing.includes(i)) { HistoricalSignalGapIndex = i; accepted = false; }`)
    .replace(/\(int\)/g, "")
    // Tolere le spread et les DEUX cibles ajoutees apres candidateTp1.
    .replace(/ContextTargetsAtSignal\(entry1, stopPrice, direction,[\s\S]*?candidateTp3\)/,
      "(candidateTp1 = target1, candidateTp2 = target2, candidateTp3 = target3, true)")
    .replace(/ContextTargetsAtSignal\(LatestEntry1Price,[\s\S]*?LatestTakeProfit3\);/,
      "(LatestTakeProfit1 = target1, LatestTakeProfit2 = target2,"
      + " LatestTakeProfit3 = target3, true);")
    .replace(/\(double\)/g, "")
    .replace(/\b(?:ENUM_INDICATOR_READ|datetime|bool|string|int|double|ulong)\s+/g, "let ");
  const context = {
    candidates, statuses, exits, missing: options.missing || [], EMPTY_VALUE: Infinity,
    target1: 110, target2: 120, target3: 130,
    InpInternalBufferOnly: true, InpInternalVisualAlerts: false,
    SwPublishReplayBar: () => {},
    replayPreviousTime: 0, replayPreviousDirection: 0, replayPreviousKnown: true,
    ChartZones: hasZones ? [{}] : [], ArraySize: values => values.length, MathAbs: Math.abs,
    ApplyZoneHistoryUntil: () => true,
    time: Array.from({ length: 20 }, (_, i) => 100 - i),
    open: [], high: [], low: [], close: Array(20).fill(100),
    rates_total: 20, oldestSignalIndex, previousShift, previousPatternLength: 1,
    previousPatternOffset: 1,
    previousTime: previousShift < 0 ? 0 : 100 - previousShift,
    previousDirection: 1, previousName: "ancien",
    previousEntry: 100, previousRisk: 1, previousStop: 90,
    previousTakeProfit1: 110, previousTakeProfit2: 120, previousTakeProfit3: 130,
    ActiveSignalTime: 0, ActiveSignalDirection: 0,
    PositionStateInitialized: options.initialized ?? true, IndicatorDataPending: false,
    REJECT_NONE: 0, INDICATOR_READ_PENDING: 1,
    HistoricalSignalGapIndex: 0, SignalReadFailureSerial: 0, StringFind: (text, part) => text.indexOf(part),
    EstimateLoss: () => 1,
    // La boucle de sélection passe désormais le spread de la bougie à
    // EstimateLoss et à ContextTargetsAtSignal. Les deux sont stubés ici ;
    // le lecteur lui-même est éprouvé dans le contexte plus bas.
    spread: [], SwBarSpreadPoints: () => 0,
    EffectiveMaxSignalAgeBars: () => options.maxAge ?? 1,
    ReportDataIssue: () => {},
    // Le statut est bouchonne par indice ; le jalon franchi, sortie par
    // reference, est sans objet pour la SELECTION du signal.
    SignalStatus: index => statuses[index],
    LatestMaxTargetReached: 0,
    SignalIsActive: status => status === "ACTIF" || status === "ACTIF (TP n/d)",
    SignalCanBeTracked: status => status === "ACTIF" || status === "ACTIF (TP n/d)"
      || status === "n/d (ASK)",
    HasOppositeExit: index => !!exits[index],
    // Lu par la branche SORTIE CONTRAIRE de la boucle de sélection.
    OppositeExitPrice: Infinity,
  };
  vm.createContext(context);
  vm.runInContext(translate(extract(source, "SignalEntryPrice")), context);
  vm.runInContext(translate(extract(source, "DisplayedSignalIndex")), context);
  vm.runInContext(`
    let bullishSwingSignalUsed = false, bearishSwingSignalUsed = false;
    let lastBullishSignalTime = 0, lastBearishSignalTime = 0;
    let currentBarEntrySignal = false, currentBarEntryDirection = 0;
    let currentBarEntryName = "", currentBarEntryPatternIndex = -1;
    let trackedSignalFound = false, trackedSignalActive = false, unknownInitialStatus = false;
    let latestActiveTime = 0, latestActiveDirection = 0;
    let latestSignalIndex = -1, LatestSignalTime = 0, LatestSignalDirection = 0;
    let searchOldestIndex = oldestSignalIndex;
    let LatestEntry1Price = 0, LatestEntry1Risk = EMPTY_VALUE, LatestStopPrice = EMPTY_VALUE;
    let LatestTakeProfit1 = target1, LatestTakeProfit2 = target2,
        LatestTakeProfit3 = target3;
    let previousTakeProfit1 = target1, previousTakeProfit2 = target2,
        previousTakeProfit3 = target3;
    let LatestSignalName = "", LatestPatternLength = 0, LatestPatternOffset = 1;
    let LatestSignalStatus = "--";
    let LatestSignalExitPrice = EMPTY_VALUE;
    let CandidateRejection = 0, CandidatePatternFound = false, fullRecalculation = false;
    let scanOldestIndex = searchOldestIndex;
    ${selection}
    result = { index: latestSignalIndex, time: LatestSignalTime,
               direction: LatestSignalDirection, status: LatestSignalStatus,
               patternOffset: LatestPatternOffset,
               latestActiveDirection, unknownInitialStatus };
  `, context);
  const result = JSON.parse(JSON.stringify(context.result));
  if (!options.inspectState) delete result.unknownInitialStatus;
  if (!options.inspectState) delete result.latestActiveDirection;
  if (!options.inspectState) delete result.patternOffset;
  return result;
}

let baseline;
for (const path of paths) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  const tableCode = extract(source, "UpdateSignalTable");
  const tablePrefixEnd = tableCode.indexOf("   MeasureTableMetrics();");
  assert(tablePrefixEnd > 0);
  const tableContext = {
    InpShowTable: true, LatestSignalTime: 0, TableObjectsPresent: false,
    TableRenderCacheValid: false, TableRenderCacheKey: "", renders: 0, deletions: 0, redraws: 0,
    CHART_WIDTH_IN_PIXELS: 1, CHART_HEIGHT_IN_PIXELS: 2,
    CHART_COLOR_BACKGROUND: 3, CHART_COLOR_FOREGROUND: 4,
    ChartGetInteger: () => 100, SwTableRenderSignature: () => "signature",
    DeleteTableObjects: () => {
      tableContext.TableObjectsPresent = false;
      tableContext.TableRenderCacheValid = false;
      tableContext.deletions++;
    },
    ChartRedraw: () => tableContext.redraws++,
    MeasureTableMetrics: () => tableContext.renders++,
    // Le panneau de marché est rendu par le même chemin, en PREMIER : il ne
    // dépend d'aucun signal et doit rester à l'écran quand celui des signaux
    // disparaît.
    marketRenders: 0,
    UpdateMarketTable: () => tableContext.marketRenders++,
  };
  vm.createContext(tableContext);
  vm.runInContext(translate(tableCode.slice(0, tablePrefixEnd) +
    "   MeasureTableMetrics();\n}").replace(/\b(?:long|color)\s+/g, "let ")
    .replace(/\(color\)/g, ""), tableContext);
  assert.match(tableCode,
    /\{\n(?:\s*\/\/[^\n]*\n)*\s*UpdateMarketTable\(\);\n\s*if\(!InpShowTable \|\| LatestSignalTime <= 0\)/,
    "le panneau de marché est rendu AVANT le retrait du panneau des signaux");
  tableContext.UpdateSignalTable();
  assert.equal(tableContext.renders, 0, "no signal must not create the panel");
  assert.equal(tableContext.marketRenders, 1,
    "le panneau de marché est mis à jour même sans signal");
  tableContext.LatestSignalTime = 100;
  tableContext.UpdateSignalTable();
  assert.equal(tableContext.renders, 1, "a confirmed signal displays the panel");
  assert.equal(tableContext.TableObjectsPresent, true);
  tableContext.TableRenderCacheValid = false;
  tableContext.LatestSignalTime = 0;
  tableContext.UpdateSignalTable();
  assert.equal(tableContext.deletions, 1, "signal loss removes the panel even with an invalid cache");
  assert.equal(tableContext.redraws, 1);
  assert.equal(tableContext.marketRenders, 3,
    "le retrait du panneau des signaux ne retire pas celui du marché");
  tableContext.UpdateSignalTable();
  assert.equal(tableContext.deletions, 1, "an already hidden panel is not repeatedly deleted");
  tableContext.LatestSignalTime = 100;
  tableContext.InpShowTable = false;
  tableContext.UpdateSignalTable();
  assert.equal(tableContext.renders, 1, "the table setting still disables rendering");
  tableContext.InpShowTable = true;
  tableContext.UpdateSignalTable();
  assert.equal(tableContext.renders, 2, "the panel can return when enabled");
  assert.equal(tableContext.marketRenders, 6,
    "chaque passage met à jour le panneau de marché, panneau masqué compris");
  assert.match(extract(source, "DeleteTableObjects"), /TableObjectsPresent = false;/);
  const bodies = ["SwSupportsSignalTimeframe", "SwSupportsSignals", "SwEmaDirection", "SwTrendAt", "SwBarSpreadPoints", "SwRiskDistance", "ContextTargetPrice", "SignalEntryPrice", "SignalStatus", "SignalIsActive",
    "HasOppositeExit", "DisplayedSignalIndex", "TableFieldForRow", "TakeProfitText", "EstimateProfit",
    "TableUppercaseText",
    "TableLabelCellText", "TargetsText", "SwAmountText", "SwCurrencySuffix",
    "TargetAmountsText", "RiskText", "TableCellText", "SwForceIndexText", "SignalCanBeTracked",
    "SwRefreshInfo"].map(name => extract(source, name));
  if (baseline) assert.deepEqual(bodies, baseline);
  else baseline = bodies;

  const context = {
    EMPTY_VALUE: Infinity,
    InpRsiOversold: 20,
    InpRsiOverbought: 80,
    _Point: 0.00001,
    // Le spread n'est plus lu par SymbolInfoInteger : il arrive en paramètre,
    // pris sur la bougie de confirmation. Plus aucun stub d'environnement.
    InpIncludeSpreadInRisk: false,
    SymbolInfoInteger: () => 0,
    ArraySize: value => value.length,
    _Digits: 5,
    SYMBOL_VOLUME_MIN: 2,
    SYMBOL_TRADE_TICK_SIZE: 1,
    SYMBOL_TRADE_TICK_VALUE_PROFIT: 3,
    SYMBOL_TRADE_TICK_VALUE: 4,
    tickSize: 0.00001,
    minimumVolume: 0.5,
    tickValueProfit: 3,
    tickValue: 2,
    SymbolInfoDouble: (_, property) => property === context.SYMBOL_VOLUME_MIN ? context.minimumVolume
      : property === context.SYMBOL_TRADE_TICK_VALUE_PROFIT ? context.tickValueProfit
      : property === context.SYMBOL_TRADE_TICK_VALUE ? context.tickValue : context.tickSize,
    // Le pas de cotation passe par un cache rafraîchi une fois par bougie :
    // les huit lectures par bougie examinée n'avaient pas lieu d'être.
    SwTickSize: () => context.tickSize,
    ReportContextIssue: () => { context.dataIssue = true; },
    // Un spread aberrant n'est plus tu : il est consigné une fois par minute.
    spreadWarnings: [],
    SwWarnSpreadAnomaly: detail => context.spreadWarnings.push(detail),
    StringFormat: (...args) => JSON.stringify(args),
    MathCeil: Math.ceil,
    MathFloor: Math.floor,
    NormalizeDouble: (value, digits) => Number(value.toFixed(digits)),
    MathIsValidNumber: Number.isFinite,
    ArraySize: values => values.length,
    MathAbs: Math.abs,
    StringToUpper: text => text.toUpperCase(),
    StringFind: (text, part) => text.indexOf(part),
    MathIsValidNumber: Number.isFinite,
    EffectiveMaxSignalAgeBars: () => context.maxAge,
    LatestSignalTime: 0,
    LatestSignalDirection: 1,
    LatestSignalStatus: "--",
    SwTimeframeName: () => "H4",
    ShortPatternName: name => name,
    LatestSignalName: "Pin bar",
    LatestEntry1Price: 100,
    LatestStopPrice: 90,
    LatestEntry1Risk: 1,
    LatestTakeProfit1: 110, LatestTakeProfit2: 120, LatestTakeProfit3: 130,
    _Digits: 2,
    SwCurrentTrend: "n/d",
    SwMarketStage: "n/d",
    SwEmaOrder: "n/d",
    SwEmaBeamText: "n/d", SwExtensionText: "n/d", SwVwapGapText: "n/d",
    SwRefreshMarketGaps: () => {},
    SwRefreshMarketStage: () => {},
    SwLatestRsi: "n/d",
    SwLatestDivergence: "n/d",
    SwLatestDiv7: "n/d",
    SwLatestDiv14: "n/d",
    DoubleToString: (value, digits) => value.toFixed(digits),
    ACCOUNT_CURRENCY: 1,
    accountCurrency: "",
    AccountInfoString: () => context.accountCurrency,
    TableLabelCellText: () => "LABEL",
    SwVwapText: () => "HAUSSIER (jour)",
    PriceText: value => value === Infinity ? "n/d" : String(value),
    SwEma: [0, 1, 2], SwRsi7: [0], SwRsi14: [1],
    INVALID_HANDLE: -1, SwNextHandleRetry: 60, TimeLocal: () => 0,
    emaValues: [3, 2, 1],
    historyBars: 250,
    Bars: () => context.historyBars,
    SwRead: () => true,
    iBarShift: () => -1,
    _Symbol: "TEST",
    _Period: 1,
    PERIOD_M1: 1, PERIOD_M2: 2, PERIOD_M3: 3, PERIOD_M4: 4, PERIOD_M5: 5,
    PERIOD_M6: 6, PERIOD_M10: 10, PERIOD_M12: 12, PERIOD_M15: 15,
    PERIOD_M20: 20, PERIOD_M30: 30, PERIOD_H1: 101, PERIOD_H2: 102,
    PERIOD_H3: 103, PERIOD_H4: 104, PERIOD_H6: 106, PERIOD_H8: 108,
    PERIOD_H12: 112, PERIOD_D1: 201, PERIOD_W1: 202, PERIOD_MN1: 203,
    maxAge: 6,
    target1: 110, target2: 120, target3: 130,
    exits: {},
    OppositeExitSignalTime: 0, OppositeExitSignalDirection: 0,
    OppositeExitScannedBar: 0, OppositeExitFound: false,
    OppositeExitPrice: Infinity,
  };
  vm.createContext(context);
  vm.runInContext(bodies.map(translate).join("\n"), context);

  const entryPrice = context.SignalEntryPrice;
  assert.equal(entryPrice(0, [110, 100]), 110, "entry uses the confirmation close");
  assert.equal(entryPrice(1, [110, 100]), 100, "entry uses the requested confirmation bar");
  assert.match(source, /double entry1 = SignalEntryPrice\(i, close\);/);

  // Les 21 unités de temps standard MT5 produisent des signaux, H4, D1, W1 et
  // MN1 comprises : ce sont les règles d'entrée qui décident, pas la période.
  for (const period of [1, 2, 3, 4, 5, 6, 10, 12, 15, 20, 30,
    101, 102, 103, 104, 106, 108, 112, 201, 202, 203]) {
    context._Period = period;
    assert.equal(context.SwSupportsSignals(), true, `période ${period} acceptée`);
  }
  // Seule une valeur hors de la liste standard est refusée, PERIOD_CURRENT (0)
  // comprise.
  for (const period of [0, 7, 11, 13, 1440, 10080, 43200]) {
    context._Period = period;
    assert.equal(context.SwSupportsSignals(), false, `période ${period} refusée`);
  }
  // Each EMA has its own direction, independently of signal and timeframe.
  context._Period = context.PERIOD_MN1;
  const directionBody = translate(extract(source, "SwEmaDirection"))
    .replace("SwRead(handle, shift, current)", "(current = emaValues[handle][0], current !== null)")
    .replace("SwRead(handle, shift + 1, previous)", "(previous = emaValues[handle][1], previous !== null)");
  vm.runInContext(directionBody, context);
  context.emaValues = [[2, 2], [3, 2], [1, 2]];
  assert.equal(context.SwTrendAt(1), "50: INDECIS - 100: HAUSSIER - 200: BAISSIER");
  context.emaValues = [[null, 2], [2, 2], [null, 2]];
  assert.equal(context.SwTrendAt(1), "50: n/d - 100: INDECIS - 200: n/d");
  assert.equal(context.SwTrendAt(0), "50: n/d - 100: n/d - 200: n/d");
  // ORDRE EMA : l'autre moitié de l'alignement, celle que les PENTES ne disent
  // pas. SwEmaAlignment exige les deux à la fois et rend un seul booléen ; le
  // panneau de marché les affiche séparément, sinon un « non aligné » ne dirait
  // pas laquelle des deux moitiés manque.
  const orderBody = translate(extract(source, "SwEmaOrderAt"))
    .replace("SwRead(SwEma[0], shift, fast)", "(fast = emaValues[0][0], fast !== null)")
    .replace("SwRead(SwEma[1], shift, medium)", "(medium = emaValues[1][0], medium !== null)")
    .replace("SwRead(SwEma[2], shift, slow)", "(slow = emaValues[2][0], slow !== null)");
  vm.runInContext(orderBody, context);
  context.emaValues = [[3, 0], [2, 0], [1, 0]];
  assert.equal(context.SwEmaOrderAt(1), "HAUSSIER (50>100>200)");
  context.emaValues = [[1, 0], [2, 0], [3, 0]];
  assert.equal(context.SwEmaOrderAt(1), "BAISSIER (50<100<200)");
  context.emaValues = [[2, 0], [3, 0], [1, 0]];
  assert.equal(context.SwEmaOrderAt(1), "CROISEES", "un ordre mêlé n'est pas une tendance");
  context.emaValues = [[2, 0], [2, 0], [1, 0]];
  assert.equal(context.SwEmaOrderAt(1), "CROISEES",
    "deux EMA au même niveau ne s'empilent pas : l'ordre doit être strict");
  context.emaValues = [[3, 0], [null, 0], [1, 0]];
  assert.equal(context.SwEmaOrderAt(1), "n/d",
    "une lecture impossible n'invente pas un ordre");
  assert.equal(context.SwEmaOrderAt(-1), "n/d", "un décalage négatif est refusé");

  context.emaValues = [[3, 2], [3, 2], [3, 2]];
  context._Period = 1;
  const target = context.ContextTargetPrice;
  assert.equal(target(100, 98, 1, 0, 2.0), 104);
  assert.equal(target(100, 102, -1, 0, 2.0), 96);
  // LES TROIS MULTIPLES, par la meme formule : R = 2 ici, donc 1R, 2R et 3R
  // tombent a 102, 104 et 106 a l'achat, et 98, 96 et 94 a la vente.
  assert.deepEqual([1.0, 2.0, 3.0].map(m => target(100, 98, 1, 0, m)), [102, 104, 106]);
  assert.deepEqual([1.0, 2.0, 3.0].map(m => target(100, 102, -1, 0, m)), [98, 96, 94]);
  // Un multiple nul ou negatif n'est pas une cible.
  for (const bad of [0, -1, -2.0])
    assert.equal(target(100, 98, 1, 0, bad), Infinity, `multiple ${bad} refuse`);
  // Le TP vaut deux fois la distance de risque, spread compris quand l'option
  // l'est : sans cela le panneau affichait un risque spread inclus face à un
  // gain qui l'ignorait, et le rapport valait moins de 1 pour 2.
  // Le spread arrive en paramètre, en points, pris sur la bougie de
  // confirmation. Il n'est plus lu dans l'environnement.
  assert.equal(context.SwRiskDistance(100, 98, 1, 0), 2, "sans l'option, le spread est ignoré");
  assert.equal(context.SwRiskDistance(100, 98, 1, 50000), 2,
    "sans l'option, un spread non nul reste ignoré");
  context.InpIncludeSpreadInRisk = true;
  assert.equal(context.SwRiskDistance(100, 98, 1, 50000), 2.5,
    "à l'achat, l'option activée, le spread s'ajoute"); // 50000 * 0.00001 = 0.5

  // LE SPREAD NE S'AJOUTE QU'À L'ACHAT. À la vente, CalculateStopPrice l'a
  // déjà mis dans le stop (patternHigh + tampon + spread, un niveau Ask) :
  // l'ajouter ici le comptait deux fois, surévaluait le RISQUE MIN vendeur et
  // éloignait son TP plus que l'acheteur pour la même géométrie.
  assert.equal(context.SwRiskDistance(100, 102, -1, 50000), 2,
    "à la vente, le spread est déjà dans le stop et n'est pas recompté");
  assert.equal(context.SwRiskDistance(100, 102, 0, 50000), 2,
    "une direction nulle n'ajoute rien non plus");
  assert.equal(target(100, 98, 1, 50000, 2.0), 105, "le TP suit : 2 x 2.5 au-dessus de l'entrée");
  assert.equal(target(100, 102, -1, 50000, 2.0), 96,
    "le TP vendeur reste à 2 x 2, la même distance qu'avec un spread nul");
  assert.equal(target(100, 98, 1, 0, 2.0), 104, "un spread nul redonne le TP à 2R de prix");
  assert.equal(context.SwRiskDistance(100, 98, 1, -3), 2, "un spread négatif est ignoré");

  // Plafond : la contribution du spread ne peut pas dépasser la distance
  // entrée-stop, donc le risque ne peut pas plus que doubler et le TP ne peut
  // pas s'éloigner plus du double de sa valeur sans spread.
  assert.equal(Number(context.SwRiskDistance(100, 98, 1, 199999).toFixed(5)), 3.99999,
    "sous le plafond, le spread s'ajoute intégralement");
  assert.equal(context.SwRiskDistance(100, 98, 1, 200000), 4,
    "un spread égal à la distance est encore accepté en entier");
  assert.equal(context.SwRiskDistance(100, 98, 1, 500000), 4,
    "au-delà, la contribution est écrêtée à la distance");
  assert.equal(target(100, 98, 1, 500000, 2.0), 108,
    "le TP écrêté reste à 2 x 4, au lieu de 2 x 7 sans plafond");
  assert.equal(context.SwRiskDistance(100, 98, 1, 2000000000), 4,
    "un spread absurde ne peut pas faire plus que doubler le risque");
  assert.equal(context.SwRiskDistance(100, 102, -1, 2000000000), 2,
    "à la vente, même un spread absurde ne touche plus au risque");
  assert.equal(target(100, 102, -1, 500000, 2.0), 96,
    "le TP vendeur ne dépend plus du spread, plafonné ou non");
  // Le plafond s'échelonne avec la distance, il n'est pas un seuil absolu.
  assert.equal(context.SwRiskDistance(100, 90, 1, 500000), 15,
    "sur un stop plus large, le même spread passe sous le plafond");
  context.InpIncludeSpreadInRisk = false;

  // SwBarSpreadPoints : lecture de la bougie demandée, bornes comprises.
  // L'indexation est celle de spread[] une fois passé en série par
  // OnCalculate, assertion plus bas sur la source.
  const bars = [11, 22, 33, 44];
  assert.equal(context.SwBarSpreadPoints(bars, 0, 4), 11, "la bougie 0 est la plus récente");
  assert.equal(context.SwBarSpreadPoints(bars, 3, 4), 44, "la plus ancienne du tableau");
  assert.equal(context.SwBarSpreadPoints(bars, -1, 4), 0, "un indice négatif ne lit rien");
  assert.equal(context.SwBarSpreadPoints(bars, 4, 4), 0, "hors de rates_total, rien");
  assert.equal(context.SwBarSpreadPoints(bars, 2, 2), 0,
    "rates_total borne la lecture même si le tableau est plus long");
  assert.equal(context.SwBarSpreadPoints([11, 22], 3, 9), 0,
    "un tableau plus court que rates_total ne déborde pas");
  context.spreadWarnings = [];
  assert.equal(context.SwBarSpreadPoints([0, -5], 0, 2), 0, "un spread nul vaut zéro");
  assert.deepEqual(context.spreadWarnings, [],
    "un spread nul est une lecture légitime, pas une anomalie");
  assert.equal(context.SwBarSpreadPoints([0, -5], 1, 2), 0, "un spread négatif vaut zéro");
  assert.equal(context.spreadWarnings.length, 1, "un spread négatif est signalé");
  // Un indice hors bornes l'est aussi : il était ramené à zéro sans un mot,
  // donc un risque sous-estimé sans aucune trace.
  context.spreadWarnings = [];
  assert.equal(context.SwBarSpreadPoints(bars, 4, 4), 0);
  assert.equal(context.SwBarSpreadPoints(bars, -1, 4), 0);
  assert.equal(context.spreadWarnings.length, 2, "les deux débordements sont signalés");

  // Sans ce ArraySetAsSeries, spread[] serait indexé en chronologique et
  // SwBarSpreadPoints lirait silencieusement une autre bougie que high[] et
  // low[]. L'erreur ne se verrait nulle part ailleurs, d'où l'assertion.
  // Consequence directe : les trois montants sont calcules chacun sur SA
  // cible. Le site de calcul n'est pas transpile, donc la regle est epinglee
  // sur le source lui-meme.
  for (const [amount, price] of [["LatestTakeProfitAmount", "LatestTakeProfit1"],
    ["LatestTakeProfitAmount2", "LatestTakeProfit2"],
    ["LatestTakeProfitAmount3", "LatestTakeProfit3"]])
    assert.match(source, new RegExp(
      `${amount} = amountsReady\\s*\\n?\\s*\\? EstimateProfit\\(LatestEntry1Price, ${price},`),
      `${amount} doit etre estime sur ${price}`);
  // Le minuteur compare LA LIGNE ENTIERE avant et apres : comparer le seul
  // montant du TP1 a la ligne complete les rendrait toujours differents, et
  // le panneau serait redessine a chaque passage du minuteur.
  assert.match(source, /string previousAmountText = TargetAmountsText\(\);/);
  assert.match(source, /tpAmountChanged = previousAmountText != TargetAmountsText\(\);/);
  assert.match(source, /ArraySetAsSeries\(spread, true\);/,
    "spread[] doit être indexé en série comme les autres tableaux d'OnCalculate");
  assert.doesNotMatch(source, /SymbolInfoInteger\(_Symbol, SYMBOL_SPREAD\)/,
    "le spread de l'instant ne doit plus servir au calcul du risque");
  assert.equal(target(100, 98, -1, 0, 2.0), Infinity, "a buy target requires a stop below entry");
  assert.equal(target(100, 102, 1, 0, 2.0), Infinity, "a sell target requires a stop above entry");
  assert.equal(target(100, 100, 1, 0, 2.0), Infinity, "zero risk cannot produce a target");
  context.tickSize = 0.1;
  context._Digits = 2;
  assert.equal(target(100.01, 99.96, 1, 0, 2.0), 100.2);
  assert.equal(target(99.99, 100.04, -1, 0, 2.0), 99.8);
  // CHAQUE MONTANT EST ESTIME SUR SA PROPRE DISTANCE, jamais deduit du
  // premier. Chaque cible etant arrondie au tick favorable independamment,
  // le double exact n'est PAS garanti : ici R = 0,05 et un tick de 0,1
  // rendent TP1 a 100,10 (distance 0,09) et TP2 a 100,20 (distance 0,19),
  // soit 0,19 et non 0,18. Deduire le second du premier fausserait la
  // rubrique.
  const d1 = target(100.01, 99.96, 1, 0, 1.0) - 100.01;
  const d2 = target(100.01, 99.96, 1, 0, 2.0) - 100.01;
  assert(Math.abs(d1 - 0.09) < 1e-9, `distance TP1 = ${d1}`);
  assert(Math.abs(d2 - 0.19) < 1e-9, `distance TP2 = ${d2}`);
  assert(Math.abs(d2 - 2 * d1) > 1e-9, "le double exact n'est pas garanti");
  context.tickSize = 0;
  context.dataIssue = false;
  assert.equal(target(100, 98, 1, 0, 2.0), Infinity);
  assert.equal(context.dataIssue, false, "an invalid symbol tick does not report missing history");
  context.tickSize = 0.00001;
  context._Digits = 5;
  context.tickSize = 0.1;
  assert(Math.abs(context.EstimateProfit(100, 100.2, 1) - 3) < 1e-9,
    "gross TP amount uses tick count, broker minimum volume, and profit tick value");
  assert(Math.abs(context.EstimateProfit(100, 99.8, -1) - 3) < 1e-9);
  context.tickValueProfit = 0;
  assert(Math.abs(context.EstimateProfit(100, 100.2, 1) - 2) < 1e-9,
    "generic tick value is used when the profit tick value is unavailable");
  context.minimumVolume = 0;
  assert.equal(context.EstimateProfit(100, 100.2, 1), Infinity,
    "unavailable minimum volume is shown as n/d");

  // Le prix de sortie accompagne désormais le statut : c'est lui qui rend le R
  // réalisé calculable pour PERIME et SORTIE CONTRAIRE, les deux issues dont il
  // ne l'était pas. `close` vaut 101 partout sauf mention contraire.
  // Entree 100, stop 90, donc R = 10 : TP1 = 110, TP2 = 120, TP3 = 130.
  const resolve = (high, low, index = 1, close = null) => {
    const out = { value: context.EMPTY_VALUE };
    const reached = { value: 0 };
    const closes = close === null ? high.map(() => 101) : close;
    const text = context.SignalStatus(index, 1, 100, 90, context.target1,
      context.target2, context.target3, high, low, closes, out, reached);
    return { status: text, exit: out.value, reached: reached.value };
  };
  const status = (high, low, index = 1) => resolve(high, low, index).status;
  assert.equal(status([105], [95]), "ACTIF");
  // TP1 et TP2 sont des JALONS : le signal court encore. Seul TP3 le clot.
  assert.equal(status([110], [95]), "TP1 ATTEINT");
  assert.equal(status([120], [95]), "TP2 ATTEINT");
  assert.equal(status([130], [95]), "TP3 ATTEINT (FINAL)");
  assert.equal(status([105], [90]), "STOP TOUCHÉ");
  assert.equal(status([110], [90]), "ORDRE INTRABAR INCONNU");

  // Le jalon franchi est compte, et une bougie qui saute plusieurs niveaux les
  // franchit tous : les cibles sont ordonnees.
  assert.equal(resolve([105], [95]).reached, 0);
  assert.equal(resolve([110], [95]).reached, 1);
  assert.equal(resolve([125], [95]).reached, 2, "125 franchit TP1 et TP2");
  assert.equal(resolve([200], [95]).reached, 3, "un saut franchit les trois");

  // LE CAS QUI COMPTE : TP1 franchi, PUIS le stop touche. L'issue est bien un
  // stop, donc -1 R en deduction, mais le jalon reste a 1. L'indicateur ignore
  // quelle part est sortie au TP1 : il enregistre le fait, pas le resultat.
  const afterMilestone = resolve([105, 110], [90, 95], 2);
  assert.equal(afterMilestone.status, "STOP TOUCHÉ");
  assert.equal(afterMilestone.exit, 90);
  assert.equal(afterMilestone.reached, 1,
    "le jalon franchi survit au stop qui suit");

  // Le prix de sortie est le NIVEAU TOUCHÉ pour le TP3 ou un stop, et reste
  // indéterminé quand l'ordre des deux touches ne l'est pas.
  assert.equal(resolve([130], [95]).exit, 130, "TP3 atteint : sortie au TP3");
  assert.equal(resolve([110], [95]).exit, context.EMPTY_VALUE,
    "un jalon n'est pas une sortie");
  assert.equal(resolve([105], [90]).exit, 90, "stop touché : sortie au stop");
  assert.equal(resolve([110], [90]).exit, context.EMPTY_VALUE,
    "ordre intrabar inconnu : aucun prix de sortie, donc aucun R");
  assert.equal(resolve([105], [95]).exit, context.EMPTY_VALUE,
    "signal encore actif : pas encore de sortie");
  assert.equal(context.SignalIsActive("ACTIF"), true);
  // UN JALON N'EST PAS UNE SORTIE : un signal qui a franchi TP1 ou TP2 court
  // encore, donc la selection doit continuer a le suivre. L'oublier le
  // figerait au premier jalon et laisserait passer le stop qui suit.
  for (const milestone of ["TP1 ATTEINT", "TP2 ATTEINT"]) {
    assert.equal(context.SignalIsActive(milestone), true, milestone);
    assert.equal(context.SignalCanBeTracked(milestone), true, milestone);
  }
  assert.equal(context.SignalIsActive("TP3 ATTEINT (FINAL)"), false,
    "le TP3 clot le signal");
  assert.equal(context.SignalIsActive("TP1 ATTEINT (FINAL)"), false,
    "a reached target ends the signal, it does not keep it active");
  assert.equal(context.SignalIsActive("ORDRE INTRABAR INCONNU"), false);
  assert.equal(context.SignalIsActive("n/d (ASK)"), false);
  assert.equal(context.SignalCanBeTracked("n/d (ASK)"), true,
    "unknown Ask outcome preserves signal lifecycle tracking");
  context.target1 = null;
  assert.equal(status([105], [95]), "ACTIF (TP n/d)");
  assert.equal(context.SignalIsActive(status([105], [95])), true);
  context.target1 = 110;
  assert.equal(status([105], [95]), "ACTIF");
  context.maxAge = 1;
  assert.equal(status([105, 105], [95, 95], 2), "ACTIF");
  assert.equal(status([105, 105, 105], [95, 95, 95], 3), "PÉRIMÉ");
  // PÉRIMÉ : la sortie est la CLÔTURE de la bougie où la limite est dépassée.
  // La boucle descend de l'indice 2 vers 0 ; avec maxAge = 1, elle s'arrête au
  // premier âge supérieur à 1, soit l'indice 1.
  assert.equal(resolve([105, 105, 105], [95, 95, 95], 3, [103, 102, 101]).exit, 102,
    "expiration : sortie à la clôture de la bougie qui dépasse la limite");
  context.target1 = 90;
  const sell = (high, low) => {
    const out = { value: context.EMPTY_VALUE };
    const reached = { value: 0 };
    const text = context.SignalStatus(1, -1, 100, 110, 90, 80, 70,
      high, low, [101], out, reached);
    // Aucune vente n'est résolue : aucune n'a donc de prix de sortie, ni de
    // jalon franchi, meme quand le prix a visiblement traverse les cibles.
    assert.equal(out.value, context.EMPTY_VALUE);
    assert.equal(reached.value, 0);
    return text;
  };
  assert.equal(sell([105], [90]), "n/d (ASK)");
  assert.equal(sell([110], [70]), "n/d (ASK)");
  assert.equal(sell([105], [95]), "n/d (ASK)");

  // SORTIE CONTRAIRE : le balayage est MÉMORISÉ, sur la clé (heure du signal,
  // sens) et non sur son indice, qui glisse d'un cran à chaque bougie. Sans
  // cette mémoire, tout l'intervalle qui suit le signal affiché était
  // rebalayé à chaque bougie, et chacune de ses bougies relançait une
  // recherche de figure complète.
  const resetExitCache = () => Object.assign(context, {
    OppositeExitSignalTime: 0, OppositeExitSignalDirection: 0,
    OppositeExitScannedBar: 0, OppositeExitFound: false,
    OppositeExitPrice: context.EMPTY_VALUE,
  });
  // La sortie contraire retient aussi la CLÔTURE de la bougie de confirmation
  // du signal contraire : sans elle, le R réalisé de cette issue resterait
  // incalculable, le cache empêchant la boucle de retrouver la bougie.
  const exitCloses = [100, 101, 102, 103, 104];
  const opposite = (index, time, dir) => context.HasOppositeExit(
    index, time, dir, undefined, undefined, undefined, undefined, undefined,
    exitCloses);
  resetExitCache();
  context.exits = { 2: 1 };
  assert.equal(opposite(4, 5000, 1), false,
    "une figure de même sens n'est pas une sortie");
  assert.equal(context.OppositeExitPrice, context.EMPTY_VALUE,
    "rien trouvé : aucun prix de sortie");
  context.exits = { 2: -1 };
  assert.equal(opposite(4, 5001, 1), true);
  assert.equal(context.OppositeExitPrice, 102,
    "sortie contraire : clôture de la bougie du signal contraire");
  assert.equal(opposite(2, 5002, 1), false,
    "la fenêtre s'arrête avant la bougie du signal");
  context.exits = { 2: -1 };
  assert.equal(opposite(4, 5003, 1), true);
  context.exits = {};
  assert.equal(opposite(4, 5003, 1), true,
    "une sortie déjà trouvée n'est pas re-cherchée");
  assert.equal(opposite(4, 5004, 1), false,
    "un autre signal repart d'un balayage neuf");
  assert.equal(context.OppositeExitPrice, context.EMPTY_VALUE,
    "et son prix de sortie repart vide, sans hériter du signal précédent");
  context.exits = { 2: -1 };
  assert.equal(opposite(4, 5005, 1), true);
  context.exits = {};
  assert.equal(opposite(4, 5005, -1), false,
    "le sens fait aussi partie de la clé : la mémoire du sens inverse est jetée");
  resetExitCache();
  context.exits = {};

  // Keep the previous signal past the rescan window, but replace it when a new one appears.
  assert.equal(context.DisplayedSignalIndex(-1, 20001, 20000), 20001);
  assert.equal(context.DisplayedSignalIndex(1, 20001, 20000), 1);
  assert.equal(context.DisplayedSignalIndex(-1, 100, 20000), -1);
  assert.equal(context.DisplayedSignalIndex(-1, -1, 20000), -1);
  const old = [1, 4, 1, "ancien", 90];
  const recent = [-1, 2, 1, "recent", 110];
  const sellState = runSelection(source, { 1: recent }, { 1: "n/d (ASK)" },
    -1, {}, true, 4, { maxAge: 0, initialized: false, inspectState: true });
  assert.equal(sellState.latestActiveDirection, -1,
    `sell signals remain tracked when their Ask outcome is unknown: ${JSON.stringify(sellState)}`);
  assert.equal(sellState.unknownInitialStatus, false,
    "unavailable Ask history alone does not block lifecycle initialization");
  const gap = (missing, maxAge) => runSelection(source, { 4: old, 1: recent },
    { 4: "ACTIF", 1: "STOP TOUCHÉ" }, -1, {}, true, 4,
    { missing, maxAge, initialized: false, inspectState: true });
  assert.equal(gap([3], 1).index, 1, "an older missing read does not hide a valid current signal");
  assert.equal(gap([3], 1).unknownInitialStatus, false, "expired history cannot affect initial state");
  assert.equal(gap([2], 1).unknownInitialStatus, true, "missing unexpired history leaves initial state unknown");
  assert.equal(gap([3], 0).unknownInitialStatus, true, "without expiry all missing history remains relevant");
  assert.equal(runSelection(source, { 1: recent }, { 1: "n/d (ASK)" }, -1, {}, true, 4,
    { initialized: false, inspectState: true }).unknownInitialStatus, false,
  "missing intrabar Ask does not block signal lifecycle initialization");
  assert.equal(runSelection(source, { 4: old }, { 4: "ACTIF" }, -1, {}, true, 4,
    { missing: [3] }).index, -1, "a missing newer candidate cannot revive an older signal");
  assert.match(extract(source, "OnCalculate"), /int oldestSignalIndex = rates_total - 2;/);
  const sameSwing = [1, 2, 1, "meme swing", 90];
  assert.equal(runSelection(source, { 8: old, 1: sameSwing },
    { 8: "ACTIF", 1: "ACTIF" }, -1, {}, true, 10, false).index, 1);
  assert.equal(runSelection(source, { 8: old, 1: sameSwing },
    { 8: "ACTIF", 1: "ACTIF" }, -1, {}, true, 4, false).index, 1);
  assert.deepEqual(runSelection(source, { 3: old, 1: recent },
    { 3: "ACTIF", 1: "STOP TOUCHÉ" }),
  { index: 1, time: 99, direction: -1, status: "STOP TOUCHÉ" });
  assert.deepEqual(runSelection(source, {}, { 10: "PÉRIMÉ" }, 10),
    { index: 10, time: 90, direction: 1, status: "PÉRIMÉ" });
  assert.deepEqual(runSelection(source, { 1: recent }, { 1: "ACTIF" }, 10),
    { index: 1, time: 99, direction: -1, status: "ACTIF" });
  assert.deepEqual(runSelection(source, { 1: recent }, { 1: "ACTIF" }, -1, { 1: true }),
    { index: 1, time: 99, direction: -1, status: "SORTIE CONTRAIRE" });
  assert.deepEqual(runSelection(source, {}, {}, -1),
    { index: -1, time: 0, direction: 0, status: "--" });
  assert.deepEqual(runSelection(source, { 1: recent }, { 1: "ACTIF" }, -1, {}, false),
    { index: 1, time: 99, direction: -1, status: "ACTIF" });

  // LE DÉCALAGE DE LA FIGURE EST PUBLIÉ, plus déduit. Il vaut 1 pour la forme
  // 1, dont la figure précède sa bougie de confirmation, et 0 pour le
  // marubozu, qui est sa propre confirmation. FindConfirmedSignal le résolvait
  // déjà — signalPatternIndex — mais la boucle jetait la valeur.
  const marubozuCandidate = [1, 1, 1, "Marubozu", 90];
  const offsetOf = candidate => runSelection(source, { 1: candidate }, { 1: "ACTIF" },
    -1, {}, true, 4, { inspectState: true }).patternOffset;
  assert.equal(offsetOf(marubozuCandidate), 0,
    "le marubozu est sa propre figure : décalage nul");
  assert.equal(offsetOf(recent), 1,
    "la forme 1 place sa figure une bougie avant la confirmation");

  // LA FLÈCHE SE POSE SUR LA FIGURE. UpdatePatternArrow supposait toujours
  // signal + 1 : la flèche d'un marubozu tombait donc sur la bougie d'AVANT
  // lui, qui n'appartient pas au signal, alors que le README et la recherche
  // de signal disent tous deux que la figure est le marubozu lui-même.
  const arrow = {
    moved: null, deleted: false, AdaptiveArrowOffset: () => 0,
    ObjectDelete: () => { arrow.deleted = true; return true; },
    ObjectFind: () => 0, ObjectCreate: () => true,
    ObjectMove: (chart, name, point, when, price) => {
      arrow.moved = [when, price];
      return true;
    },
    ObjectSetInteger: () => true, Print: () => {}, GetLastError: () => 0,
    OBJ_ARROW: 0, OBJPROP_ARROWCODE: 1, OBJPROP_COLOR: 2,
    OBJPROP_SELECTABLE: 3, OBJPROP_HIDDEN: 4, clrLimeGreen: 5, clrTomato: 6,
  };
  vm.createContext(arrow);
  arrow.EMPTY_VALUE = Infinity;
  // L'objet graphique et le tampon caché partagent désormais un seul calcul
  // d'ancrage : ils ne peuvent plus désigner des bougies différentes. Les
  // paramètres de sortie MQL n'existent pas en JavaScript : l'ancrage est
  // transposé en objet retourné, et l'appel dans UpdatePatternArrow suit.
  const anchorCode = translate(extract(source, "SwPatternArrowAnchor"))
    .replace("arrowIndex = -1;", "let out = { index: -1, price: EMPTY_VALUE };")
    .replace("arrowPrice = EMPTY_VALUE;", "")
    .replace("arrowIndex = extremum;", "out.index = extremum;")
    .replace("arrowPrice = direction > 0 ? low[extremum] - offset : high[extremum] + offset;",
      "out.price = direction > 0 ? low[extremum] - offset : high[extremum] + offset;")
    .replace("return false;", "return null;")
    .replace("return true;", "return out;");
  assert(anchorCode.includes("return out;") && anchorCode.includes("return null;"),
    "la transposition de l'ancrage doit couvrir les deux sorties");
  const arrowCode = translate(extract(source, "UpdatePatternArrow"))
    .replace(/if\(!SwPatternArrowAnchor\(signal, patternOffset, length, direction, rates_total,\s*high, low, extremum, price\)\)/,
      "let anchored = SwPatternArrowAnchor(signal, patternOffset, length, direction, "
      + "rates_total, high, low);\n   extremum = anchored ? anchored.index : -1;\n"
      + "   price = anchored ? anchored.price : EMPTY_VALUE;\n   if(!anchored)");
  assert(arrowCode.includes("let anchored ="), "l'appel d'ancrage doit être transposé");
  vm.runInContext(anchorCode + "\n" + arrowCode, arrow);
  const arrowTime = Array.from({ length: 6 }, (_, i) => 100 - i);
  const arrowHigh = [50, 51, 55, 53, 54, 56];
  const arrowLow = [40, 41, 45, 43, 44, 46];
  const place = (signal, offset, length, direction, ratesTotal = 6) => {
    arrow.moved = null;
    arrow.deleted = false;
    arrow.UpdatePatternArrow(signal, offset, length, direction, ratesTotal,
      arrowTime, arrowHigh, arrowLow);
    return arrow.moved;
  };
  assert.deepEqual(place(1, 0, 1, 1), [99, 41],
    "marubozu : la flèche marque la bougie du signal elle-même");
  assert.deepEqual(place(1, 1, 1, 1), [98, 45],
    "forme 1 : la flèche marque la figure, une bougie avant la confirmation");
  assert.deepEqual(place(1, 1, 2, 1), [97, 43],
    "figure fusionnée : le plus bas des deux bougies à l'achat");
  assert.deepEqual(place(1, 1, 2, -1), [98, 55],
    "figure fusionnée : le plus haut des deux bougies à la vente");
  // La borne porte sur la DERNIÈRE bougie de la figure, pas sur signal +
  // length : un marubozu sur l'avant-dernière bougie disponible reste
  // traçable, là où l'ancienne borne l'effaçait.
  assert.deepEqual(place(1, 0, 1, 1, 2), [99, 41],
    "un marubozu en limite d'historique garde sa flèche");
  assert.equal(place(1, 1, 2, 1, 3), null, "une figure hors historique efface la flèche");
  assert.equal(arrow.deleted, true);
  assert.equal(place(1, -1, 1, 1), null, "un décalage négatif efface la flèche");
  assert.equal(place(0, 0, 1, 1), null, "la bougie courante ne porte pas de flèche");
  assert.equal(place(1, 0, 1, 0), null, "sans direction, pas de flèche");
  // Le tampon caché lit le MÊME ancrage que la flèche : même bougie, même prix.
  // C'est la seule garantie que les deux ne décrivent plus des bougies
  // différentes, le tampon se posant jusqu'ici sur la bougie de confirmation.
  // L'objet vient du contexte vm : il est recopié dans le realm courant, sinon
  // deepEqual achoppe sur un prototype étranger plutôt que sur les valeurs.
  const anchorOf = (signal, offset, length, direction, ratesTotal = 6) => {
    const result = arrow.SwPatternArrowAnchor(signal, offset, length, direction,
      ratesTotal, arrowHigh, arrowLow);
    return result === null ? null : { index: result.index, price: result.price };
  };
  assert.deepEqual(anchorOf(1, 1, 2, 1), { index: 3, price: 43 },
    "l'ancrage d'une figure fusionnée est le plus bas des deux bougies");
  assert.deepEqual(place(1, 1, 2, 1), [arrowTime[3], 43],
    "la flèche se pose exactement sur cet ancrage");
  assert.deepEqual(anchorOf(1, 1, 2, -1), { index: 2, price: 55 });
  assert.equal(anchorOf(1, -1, 1, 1), null, "un décalage négatif n'en fournit aucun");
  // Le panneau des signaux ne porte QUE le signal, fige a son instant. Les
  // rubriques de contexte -- STADE DU MARCHE, TENDANCE EMA, VWAP -- n'y sont
  // plus : elles lisaient la derniere bougie close et etaient des doublons
  // EXACTS des lignes 1, 3 et 5 du panneau de marche.
  assert.deepEqual(Array.from({ length: 12 }, (_, i) => context.TableFieldForRow(i + 1)),
    [0, 1, 2, 13, 3, 4, 5, 6, 7, 8, 9, 14]);
  assert.equal(context.TableFieldForRow(0), -1, "l'en-tete ne porte aucun champ");
  assert.equal(context.TableFieldForRow(13), -1, "au-dela de la derniere ligne, aucun champ");
  context._Digits = 2;
  context.emaValues = [[3, 0], [2, 0], [1, 0]];
  context.SwEmaOrder = "n/d";
  context.SwRefreshInfo();
  // SwRefreshInfo relit l'ordre des EMA sur la BOUGIE CLOSE, comme les pentes.
  assert.equal(context.SwEmaOrder, "HAUSSIER (50>100>200)",
    "l'ordre des EMA est relu sur la dernière bougie close");
  assert.equal(context.TableLabelCellText(context.TableFieldForRow(4)), "LECTURE ELDER RAY");
  assert.equal(context.TableLabelCellText(context.TableFieldForRow(12)), "LECTURE FI (MT5)");
  // UNE SEULE RUBRIQUE pour les trois cibles. Les champs 10 et 11 sont
  // redevenus libres : un libelle sur l'un d'eux serait une rubrique fantome,
  // affichee par aucune ligne.
  assert.equal(context.TableLabelCellText(6), "TP");
  assert.deepEqual([10, 11].map(f => context.TableLabelCellText(f)), ["", ""]);
  assert.equal(context.TableLabelCellText(context.TableFieldForRow(9)), "MONTANT TP MIN");
  // Aucun libelle de contexte ni de verdict ne subsiste, a AUCUN rang.
  const signalLabels = Array.from({ length: 12 },
    (_, i) => context.TableLabelCellText(context.TableFieldForRow(i + 1)));
  for (const gone of ["STADE DU MARCHE", "TENDANCE EMA", "VWAP", "FRAGILITE",
                      "INTERPRETATION", "MONTANT TP1 MIN",
                      "TP1 (1R)", "TP2 (2R)", "TP3 (3R)"])
    assert(!signalLabels.includes(gone), `${gone} a quitte le panneau des signaux`);
  // UNE SEULE rubrique porte les cibles, et elle s'appelle TP.
  assert.equal(signalLabels.filter(label => label.startsWith("TP")).length, 1);
  assert(signalLabels.includes("TP"));
  context.LatestSignalTime = 100;
  context.TIME_DATE = 1;
  context.TIME_MINUTES = 2;
  context.TimeToString = (time, flags) => `${time}:${flags}`;
  assert.equal(context.TableCellText(1, 1), "100:3",
    "the latest signal keeps its date-and-time display");
  // LES TROIS MONTANTS SUR UNE SEULE LIGNE. Chacun est estime sur SA propre
  // distance, pas deduit du premier : les cibles etant arrondies au tick
  // independamment, le double exact n'est pas garanti.
  Object.assign(context, { LatestTakeProfitAmount: 3, LatestTakeProfitAmount2: 6.01,
    LatestTakeProfitAmount3: 9 });
  assert.equal(context.TableCellText(9, 1), "3.00 / 6.01 / 9.00");
  // LA DEVISE N'EST ECRITE QU'UNE FOIS, a la fin : trois fois elargirait la
  // colonne sans rien apprendre.
  context.accountCurrency = "EUR";
  assert.equal(context.TableCellText(9, 1), "3.00 / 6.01 / 9.00 EUR");
  assert.equal(context.RiskText(12.5), "12.50 EUR", "RISQUE MIN garde sa devise");
  assert.equal(context.RiskText(Infinity), "n/d", "et n'accole rien a n/d");
  // Un montant perdu laisse les autres lisibles ; les trois perdus ne
  // produisent qu'une mention, sans devise.
  context.LatestTakeProfitAmount2 = Infinity;
  assert.equal(context.TableCellText(9, 1), "3.00 / n/d / 9.00 EUR");
  Object.assign(context, { LatestTakeProfitAmount: Infinity,
    LatestTakeProfitAmount3: Infinity });
  assert.equal(context.TableCellText(9, 1), "n/d");
  context.accountCurrency = "";
  Object.assign(context, { LatestTakeProfitAmount: 3, LatestTakeProfitAmount2: 6.01,
    LatestTakeProfitAmount3: 9 });
  assert.equal(context.TableCellText(9, 1), "3.00 / 6.01 / 9.00",
    "sans devise connue, aucun suffixe n'est ajoute");
  // LES TROIS PRIX SUR UNE SEULE LIGNE, dans l'ordre 1R / 2R / 3R.
  assert.equal(context.TableCellText(8, 1), "110.00 / 120.00 / 130.00");

  // Le stade de marche, la tendance EMA et le VWAP ne sont plus LUS par ce
  // panneau : les changer n'y change plus rien. Les deux lectures liees au
  // SIGNAL sont bouchonnees ici, apres le chargement du source : les vraies
  // fonctions ecraseraient un bouchon pose dans le contexte initial.
  context.SwElderPowerText = () => "AUCUN";
  context.SwForceIndexText = () => "AUCUN";
  const snapshot = Array.from({ length: 13 }, (_, i) => context.TableCellText(i, 1));
  context.SwMarketStage = "CONSOLIDATION (RANGE)";
  context.SwCurrentTrend = "50: BAISSIER - 100: BAISSIER - 200: BAISSIER";
  context.SwVwapText = () => "BAISSIER (semaine (auto))";
  assert.deepEqual(Array.from({ length: 13 }, (_, i) => context.TableCellText(i, 1)),
    snapshot, "le panneau des signaux ne bouge pas quand le marche bouge");
  context.SwVwapText = () => "HAUSSIER (jour)";

  context.LatestSignalTime = 0;
  context.SwElderPowerText = () => "AUCUN";
  context.SwForceIndexText = () => "AUCUN";
  // LECTURE ELDER RAY et LECTURE FI lisent la bougie DU SIGNAL, pas la
  // derniere close : elles restent dans ce panneau, et rendent AUCUN sans
  // signal.
  assert.equal(context.SwLatestDivergence, "AUCUN");
  assert.equal(context.TableCellText(4, 1), "AUCUN");
  assert.equal(context.TableCellText(11, 1), "AUCUN");
  assert.equal(context.TableCellText(12, 1), "AUCUN");
  context.SwForceIndexText = () => "2: HAUSSIER | 13: BAISSIER";
  assert.equal(context.TableCellText(12, 1), "2: HAUSSIER | 13: BAISSIER");
  assert.equal(context.TableUppercaseText("Étoile filante"), "ÉTOILE FILANTE");
  // TakeProfitText prend desormais la cible en parametre : une seule fonction
  // pour les trois rubriques, donc un seul jeu de garde-fous.
  assert.deepEqual([110, 120, 130].map(t => context.TakeProfitText(t)),
    ["110.00", "120.00", "130.00"]);
  assert.equal(context.TakeProfitText(Infinity), "n/d",
    "an unavailable target is displayed as n/d");
  // Une cible du mauvais cote de l'entree n'est pas affichee non plus.
  assert.equal(context.TakeProfitText(95), "n/d",
    "une cible sous l'entree d'un achat est refusee");
  assert.equal(context.TargetsText(), "110.00 / 120.00 / 130.00");
  // Une seule cible perdue laisse les autres lisibles...
  context.LatestTakeProfit2 = Infinity;
  assert.equal(context.TargetsText(), "110.00 / n/d / 130.00");
  context.LatestTakeProfit2 = 120;
  // ...mais les trois perdues ne produisent qu'une mention, pas trois : la
  // colonne est dimensionnee sur la valeur la plus large du panneau.
  Object.assign(context, { LatestTakeProfit1: Infinity, LatestTakeProfit2: Infinity,
    LatestTakeProfit3: Infinity });
  assert.equal(context.TargetsText(), "n/d");
  Object.assign(context, { LatestTakeProfit1: 110, LatestTakeProfit2: 120,
    LatestTakeProfit3: 130 });
  assert.match(source, /const int FieldCount\s*=\s*12;/);
  // Ni fonction, ni entree, ni globale : tout a disparu des deux fichiers.
  assert.doesNotMatch(source, /Fragility|FRAGILITE|Interpretation|INTERPRETATION/);
  // Le panneau des signaux ne lit plus AUCUNE valeur de marche en direct.
  const cellText = extract(source, "TableCellText");
  assert.doesNotMatch(cellText, /SwCurrentTrend|SwVwapText|SwMarketStage/,
    "les lectures en direct appartiennent au seul panneau de marche");
  assert.doesNotMatch(source, /SwForceDivergence|SwForceIndexPlanLabel|TableSignalStatus(?:Text|Detail)|DIVERGENCE FI|ETAT THEORIQUE/);
  const calculate = extract(source, "OnCalculate");
  assert.doesNotMatch(calculate, /UpdateAutoLiquidity|UpdateSweepLines|UpdateSignalLiquidity|UpdateEqualLiquidityLinesCached|UpdateSwingSweepMarkers/);
  const init = extract(source, "OnInit");
  assert.match(init, /SwDeleteLegacyOverlays\(AutoLiquidityPrefix/);
  assert.match(init, /SilentWolfLiquidity(?:Forex|Indices)_/);
  assert.match(init, /SilentWolfSwingSweep(?:Forex|Indices)_/);
  assert.match(init, /PatternFusionPinBarSweep(?:Forex|Indices)_/);
  assert.doesNotMatch(extract(source, "OnChartEvent"), /manualZone|ZoneHistory/);
  assert.match(source, /const int TableFontSizePoints = 7;/);
  // Le compactage doit retirer la hauteur REELLE du panneau de marche, pas une
  // marge en dur : avec 24 px il croyait disposer d'une place inexistante et
  // laissait les dernieres rubriques sous le bas du graphique.
  const rowCount = extract(source, "TableSectionRowCount");
  assert.match(rowCount, /- SwSignalTableMinY\(\) - TableHeaderRowHeight/);
  assert.doesNotMatch(rowCount.replace(/\/\/[^\n]*/g, ""), /- 24 -/);
  assert.match(source, /const int TableTextPaddingX = 6;/);
  assert.match(source, /const int TableTitleBarHeight = 28;/);
  assert.match(source, /string TableFontName = "Arial Black";/);
  assert.match(source, /ObjectSetString\(0, textName, OBJPROP_TEXT, TableUppercaseText\(text\)\)/);
  assert.match(source, /TextSetFont\(TableFontName, -TableFontSizePoints \* 10, FW_BOLD\)/);
  assert(source.includes("PLAN INDICATIF"));
  assert(source.includes("clôture de la bougie de confirmation"));
  assert.doesNotMatch(source, /milieu de la bougie si corps >= 80%/);
  assert.match(calculate, /SwRead\(SwRsi7\[0\], confirmationIndex, rsi7\)/);
  assert.match(calculate, /SwRead\(SwRsi14\[0\], confirmationIndex, rsi14\)/);
  assert.equal(context.TableCellText(1, 1), "--");
  assert.equal(context.TableCellText(6, 1), "--");
  assert.equal(context.TableCellText(8, 1), "--");
  Object.assign(context, {
    LatestSignalTime: 123, LatestStopPrice: 117400.00, LatestSignalDirection: -1,
    LatestEntry1Price: 117300.00, LatestTakeProfit1: 115500.00,
    LatestTakeProfit2: 113700.00, LatestTakeProfit3: 111900.00,
    LatestLiquidityStop: "Intact SELLER 117695.31", LatestLiquidityTarget: "Jour L 116898.25",
  });
  assert.equal(context.TableCellText(6, 1), "117400");
  assert.equal(context.TableCellText(8, 1), "115500.00 / 113700.00 / 111900.00",
    "a la vente aussi, les trois cibles tiennent sur une ligne");
  context.LatestSignalDirection = 1;
  context.LatestLiquidityStop = "Intact BUYER 100.00";
  assert.equal(context.TableCellText(6, 1), "117400");
  // Le VWAP de séance est un filtre interne : aucun buffer tracé, mais la
  // clôture de confirmation doit se trouver du côté du signal.
  assert.match(source, /double vwap = SwSessionVwapAt\(confirmationIndex\);/);
  assert.match(source, /if\(direction \* \(vwapClose - vwap\) <= 0\.0\)/);
  assert.doesNotMatch(source, /SetIndexBuffer\([0-9], SwVwap/,
    "the session VWAP stays an internal filter, it is not plotted");
  // Le tampon est écrit à l'indice de la FLÈCHE, pas à celui du signal : les
  // deux divergeaient dès que la figure n'était pas la bougie de confirmation.
  assert.doesNotMatch(source, /BullishBuffer\[latestSignalIndex\] =/,
    "le tampon ne doit plus être écrit sur la bougie de confirmation");
  assert.equal((source.match(/BullishBuffer\[arrowIndex\] = arrowPrice;/g) || []).length, 1);
  assert.equal((source.match(/BearishBuffer\[arrowIndex\] = arrowPrice;/g) || []).length, 1);
  assert.equal((source.match(/SwPatternArrowAnchor\(/g) || []).length, 3,
    "un seul calcul d'ancrage : sa définition, la flèche et le tampon");
  assert(source.includes("#property indicator_buffers 5"));
  assert(source.includes("#property indicator_plots   5"));
  assert.equal((source.match(/SetIndexBuffer\([0-9],/g) || []).length, 5);
  assert.match(source, /SetIndexBuffer\(2, SignalReadyBuffer, INDICATOR_DATA\)/);
  assert.doesNotMatch(source, /Signal(?:Entry|Stop|Tp1|Tp2|Force|ZoneVersion|ZoneWriter)Buffer/);
  assert.doesNotMatch(source, /SwSignalStrengthScore|SwLatestSignalStrength/);
  assert(!/SwStats|SwSweep|SwAction|TAUX DE REUSSITE|ACTIONS/.test(source));
  console.log(path + ": signal and strength cases passed");
}
