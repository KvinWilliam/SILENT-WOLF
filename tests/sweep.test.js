const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");

function extract(source, name, returnType = "string") {
  const start = source.indexOf(`${returnType} ${name}(`);
  assert(start >= 0, `${name} missing`);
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
  const barEndCode = extract(source, "SignalBarEndTime", "datetime")
    .replace("datetime SignalBarEndTime(const datetime barOpen, const int shift, const int barCount)",
      "function SignalBarEndTime(barOpen, shift, barCount)")
    .replace("MqlDateTime parts;", "let parts = {};")
    .replace("MqlDateTime nextParts;", "let nextParts = {};")
    .replace(/\(double\)/g, "")
    .replace(/\(datetime\)/g, "")
    .replace(/\b(?:datetime|int)\s+/g, "let ");
  const endTime = {
    PERIOD_MN1: 43200, PERIOD_D1: 1440, PERIOD_W1: 10080,
    _Period: 43200, _Symbol: "TEST",
    PeriodSeconds: period => period === 43200 ? 2592000 : period === 1440 ? 86400 : 604800,
    TimeToStruct: (value, result) => Object.assign(result, {
      year: new Date(value * 1000).getUTCFullYear(),
      mon: new Date(value * 1000).getUTCMonth() + 1,
      day: new Date(value * 1000).getUTCDate(),
      hour: new Date(value * 1000).getUTCHours(),
      min: new Date(value * 1000).getUTCMinutes(),
      sec: new Date(value * 1000).getUTCSeconds(),
    }) && true,
    StructToTime: parts => Date.UTC(parts.year, parts.mon - 1, parts.day,
      parts.hour, parts.min, parts.sec) / 1000,
    iTime: () => 0, MathAbs: Math.abs,
  };
  vm.createContext(endTime);
  vm.runInContext(barEndCode, endTime);
  const monthOpen = Date.UTC(2024, 0, 1) / 1000;
  assert.equal(endTime.SignalBarEndTime(monthOpen, 1, 1),
    Date.UTC(2024, 1, 1) / 1000, "indicator MN1 boundary uses the calendar month");
  assert.equal(endTime.SignalBarEndTime(monthOpen, 1, 5),
    Date.UTC(2024, 5, 1) / 1000, "multiple monthly bars use calendar months");
  endTime._Period = endTime.PERIOD_D1;
  endTime.iTime = () => monthOpen + 23 * 3600;
  assert.equal(endTime.SignalBarEndTime(monthOpen, 1, 1), monthOpen + 23 * 3600,
    "indicator respects an adjacent broker D1 boundary");
  endTime.iTime = () => monthOpen + 3 * 86400;
  assert.equal(endTime.SignalBarEndTime(monthOpen, 1, 1), monthOpen + 86400,
    "indicator does not stretch a Friday D1 candle across the weekend");

}
