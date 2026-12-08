import test from "node:test";
import assert from "node:assert/strict";
import { webcrypto } from "node:crypto";
import worker, { MonitoringDurableObject, testing as helpers } from "../src/index.mjs";

globalThis.crypto ??= webcrypto;

class MemoryStorage {
  values = new Map();
  alarmTime = null;

  async get(key) { return this.values.get(key); }
  async put(key, value) { this.values.set(key, structuredClone(value)); }
  async delete(key) { return this.values.delete(key); }
  async getAlarm() { return this.alarmTime; }
  async setAlarm(time) { this.alarmTime = time; }
  async deleteAlarm() { this.alarmTime = null; }
}

function response(value, status = 200, headers = {}) {
  const allHeaders = new Headers(headers);
  if (!allHeaders.has("content-type")) allHeaders.set("content-type", "application/json");
  return new Response(JSON.stringify(value), { status, headers: allHeaders });
}

function makeRtdb(fetchLog = []) {
  const values = new Map();
  const versions = new Map();
  const etag = (path) => versions.has(path) ? `"v${versions.get(path)}"` : "null_etag";
  const pathFor = (url) => decodeURIComponent(new URL(url).pathname.replace(/^\//, "").replace(/\.json$/, ""));
  const getNode = (path) => {
    if (values.has(path)) return values.get(path);
    const parts = path.split("/");
    for (let length = parts.length - 1; length > 0; length--) {
      const parent = parts.slice(0, length).join("/");
      if (values.has(parent)) {
        let value = values.get(parent);
        for (const key of parts.slice(length)) value = value?.[key];
        return value ?? null;
      }
    }
    const prefix = `${path}/`;
    const descendants = [...values.entries()].filter(([key]) => key.startsWith(prefix));
    if (descendants.length === 0) return null;
    const result = {};
    for (const [key, value] of descendants) {
      const relative = key.slice(prefix.length).split("/");
      let node = result;
      for (const segment of relative.slice(0, -1)) node = node[segment] ??= {};
      node[relative.at(-1)] = value;
    }
    return result;
  };
  const fetcher = async (input, init = {}) => {
    const url = String(input);
    const method = init.method ?? "GET";
    fetchLog.push({ url, method, body: init.body ? JSON.parse(init.body) : null });
    if (url.startsWith("https://fcm.googleapis.com/")) {
      return response({ name: "projects/test/messages/mock" });
    }
    const path = pathFor(url);
    if (method === "GET") {
      return response(getNode(path), 200,
        init.headers?.["X-Firebase-ETag"] ? { etag: etag(path) } : {});
    }
    if (method === "PUT") {
      if ((init.headers?.["if-match"] ?? "null_etag") !== etag(path)) return response(values.get(path) ?? null, 412, { etag: etag(path) });
      values.set(path, JSON.parse(init.body));
      versions.set(path, (versions.get(path) ?? 0) + 1);
      return response(values.get(path));
    }
    if (method === "DELETE") {
      values.delete(path);
      versions.set(path, (versions.get(path) ?? 0) + 1);
      return response(null);
    }
    throw new Error(`Unexpected mock method ${method}`);
  };
  return { values, fetcher };
}

function testEnv(fetcher, deviceId = "lettuceguard_node_01") {
  return {
    MONITOR_ENABLED: "true",
    FIREBASE_PROJECT_ID: "test-project",
    FIREBASE_DATABASE_URL: "https://test-project-default-rtdb.firebaseio.com",
    DEVICE_ID: deviceId,
    POLL_INTERVAL_MS: "3000",
    FETCH: fetcher,
  };
}

test("validates Firebase REST configuration and poll bounds without exposing credentials", () => {
  assert.equal(helpers.readConfig(testEnv(async () => {})).deviceId, "lettuceguard_node_01");
  assert.throws(() => helpers.readConfig({ ...testEnv(async () => {}), FIREBASE_DATABASE_URL: "http://test.firebaseio.com" }), /firebase_database_url_invalid/);
  assert.throws(() => helpers.readConfig({ ...testEnv(async () => {}), DEVICE_ID: "../other" }), /firebase_project_or_device_id_invalid/);
  assert.equal(helpers.boundedPollInterval("3000"), 3000);
  assert.equal(helpers.boundedPollInterval("1"), 2500);
  assert.equal(helpers.boundedPollInterval("999999"), 10000);
  assert.throws(() => helpers.readConfig({ ...testEnv(async () => {}), FIREBASE_DATABASE_URL: "https://user:password@test.firebaseio.com" }), /firebase_database_url_invalid/);
});

async function authorizedMonitor(fetcher) {
  const storage = new MemoryStorage();
  await storage.put("google_oauth_token_v1", { accessToken: "test-access", expiresAt: Date.now() + 3_600_000 });
  const env = testEnv(fetcher);
  return { storage, monitor: new MonitoringDurableObject({ storage }, env), config: helpers.readConfig(env) };
}

function sample(extra = {}) {
  return { timestamp: Date.now(), airTemperature: 22, waterTemperature: 20,
    ph: 6, waterLevel: { percentage: 80 }, sensorErrors: {}, ...extra };
}

test("revoked assignments and removed registrations cannot receive queued notifications", async () => {
  for (const revokeAssignment of [true, false]) {
    const log = [];
    const mock = makeRtdb(log);
    mock.values.set("deviceUsers/lettuceguard_node_01", { assigned: true });
    mock.values.set("users/assigned/fcmTokens/key", { fid: "local-installation" });
    const { monitor, config } = await authorizedMonitor(mock.fetcher);
    await monitor.beginDelivery(config, "test-access", { id: "event", revision: 1, deviceId: config.deviceId, severity: "warning", title: "test", message: "test" });
    if (revokeAssignment) mock.values.set("deviceUsers/lettuceguard_node_01", { assigned: false });
    else mock.values.delete("users/assigned/fcmTokens/key");
    await monitor.resumePendingDelivery(config, "test-access");
    assert.equal(log.filter((entry) => entry.url.startsWith("https://fcm.googleapis.com/")).length, 0);
  }
});

test("background payloads use versioned channels and matching original audible resources", async () => {
  for (const severity of ['warning', 'critical', 'emergency']) {
    const log = [];
    const mock = makeRtdb(log);
    mock.values.set('deviceUsers/lettuceguard_node_01', { assigned: true });
    mock.values.set('users/assigned/fcmTokens/key', { fid: 'installation' });
    const { monitor, config } = await authorizedMonitor(mock.fetcher);
    await monitor.beginDelivery(config, 'test-access', { id: severity, revision: 1,
      deviceId: config.deviceId, severity, title: 'test', message: 'test' });
    await monitor.resumePendingDelivery(config, 'test-access');
    const sent = log.find((entry) => entry.url.startsWith('https://fcm.googleapis.com/')).body.message;
    assert.equal(sent.android.notification.channel_id, `lettuceguard_${severity}_alerts_v2`);
    assert.equal(sent.android.notification.sound, `lg_${severity}`);
    assert.equal(sent.android.notification.default_vibrate_timings, true);
    assert.match(sent.android.ttl, /^([1-9]|[12][0-9]|30)s$/);
  }
});

test('expired, recovered and acknowledged queued alarms never reach FCM', async () => {
  for (const reason of ['expired', 'resolved', 'acknowledged']) {
    const log = [];
    const mock = makeRtdb(log);
    mock.values.set('deviceUsers/lettuceguard_node_01', { assigned: true });
    mock.values.set('users/assigned/fcmTokens/key', { fid: 'installation' });
    const { monitor, config, storage } = await authorizedMonitor(mock.fetcher);
    const alert = { id: reason, revision: 1, deviceId: config.deviceId,
      alertType: 'air_temperature', severity: 'critical', title: 'test', message: 'test',
      readingTimestamp: Date.now() - (reason === 'expired' ? 31000 : 0) };
    mock.values.set(`devices/${config.deviceId}/alerts/air_temperature/events/${reason}`,
      { ...alert, isResolved: reason === 'resolved', isAcknowledged: reason === 'acknowledged' });
    await monitor.beginDelivery(config, 'test-access', alert);
    await monitor.resumePendingDelivery(config, 'test-access');
    assert.equal(log.filter((entry) => entry.url.startsWith('https://fcm.googleapis.com/')).length, 0);
    assert.equal(await storage.get('pending_fcm_delivery_v1'), undefined);
    assert.equal(mock.values.get(`devices/${config.deviceId}/alerts/notificationReceipts/${reason}_1`).status,
      reason === 'expired' ? 'expired' : 'cancelled');
  }
});

test("registration contents cannot redirect invalid-token cleanup to another user", async () => {
  const log = [];
  const mock = makeRtdb(log);
  mock.values.set("deviceUsers/lettuceguard_node_01", { assigned: true });
  mock.values.set("users/assigned/fcmTokens/actual", { fid: "invalid-installation", uid: "victim", key: "other" });
  const fetcher = (url, init) => String(url).startsWith("https://fcm.googleapis.com/")
    ? response({ error: { details: [{ errorCode: "UNREGISTERED" }] } }, 404)
    : mock.fetcher(url, init);
  const { monitor, config } = await authorizedMonitor(fetcher);
  await monitor.beginDelivery(config, "test-access", { id: "event", revision: 1, deviceId: config.deviceId, severity: "warning", title: "test", message: "test" });
  await monitor.resumePendingDelivery(config, "test-access");
  const deleted = log.filter((entry) => entry.method === "DELETE");
  assert.equal(deleted.length, 1);
  assert.match(deleted[0].url, /users\/assigned\/fcmTokens\/actual.json$/);
  assert.equal(log.some((entry) => entry.url.includes("users/victim/")), false);
});

test("simultaneous conditions are durably queued and delivered without poll duplicates", async () => {
  const log = [];
  const mock = makeRtdb(log);
  mock.values.set("deviceUsers/lettuceguard_node_01", { assigned: true });
  mock.values.set("users/assigned/fcmTokens/key", { fid: "installation" });
  const { monitor, storage } = await authorizedMonitor(mock.fetcher);
  const start = Date.now() - 15_000;
  for (let i = 0; i < 6; i++) {
    mock.values.set("devices/lettuceguard_node_01/current", sample({ timestamp: start + i * 3000, ph: 4, waterLevel: { percentage: 20 } }));
    await monitor.pollOnce();
  }
  const sent = log.filter((entry) => entry.url.startsWith("https://fcm.googleapis.com/"));
  assert.equal(sent.length, 2);
  assert.equal(new Set(sent.map((entry) => entry.body.message.data.alertId)).size, 2);
  assert.deepEqual(await storage.get("fcm_delivery_queue_v1"), []);
});

test("FCM failure preserves delivery cursor while the next sample still reaches detection", async () => {
  const mock = makeRtdb();
  mock.values.set("deviceUsers/lettuceguard_node_01", { assigned: true });
  mock.values.set("users/assigned/fcmTokens/key", { fid: "installation" });
  const fetcher = (url, init) => String(url).startsWith("https://fcm.googleapis.com/")
    ? response({ error: {} }, 503) : mock.fetcher(url, init);
  const { monitor, storage } = await authorizedMonitor(fetcher);
  const start = Date.now() - 3000;
  mock.values.set("devices/lettuceguard_node_01/current", sample({ timestamp: start, airTemperature: 35 }));
  await assert.rejects(monitor.pollOnce(), /fcm_retryable_failure/);
  assert.ok((await storage.get("pending_fcm_delivery_v1")).retryAt >= Date.now() + 59_000);
  mock.values.set("devices/lettuceguard_node_01/current", sample({ timestamp: start + 3000, airTemperature: 35 }));
  await monitor.pollOnce();
  assert.equal(mock.values.get("devices/lettuceguard_node_01/alerts/air_temperature/state").lastReadingTime, start + 3000);
  assert.equal((await storage.get("pending_fcm_delivery_v1")).offset, 0);
});

test("outbound budget stops before the Free plan's 50-subrequest ceiling", async () => {
  let calls = 0;
  const { monitor } = await authorizedMonitor(async () => { calls++; return response(null); });
  for (let index = 0; index < 45; index++) await monitor.fetcher("https://test.invalid/");
  assert.throws(() => monitor.fetcher("https://test.invalid/"), /cycle_subrequest_budget_exhausted/);
  assert.equal(calls, 45);
});

test("only the scheduled binding bootstraps a monitor and the alarm persists its cadence", async () => {
  let bootstrapCount = 0;
  let requestedId = null;
  const env = {
    MONITOR_ENABLED: "true",
    DEVICE_ID: "node_1",
    MONITOR: {
      idFromName(id) { requestedId = id; return id; },
      get() { return { async fetch() { bootstrapCount++; return new Response("ready", { status: 202 }); } }; },
    },
  };
  assert.equal((await worker.fetch()).status, 404);
  await worker.scheduled({}, env);
  assert.equal(bootstrapCount, 1);
  assert.equal(requestedId, "node_1");

  const storage = new MemoryStorage();
  const monitor = new MonitoringDurableObject({ storage }, { MONITOR_ENABLED: "true", DEVICE_ID: "node_1", POLL_INTERVAL_MS: "3000" });
  assert.equal((await monitor.fetch(new Request("https://internal/bootstrap", { method: "POST" }))).status, 202);
  assert.ok(storage.alarmTime > Date.now());
});

test("paused configuration neither bootstraps nor rearms an existing alarm", async () => {
  let requested = false;
  await worker.scheduled({}, { MONITOR_ENABLED: "false", MONITOR: { idFromName() { requested = true; } } });
  const storage = new MemoryStorage();
  await storage.setAlarm(Date.now());
  const monitor = new MonitoringDurableObject({ storage }, { MONITOR_ENABLED: "false" });
  await monitor.alarm();
  assert.equal(requested, false);
  assert.equal(await storage.getAlarm(), null);
  assert.equal((await monitor.fetch(new Request("https://internal/bootstrap", { method: "POST" }))).status, 409);
});

test("creates a signed Google service assertion without embedding credential material", async () => {
  const pair = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  let binary = "";
  for (const byte of pkcs8) binary += String.fromCharCode(byte);
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(binary).match(/.{1,64}/g).join("\n")}\n-----END PRIVATE KEY-----`;
  const assertion = await helpers.createServiceAssertion({
    client_email: "worker@test-project.iam.gserviceaccount.com",
    private_key: pem,
    token_uri: "https://oauth2.googleapis.com/token",
  }, Date.now());
  const [header, claims, signature] = assertion.split(".");
  const decode = (part) => JSON.parse(atob(part.replace(/-/g, "+").replace(/_/g, "/")));
  assert.equal(decode(header).alg, "RS256");
  assert.equal(decode(claims).iss, "worker@test-project.iam.gserviceaccount.com");
  assert.match(decode(claims).scope, /firebase\.database/);
  assert.match(decode(claims).scope, /firebase\.messaging/);
  assert.match(decode(claims).scope, /userinfo\.email/);
  const signatureBytes = Uint8Array.from(atob(signature.replace(/-/g, "+").replace(/_/g, "/")), (char) => char.charCodeAt(0));
  assert.equal(await crypto.subtle.verify("RSASSA-PKCS1-v1_5", pair.publicKey, signatureBytes, new TextEncoder().encode(`${header}.${claims}`)), true);
});

test("processes only assigned users' idempotent acknowledgment and presentation requests", async () => {
  const mock = makeRtdb();
  const storage = new MemoryStorage();
  const env = testEnv(mock.fetcher);
  const config = helpers.readConfig(env);
  const event = {
    id: "air_temperature_active",
    deviceId: "lettuceguard_node_01",
    severity: "emergency",
    isResolved: false,
    isAcknowledged: false,
    acknowledgedAt: null,
    revision: 1,
    peakPriority: 4,
    presentedPriority: 0,
    transitions: [{ kind: "started", level: "extreme" }],
  };
  const state = { version: 1, latestEvent: event };
  mock.values.set("devices/lettuceguard_node_01/alerts/air_temperature/state", state);
  mock.values.set(`devices/lettuceguard_node_01/alerts/air_temperature/events/${event.id}`, event);
  mock.values.set("deviceUsers/lettuceguard_node_01", { assigned: true, notAssigned: false });
  mock.values.set(`devices/lettuceguard_node_01/alerts/air_temperature/ack_requests/${event.id}/assigned/request1`, { at: Date.now(), priority: 4 });
  mock.values.set(`devices/lettuceguard_node_01/alerts/air_temperature/ack_requests/${event.id}/notAssigned/request2`, { at: Date.now(), priority: 4 });
  mock.values.set(`devices/lettuceguard_node_01/alerts/air_temperature/presentation_requests/${event.id}/assigned/request3`, { at: Date.now() + 1, priority: 4 });

  const monitor = new MonitoringDurableObject({ storage }, env);
  await monitor.processTemperatureActions(config, "test-access", state);
  const updated = mock.values.get("devices/lettuceguard_node_01/alerts/air_temperature/state").latestEvent;
  assert.equal(updated.isAcknowledged, true);
  assert.equal(updated.presentedPriority, 4);
  assert.equal(updated.isResolved, false);
  assert.equal(updated.revision, 3);
  assert.equal(mock.values.get(`devices/lettuceguard_node_01/alerts/air_temperature/events/${event.id}`).revision, 3);
});

test("polls every fresh reading, keeps detector confirmations, and delivers one FCM v1 alert", async () => {
  const fetchLog = [];
  const mock = makeRtdb(fetchLog);
  const storage = new MemoryStorage();
  await storage.put("google_oauth_token_v1", { accessToken: "test-access", expiresAt: Date.now() + 3_600_000 });
  mock.values.set("deviceUsers/lettuceguard_node_01", { authorizedUser: true });
  mock.values.set("users/authorizedUser/fcmTokens/encoded-fid", { fid: "installation-id" });
  const env = testEnv(mock.fetcher);
  const monitor = new MonitoringDurableObject({ storage }, env);

  for (let index = 0; index < 5; index++) {
    mock.values.set("devices/lettuceguard_node_01/current", {
      timestamp: Date.now() - (4 - index) * 3000,
      airTemperature: 28,
      airHumidity: 65,
      waterTemperature: 20,
      ph: 6,
      tds: 700,
      waterLevel: { percentage: 80 },
      sensorErrors: {},
    });
    await monitor.pollOnce();
  }

  const alertState = mock.values.get("devices/lettuceguard_node_01/alerts/air_temperature/state");
  mock.values.set("devices/lettuceguard_node_01/current", {
    timestamp: alertState.latestEvent.readingTimestamp,
    airTemperature: 28,
    airHumidity: 65,
    waterTemperature: 20,
    ph: 6,
    tds: 700,
    waterLevel: { percentage: 80 },
    sensorErrors: {},
  });
  await monitor.pollOnce();

  const state = mock.values.get("devices/lettuceguard_node_01/alerts/air_temperature/state");
  assert.equal(state.latestEvent.temperatureLevel, "high");
  assert.equal(mock.values.get(`devices/lettuceguard_node_01/alerts/air_temperature/events/${state.latestEvent.id}`).revision, 1);
  const sent = fetchLog.filter((entry) => entry.url.startsWith("https://fcm.googleapis.com/"));
  assert.equal(sent.length, 1, JSON.stringify({
    pending: await storage.get("pending_fcm_delivery_v1"),
    receipts: [...mock.values.entries()].filter(([path]) => path.includes("notificationReceipts/")),
    calls: fetchLog.map(({ url, method }) => `${method} ${new URL(url).pathname}`),
  }));
  assert.equal(sent[0].body.message.fid, "installation-id");
  assert.equal(sent[0].body.message.android.notification.channel_id, "lettuceguard_warning_alerts_v2");
  assert.equal(sent[0].body.message.android.notification.tag, `${state.latestEvent.id}_1`);
  assert.equal(sent[0].body.message.data.notificationId, `${state.latestEvent.id}_1`);
  assert.equal(sent[0].body.message.android.notification.default_vibrate_timings, true);
  const receipts = [...mock.values.entries()].filter(([path]) => path.includes("notificationReceipts/"));
  assert.equal(receipts[0][1].status, "sent");
});
