const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  test(`${path}: replayed FI exits use consecutive confirmed entries`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    const formulaStart = source.indexOf("bool SwForceExitSignal(");
    const formulaEnd = source.indexOf("\nbool SwPrepareForceExitHandles()", formulaStart);
    const replayStart = source.indexOf("void SwPublishReplayBar(");
    const replayEnd = source.indexOf("\ndatetime SwElderPowerSignalTime", replayStart);
    assert(formulaStart >= 0 && formulaEnd > formulaStart && replayStart > formulaEnd && replayEnd > replayStart);
    const formula = source.slice(formulaStart, formulaEnd)
      .replace("bool SwForceExitSignal(", "function SwForceExitSignal(")
      .replace(/\bconst (?:int|double)\s+/g, "");
    const replay = source.slice(replayStart, replayEnd)
      .replace(/void SwPublishReplayBar\([\s\S]*?\)\n\{/, "function SwPublishReplayBar(index, barTime, direction, signalReady, previous)\n{")
      .replace(/\bpreviousTime\b/g, "previous.time")
      .replace(/\bpreviousDirection\b/g, "previous.direction")
      .replace(/\bpreviousKnown\b/g, "previous.known")
      .replace(/\(double\)/g, "")
      .replace(/\b(?:int|double|bool)\s+/g, "let ")
      .replace(/SwRead\(SwForceIndex\[(\d)\], (previousShift|index), (\w+)\)/g,
        "read($1, $2, value => $3 = value)");
    const c = {
      InpInternalReplayFrom: 200, EMPTY_VALUE: Infinity, _Symbol: "TEST", _Period: 1,
      SwForceIndex: [0, 1], BullishBuffer: [], BearishBuffer: [], SignalReadyBuffer: [],
      ForceExitBuffer: [], ForceExitReadyBuffer: [], warnings: [], values: {},
      iBarShift: (_symbol, _period, time) => ({100: 4, 200: 3, 300: 2, 400: 1})[time] || -1,
      SwPrepareForceExitHandles: () => true,
      ReportContextIssue: message => c.warnings.push(message),
      read: (handle, shift, assign) => {
        const key = `${handle}:${shift}`;
        if (!(key in c.values)) return false;
        assign(c.values[key]);
        return true;
      },
    };
    vm.createContext(c);
    vm.runInContext(formula + replay, c);
    const previous = {time: 0, direction: 0, known: true};
    c.SwPublishReplayBar(4, 100, -1, true, previous);
    assert.equal(c.BullishBuffer[4], undefined, "startup history is used only as a reference");
    assert.deepEqual(previous, {time: 100, direction: -1, known: true});
    c.values = {"0:4": -1, "1:4": -1, "0:3": 1};
    c.SwPublishReplayBar(3, 200, 1, true, previous);
    assert.equal(c.BullishBuffer[3], 1);
    assert.equal(c.SignalReadyBuffer[3], 1);
    assert.equal(c.ForceExitBuffer[3], -1, "an opposite buy exits the tracked sell");
    assert.equal(c.ForceExitReadyBuffer[3], 1);
    c.values = {"0:3": 1, "1:3": 1};
    c.SwPublishReplayBar(2, 300, -1, true, previous);
    assert.equal(c.BearishBuffer[2], 1);
    assert.equal(c.ForceExitReadyBuffer[2], 0, "missing FI delays the exit without suppressing the entry");
    assert.equal(c.ForceExitBuffer[2], Infinity);
    assert.equal(previous.time, 300);
    assert(c.warnings.length > 0);

    const retry = {time: 200, direction: 1, known: true};
    c.values["0:2"] = -1;
    c.SwPublishReplayBar(2, 300, -1, true, retry);
    assert.equal(c.ForceExitBuffer[2], 1, "historical retry reconstructs the exit");
    assert.equal(c.ForceExitReadyBuffer[2], 1);
    c.SwPublishReplayBar(1, 400, 0, false, retry);
    assert.equal(c.SignalReadyBuffer[1], 0);
    assert.equal(c.ForceExitReadyBuffer[1], 0);
    assert.equal(retry.known, false);
    c.SwPublishReplayBar(1, 400, 1, true, retry);
    assert.equal(c.SignalReadyBuffer[1], 1);
    assert.equal(c.ForceExitReadyBuffer[1], 0, "an unknown previous signal cannot invent an exit");
    assert.equal(retry.known, true);

    assert.equal(c.SwForceExitSignal(1, 1, 1, -1, -1), true);
    assert.equal(c.SwForceExitSignal(-1, -1, -1, 1, 1), true);
    for (const values of [[-1, 0, -1, 1, 1], [-1, -1, 0, 1, 1], [-1, -1, -1, 1, 0]])
      assert.equal(c.SwForceExitSignal(...values), false, "neutral FI never produces an exit");
  });
}
