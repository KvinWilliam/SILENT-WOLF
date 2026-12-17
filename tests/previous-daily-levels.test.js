const vm = require("node:vm");
const assert = require("node:assert/strict");

const inlineModule = require("./inline-module");

const source = inlineModule("SilentWolfPreviousDailyLevels").replace(/\r\n/g, "\n");
const code = source.replace(/^#.*$/gm, "")
  .replace(/bool SwSetPreviousDailyLevel\(const string name, const double price,\s*const bool liquidated\)/,
    "function SwSetPreviousDailyLevel(name, price, liquidated)")
  .replace(/bool SwSetPreviousDailyVerticalMarker\(const string name,\s*const datetime previousDailyTime\)/,
    "function SwSetPreviousDailyVerticalMarker(name, previousDailyTime)")
  .replace(/void SwUpdatePreviousDailyLevels\(const string prefix, const ENUM_TIMEFRAMES period\)/,
    "function SwUpdatePreviousDailyLevels(prefix, period)")
  .replace(/void SwDeletePreviousDailyLevels\(const string prefix\)/,
    "function SwDeletePreviousDailyLevels(prefix)")
  .replace("MqlRates daily[];", "let daily = [];")
  .replace(/ObjectGetInteger\(0,\s*name,\s*OBJPROP_TYPE,\s*0,\s*type\)/g,
    "(type = objects.get(name).type, true)")
  .replace("string names[4] = {prefix + \"High\", prefix + \"Low\", prefix + \"Midpoint\",\n                      prefix + \"PreviousDaily\"};",
    "let names = [prefix + \"High\", prefix + \"Low\", prefix + \"Midpoint\", prefix + \"PreviousDaily\"];")
  .replace(/\b(?:string|int|bool|long|double|datetime)\s+/g, "let ");

const objects = new Map();
const logs = [];
const context = {
  objects,
  logs,
  _Symbol: "EURUSD",
  PERIOD_D1: 1, PERIOD_W1: 2, PERIOD_MN1: 3,
  copiedPeriods: [],
  OBJ_HLINE: 1,
  OBJ_VLINE: 2,
  OBJPROP_TYPE: "type",
  OBJPROP_PRICE: "price",
  OBJPROP_TIME: "time",
  OBJPROP_COLOR: "color",
  OBJPROP_STYLE: "style",
  OBJPROP_WIDTH: "width",
  OBJPROP_HIDDEN: "hidden",
  OBJPROP_SELECTABLE: "selectable",
  OBJPROP_SELECTED: "selected",
  STYLE_DOT: "dot",
  clrSilver: "silver",
  clrRed: "red",
  clrBlue: "blue",
  EMPTY_VALUE: Infinity,
  day: [
    { time: 50, high: 112, low: 105 },
    { time: 40, high: 110, low: 100 },
  ],
  ArraySize: values => values.length,
  ArraySetAsSeries: () => {},
  ResetLastError: () => {},
  GetLastError: () => 1,
  CopyRates: (_symbol, _period, _start, _count, output) => {
    context.copiedPeriods.push(_period);
    output.push(...context.day);
    return context.day.length;
  },
  MathIsValidNumber: Number.isFinite,
  EnumToString: String,
  ObjectFind: (_chart, name) => objects.has(name) ? 0 : -1,
  ObjectCreate: (_chart, name, type, _window, time, price) => {
    objects.set(name, { type, time, price });
    return true;
  },
  ObjectGetInteger: () => true,
  ObjectSetDouble: (_chart, name, property, value) => {
    objects.get(name)[property] = value;
    return true;
  },
  ObjectSetInteger: (_chart, name, property, value) => {
    logs.push(`${name}:${property}=${value}`);
    objects.get(name)[property] = value;
    return true;
  },
  ObjectDelete: (_chart, name) => objects.delete(name),
  Print: (...parts) => logs.push(parts.join("")),
};
vm.createContext(context);
vm.runInContext(code, context);

context.SwUpdatePreviousDailyLevels("test_", context.PERIOD_D1);
assert.deepEqual(
  [...objects].filter(([name]) => name !== "test_PreviousDaily")
    .map(([name, line]) => [name, line.price, line.color, line.style]),
  [
    ["test_High", 110, "red", "dot"],
    ["test_Low", 100, "blue", "dot"],
    ["test_Midpoint", 105, "red", "dot"],
  ],
  "previous high, low, and midpoint reflect today's D1 liquidations",
);
assert([...objects].filter(([name]) => name !== "test_PreviousDaily")
  .every(([, line]) => line.type === context.OBJ_HLINE));
assert.equal(objects.get("test_PreviousDaily").type, context.OBJ_VLINE);
assert.equal(objects.get("test_PreviousDaily").time, 40);
assert.equal(objects.get("test_PreviousDaily").style, "dot");
assert.equal(objects.get("test_PreviousDaily").color, "silver");
assert([...objects.values()].every(line =>
  line.hidden === true && line.selectable === false && line.selected === false && line.width === 1));

context.day = [
  { time: 150, high: 109, low: 106 },
  { time: 100, high: 112, low: 95 },
];
context.SwUpdatePreviousDailyLevels("test_", context.PERIOD_D1);
assert.equal(objects.get("test_High").color, "blue");
assert.equal(objects.get("test_Low").color, "blue");
assert.equal(objects.get("test_Midpoint").color, "blue");
assert.equal(objects.get("test_PreviousDaily").time, 100);

context.day = [{time: 300, high: 119, low: 105}, {time: 200, high: 120, low: 100}];
objects.set("week_Midpoint", {type: context.OBJ_HLINE});
context.SwUpdatePreviousDailyLevels("week_", context.PERIOD_W1);
context.day = [{time: 500, high: 150, low: 90}, {time: 400, high: 140, low: 95}];
objects.set("month_Midpoint", {type: context.OBJ_HLINE});
context.SwUpdatePreviousDailyLevels("month_", context.PERIOD_MN1);
assert.deepEqual(context.copiedPeriods, [context.PERIOD_D1, context.PERIOD_D1, context.PERIOD_W1, context.PERIOD_MN1]);
assert.equal(objects.get("week_High").color, "blue");
assert.equal(objects.has("week_Midpoint"), false);
assert.equal(objects.has("month_Midpoint"), false);
assert.equal(objects.get("week_PreviousDaily").time, 200);
assert.equal(objects.get("month_High").color, "red");
assert.equal(objects.get("month_Low").color, "red");
assert.equal(objects.get("month_PreviousDaily").time, 400);
assert.equal(objects.get("test_PreviousDaily").time, 100, "timeframes use independent objects");
assert.equal(objects.get("test_Midpoint").color, "blue", "the daily midpoint remains visible");
objects.set("week_Midpoint", {type: context.OBJ_HLINE});
context.day = [];
context.SwUpdatePreviousDailyLevels("week_", context.PERIOD_W1);
assert.equal(objects.has("week_Midpoint"), false, "obsolete weekly midpoint is removed even without rates");
context.SwDeletePreviousDailyLevels("week_");
context.SwDeletePreviousDailyLevels("month_");
context.SwDeletePreviousDailyLevels("test_");
assert.equal(objects.size, 0);
