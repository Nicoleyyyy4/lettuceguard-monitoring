// Owner-run, READ ONLY. Uses an approved existing service-account key file.
// Only aggregate sizes are printed; no key, bearer token, UID or readings.
import { readFile } from "node:fs/promises";
import { webcrypto } from "node:crypto";
import { testing } from "../src/index.mjs";
globalThis.crypto ??= webcrypto;

async function main() {
  const keyFile = process.env.GOOGLE_APPLICATION_CREDENTIALS;
  if (!keyFile) throw new Error("Set GOOGLE_APPLICATION_CREDENTIALS to an owner-approved key file outside the repository.");
  const env = JSON.parse(await readFile(new URL("../wrangler.jsonc", import.meta.url), "utf8")).vars;
  const config = testing.readConfig(env);
  const account = testing.parseServiceAccount(await readFile(keyFile, "utf8"));
  if (account.project_id !== config.projectId) throw new Error("service_account_project_mismatch");
  const assertion = await testing.createServiceAssertion(account, Date.now());
  const oauth = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST", headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!oauth.ok) throw new Error(`oauth_http_${oauth.status}`);
  const { access_token: token } = await oauth.json();
  if (typeof token !== "string") throw new Error("oauth_response_invalid");
  const sizes = [];
  async function read(path, label, query = "") {
    const result = await fetch(testing.databaseUrl(config, path) + query, {
      headers: { authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(10_000),
    });
    if (!result.ok) throw new Error(`rtdb_get_http_${result.status}`);
    const raw = await result.text();
    const bytes = Buffer.byteLength(raw);
    sizes.push({ label, payloadBytes: bytes });
    return { value: JSON.parse(raw), bytes };
  }
  const root = `devices/${config.deviceId}`;
  const current = await read(`${root}/current`, "current");
  if (current.value === null) throw new Error("current_snapshot_missing");
  if (!current.value || Array.isArray(current.value) || typeof current.value !== "object") throw new Error("current_snapshot_missing_or_invalid");
  const temperature = await read(`${root}/alerts/air_temperature/state`, "temperatureState");
  const system = await read(`${root}/alerts/system_state`, "systemState");
  // One GET plus one successful PUT response echo per detector state, on a
  // fresh sample. This estimates current shapes; it is not a usage meter.
  let perPollBytes = current.bytes + 2 * temperature.bytes + 2 * system.bytes;
  let perPollRequests = 5;
  const event = temperature.value?.latestEvent;
  if (event) {
    perPollBytes += (await read(`${root}/alerts/air_temperature/events/${event.id}`, "temperatureEvent")).bytes;
    perPollRequests++;
    if (event.isResolved !== true) {
      perPollBytes += (await read(`deviceUsers/${config.deviceId}`, "assignments")).bytes;
      for (const kind of ["ack_requests", "presentation_requests"]) {
        perPollBytes += (await read(`${root}/alerts/air_temperature/${kind}/${event.id}`, kind)).bytes;
      }
      perPollRequests += 3;
    }
  }
  for (const entry of Object.values(system.value?.active ?? {}).filter(Boolean)) {
    perPollBytes += (await read(`${root}/alerts/events/${entry.id}`, "systemEvent")).bytes;
    perPollRequests++;
  }
  const history = await read(`${root}/history`, "appHistory100", '?orderBy=%22%24key%22&limitToLast=100');
  const temperatureEvents = await read(`${root}/alerts/air_temperature/events`, "appTemperatureEvents50", '?orderBy=%22%24key%22&limitToLast=50');
  const systemEvents = await read(`${root}/alerts/events`, "appSystemEvents100", '?orderBy=%22%24key%22&limitToLast=100');
  const polls = 864_000; // nominal three-second cadence for 30 days
  const requestOverhead = 500; // model assumption, not measured wire bytes
  const handshake = 3500; // Firebase's documented approximate initial TLS cost
  const retryMultiplier = 1.2;
  const scenarios = [0, 0.01, 1].map((newConnectionFraction) => ({
    newConnectionFraction,
    workerMonthlyGBWith20PercentReserve: Number((retryMultiplier * polls * (perPollBytes + perPollRequests * (requestOverhead + handshake * newConnectionFraction)) / 1e9).toFixed(3)),
  }));
  console.log(JSON.stringify({
    measuredAt: new Date().toISOString(), readOnly: true, sizes, perPollRequests, perPollPayloadBytes: perPollBytes,
    stateShapeIncomplete: !temperature.value || !system.value,
    assumptions: { days: 30, pollMs: 3000, responseOverheadBytes: requestOverhead, tlsHandshakeBytes: handshake, retryMultiplier },
    workerScenarios: scenarios,
    appMonthlyPayloadGBIfOpen24x7: Number(((polls * current.bytes + 86400 * (history.bytes + temperatureEvents.bytes + 2 * systemEvents.bytes + temperature.bytes)) / 1e9).toFixed(3)),
    limitations: "Current shapes only. App overhead, firmware write responses, FCM/receipt/action traffic, event growth, other clients and console traffic must be added. Firebase Usage is authoritative; account plans were not verified.",
  }, null, 2));
}
main().catch((error) => {
  if (error.message === "current_snapshot_missing") {
    console.error("current_snapshot_missing: the configured device has no uploaded current snapshot. Verify device authentication, identity mapping and rules; the first successful firmware upload creates the path. No records were created by this script.");
    process.exitCode = 1;
    return;
  }
  console.error(/^[a-z_]+(?:_\d+)?$/.test(error.message) ? error.message : "Bandwidth measurement failed; check local key path and approved permissions. No credential content is printed.");
  process.exitCode = 1;
});
