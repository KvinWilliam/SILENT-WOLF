const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, name) {
  const start = source.indexOf(`int ${name}(`);
  assert(start >= 0);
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
  const code = extract(source, "SwLastClosedShift")
    .replace("int SwLastClosedShift(const ENUM_TIMEFRAMES tf, const datetime at)",
      "function SwLastClosedShift(tf, at)")
    .replace("MqlDateTime month;", "let month = {};")
    .replace(/\b(?:int|datetime)\s+/g, "let ");
  const utc = (year, month, day) => Date.UTC(year, month - 1, day) / 1000;
  const context = {
    _Symbol: "TEST", PERIOD_D1: 1, PERIOD_W1: 2, PERIOD_MN1: 3,
    bars: [], seconds: 0,
    iBarShift: (_, tf, at) => context.bars.findIndex(time => time <= at),
    iTime: (_, tf, shift) => context.bars[shift] || 0,
    PeriodSeconds: () => context.seconds,
    TimeToStruct: (timestamp, result) => {
      const date = new Date(timestamp * 1000);
      Object.assign(result, { year: date.getUTCFullYear(), mon: date.getUTCMonth() + 1,
        day: date.getUTCDate(), hour: date.getUTCHours(), min: date.getUTCMinutes(),
        sec: date.getUTCSeconds() });
      return true;
    },
    StructToTime: date => Date.UTC(date.year, date.mon - 1, date.day,
      date.hour, date.min, date.sec) / 1000,
  };
  vm.createContext(context);
  vm.runInContext(code, context);

  for (const [tf, seconds, latest, previous] of [
    [1, 86400, utc(2026, 12, 2), utc(2026, 12, 1)],
    [2, 604800, utc(2026, 12, 7), utc(2026, 11, 30)],
    [3, 2592000, utc(2026, 3, 1), utc(2026, 2, 1)],
  ]) {
    context.bars = [latest, previous];
    context.seconds = seconds;
    assert.equal(context.SwLastClosedShift(tf, latest), 1,
      "at the new bar open, use the just-closed bar");
    assert.equal(context.SwLastClosedShift(tf, latest + 60), 1,
      "the still-forming bar is never used");
  }
  context.bars = [utc(2026, 12, 4)];
  context.seconds = 86400;
  assert.equal(context.SwLastClosedShift(1, utc(2026, 12, 6)), -1,
    "without a following daily bar, do not guess a broker boundary");
}
