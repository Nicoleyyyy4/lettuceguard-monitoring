import test from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import { Miniflare, Response, convertV4MiniflareOptions } from "miniflare";
import { fileURLToPath } from "node:url";

// This runs the Wrangler bundle in workerd with SQLite-backed DOs and real
// scheduled alarms. Every outbound request is intercepted; none reaches Google.
test("workerd executes Cron bootstrap, SQLite alarms, OAuth signing and FCM delivery", { timeout: 35_000 }, async () => {
  const { privateKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
    privateKeyEncoding: { type: "pkcs8", format: "pem" },
    publicKeyEncoding: { type: "spki", format: "pem" },
  });
  const nodes = new Map();
  const versions = new Map();
  const polls = [];
  const sends = [];
  let oauthCalls = 0;
  const device = "runtime_test_only";
  const response = (value, status = 200, headers = {}) =>
    new Response(JSON.stringify(value), { status, headers: { "content-type": "application/json", ...headers } });
  nodes.set(`deviceUsers/${device}`, { runtime_user: true });
  nodes.set(`deviceUsers/${device}/runtime_user`, true);
  nodes.set("users/runtime_user/fcmTokens", { local: { fid: "test-installation-only" } });
  nodes.set("users/runtime_user/fcmTokens/local", { fid: "test-installation-only" });

  const mf = new Miniflare(convertV4MiniflareOptions({
    name: "lettuceguard-runtime-test",
    modules: true,
    scriptPath: fileURLToPath(new URL("../.build/index.js", import.meta.url)),
    compatibilityDate: "2026-11-28",
    durableObjects: { MONITOR: { className: "MonitoringDurableObject", useSQLite: true } },
    bindings: {
      MONITOR_ENABLED: "true",
      FIREBASE_PROJECT_ID: "test-project",
      FIREBASE_DATABASE_URL: "https://test-project-default-rtdb.firebaseio.com",
      DEVICE_ID: device,
      POLL_INTERVAL_MS: "3000",
      GOOGLE_SERVICE_ACCOUNT_JSON: JSON.stringify({
        project_id: "test-project",
        client_email: "runtime@test-project.iam.gserviceaccount.com",
        private_key: privateKey,
        token_uri: "https://oauth2.googleapis.com/token",
      }),
    },
    outboundService: async (request) => {
      const url = new URL(request.url);
      if (url.hostname === "oauth2.googleapis.com") {
        const body = new URLSearchParams(await request.text());
        assert.equal(body.get("assertion").split(".").length, 3);
        oauthCalls++;
        return response({ access_token: "runtime-test-only", expires_in: 3600 });
      }
      assert.equal(request.headers.get("authorization"), "Bearer runtime-test-only");
      if (url.hostname === "fcm.googleapis.com") {
        sends.push(await request.json());
        return response({ name: "projects/test-project/messages/local-only" });
      }
      assert.equal(url.hostname, "test-project-default-rtdb.firebaseio.com");
      const path = decodeURIComponent(url.pathname.slice(1).replace(/\.json$/, ""));
      if (path === `devices/${device}/current`) {
        polls.push(Date.now());
        return response({ timestamp: Date.now(), airTemperature: 28, airHumidity: 65,
          waterTemperature: 20, ph: 6, tds: 700, waterLevel: { percentage: 80 }, sensorErrors: {} });
      }
      const etag = `"v${versions.get(path) ?? 0}"`;
      if (request.method === "GET") return response(nodes.get(path) ?? null, 200, { etag });
      if (request.method === "PUT") {
        const match = request.headers.get("if-match");
        if (match !== etag && !(match === "null_etag" && !nodes.has(path))) return response(null, 412);
        const value = await request.json();
        nodes.set(path, value);
        versions.set(path, (versions.get(path) ?? 0) + 1);
        return response(value);
      }
      throw new Error(`Unexpected intercepted method ${request.method}`);
    },
  }));
  try {
    await mf.ready;
    assert.equal((await mf.dispatchFetch("http://localhost/bootstrap", { method: "POST" })).status, 404);
    const entry = await mf.getWorker();
    await entry.scheduled({ cron: "* * * * *", scheduledTime: Date.now() });
    const deadline = Date.now() + 20_000;
    while (sends.length === 0 && Date.now() < deadline) await new Promise((resolve) => setTimeout(resolve, 200));
    assert.ok(polls.length >= 3, `actual alarm polls: ${polls.length}`);
    assert.equal(oauthCalls, 1, "OAuth access token is cached across alarms");
    assert.equal(sends.length, 1);
    assert.equal(sends[0].message.fid, "test-installation-only");
    assert.equal(nodes.get(`devices/${device}/alerts/air_temperature/state`).latestEvent.temperatureLevel, "high");
    assert.ok(polls[1] - polls[0] >= 2500);
    assert.ok(polls[2] - polls[1] < 12_000);
    console.log(JSON.stringify({ runtimePolls: polls.length, alarmGapsMs: polls.slice(1).map((time, i) => time - polls[i]), oauthCalls, fcmAcceptedByMock: sends.length }));
  } finally {
    await mf.dispose();
  }
});
