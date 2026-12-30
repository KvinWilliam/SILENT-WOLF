// Vérifie numériquement le VWAP de séance et la géométrie marubozu, sans
// terminal. La compilation dans MetaEditor reste nécessaire pour valider les
// indicateurs complets.
const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:bool|string|int|double|void) ${name}\\(`));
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

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");

  test(`${path}: the session VWAP resets on each server day`, () => {
    const code = extract(source, "BuildSessionVwap")
      .replace(/bool BuildSessionVwap\([\s\S]*?\)\n\{/,
        "function BuildSessionVwap(rates_total, time, high, low, close, tick_volume, fullRecalculation)\n{")
      // En MQL5 (long)/86400 est une division entière ; en JS elle ne l'est pas.
      .replace("(long)time[bar] / 86400", "Math.trunc(time[bar] / 86400)")
      .replace("(double)tick_volume[bar]", "tick_volume[bar]")
      .replace(/\b(?:bool|int|double|long|datetime)\s+/g, "let ");
    const c = {
      EMPTY_VALUE: EMPTY, MathIsValidNumber: Number.isFinite,
      SwVwapValue: [], SwVwapClose: [],
      SwVwapCachedRates: 0, SwVwapCachedBarTime: 0,
      issues: [],
      ReportDataIssue: context => c.issues.push(context),
      ArraySize: value => value.length,
      ArrayResize: (value, size) => { value.length = size; return size; },
      ArrayInitialize: (value, fill) => { value.fill(fill); return value.length; },
    };
    vm.createContext(c);
    vm.runInContext(code, c);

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

    // Données incohérentes : échec signalé, pas de VWAP inventé.
    for (const broken of [
      { field: "high", value: 7 },
      { field: "close", value: 50 },
      { field: "time", value: 0 },
    ]) {
      const series = { time: [...time], high: [...high], low: [...low], close: [...close] };
      series[broken.field][2] = broken.value;
      c.SwVwapCachedBarTime = 0;
      c.issues = [];
      assert.equal(c.BuildSessionVwap(5, series.time, series.high, series.low,
        series.close, volume, true), false, `invalid ${broken.field} must not produce a VWAP`);
      assert.deepEqual(c.issues, ["données VWAP invalides"]);
    }
    c.SwVwapCachedBarTime = 0;
    assert.equal(c.BuildSessionVwap(1, time, high, low, close, volume, true), false,
      "a single candle cannot carry a session VWAP");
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
  });

  test(`${path}: EMA alignment separates a misalignment from an unreadable buffer`, () => {
    const code = extract(source, "SwEmaAlignment")
      .replace(/int SwEmaAlignment\([\s\S]*?\)\n\{/, "function SwEmaAlignment(direction, shift)\n{ let temp;")
      .replace(/\b(?:bool|int|double)\s+/g, "let ")
      .replace(/SwRead\(([^,]+),\s*([^,]+),\s*(\w+)\)/g,
        "((temp = read($1, $2)), temp === null ? false : ($3 = temp, true))");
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
