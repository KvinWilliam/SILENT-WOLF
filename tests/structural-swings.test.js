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
    return code.replace(/\bStructuralCheckpoint (\w+) = (\w+);/g, "let $1 = {...$2};")
      .replace(/\b(StructuralBase|StructuralAfterOldest|resume|afterOldest) = (\w+);/g, "$1 = {...$2};")
      .replace(/\bbool\s+(\w+)\(([^)]*)\)/,
      (_, name, args) => `function ${name}(${args.replace(/\bconst\s+/g, "")
        .replace(/\b(?:int|double|datetime)\s*&?\s*/g, "").replace(/\[\]/g, "")})`)
      .replace(/\b(?:int|double|datetime|bool|ulong|ENUM_REJECTION_REASON)\s+/g, "let ");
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
    StructuralDirection: [], StructuralExtremeIndex: [], StructuralHistoryStart: 0,
    StructuralHighLatest: [], StructuralHighPrevious: [],
    StructuralLowLatest: [], StructuralLowPrevious: [], StructuralReleaseOverride: -1,
    StructuralNextOldestTime: 0, StructuralBase: {}, StructuralAfterOldest: {},
    StructuralCachedEnd: {},
    StructuralCachedCandidate: -1, StructuralCachedRates: 0,
    StructuralCachedStart: 0, StructuralCachedPoint: 0,
    StructuralCachedTime: [], StructuralCachedHigh: [], StructuralCachedLow: [], StructuralCachedClose: [],
    HistoricalSignalGapIndex: 0, SignalReadFailureSerial: 0, IndicatorDataPending: false,
    CandidateRejection: 0, CandidatePatternFound: false,
    DelayedZoneConfirmationTime: 0, DelayedZoneReleaseTime: 0,
    _Point: 0.01, EMPTY_VALUE: Number.MAX_VALUE,
    MathMax: Math.max, MathIsValidNumber: Number.isFinite,
    ArrayResize: (a, n) => { a.length = n; return n; },
    ArrayInitialize: (a, value) => a.fill(value),
    ArraySize: a => a.length, ReportDataIssue: () => {}, Print: () => {},
    ZeroMemory: a => Object.assign(a, { side: 0, count: 0, meanRange: 0,
      extreme: 0, distance: 0, candidateTime: 0, highCount: 0, lowCount: 0,
      highLatest: 0, highPrevious: 0, lowLatest: 0, lowPrevious: 0 }),
  };
  vm.createContext(ctx);
  vm.runInContext(translate(extract(source, "BuildStructuralSwings")) + "\n" +
    translate(direction), ctx);
  return ctx;
  }
  const ctx = makeContext();

  function run(bars, keepAnchor = false, firstTime = 100) {
    if (!keepAnchor) {
      ctx.StructuralHistoryStart = 0;
      ctx.StructuralNextOldestTime = 0;
      ctx.StructuralBase = { side: 0, count: 0, meanRange: 0,
        extreme: 0, distance: 0, candidateTime: 0, highCount: 0, lowCount: 0,
        highLatest: 0, highPrevious: 0, lowLatest: 0, lowPrevious: 0 };
      ctx.StructuralAfterOldest = { ...ctx.StructuralBase };
    }
    const series = [...bars].reverse();
    const h = [0, ...series.map(b => b[0])];
    const l = [0, ...series.map(b => b[1])];
    const c = [0, ...series.map(b => b[2])];
    const time = [firstTime + bars.length, ...series.map((_, i) => firstTime + bars.length - i - 1)];
    const ok = ctx.BuildStructuralSwings(h.length, time, h, l, c);
    const events = [];
    for (let i = h.length - 1; i >= 1; i--) {
      if (ctx.StructuralDirection[i])
        events.push([bars.length - i, ctx.StructuralDirection[i],
          bars.length - ctx.StructuralExtremeIndex[i]]);
    }
    return { ok, events, h, l, c };
  }

  assert.deepEqual(run([]).events, []);
  const bars = [
    [10, 8, 9], [11, 9, 10], [10.5, 9.5, 10],
    [10.8, 9.4, 10], [10, 8, 9],
    [9, 7, 8], [9.5, 7.5, 9],
    [12, 10, 11], [11, 9, 10],
  ];
  const full = run(bars);
  assert.deepEqual(full.events, [[4, -1, 1], [6, 1, 5], [8, -1, 7]],
    "high first, minor internal pivots ignored, then low and high");
  for (let n = 1; n <= bars.length; n++) {
    assert.deepEqual(run(bars.slice(0, n), n > 1).events,
      full.events.filter(([confirmed]) => confirmed < n),
      "a prefix replay agrees with the full replay");
  }
  const withOlder = run([[50, 49, 49.5], ...bars], true, 99);
  assert.deepEqual(withOlder.events.map(([at, side, extreme]) => [at - 1, side, extreme - 1]),
    full.events, "earlier data loaded later does not change the active instance's anchor");
  assert.equal(run(bars.slice(1), true, 101).ok, true, "one-bar rollover uses its checkpoint");
  run(bars);
  assert.equal(ctx.FindPatternSwingDirection(4, 1, 10, full.h, full.l), 1);
  assert.equal(ctx.FindPatternSwingDirection(5, 1, 10, full.h, full.l), false);
  const pair = run([[10, 8, 9], [11, 9, 10], [10.5, 9.5, 10], [10, 8, 9]]);
  assert.equal(ctx.FindPatternSwingDirection(2, 2, 5, pair.h, pair.l), -1,
    "the older candle inside a two-candle pattern can contain the extreme");
  const during = run([[10, 8, 9], [11, 9, 10], [10, 8, 9], [9.5, 8.5, 9]]);
  assert.equal(ctx.FindPatternSwingDirection(2, 2, 5, during.h, during.l), -1,
    "structure confirmed on the second pattern candle is available at follow-through");
  assert.equal(ctx.FindPatternSwingDirection(2, 1, 5, during.h, during.l), false,
    "an earlier candle's extreme cannot validate a one-candle pattern");
  ctx.StructuralDirection = [0, 0, 0, -1, 0, 0];
  ctx.StructuralExtremeIndex = [-1, -1, -1, 4, -1, -1];
  assert.equal(ctx.FindPatternSwingDirection(2, 3, 6, [], []), -1,
    "three-candle pattern accepts a swing confirmed on its middle candle");
  vm.runInContext(translate(extract(source, "HasContinuationTrend")), ctx);
  const trendBars = [...bars, [10, 8, 9], [11, 8.5, 10]];
  run(trendBars);
  assert.equal(ctx.HasContinuationTrend(1, 1), true, "HH and HL confirm an uptrend");
  assert.equal(ctx.HasContinuationTrend(-1, 1), false, "opposite trend is rejected");
  assert.equal(ctx.HasContinuationTrend(1, 2), false, "the current low is not known one candle earlier");
  for (let n = 1; n <= trendBars.length; n++) {
    run(trendBars.slice(0, n));
    const prefixTrend = ctx.HasContinuationTrend(1, 1);
    run(trendBars);
    assert.equal(prefixTrend, ctx.HasContinuationTrend(1, trendBars.length - n + 1),
      "trend at every close is independent of later bars");
  }
  run(trendBars);
  const trendSnapshots = trendBars.map((_, n) => [
    ctx.StructuralHighLatest[trendBars.length - n],
    ctx.StructuralHighPrevious[trendBars.length - n],
    ctx.StructuralLowLatest[trendBars.length - n],
    ctx.StructuralLowPrevious[trendBars.length - n],
  ]);
  for (let n = 4; n <= trendBars.length; n++) {
    run(trendBars.slice(n - 4, n), n > 4, 100 + n - 4);
    assert.deepEqual([
      ctx.StructuralHighLatest[1], ctx.StructuralHighPrevious[1],
      ctx.StructuralLowLatest[1], ctx.StructuralLowPrevious[1],
    ], trendSnapshots[n - 1], "rolling checkpoints retain the confirmed trend");
  }
  run(trendBars);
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
  assert.equal(ctx.FindPatternSwingDirection(1, 1, 10, full.h, full.l), false);
  run(bars);
  assert.equal(ctx.FindPatternSwingDirection(8, 1, 10, full.h, full.l), false,
    "the ordinary entry path does not publish late confirmations retroactively");
  assert.equal(ctx.FindPatternSwingDirection(6, 1, 10, full.h, full.l), false,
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

  for (let n = 4; n <= bars.length; n++) {
    const sliding = run(bars.slice(n - 4, n), n > 4, 100 + n - 4);
    const expected = full.events.find(([when]) => when === n - 1);
    assert.equal(sliding.ok, true);
    assert.equal(ctx.StructuralDirection[1], expected ? expected[1] : 0,
      "ordinary rolling windows preserve the unbounded structural state");
    if (expected && expected[2] >= n - 4)
      assert.equal(ctx.StructuralExtremeIndex[1], n - expected[2]);
  }
  const missing = run(bars.slice(7), true, 107);
  assert.equal(missing.ok, true, "multiple lost bars recover by rebasing");
  assert.equal(ctx.StructuralHistoryStart, 107);
  const rebased = missing.events;
  assert.deepEqual(run(bars.slice(7), false, 107).events, rebased,
    "gap recovery is deterministic from the remaining history");
  run([[11, 9, 10], [10.5, 9.5, 10], [10.5, 9.5, 10], [10.5, 9.5, 10]]);
  assert.equal(run([[10.5, 9.5, 10], [10.5, 9.5, 10],
    [10.5, 9.5, 10], [Number.MAX_VALUE, 8, 9]], true, 101).ok, false);
  assert.equal(ctx.StructuralHistoryStart, 100, "invalid data does not commit the checkpoint");
  const rolled = run([[10.5, 9.5, 10], [10.5, 9.5, 10], [10.5, 9.5, 10], [10, 8, 9]], true, 101);
  assert.equal(rolled.ok, true);
  assert.equal(ctx.StructuralDirection[1], -1, "an expired candidate still determines the reversal");
  assert.equal(ctx.StructuralExtremeIndex[1], -1, "an expired candidate cannot match a pattern");

  const equal = run([[10, 8, 9], [10, 8.5, 9], [9.5, 7.5, 8]]);
  assert.deepEqual(equal.events, [[2, -1, 1]], "the latest equal high supersedes the earlier high");
  assert.deepEqual(run([[10, 8, 9], [11, 6, 7]]).events, [],
    "a candle setting the extreme cannot also confirm its reversal");
  const long = run([[100, 99, 99.5],
    ...Array.from({ length: 350 }, () => [99.9, 99.2, 99.6]),
    [99.5, 98.8, 98.9]]);
  assert.deepEqual(long.events, [[351, -1, 0]], "no 300-bar horizon");
  assert.equal(run([[10, 8, 9], [Number.MAX_VALUE, 8, 9]]).ok, false);
  const stable = run(bars);
  const eventSnapshot = Array.from(ctx.StructuralDirection);
  stable.h[0] = 10000; stable.l[0] = -10000; stable.c[0] = 0;
  const times = Array.from({ length: 10 }, (_, i) => 109 - i);
  assert.equal(ctx.BuildStructuralSwings(10, times, stable.h, stable.l, stable.c), true);
  assert.deepEqual(Array.from(ctx.StructuralDirection), eventSnapshot, "open candle is ignored");

  const cached = makeContext(), replay = makeContext();
  let cachedChecks = 0;
  cached.MathIsValidNumber = n => { cachedChecks++; return Number.isFinite(n); };
  const fields = ["StructuralDirection", "StructuralExtremeIndex", "StructuralHighLatest",
    "StructuralHighPrevious", "StructuralLowLatest", "StructuralLowPrevious",
    "StructuralBase", "StructuralAfterOldest", "StructuralHistoryStart", "StructuralNextOldestTime"];
  function compare(window, first, overrides = {}) {
    const series = [...window].reverse();
    const h = [0, ...series.map(b => b[0])], l = [0, ...series.map(b => b[1])];
    const c = [0, ...series.map(b => b[2])];
    const t = [first + window.length, ...series.map((_, i) => first + window.length - i - 1)];
    if (overrides.changeTime) t[overrides.changeTime]++;
    cachedChecks = 0;
    replay.StructuralCachedRates = 0;
    const a = cached.BuildStructuralSwings(h.length, t, h, l, c);
    const checks = cachedChecks;
    const b = replay.BuildStructuralSwings(h.length, t, h, l, c);
    assert.equal(a, b, "incremental and replay accept the same input");
    if (a) {
      for (const field of fields)
        assert.equal(JSON.stringify(cached[field]), JSON.stringify(replay[field]), `${field} matches replay`);
    } else {
      for (const field of ["StructuralBase", "StructuralAfterOldest",
        "StructuralHistoryStart", "StructuralNextOldestTime"])
        assert.equal(JSON.stringify(cached[field]), JSON.stringify(replay[field]), `${field} is not committed`);
    }
    return { ok: a, checks };
  }
  const history = Array.from({ length: 60 }, (_, i) => {
    const center = 100 + Math.sin(i * 0.6) * 3 + i * 0.03;
    return [center + 1, center - 1, center + Math.sin(i) * 0.7];
  });
  for (let n = 1; n <= 30; n++) {
    const result = compare(history.slice(0, n), 1000);
    if (n > 1) assert.equal(result.checks, 3, "only the newly closed candle is processed");
  }
  assert.equal(compare(history.slice(0, 30), 1000).checks, 0,
    "an unchanged closed history reuses the existing structure");
  const sameSizeCorrection = history.slice(0, 30).map(b => [...b]);
  sameSizeCorrection[4][0] += 2;
  assert(compare(sameSizeCorrection, 1000).checks > 3,
    "a correction without a new bar forces a replay");
  assert.equal(compare(sameSizeCorrection, 1000).checks, 0,
    "the corrected history can subsequently be reused");
  assert(compare(sameSizeCorrection, 1000, { changeTime: 9 }).checks > 3,
    "a timestamp correction without a new bar forces a replay");
  const corrected = history.slice(0, 31).map(b => [...b]);
  corrected[4][0] += 2;
  assert(compare(corrected, 1000).checks > 3, "historical corrections force a replay");
  corrected.push([...history[31]]);
  assert.equal(compare(corrected, 1000).checks, 3, "incremental processing resumes after correction");
  corrected.push([...history[32]]);
  assert(compare(corrected, 1000, { changeTime: 9 }).checks > 3, "timestamp corrections force a replay");
  corrected.push([Number.MAX_VALUE, 1, 2]);
  assert.equal(compare(corrected, 1000).ok, false, "invalid new closed candle fails");
  corrected[corrected.length - 1] = [...history[33]];
  assert(compare(corrected, 1000).checks > 3, "failure invalidates the incremental checkpoint");
  for (let n = 35; n <= 55; n++)
    compare(history.slice(n - 15, n), 1000 + n - 15);
  assert.equal(compare(history.slice(40, 56), 1040).checks, 3,
    "an appended candle can resume a rolling-window checkpoint");
  compare(history.slice(50, 60), 1050);
  compare(history.slice(49, 60), 1049);
  const zeroCached = makeContext();
  let zeroChecks = 0;
  zeroCached.MathIsValidNumber = n => { zeroChecks++; return Number.isFinite(n); };
  assert.equal(zeroCached.BuildStructuralSwings(2, [2, 1], [0, 1], [0, 0], [0, 0]), true);
  zeroChecks = 0;
  assert.equal(zeroCached.BuildStructuralSwings(3, [3, 2, 1], [0, 2, 1], [0, 1, -0], [0, 1, -0]), true);
  assert.equal(zeroChecks, 6, "signed zero corrections force a replay");

  assert.doesNotMatch(source, /\bIsDowLegExtreme\b/);
  assert.match(extract(source, "OnCalculate"), /BuildStructuralSwings\(rates_total, time, high, low, close\)/);
  const delayedFunction = extract(source, "FindDelayedStructuralSignal");
  assert.doesNotMatch(delayedFunction, /(?:Bullish|Bearish|SignalEntry|SignalStop|SignalTp1|SignalTp2)Buffer/);
  assert.match(source, /if\(!InpInternalBufferOnly\)\n\s*for\(int release = 1; release <= scanOldestIndex; \+\+release\)/,
    "delayed visual events are not published to internal reader instances");
  assert.match(source, /LatestDelayedName = delayedName;\n\s*break;/,
    "only the most recent delayed structure is kept, so the scan stops there");
}
