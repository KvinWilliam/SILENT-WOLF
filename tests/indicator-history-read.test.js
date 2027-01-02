const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:void|bool|string|double|int|ENUM_INDICATOR_READ) ${name}\\(`));
  assert(start >= 0, name);
  const open = source.indexOf("{", start);
  let end = open + 1, depth = 1;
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
  const source = fs.readFileSync(path, "utf8");
  const failure = extract(source, "ReportSignalReadFailure")
    .replace("void ReportSignalReadFailure(const string context, const int confirmationIndex)",
      "function ReportSignalReadFailure(context, confirmationIndex)");
  // Le vrai aiguilleur, pas un bouchon : c'est lui qui decide du canal.
  const routing = extract(source, "SwConvergenceDataFailure")
    .replace(/void SwConvergenceDataFailure\([\s\S]*?\)\s*\{/,
      "function SwConvergenceDataFailure(context, index, contextOnly, initialization = false) {");
  const read = extract(source, "ReadIndicatorBuffer")
    .replace(/ENUM_INDICATOR_READ ReadIndicatorBuffer\([\s\S]*?\)\s*\{/,
      "function ReadIndicatorBuffer(handle, barIndex, ratesTotal, value, context, requirePositive, confirmationIndex = 0, contextOnly = false) {")
    .replace("double buffer[1];", "let buffer = [0];")
    .replace(/value = EMPTY_VALUE;/g, "value.v = EMPTY_VALUE;")
    .replace("value = buffer[0];", "value.v = buffer[0];")
    .replace(/\bint\s+/g, "let ");
  const c = {
    INVALID_HANDLE: -1, EMPTY_VALUE: Infinity, INDICATOR_READ_PENDING: 1,
    INDICATOR_READ_UNAVAILABLE: 2, INDICATOR_READ_OK: 0,
    HistoricalSignalGapIndex: 0, SignalReadFailureSerial: 0, pending: false, calculated: 10, result: 2,
    BarsCalculated: () => c.calculated,
    CopyBuffer: (_, __, bar, ___, out) => {
      if (c.result === null) return -1;
      out[0] = c.result;
      return 1;
    },
    MathIsValidNumber: Number.isFinite,
    ReportDataIssue: () => { c.pending = true; },
    ReportContextIssue: () => { c.contextPending = true; },
    contextPending: false,
  };
  vm.createContext(c);
  vm.runInContext(failure + "\n" + routing + "\n" + read, c);
  const value = {};
  assert.equal(c.ReadIndicatorBuffer(1, 2, 1000, value, "ATR", true, 1), 0,
    "available recent buffer values do not require the entire old series");
  assert.equal(value.v, 2);
  c.result = null;
  assert.equal(c.ReadIndicatorBuffer(1, 100, 1000, value, "ATR", true, 99), 1);
  assert.equal(c.pending, false);
  assert.equal(c.HistoricalSignalGapIndex, 99);
  assert.equal(c.ReadIndicatorBuffer(1, 2, 1000, value, "ATR", true, 1), 1);
  assert.equal(c.pending, true, "missing current confirmation data blocks readiness");
  c.pending = false;
  c.result = Infinity;
  assert.equal(c.ReadIndicatorBuffer(1, 20, 1000, value, "ATR", true, 19), 2);
  assert.equal(c.HistoricalSignalGapIndex, 19);
  const serial = c.SignalReadFailureSerial;
  c.ReportSignalReadFailure("older gap", 99);
  assert.equal(c.HistoricalSignalGapIndex, 19, "the nearest historical gap remains unchanged");
  assert.equal(c.SignalReadFailureSerial, serial + 1,
    "a separate failure on an older candle still marks that candle unready");
  assert.equal(c.ReadIndicatorBuffer(-1, 20, 1000, value, "ATR", true, 19), 1);
  assert.equal(c.pending, true, "a globally invalid handle still blocks signals");

  // CANAL CONTEXTE. Un appelant hors OnCalculate - l'alerte EMA, sur le
  // minuteur - ne doit ni armer une relance du calcul des signaux ni poser un
  // trou d'historique : il retente de lui-meme. Sans ce canal, appliquer le
  // filtre de taille dans l'alerte aurait marque les signaux en attente
  // depuis le minuteur.
  c.pending = false;
  c.contextPending = false;
  c.HistoricalSignalGapIndex = 0;
  c.SignalReadFailureSerial = 0;
  c.result = 2;
  assert.equal(c.ReadIndicatorBuffer(-1, 20, 1000, value, "ATR", true, 19, true), 1,
    "handle invalide : toujours PENDING");
  assert.equal(c.pending, false, "le canal signal reste intact");
  assert.equal(c.contextPending, true, "l'echec part sur le canal contexte");
  c.contextPending = false;
  c.result = null;
  assert.equal(c.ReadIndicatorBuffer(1, 20, 1000, value, "ATR", true, 19, true), 1,
    "lecture courte : toujours PENDING");
  assert.equal(c.HistoricalSignalGapIndex, 0, "aucun trou d'historique n'est pose");
  assert.equal(c.SignalReadFailureSerial, 0, "aucun echec de signal n'est compte");
  assert.equal(c.pending, false);
  assert.equal(c.contextPending, true);
  c.contextPending = false;
  c.result = Infinity;
  assert.equal(c.ReadIndicatorBuffer(1, 1, 1000, value, "ATR", true, 1, true), 2,
    "valeur vide : UNAVAILABLE");
  assert.equal(c.contextPending, true,
    "meme sur la bougie courante, le contexte est averti et l'appelant retente");
  assert.equal(c.pending, false, "et le canal signal n'est toujours pas touche");
  c.result = 2;

  // Et le filtre de taille doit TRANSMETTRE ce canal, pas seulement
  // l'accepter : c'est par lui que l'alerte EMA lit l'ATR.
  const minRange = extract(source, "PassesMinRangeFilter")
    .replace(/bool PassesMinRangeFilter\([\s\S]*?\)\s*\{/,
      "function PassesMinRangeFilter(patternIndex, patternLength, ratesTotal,"
      + " confirmationIndex, high, low, rejection, contextOnly = false) {")
    .replace(/rejection = (\w+);/g, "rejection.v = $1;")
    .replace("double atrValue;", "let atrValue = {};")
    .replace(/PatternExtremes\([^;]*;/,
      "patternHigh = Math.max(...high.slice(patternIndex, patternIndex + patternLength));"
      + " patternLow = Math.min(...low.slice(patternIndex, patternIndex + patternLength));")
    .replace("InpMinRangeAtr * atrValue", "InpMinRangeAtr * atrValue.v")
    .replace(/\b(?:int|double|bool)\s+/g, "let ");
  Object.assign(c, {
    AtrHandle: 1, InpMinRangeAtr: 2.0, REJECT_NONE: 0, REJECT_DATA: 5,
    REJECT_RANGE: 6, seenContextOnly: "jamais appele", INDICATOR_READ_OK: 0,
  });
  const realRead = c.ReadIndicatorBuffer;
  c.ReadIndicatorBuffer = (...args) => {
    c.seenContextOnly = args[7];
    return realRead(...args);
  };
  vm.runInContext(minRange, c);
  const rejection = {};
  const rangeHigh = [0, 0, 11], rangeLow = [0, 0, 10];
  // ATR 2, seuil 2 x 2 = 4, amplitude 1 : insuffisante.
  assert.equal(c.PassesMinRangeFilter(2, 1, 1000, 1, rangeHigh, rangeLow, rejection, true),
    false, "une amplitude sous le seuil est refusee");
  assert.equal(rejection.v, c.REJECT_RANGE, "et la raison est l'amplitude, pas la donnee");
  assert.equal(c.seenContextOnly, true, "le canal contexte atteint la lecture de l'ATR");
  c.PassesMinRangeFilter(2, 1, 1000, 1, rangeHigh, rangeLow, rejection);
  assert.ok(!c.seenContextOnly, "sans argument, la lecture reste sur le canal signal");
  c.InpMinRangeAtr = 0.25;
  assert.equal(c.PassesMinRangeFilter(2, 1, 1000, 1, rangeHigh, rangeLow, rejection, true),
    true, "une amplitude au-dessus du seuil passe");
  assert.equal(rejection.v, c.REJECT_NONE);
  c.result = null;
  c.contextPending = false;
  assert.equal(c.PassesMinRangeFilter(2, 1, 1000, 1, rangeHigh, rangeLow, rejection, true),
    false, "un ATR illisible refuse, mais pour une autre raison");
  assert.equal(rejection.v, c.REJECT_DATA);
  assert.equal(c.contextPending, true);
  assert.equal(c.pending, false, "et toujours sans armer une relance du signal");
  c.ReadIndicatorBuffer = realRead;
  c.result = 2;
  const targets = extract(source, "ContextTargetsAtSignal");
  // Trois cibles a 1R, 2R et 3R, calculees par le MEME appel parametre : une
  // formule par cible aurait pu diverger.
  for (const [name, multiple] of [["tp1", "1.0"], ["tp2", "2.0"], ["tp3", "3.0"]])
    assert.match(targets, new RegExp(
      `${name} = ContextTargetPrice\\(entry, stop, direction, spreadPoints, ${multiple.replace(".", "\\.")}\\);`));
  // TOUT OU RIEN, ET DANS L'ORDRE. Les trois cibles echouent aujourd'hui
  // ensemble, les memes entree, stop et pas de cotation les gouvernant : le
  // controle de chacune est donc une GARDE, que le comportement seul ne peut
  // pas distinguer. Elle est epinglee ici pour qu'une suppression se voie.
  for (const name of ["tp1", "tp2", "tp3"])
    assert.match(targets, new RegExp(`${name} == EMPTY_VALUE`),
      `${name} absente doit faire echouer l'ensemble`);
  for (const name of ["tp1", "tp2", "tp3"])
    assert.match(targets, new RegExp(`!MathIsValidNumber\\(${name}\\)`));
  // Sans le controle d'ordre, un pas de cotation plus large que R arrondirait
  // deux cibles sur le meme tick.
  assert.match(targets, /direction \* \(tp2 - tp1\) <= 0\.0/);
  assert.match(targets, /direction \* \(tp3 - tp2\) <= 0\.0/);
  assert.match(targets, /tp1 = EMPTY_VALUE;\n\s*tp2 = EMPTY_VALUE;\n\s*tp3 = EMPTY_VALUE;\n\s*return false;/);
  assert.doesNotMatch(targets, /iBarShift|CopyRates|PERIOD_D1|PERIOD_W1|PERIOD_MN1/,
    "fixed R-multiple targets do not depend on higher-timeframe history");
  const contextFailure = extract(source, "ReportContextIssue")
    .replace("void ReportContextIssue(const string context)", "function ReportContextIssue(context)")
    .replace(/\bdatetime\s+/g, "let ");
  const retry = extract(source, "IndicatorRetryDue")
    .replace("bool IndicatorRetryDue()", "function IndicatorRetryDue()");
  Object.assign(c, {
    ContextDataPending: false, IndicatorDataPending: false,
    LastDataWarningTime: 0, LastContextWarningTime: 0, NextDataRetryMs: 5000,
    TimeCurrent: () => 100, GetLastError: () => 0, Print: () => {},
    GetTickCount64: () => c.clock,
  });
  vm.runInContext(contextFailure + "\n" + retry, c);
  c.clock = 4999;
  c.ReportContextIssue("missing optional signal context");
  assert.equal(c.ContextDataPending, true, "missing context is tracked for retry");
  assert.equal(c.IndicatorDataPending, false, "informational context does not block signal readiness");
  assert.equal(c.LastDataWarningTime, 0, "context warnings cannot suppress signal-data warnings");
  assert.equal(c.IndicatorRetryDue(), false);
  c.clock = 5000;
  assert.equal(c.IndicatorRetryDue(), true, "informational context is retried");
  const handleRetry = extract(source, "SwHandleDataRetry")
    .replace("void SwHandleDataRetry()", "function SwHandleDataRetry()")
    .replace(/\bbool\s+/g, "let ");
  Object.assign(c, {
    SignalsDirty: false, InpInternalBufferOnly: false, InpShowTable: true,
    refreshes: 0, renders: 0, stillUnavailable: true,
    SwRefreshInfo: () => { c.refreshes++; c.ContextDataPending = c.stillUnavailable; return true; },
    UpdateSignalTable: () => c.renders++,
  });
  vm.runInContext(handleRetry, c);
  c.SwHandleDataRetry();
  assert.equal(c.SignalsDirty, false, "optional visual data does not trigger a full history scan");
  assert.equal(c.refreshes, 1);
  assert.equal(c.renders, 1);
  assert.equal(c.NextDataRetryMs, 10000, "a missing optional value keeps the retry delay");
  c.clock = 10000;
  c.stillUnavailable = false;
  c.SwHandleDataRetry();
  assert.equal(c.ContextDataPending, false);
  assert.equal(c.NextDataRetryMs, 0);
  c.IndicatorDataPending = true;
  c.SwHandleDataRetry();
  assert.equal(c.SignalsDirty, true, "missing required signal data still rebuilds history");
  c.SignalsDirty = false;
  c.IndicatorDataPending = false;
  c.ContextDataPending = true;
  c.InpInternalBufferOnly = true;
  c.SwHandleDataRetry();
  assert.equal(c.SignalsDirty, true, "internal alert replay still rebuilds its buffers");
  assert.match(source, /SignalReadyBuffer\[1\] = IndicatorDataPending \? 0\.0 : 1\.0;/,
    "multi-timeframe readiness depends on signal data");
  assert.match(source, /if\(!IndicatorDataPending && currentBarEntrySignal/,
    "local alerts remain enabled when optional context is unavailable");
  assert.match(extract(source, "SwRsiAt"), /ReportContextIssue\("RSI de confirmation"\)/);
  assert.match(extract(source, "SwDivergenceAt"), /ReportContextIssue\("historique divergence RSI"\)/);
  assert.match(extract(source, "CalculateStopPrice"),
    /ReportSignalReadFailure\("spread historique de confirmation", confirmationIndex\)/);
  assert.match(source, /fullRecalculation = prev_calculated == 0 \|\| SignalsDirty \|\| missedBars\s*\|\| \(newBar && !PositionStateInitialized\)/,
    "unknown initial state must be reconstructed again on the next bar");
  assert.match(source, /LatestSignalStatus != "n\/d \(HISTORIQUE\)"/,
    "a tick-only update must not replace a historical-data status");
  const delayed = extract(source, "FindDelayedStructuralSignal")
    .replace(/bool FindDelayedStructuralSignal\([\s\S]*?\)\s*\{/,
      "function FindDelayedStructuralSignal(releaseIndex, rates_total, time, open, high, low, close) { let direction, patternIndex, patternLength, patternName;")
    .replace(/FindConfirmedSignal\(confirmation, rates_total, time, open,\s*high, low, close, true, true,\s*direction, patternIndex, patternLength,\s*patternName, unusedStop\)/,
      "probe(confirmation)")
    .replace(/\b(?:ENUM_REJECTION_REASON|int|double|bool|ulong)\s+/g, "let ");
  Object.assign(c, {
    StructuralExtremeIndex: [0, 0, 0, 0, 0, 8, 0, 0, 0, 0],
    StructuralDirection: [0, 0, 0, 0, 0, 1, 0, 0, -1, 0],
    StructuralReleaseOverride: 42, HistoricalSignalGapIndex: 12, SignalReadFailureSerial: 7,
    IndicatorDataPending: false, CandidateRejection: 3, CandidatePatternFound: false,
    confirmations: [], shouldFind: false,
    probe: confirmation => {
      c.confirmations.push(confirmation);
      c.HistoricalSignalGapIndex = confirmation;
      c.SignalReadFailureSerial++;
      c.IndicatorDataPending = true;
      c.CandidateRejection = 8;
      c.CandidatePatternFound = true;
      return c.shouldFind;
    },
  });
  vm.runInContext(delayed, c);
  assert.equal(c.FindDelayedStructuralSignal(5, 10, [], [], [], [], []), false);
  assert.deepEqual(c.confirmations, [7, 6], "only one- and two-candle patterns can contain the extreme");
  assert.equal(c.HistoricalSignalGapIndex, 12, "informational failures do not hide entry signals");
  assert.equal(c.SignalReadFailureSerial, 7);
  assert.equal(c.IndicatorDataPending, false);
  assert.equal(c.CandidateRejection, 3);
  assert.equal(c.CandidatePatternFound, false);
  assert.equal(c.StructuralDirection[7], 0);
  assert.equal(c.StructuralExtremeIndex[7], 0);
  assert.equal(c.StructuralReleaseOverride, 42);
  c.confirmations = [];
  c.shouldFind = true;
  assert.equal(c.FindDelayedStructuralSignal(5, 10, [], [], [], [], []), true);
  assert.equal(c.HistoricalSignalGapIndex, 12, "a successful probe also restores signal state");
  console.log(`${path}: historical data cases passed`);
}
