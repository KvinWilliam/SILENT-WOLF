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
    // La publication des niveaux vit desormais dans SwPublishSignalLevels, que
    // SwPublishReplayBar appelle et que l'instance du graphique appelle aussi :
    // la tranche traduite part donc de cette fonction.
    const replayStart = source.indexOf("void SwPublishSignalLevels(");
    const replayEnd = source.indexOf("\ndatetime SwElderPowerSignalTime", replayStart);
    assert(formulaStart >= 0 && formulaEnd > formulaStart && replayStart > formulaEnd && replayEnd > replayStart);
    const formula = source.slice(formulaStart, formulaEnd)
      .replace("bool SwForceExitSignal(", "function SwForceExitSignal(")
      .replace(/\bconst (?:int|double)\s+/g, "");
    const replay = source.slice(replayStart, replayEnd)
      .replace(/void SwPublishSignalLevels\([\s\S]*?\)\n\{/,
        "function SwPublishSignalLevels(index, direction, signalReady, entryPrice," +
        " stopPrice, targetPrice)\n{")
      .replace(/void SwPublishReplayBar\([\s\S]*?\)\n\{/,
        "function SwPublishReplayBar(index, barTime, direction, signalReady, entryPrice, stopPrice, targetPrice, previous)\n{")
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
      SignalEntryBuffer: [], SignalStopBuffer: [], SignalTargetBuffer: [],
      SignalDirectionBuffer: [], MathIsValidNumber: Number.isFinite,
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
    c.SwPublishReplayBar(4, 100, -1, true, 1.0, 1.2, 0.6, previous);
    assert.equal(c.BullishBuffer[4], undefined, "startup history is used only as a reference");
    assert.equal(c.SignalDirectionBuffer[4], undefined, "no level is published before the replay start");
    assert.deepEqual(previous, {time: 100, direction: -1, known: true});
    c.values = {"0:4": -1, "1:4": -1, "0:3": 1};
    c.SwPublishReplayBar(3, 200, 1, true, 2.0, 1.8, 2.4, previous);
    assert.equal(c.BullishBuffer[3], 1);
    assert.equal(c.SignalEntryBuffer[3], 2.0, "the EA reads the confirmation close as entry");
    assert.equal(c.SignalStopBuffer[3], 1.8);
    assert.equal(c.SignalTargetBuffer[3], 2.4);
    assert.equal(c.SignalDirectionBuffer[3], 1);
    assert.equal(c.SignalReadyBuffer[3], 1);
    assert.equal(c.ForceExitBuffer[3], -1, "an opposite buy exits the tracked sell");
    assert.equal(c.ForceExitReadyBuffer[3], 1);
    c.values = {"0:3": 1, "1:3": 1};
    c.SwPublishReplayBar(2, 300, -1, true, 3.0, 3.2, 2.6, previous);
    assert.equal(c.BearishBuffer[2], 1);
    assert.equal(c.SignalDirectionBuffer[2], -1);
    assert.equal(c.SignalStopBuffer[2], 3.2, "a sell stop sits above the entry");
    assert.equal(c.ForceExitReadyBuffer[2], 0, "missing FI delays the exit without suppressing the entry");
    assert.equal(c.ForceExitBuffer[2], Infinity);
    assert.equal(previous.time, 300);
    assert(c.warnings.length > 0);

    const retry = {time: 200, direction: 1, known: true};
    c.values["0:2"] = -1;
    c.SwPublishReplayBar(2, 300, -1, true, 3.0, 3.2, 2.6, retry);
    assert.equal(c.ForceExitBuffer[2], 1, "historical retry reconstructs the exit");
    assert.equal(c.ForceExitReadyBuffer[2], 1);
    c.SwPublishReplayBar(1, 400, 0, false, Infinity, Infinity, Infinity, retry);
    assert.equal(c.SignalReadyBuffer[1], 0);
    assert.equal(c.ForceExitReadyBuffer[1], 0);
    assert.equal(c.SignalDirectionBuffer[1], Infinity, "no signal publishes no level");
    assert.equal(retry.known, false);
    c.SwPublishReplayBar(1, 400, 1, true, 5.0, 4.5, 6.0, retry);
    assert.equal(c.SignalReadyBuffer[1], 1);
    assert.equal(c.ForceExitReadyBuffer[1], 0, "an unknown previous signal cannot invent an exit");
    assert.equal(c.SignalEntryBuffer[1], 5.0);
    assert.equal(retry.known, true);

    // Les quatre niveaux partent ensemble ou pas du tout : une cible
    // incalculable ne doit pas livrer a l'EA une entree sans cible, mais ne
    // doit pas non plus effacer le signal lui-meme, qui reste alerte.
    c.SwPublishReplayBar(1, 400, 1, true, 5.0, 4.5, Infinity, retry);
    assert.equal(c.BullishBuffer[1], 1, "an unusable target still leaves the entry signal");
    for (const buffer of ["SignalEntryBuffer", "SignalStopBuffer", "SignalTargetBuffer", "SignalDirectionBuffer"])
      assert.equal(c[buffer][1], Infinity, `${buffer} must stay empty when one level is missing`);
    // Un stop du mauvais cote de l'entree est refuse de la meme facon.
    c.SwPublishReplayBar(1, 400, 1, true, 5.0, 5.5, 6.0, retry);
    assert.equal(c.SignalDirectionBuffer[1], Infinity, "a buy stop above the entry publishes nothing");

    assert.equal(c.SwForceExitSignal(1, 1, 1, -1, -1), true);
    assert.equal(c.SwForceExitSignal(-1, -1, -1, 1, 1), true);
    for (const values of [[-1, 0, -1, 1, 1], [-1, -1, 0, 1, 1], [-1, -1, -1, 1, 0]])
      assert.equal(c.SwForceExitSignal(...values), false, "neutral FI never produces an exit");
  });
}
