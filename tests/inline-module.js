const fs = require("node:fs");
const assert = require("node:assert/strict");

function inlineModule(name) {
  const include = `#include "../../Include/SilentWolf/${name}.mqh"`;
  const indicatorPaths = [
    "MQL5/Indicators/Forex/silentwolfforex.mq5",
    "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
  ];
  for (const path of indicatorPaths) {
    const indicator = fs.readFileSync(path, "utf8");
    assert.equal(indicator.split(include).length - 1, 1, `${path}: expected one ${include}`);
    assert(!indicator.includes(`// BEGIN INLINE ${name}.mqh`), `${path}: ${name} must have one source of truth`);
  }
  return fs.readFileSync(`MQL5/Include/SilentWolf/${name}.mqh`, "utf8");
}

module.exports = inlineModule;
