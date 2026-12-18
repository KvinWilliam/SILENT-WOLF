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
  const start = source.search(new RegExp("\\b(?:string|bool|int|double|void) " + name + "\\("));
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
    .replace(/\b(?:string|bool|int|double|void)\s+(\w+)\(([^)]*)\)/,
      (_, name, args) => "function " + name + "(" +
        args.replace(/\bconst\s+/g, "")
          .replace(/\b(?:int|double|string|datetime)\s*&?\s*/g, "")
          .replace(/\[\]/g, "") + ")")
    .replace(/\b(?:bool|string|int|double|datetime)\s+/g, "let ")
    .replace(/StringToUpper\((\w+)\);/g, "$1 = $1.toUpperCase();")
    .replace(/\((?:int|double)\)/g, "")
    .replace(/FindConfirmedSignal\(bar,[\s\S]*?patternName, stop\)/,
      "((exitDirection = exits[bar] || 0), exitDirection !== 0)");
}

function runSelection(source, candidates, statuses, previousShift = -1, exits = {}, hasZones = true,
  oldestSignalIndex = 4, pivot = true, options = {}) {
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
    .replace(/ContextTargetsAtSignal\(entry1, stopPrice, direction,\s*candidateTp1, candidateTp2\)/,
      "(candidateTp1 = target1, candidateTp2 = target2, true)")
    .replace(/ContextTargetsAtSignal\(LatestEntry1Price,[\s\S]*?LatestTakeProfit2\);/,
      "(LatestTakeProfit1 = target1, LatestTakeProfit2 = target2, true);")
    .replace(/\(double\)/g, "")
    .replace(/\b(?:ENUM_INDICATOR_READ|datetime|bool|string|int|double|ulong)\s+/g, "let ");
  const context = {
    candidates, statuses, exits, missing: options.missing || [], EMPTY_VALUE: Infinity, target1: 110, target2: 130,
    InpInternalBufferOnly: true, InpInternalVisualAlerts: false,
    SwPublishReplayBar: () => {},
    replayPreviousTime: 0, replayPreviousDirection: 0, replayPreviousKnown: true,
    ChartZones: hasZones ? [{}] : [], ArraySize: values => values.length, MathAbs: Math.abs,
    ApplyZoneHistoryUntil: () => true,
    time: Array.from({ length: 20 }, (_, i) => 100 - i),
    open: [], high: [], low: [], close: Array(20).fill(100),
    rates_total: 20, oldestSignalIndex, previousShift, previousPatternLength: 1,
    previousTime: previousShift < 0 ? 0 : 100 - previousShift,
    previousDirection: 1, previousName: "ancien",
    previousEntry: 100, previousRisk: 1, previousStop: 90,
    ActiveSignalTime: 0, ActiveSignalDirection: 0,
    PositionStateInitialized: options.initialized ?? true, IndicatorDataPending: false,
    REJECT_NONE: 0, INDICATOR_READ_PENDING: 1,
    HistoricalSignalGapIndex: 0, SignalReadFailureSerial: 0, StringFind: (text, part) => text.indexOf(part),
    IsConfirmedSwingPivot: () => pivot, EstimateLoss: () => 1,
    EffectiveMaxSignalAgeBars: () => options.maxAge ?? 1,
    ReportDataIssue: () => {},
    SignalStatus: index => statuses[index],
    SignalIsActive: status => status === "ACTIF" || status === "ACTIF (TP n/d)"
      || status === "TP1 ATTEINT",
    SignalCanBeTracked: status => status === "ACTIF" || status === "ACTIF (TP n/d)"
      || status === "TP1 ATTEINT" || status === "n/d (ASK)",
    HasOppositeExit: index => !!exits[index],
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
    let searchOldestIndex = ChartZones.length ? oldestSignalIndex : 0;
    let LatestEntry1Price = 0, LatestEntry1Risk = EMPTY_VALUE, LatestStopPrice = EMPTY_VALUE;
    let LatestTakeProfit1 = target1, LatestTakeProfit2 = target2;
    let previousTakeProfit1 = target1, previousTakeProfit2 = target2;
    let LatestSignalName = "", LatestPatternLength = 0;
    let LatestSignalStatus = "--";
    let CandidateRejection = 0, CandidatePatternFound = false, fullRecalculation = false;
    let scanOldestIndex = searchOldestIndex;
    ${selection}
    result = { index: latestSignalIndex, time: LatestSignalTime,
               direction: LatestSignalDirection, status: LatestSignalStatus,
               latestActiveDirection, unknownInitialStatus };
  `, context);
  const result = JSON.parse(JSON.stringify(context.result));
  if (!options.inspectState) delete result.unknownInitialStatus;
  if (!options.inspectState) delete result.latestActiveDirection;
  return result;
}

let baseline;
for (const path of paths) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  const bodies = ["SwSupportsSignals", "SwEmaDirection", "SwTrendAt", "ContextTargetPrice", "SignalEntryPrice", "SignalStatus", "SignalIsActive",
    "HasOppositeExit", "DisplayedSignalIndex", "TableFieldForRow", "TakeProfitText", "EstimateProfit",
    "FinalTakeProfitText", "TableUppercaseText", "SwDivergenceClassify",
    "TableLabelCellText", "TableCellText", "SwForceIndexText", "SignalCanBeTracked",
    "SwRefreshInfo"].map(name => extract(source, name));
  if (baseline) assert.deepEqual(bodies, baseline);
  else baseline = bodies;

  const context = {
    EMPTY_VALUE: Infinity,
    InpRsiOversold: 20,
    InpRsiOverbought: 80,
    _Point: 0.00001,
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
    ReportContextIssue: () => { context.dataIssue = true; },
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
    LatestEntry1Price: 100,
    LatestStopPrice: 90,
    LatestEntry1Risk: 1,
    LatestTakeProfit1: 110,
    LatestTakeProfit2: 120,
    _Digits: 2,
    LatestMarketStructure: "n/d",
    LatestMarketStructureEvent: "Aucun événement",
    LatestMarketStructureRange: "n/d",
    SwCurrentTrend: "n/d",
    SwLatestRsi: "n/d",
    SwLatestDivergence: "n/d",
    SwLatestDiv7: "n/d",
    SwLatestDiv14: "n/d",
    DoubleToString: (value, digits) => value.toFixed(digits),
    TableLabelCellText: () => "LABEL",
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
    target1: 110,
    target2: 130,
    exits: {},
  };
  vm.createContext(context);
  vm.runInContext(bodies.map(translate).join("\n"), context);

  const entryPrice = context.SignalEntryPrice;
  assert.equal(entryPrice(0, [102], [110], [100], [110]), 105,
    "an exactly 80% bullish body uses the full candle midpoint");
  assert.equal(entryPrice(0, [108], [110], [100], [100]), 105,
    "an exactly 80% bearish body uses the full candle midpoint");
  assert.equal(entryPrice(0, [102.01], [110], [100], [110]), 110,
    "a body below 80% retains the confirmation close");
  assert.equal(entryPrice(0, [100], [100], [100], [100]), 100,
    "a zero-range candle retains its close");
  assert.match(source, /double entry1 = SignalEntryPrice\(i, open, high, low, close\);/);

  for (const period of [1, 2, 3, 4, 5, 6, 10, 12, 15, 20, 30,
    101, 102, 103, 104, 106, 108, 112, 201, 202, 203]) {
    context._Period = period;
    assert.equal(context.SwSupportsSignals(), true);
  }
  for (const period of [0, 7, 11, 13, 1440, 10080, 43200]) {
    context._Period = period;
    assert.equal(context.SwSupportsSignals(), false);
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
  assert.equal(context.SwDivergenceClassify(100, 110, 90, 95, 50, 55, 40, 35), "HAUSSIER");
  assert.equal(context.SwDivergenceClassify(110, 100, 95, 90, 45, 50, 35, 40), "BAISSIER");
  assert.equal(context.SwDivergenceClassify(110, 100, 90, 95, 45, 50, 40, 35), "INDECIS");
  assert.equal(context.SwDivergenceClassify(100, 110, 95, 90, 50, 55, 35, 40), "AUCUN");
  context.emaValues = [[3, 2], [3, 2], [3, 2]];
  context._Period = 1;
  const target = context.ContextTargetPrice;
  assert.equal(target(100, 98, 1), 104);
  assert.equal(target(100, 102, -1), 96);
  assert.equal(target(100, 98, -1), Infinity, "a buy target requires a stop below entry");
  assert.equal(target(100, 102, 1), Infinity, "a sell target requires a stop above entry");
  assert.equal(target(100, 100, 1), Infinity, "zero risk cannot produce a target");
  context.tickSize = 0.1;
  context._Digits = 2;
  assert.equal(target(100.01, 99.96, 1), 100.2);
  assert.equal(target(99.99, 100.04, -1), 99.8);
  context.tickSize = 0;
  context.dataIssue = false;
  assert.equal(target(100, 98, 1), Infinity);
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

  const status = (high, low, index = 1) =>
    context.SignalStatus(index, 1, 100, 90, context.target1, context.target2, high, low);
  assert.equal(status([105], [95]), "ACTIF");
  assert.equal(status([110], [95]), "TP1 ATTEINT");
  assert.equal(status([130], [95]), "TP2 ATTEINT");
  assert.equal(status([105], [90]), "STOP TOUCHÉ");
  assert.equal(status([130], [90]), "ORDRE INTRABAR INCONNU");
  assert.equal(context.SignalIsActive("TP1 ATTEINT"), true);
  assert.equal(context.SignalIsActive("ORDRE INTRABAR INCONNU"), false);
  assert.equal(context.SignalIsActive("n/d (ASK)"), false);
  assert.equal(context.SignalCanBeTracked("n/d (ASK)"), true,
    "unknown Ask outcome preserves signal lifecycle tracking");
  context.target1 = context.target2 = null;
  assert.equal(status([105], [95]), "ACTIF (TP n/d)");
  assert.equal(context.SignalIsActive(status([105], [95])), true);
  context.target1 = 110;
  assert.equal(status([105], [95]), "ACTIF");
  assert.equal(status([110], [95]), "TP1 ATTEINT (FINAL)");
  context.target1 = 110;
  context.target2 = 130;
  context.maxAge = 1;
  assert.equal(status([105, 105], [95, 95], 2), "ACTIF");
  assert.equal(status([105, 105, 105], [95, 95, 95], 3), "PÉRIMÉ");
  context.target1 = 90;
  context.target2 = 70;
  assert.equal(context.SignalStatus(1, -1, 100, 110, 90, 70, [105], [90]), "n/d (ASK)");
  assert.equal(context.SignalStatus(1, -1, 100, 110, 90, 70, [110], [70]), "n/d (ASK)");
  assert.equal(context.SignalStatus(1, -1, 100, 110, 90, 70, [105], [95]), "n/d (ASK)");

  context.exits = { 2: 1 };
  assert.equal(context.HasOppositeExit(4, 1), false);
  context.exits = { 2: -1 };
  assert.equal(context.HasOppositeExit(4, 1), true);
  assert.equal(context.HasOppositeExit(2, 1), false);

  // Keep the previous signal past the rescan window, but replace it when a new one appears.
  assert.equal(context.DisplayedSignalIndex(-1, 20001, 20000), 20001);
  assert.equal(context.DisplayedSignalIndex(1, 20001, 20000), 1);
  assert.equal(context.DisplayedSignalIndex(-1, 100, 20000), -1);
  assert.equal(context.DisplayedSignalIndex(-1, -1, 20000), -1);
  const old = [1, 4, 1, "ancien", 90];
  const recent = [-1, 2, 1, "recent", 110];
  const sellState = runSelection(source, { 1: recent }, { 1: "n/d (ASK)" },
    -1, {}, true, 4, true, { maxAge: 0, initialized: false, inspectState: true });
  assert.equal(sellState.latestActiveDirection, -1,
    `sell signals remain tracked when their Ask outcome is unknown: ${JSON.stringify(sellState)}`);
  assert.equal(sellState.unknownInitialStatus, false,
    "unavailable Ask history alone does not block lifecycle initialization");
  const gap = (missing, maxAge) => runSelection(source, { 4: old, 1: recent },
    { 4: "ACTIF", 1: "STOP TOUCHÉ" }, -1, {}, true, 4, true,
    { missing, maxAge, initialized: false, inspectState: true });
  assert.equal(gap([3], 1).index, 1, "an older missing read does not hide a valid current signal");
  assert.equal(gap([3], 1).unknownInitialStatus, false, "expired history cannot affect initial state");
  assert.equal(gap([2], 1).unknownInitialStatus, true, "missing unexpired history leaves initial state unknown");
  assert.equal(gap([3], 0).unknownInitialStatus, true, "without expiry all missing history remains relevant");
  assert.equal(runSelection(source, { 1: recent }, { 1: "n/d (ASK)" }, -1, {}, true, 4, true,
    { initialized: false, inspectState: true }).unknownInitialStatus, false,
  "missing intrabar Ask does not block signal lifecycle initialization");
  assert.equal(runSelection(source, { 4: old }, { 4: "ACTIF" }, -1, {}, true, 4, true,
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
    { index: -1, time: 0, direction: 0, status: "--" });
  assert.deepEqual(Array.from({ length: 13 }, (_, i) => context.TableFieldForRow(i + 1)),
    [0, 1, 2, 10, 13, 3, 4, 5, 6, 7, 8, 9, 14]);
  context._Digits = 2;
  context.SwRefreshInfo();
  assert.equal(context.TableLabelCellText(context.TableFieldForRow(5)), "LECTURE ELDER RAY");
  assert.equal(context.TableLabelCellText(context.TableFieldForRow(13)), "LECTURE FI (MT5)");
  assert.equal(context.TableLabelCellText(6), "TP");
  assert.equal(context.TableLabelCellText(context.TableFieldForRow(10)), "MONTANT TP MIN");
  context.LatestSignalTime = 100;
  context.TIME_DATE = 1;
  context.TIME_MINUTES = 2;
  context.TimeToString = (time, flags) => `${time}:${flags}`;
  assert.equal(context.TableCellText(1, 1), "100:3",
    "the latest signal keeps its date-and-time display");
  context.LatestTakeProfitAmount = 3;
  context.RiskText = value => value === Infinity ? "n/d" : value.toFixed(2);
  assert.equal(context.TableCellText(10, 1), "3.00", "the panel displays the estimated TP amount");
  context.LatestSignalTime = 0;
  context.SwElderPowerText = () => "AUCUN";
  context.SwForceIndexText = () => "AUCUN";
  assert.equal(context.SwLatestDivergence, "AUCUN");
  assert.equal(context.TableCellText(5, 1), "AUCUN");
  assert.equal(context.TableCellText(12, 1), "AUCUN");
  assert.equal(context.TableCellText(13, 1), "AUCUN");
  context.SwForceIndexText = () => "2: HAUSSIER | 13: BAISSIER";
  assert.equal(context.TableCellText(13, 1), "2: HAUSSIER | 13: BAISSIER");
  assert.equal(context.TableUppercaseText("Étoile filante"), "ÉTOILE FILANTE");
  assert.equal(context.FinalTakeProfitText(), "120.00");
  context.LatestTakeProfit2 = Infinity;
  assert.equal(context.FinalTakeProfitText(), "110.00",
    "the first target is displayed only when no final target is available");
  context.LatestTakeProfit2 = 120;
  assert.match(source, /const int FieldCount\s*=\s*13;/);
  assert.doesNotMatch(source, /SwForceDivergence|SwForceIndexPlanLabel|TableSignalStatus(?:Text|Detail)|DIVERGENCE FI|ETAT THEORIQUE/);
  const calculate = extract(source, "OnCalculate");
  assert.doesNotMatch(calculate, /UpdateAutoLiquidity|UpdateSweepLines|UpdateSignalLiquidity|UpdateEqualLiquidityLinesCached|UpdateSwingSweepMarkers/);
  const init = extract(source, "OnInit");
  assert.match(init, /SwDeleteLegacyOverlays\(AutoLiquidityPrefix/);
  assert.match(init, /SilentWolfLiquidity(?:Forex|Indices)_/);
  assert.match(init, /SilentWolfSwingSweep(?:Forex|Indices)_/);
  assert.match(init, /PatternFusionPinBarSweep(?:Forex|Indices)_/);
  assert.match(extract(source, "OnChartEvent"), /if\(!manualZone &&/);
  assert.match(source, /const int TableFontSizePoints = 8;/);
  assert.match(source, /const int TableTextPaddingX = 6;/);
  assert.match(source, /const int TableTitleBarHeight = 28;/);
  assert.match(source, /string TableFontName = "Arial Black";/);
  assert.match(source, /ObjectSetString\(0, textName, OBJPROP_TEXT, TableUppercaseText\(text\)\)/);
  assert.match(source, /TextSetFont\(TableFontName, -TableFontSizePoints \* 10, FW_BOLD\)/);
  assert(source.includes("Type 1 Limit au retour en DZ/SZ; Type 2 sur bougie directionnelle"));
  assert(source.includes("Type 3 après confirmation à la sortie de zone."));
  assert(source.includes("Cible RuleBook: zone opposée fraîche LTF (Wick-to-Wick)"));
  assert(source.includes("Risque RuleBook: taille = budget de risque par trade"));
  assert(source.includes("Gestion RuleBook: à 1:1, SL au prix d'entrée; trailing technique par zones."));
  assert(source.includes("milieu de la bougie si corps >= 80% de son amplitude, sinon clôture"));
  assert.equal(context.TableCellText(4, 1), "50: HAUSSIER - 100: HAUSSIER - 200: HAUSSIER");
  assert.equal(context.TableCellText(1, 1), "--");
  assert.equal(context.TableCellText(8, 1), "--");
  assert.equal(context.TableCellText(10, 1), "--");
  Object.assign(context, {
    LatestSignalTime: 123, LatestStopPrice: 117400.00, LatestSignalDirection: -1,
    LatestEntry1Price: 117300.00, LatestTakeProfit1: 115500.00, LatestTakeProfit2: 115399.17,
    LatestLiquidityStop: "Intact SELLER 117695.31", LatestLiquidityTarget: "Jour L 116898.25",
  });
  assert.equal(context.TableCellText(7, 1), "117400");
  assert.equal(context.TableCellText(9, 1), "115399.17");
  context.LatestSignalDirection = 1;
  context.LatestLiquidityStop = "Intact BUYER 100.00";
  assert.equal(context.TableCellText(7, 1), "117400");
  assert(!/VWAP|Vwap|vwap/.test(source));
  assert.equal((source.match(/BullishBuffer\[latestSignalIndex\] =/g) || []).length, 1);
  assert.equal((source.match(/BearishBuffer\[latestSignalIndex\] =/g) || []).length, 1);
  assert(source.includes("#property indicator_buffers 5"));
  assert(source.includes("#property indicator_plots   5"));
  assert.equal((source.match(/SetIndexBuffer\([0-9],/g) || []).length, 5);
  assert.match(source, /SetIndexBuffer\(2, SignalReadyBuffer, INDICATOR_DATA\)/);
  assert.doesNotMatch(source, /Signal(?:Entry|Stop|Tp1|Tp2|Force|ZoneVersion|ZoneWriter)Buffer/);
  assert.doesNotMatch(source, /SwSignalStrengthScore|SwLatestSignalStrength/);
  assert(!/SwStats|SwSweep|SwAction|TAUX DE REUSSITE|ACTIONS/.test(source));
  console.log(path + ": signal and strength cases passed");
}
