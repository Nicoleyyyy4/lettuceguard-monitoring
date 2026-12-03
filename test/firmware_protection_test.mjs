import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";

const source = readFileSync(new URL("../firmware/lettuce_guard_esp32/lettuce_guard_esp32.ino", import.meta.url), "utf8").replace(/\r\n/g, "\n");
const expected = JSON.parse(readFileSync(new URL("firmware_protected_regions.json", import.meta.url), "utf8"));
test("hardware, pump logic, measurement algorithms and telemetry formulas retain pre-task bytes", () => {
  for (const [name, region] of Object.entries(expected)) {
    assert.ok(source.includes(region.start));
    let part = source.slice(source.indexOf(region.start), region.end ? source.indexOf(region.end, source.indexOf(region.start)) : undefined);
    if (name === "telemetryFieldsAndFormulas") part = part.replace(/  if \(doc\.overflowed\(\)\) \{[\s\S]*?\n  \}\n/, "");
    assert.equal(createHash("sha256").update(part).digest("hex"), region.hash, name);
  }
  assert.match(source, /const char\* DEVICE_ID = "lettuceguard_node_01"/);
  assert.match(source, /SAMPLE_INTERVAL_MS = 3000/);
  assert.match(source, /HISTORY_INTERVAL_MS = 300000/);
});
