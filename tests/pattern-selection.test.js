// Exercise the actual MQL decision tree with simulated pattern detectors.
const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, name) {
  const start = source.search(new RegExp("\\bbool " + name + "\\("));
  assert(start >= 0, name + " missing");
  const open = source.indexOf("{", start);
  let depth = 1, end = open + 1;
  for (; depth && end < source.length; end++) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
  }
  assert.equal(depth, 0);
  return source.slice(start, end);
}

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  assert(!/\bInpFallbackToSinglePin\b|\bInpEnableUnclassifiedFusion\b|\bInpEnableInsideBar\b|\bInpInsideBarUseForExit\b|\bInpInsideBarRequireFusedPin\b/.test(source));
  let code = extract(source, "FindConfirmedSignal");
  const substitutions = [
    [/bool FindConfirmedSignal\([\s\S]*?\)\n\{/, "function FindConfirmedSignal(confirmationIndex, rates_total, time, open, high, low, close, requireZone, applyStopCheck, allowInsideBar, direction, signalPatternIndex, patternLength, patternName, stopPrice)\n{"],
    [/FindPattern\(patternIndex, rates_total, open, high, low,\s*close, allowInsideBar,\s*direction, patternLength, patternName\)/, '((direction = cfg.mergedName === "Inside bar" ? 0 : 1, patternLength = 2, patternName = cfg.mergedName || "merged"), cfg.merged)'],
    [/FindPatternSwingDirection\(patternIndex, patternLength, rates_total,\s*high, low, patternSwingDirection\)/, "((patternSwingDirection = 1), cfg.swingOk)"],
    [/FindSinglePinBar\(patternIndex, rates_total, open, high, low, close,\s*direction, patternName\)/, '((direction = 1, patternName = "single"), cfg.single)'],
    [/FindPatternSwingDirection\(patternIndex, 2, rates_total, high, low,\s*fusionDirection\)/, "((fusionDirection = 1), cfg.swingOk)"],
    [/FindOtherContinuation\(patternIndex, twoBarLimit, open, high, low, close,\s*direction, patternLength, patternName\)/,
      '((direction = 1, patternLength = cfg.otherLength || 2, patternName = "Continuation : gap"), cfg.other)'],
    [/FindPatternSwingDirection\(patternIndex, patternLength, rates_total,\s*high, low, continuationSwing\)/,
      "((continuationSwing = 1), cfg.swingOk)"],
    [/FindSingleMarubozu\(patternIndex, open, high, low, close, marubozuDirection\)/,
      "((marubozuDirection = 1), cfg.marubozu)"],
    [/IsConfirmedSignalCandidate\(confirmationIndex, rates_total, time,\s*open, high, low, close,\s*applyStopCheck, patternIndex,\s*patternLength,\s*direction, patternName,\s*(?:fusedShape|pinShape|unclassifiedShape|unusedShape|marubozuShape), stopPrice\)/g, "candidate(patternName, patternLength)"],
  ];
  for (const [pattern, replacement] of substitutions) {
    assert(pattern.test(code), `substitution missing: ${pattern}`);
    code = code.replace(pattern, replacement);
  }
  code = code.replace(/\b(?:bool|int|string|double)\s+/g, "let ");
  const context = {
    EMPTY_VALUE: Infinity, REJECT_SWING: 1, CandidateRejection: 0,
    CandidatePatternFound: false, cfg: {}, calls: [], MathMin: Math.min,
    StringFind: (value, part) => value.indexOf(part),
    IsInsideBarName: name => name.startsWith("Inside bar"),
    IsInsideBar: () => context.cfg.inside,
    candidate: (name, length) => {
      context.calls.push([name, length]);
      return context.cfg.accepted.includes(name);
    },
  };
  vm.createContext(context);
  vm.runInContext(code, context);
  const run = (cfg, entry = true, count = 10) => {
    context.cfg = { merged: false, single: false, inside: false, marubozu: false,
      swingOk: true, accepted: [], ...cfg };
    context.calls = [];
    context.CandidatePatternFound = false;
    const high = context.cfg.inside ? [0, 0, 9, 10] : [0, 0, 10, 9];
    const low = context.cfg.inside ? [0, 0, 2, 0] : [0, 0, 0, 2];
    return context.FindConfirmedSignal(1, count, [], [], high, low, [], true,
      entry, entry, 0, 0, 0, "", 0);
  };
  assert.equal(run({ merged: true, accepted: ["merged"] }), true);
  assert.deepEqual(context.calls, [["merged", 2]]);
  assert.equal(run({ merged: true, single: true, accepted: ["single"] }), true);
  assert.deepEqual(context.calls, [["single", 1]]);
  assert.equal(run({ merged: true, single: true, accepted: ["merged"] }), true);
  assert.deepEqual(context.calls, [["single", 1], ["merged", 2]]);
  assert.equal(run({ accepted: ["Fusion sans pattern"] }), true);
  assert.deepEqual(context.calls, [["Fusion sans pattern", 2]]);
  assert.equal(run({ merged: true, mergedName: "Englobante haussiere",
    accepted: ["Fusion sans pattern"] }), true,
  "an unvalidated two-candle pattern falls through to the free fusion");
  assert.deepEqual(context.calls, [["Englobante haussiere", 2], ["Fusion sans pattern", 2]]);
  assert.equal(run({ accepted: ["Fusion sans pattern"] }, false), false);
  assert.equal(run({ accepted: ["Fusion sans pattern"] }, true, 3), false);
  assert.equal(run({ inside: true, merged: true, single: true,
    accepted: ["merged", "single"] }, false), true);
  assert.deepEqual(context.calls, [["single", 1]]);
  assert.equal(run({ inside: true, merged: true, accepted: ["merged"] }), true);
  assert.deepEqual(context.calls, [["merged", 2]]);
  assert.equal(run({ inside: true, merged: true, single: true, accepted: ["single"] }), true);
  assert.deepEqual(context.calls, [["single", 1]]);
  assert.equal(run({ inside: true, merged: true, mergedName: "Inside bar", accepted: ["Inside bar"] }), true);
  assert.deepEqual(context.calls, [["Inside bar", 2]], "reversal inside remains the first candidate");
  assert.equal(run({ inside: true, merged: true, mergedName: "Inside bar",
    accepted: ["Inside bar continuation"] }), false);
  assert.deepEqual(context.calls, [["Inside bar", 2]],
    "a rejected inside-bar candidate is not evaluated a second time unchanged");
  assert.equal(run({ inside: true, merged: true, mergedName: "Inside bar", accepted: [] }), false);
  assert.equal(run({ three: true, accepted: ["Trois soldats blancs"] }), false);
  assert.deepEqual(context.calls, [["Fusion sans pattern", 2]]);
  assert.equal(run({ merged: true, three: true, accepted: ["merged", "Trois soldats blancs"] }), true);
  assert.deepEqual(context.calls, [["merged", 2]], "two candles precede three");
  assert.equal(run({ three: true, accepted: ["Fusion sans pattern"] }), true,
    "free fusion precedes three-candle continuation candidates");
  assert.equal(run({ three: true, accepted: ["Trois soldats blancs"] }, false), false,
    "continuations are not exits");
  assert.equal(run({ other: true, accepted: ["Continuation : gap"] }), true);
  assert.deepEqual(context.calls, [["Fusion sans pattern", 2], ["Continuation : gap", 2]]);
  assert.equal(run({ other: true, otherLength: 5, accepted: ["Continuation : gap"] }), false);
  assert.equal(run({ other: true, swingOk: false, accepted: ["Continuation : gap"] }), false);
  // Le marubozu est la dernière géométrie essayée : il n'ajoute des signaux
  // que là où aucun pattern existant n'en produisait.
  assert.equal(run({ marubozu: true, accepted: ["Marubozu"] }), true);
  assert.deepEqual(context.calls, [["Fusion sans pattern", 2], ["Marubozu", 1]],
    "the marubozu is tried after every existing pattern");
  assert.equal(run({ merged: true, marubozu: true, accepted: ["merged", "Marubozu"] }), true);
  assert.deepEqual(context.calls, [["merged", 2]],
    "an existing pattern keeps precedence over the marubozu");
  assert.equal(run({ marubozu: true, accepted: ["Marubozu"] }, false), false,
    "a marubozu is not an exit candidate");
  assert.equal(run({ marubozu: true, swingOk: false, accepted: ["Marubozu"] }), true,
    "la deuxième forme de signal n'exige aucun sommet ni creux structurel");
  assert.equal(run({ other: true, accepted: ["Continuation : gap"] }, false), false);

  let patternCode = extract(source, "FindPattern")
    .replace(/bool FindPattern\([\s\S]*?\)\n\{/,
      "function FindPattern(i, rates_total, open, high, low, close, allowInsideBar, direction, patternLength, patternName)\n{");
  vm.runInNewContext(patternCode + `
    if (!FindPattern(1, 3, [], [], [], [], true, 0, 0, "")) throw new Error("inside bar not recognized");
  `, {
    IsInsideBar: () => true,
    IsHaramiCross: () => false,
  });
  assert(patternCode.indexOf("IsHaramiCross(") < patternCode.indexOf("IsInsideBar("),
    "Harami Cross must take priority over an overlapping inside bar");

  let pinCode = extract(source, "IsConfirmedPinBar")
    .replace(/bool IsConfirmedPinBar\([\s\S]*?\)\n\{/,
      "function IsConfirmedPinBar(i, patternLength, direction, pinShape, open, high, low, close)\n{")
    .replace("PatternExtremes(i, first, high, low, fusedHigh, fusedLow);",
      "fusedHigh = Math.max(...high.slice(i, first + 1)); fusedLow = Math.min(...low.slice(i, first + 1));")
    .replace("return pinShape != \"\";", "return pinShape;")
    .replace(/\b(?:bool|int|string|double)\s+/g, "let ");
  assert(!pinCode.includes("PatternExtremes("));
  Object.assign(context, {
    InpWickBodyRatio: 2, EffectiveBody: body => body > 0 ? body : 0.1,
    InpHaramiCrossMaxBodyRatio: 0.1,
    MathAbs: Math.abs, MathMin: Math.min, MathMax: Math.max,
    SymbolInfoDouble: () => 0.1, SYMBOL_TRADE_TICK_SIZE: 1, _Symbol: "X", _Point: 0.1,
    PassesWickGeometry: () => true,
  });
  vm.runInContext(pinCode, context);
  assert.equal(context.IsConfirmedPinBar(1, 2, 1, "",
    [0, 9.5, 9.6], [0, 9.8, 10], [0, 2, 0], [0, 9.5, 9.8]), "Marteau");
  assert.equal(context.IsConfirmedPinBar(1, 2, -1, "",
    [0, 0.5, 0.4], [0, 8, 10], [0, 0.2, 0], [0, 0.5, 0.2]), "Etoile filante");
  assert.equal(context.IsConfirmedPinBar(1, 2, 1, "",
    [0, 0.5, 0.4], [0, 10, 10], [0, 0, 0], [0, 0.8, 0.2]), "Marteau inversé");
  assert.equal(context.IsConfirmedPinBar(1, 2, -1, "",
    [0, 9.5, 9.6], [0, 10, 10], [0, 0, 0], [0, 9.8, 9.5]), "Pendu");
  assert.equal(context.IsConfirmedPinBar(1, 2, 1, "",
    [0, 5, 5], [0, 8, 10], [0, 2, 0], [0, 6, 8]), "");
  assert.equal(context.IsConfirmedPinBar(1, 1, 1, "",
    [0, 10], [0, 10], [0, 0], [0, 10]), "Doji dragon",
    "dragonfly doji requires the body and upper wick to be within one tick of the high");
  assert.equal(context.IsConfirmedPinBar(1, 1, 1, "",
    [0, 5], [0, 10], [0, 0], [0, 5]), "", "zero-body doji without a dominant wick");
  assert.equal(context.IsConfirmedPinBar(1, 1, -1, "",
    [0, 9], [0, 10], [0, 0], [0, 9]), "Pendu", "lower wick can signal a bearish reversal");
  assert.equal(context.IsConfirmedPinBar(1, 1, 1, "",
    [0, 1], [0, 10], [0, 0], [0, 1]), "Marteau inversé",
    "upper wick can signal a bullish reversal");
  assert.equal(context.IsConfirmedPinBar(1, 2, 1, "",
    [0, 5, 5], [0, 10, 10], [0, 0, 0], [0, 5, 5]), "", "exactly 50% is insufficient");
  let singleCode = extract(source, "FindSinglePinBar")
    .replace(/bool FindSinglePinBar\([\s\S]*?\)\n\{/,
      "function FindSinglePinBar(i, rates_total, open, high, low, close)\n{ let direction, patternName;")
    .replace(/FindPatternSwingDirection\(i, 1, rates_total, high, low,\s*patternSwingDirection\)/,
      "((patternSwingDirection = singleDirection), true)")
    .replace(/\n   return true;\n}\s*$/, "\n   return [direction, patternName];\n}")
    .replace(/\b(?:bool|int|string|double)\s+/g, "let ");
  Object.assign(context, {
    CandleBody: (i, o, c) => Math.abs(o[i] - c[i]),
    CandleRange: (i, h, l) => h[i] - l[i],
    UpperWick: (i, o, c, h) => h[i] - Math.max(o[i], c[i]),
    LowerWick: (i, o, c, l) => Math.min(o[i], c[i]) - l[i],
  });
  vm.runInContext(singleCode, context);
  context.singleDirection = 1;
  assert.deepEqual(Array.from(context.FindSinglePinBar(1, 3, [0, 9], [0, 10], [0, 0], [0, 9])),
    [1, "Marteau"]);
  assert.deepEqual(Array.from(context.FindSinglePinBar(1, 3, [0, 10], [0, 10], [0, 0], [0, 10])),
    [1, "Doji dragon"], "exact dragonfly geometry is recognized");
  assert.deepEqual(Array.from(context.FindSinglePinBar(1, 3, [0, 0.5], [0, 10], [0, 0], [0, 0.8])),
    [1, "Marteau inversé"]);
  context.singleDirection = -1;
  assert.deepEqual(Array.from(context.FindSinglePinBar(1, 3, [0, 9], [0, 10], [0, 0], [0, 9])),
    [-1, "Pendu"]);
  assert.deepEqual(Array.from(context.FindSinglePinBar(1, 3, [0, 0.5], [0, 10], [0, 0], [0, 0.8])),
    [-1, "Etoile filante"]);
  assert.equal(context.FindSinglePinBar(1, 3, [0, 5], [0, 10], [0, 0], [0, 5]), false);
  let tweezerCode = extract(source, "FindTweezers")
    .replace(/bool FindTweezers\([\s\S]*?\)\n\{/,
      "function FindTweezers(i, open, high, low, close)\n{ let direction;")
    .replace("return direction != 0;", "return direction;")
    .replace(/\b(?:bool|int|string|double)\s+/g, "let ");
  Object.assign(context, { SymbolInfoDouble: () => 0.1, SYMBOL_TRADE_TICK_SIZE: 1, _Symbol: "X", _Point: 0.1 });
  vm.runInContext(tweezerCode, context);
  assert.equal(context.FindTweezers(1, [0, 2, 4], [0, 5, 5], [0, 1, 1.05], [0, 4, 2]), 1);
  assert.equal(context.FindTweezers(1, [0, 4, 2], [0, 5, 5.05], [0, 1, 1], [0, 2, 4]), -1);
  assert.equal(context.FindTweezers(1, [0, 2, 4], [0, 5, 5], [0, 1, 1.2], [0, 4, 2]), 0);
  assert.doesNotMatch(source, /\b(?:InpAllowZeroBody|InpZeroBodyFloorRangeFraction|InpZoneRequireRejection|InpPiercingBeforeHarami|InpArrowOffsetPoints|Inside bar continuation)\b/);
  let stopCode = extract(source, "CalculateStopPrice")
    .replace(/bool CalculateStopPrice\([\s\S]*?\)\n\{/,
      "function CalculateStopPrice(confirmationIndex, pinBarIndex, patternLength, direction, ratesTotal, high, low)\n{ let stopPrice, spreadPrice;")
    .replace("int spread[1];", "let spread = [0];")
    .replace("double patternHigh, patternLow;", "let patternHigh, patternLow;")
    .replace("PatternExtremes(pinBarIndex, first, high, low, patternHigh, patternLow);",
      "patternHigh = Math.max(...high.slice(pinBarIndex, first + 1)); patternLow = Math.min(...low.slice(pinBarIndex, first + 1));")
    .replace(/\b(?:int|double)\s+/g, "let ")
    .replace("return true;", "return [stopPrice, spreadPrice];");
  Object.assign(context, {
    _Point: 0.1, _Symbol: "X", _Period: 5, InpStopBufferPoints: 2,
    InpStopBufferMode: 0, STOP_BUFFER_ATR: 1, spread: 3, spreadCalls: [],
    ResetLastError: () => {},
    CopySpread: (symbol, period, bar, count, values) => {
      context.spreadCalls.push(bar);
      if (context.spread === null) return -1;
      values[0] = context.spread;
      return 1;
    },
    ReportDataIssue: () => { context.issue = true; },
    ReportSignalReadFailure: (_, confirmationIndex) => {
      if (confirmationIndex <= 1) context.issue = true;
      else context.historicalGap = confirmationIndex;
    },
  });
  vm.runInContext(stopCode, context);
  const stop = direction => context.CalculateStopPrice(1, 2, 2, direction, 5, [0, 0, 10, 11], [0, 0, 8, 7]);
  assert.deepEqual(Array.from(stop(1)), [6.8, 0]);
  assert.deepEqual(Array.from(stop(-1)), [11.5, 0.30000000000000004]);
  assert.deepEqual(context.spreadCalls, [1], "uses the confirmation bar spread, not a future quote");
  context.spread = 0;
  assert.deepEqual(Array.from(stop(-1)), [11.2, 0]);
  context.spread = null;
  assert.equal(stop(-1), false, "unavailable spread blocks stop calculation");
  assert.equal(context.issue, true);
  context.issue = false;
  assert.equal(context.CalculateStopPrice(3, 2, 2, -1, 5, [0, 0, 10, 11], [0, 0, 8, 7]), false);
  assert.equal(context.historicalGap, 3);
  assert.equal(context.issue, false, "old missing spread does not mark the current bar pending");
  const candidateCode = extract(source, "IsConfirmedSignalCandidate");
  // Trois géométries exclusives : continuation nommée, marubozu, pin bar.
  assert.match(candidateCode, /if\s*\(\s*!continuation\s*&&\s*!marubozu\s*\n\s*&&\s*!IsConfirmedPinBar\(/);
  assert.match(candidateCode, /bool marubozu = patternName == "Marubozu";/);
  // Le marubozu n'est accepté que sur un alignement NEUF des 3 EMA, et jamais
  // en détection de sortie.
  assert.match(candidateCode,
    /if\(!applyStopCheck\s*\n\s*\|\| !IsMarubozuCandle\(patternIndex, patternLength, direction,/);
  assert.match(candidateCode, /int alignedNow = SwEmaAlignment\(direction, patternIndex\);/);
  assert.match(candidateCode,
    /int alignedBefore = SwEmaAlignment\(direction, patternIndex \+ 1\);/);
  assert.match(candidateCode, /if\(alignedNow == 0 \|\| alignedBefore == 1\)/,
    "un alignement déjà en place ne redonne pas de signal");
  // Les filtres d'entrée sont exigés sur la bougie du marubozu elle-même, en
  // plus de la bougie de confirmation que tout signal repasse.
  assert.match(candidateCode,
    /if\(!SwEntryConvergence\(direction, patternIndex, high, low\)\)/);
  assert.match(candidateCode,
    /if\(applyStopCheck && !SwEntryConvergence\(direction, confirmationIndex, high, low\)\)/);
  // La deuxième forme ne passe par aucun contrôle de swing structurel.
  const findCode = extract(source, "FindConfirmedSignal");
  const marubozuBranch = findCode.slice(findCode.indexOf("int marubozuDirection = 0;"));
  assert.doesNotMatch(marubozuBranch, /FindPatternSwingDirection/,
    "la deuxième forme de signal ignore la structure ZigZag");
  assert.match(marubozuBranch, /CandidatePatternFound = true;/);
  assert(!candidateCode.includes("IsInsideBarName("));
  console.log(path + ": pattern selection cases passed");
}
