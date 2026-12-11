const fs = require("node:fs");
const assert = require("node:assert/strict");

function inlineModule(name) {
  const copies = [
    "MQL5/Indicators/Forex/silentwolfforex.mq5",
    "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
  ].map(path => {
    const indicator = fs.readFileSync(path, "utf8");
    const begin = `// BEGIN INLINE ${name}.mqh`;
    const end = `// END INLINE ${name}.mqh`;
    const start = indicator.indexOf(begin);
    const finish = indicator.indexOf(end);
    assert(start >= 0 && start === indicator.lastIndexOf(begin), `${path}: missing or duplicate ${begin}`);
    assert(finish > start && finish === indicator.lastIndexOf(end), `${path}: missing or duplicate ${end}`);
    const contentStart = indicator.indexOf("\n", start);
    assert(contentStart >= 0 && contentStart < finish, `${path}: invalid inline section`);
    return indicator.slice(contentStart + 1, finish);
  });
  assert.equal(copies[0], copies[1], `${name} inline copies differ`);
  return copies[0];
}

module.exports = inlineModule;
