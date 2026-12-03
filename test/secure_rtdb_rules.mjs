import assert from "node:assert/strict";

// Literal loopback endpoints and demo namespace: no production fallback.
const project = "demo-lettuceguard-regression";
const base = "http://127.0.0.1:9035";
const authBase = "http://127.0.0.1:9099";
const namespace = `${project}-default-rtdb`;
let passed = 0;

async function auth(method, body) {
  const result = await fetch(`${authBase}/identitytoolkit.googleapis.com/v1/accounts:${method}?key=fake-api-key`, {
    method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body),
  });
  assert.equal(result.status, 200, `emulator Auth ${method}`);
  return result.json();
}
async function user() {
  const email = `emulator-${crypto.randomUUID()}@example.test`;
  const password = "emulator-only-device-test-12345";
  const account = await auth("signUp", { email, password, returnSecureToken: true });
  const login = await auth("signInWithPassword", { email, password, returnSecureToken: true });
  assert.equal(account.localId, login.localId);
  return { ...login, email, password };
}
async function db(method, path, value, token, admin = false) {
  const url = new URL(`${base}/${path}.json`);
  url.searchParams.set("ns", namespace);
  if (token) url.searchParams.set("auth", token);
  const headers = { "content-type": "application/json" };
  if (admin) headers.authorization = "Bearer owner";
  const response = await fetch(url, { method, headers, body: value === undefined ? undefined : JSON.stringify(value) });
  return { status: response.status, value: await response.json() };
}
function check(name, result, allowed) {
  assert.ok(allowed ? result.status === 200 : [401, 403].includes(result.status), `${name}: unexpected HTTP ${result.status}`);
  passed++;
  console.log(`PASS ${name}`); // Never dump tokens, credentials or response bodies.
}
const person = await user();
const stranger = await user();
const device = await user();
const otherDevice = await user();
const id = "lettuceguard_node_01";
const root = `devices/${id}`;
const now = Date.now();
const payload = {
  airTemperature: 23, airHumidity: 65, waterTemperature: 20,
  waterPumpActive: false, waterPumpReason: "temperature_normal",
  waterPumpOnThresholdC: 23, waterPumpOffThresholdC: 22, ph: 6, tds: 700,
  waterLevel: { percentage: 80, distanceCm: 6, reservoirDepthCm: 30 },
  systemStatus: "OK", sensorErrors: { dht22Error: false, ds18b20Error: false,
    phError: false, ultrasonicError: false, tdsError: false, adcSaturation: false, phUncalibrated: false },
  timestamp: { ".sv": "timestamp" },
};
const event = { id: "water_temperature_emulator", deviceId: id, alertKey: "water_temperature",
  alertType: "water_temperature", isResolved: false, isAcknowledged: false,
  revision: 1, peakPriority: 3, presentedPriority: 0, severity: "critical" };
check("isolated fixture seed", await db("PUT", "", {
  users: { [person.localId]: { uid: person.localId, name: "Emulator", email: person.email, createdAt: new Date().toISOString() } },
  deviceIdentities: { [device.localId]: id, [otherDevice.localId]: "emulator_other_device" },
  deviceUsers: { [id]: { [person.localId]: true } },
  devices: { [id]: { alerts: { events: { [event.id]: event }, system_state: { active: { water_temperature: event } } } } },
  sensors: { legacyRecord: "preserved" },
}, undefined, true), true);
check("Auth registration and password login preserve identity", { status: 200 }, true);
const refresh = await fetch(`${authBase}/securetoken.googleapis.com/v1/token?key=fake-api-key`, {
  method: "POST", headers: { "content-type": "application/x-www-form-urlencoded" },
  body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: device.refreshToken }),
});
assert.equal(refresh.status, 200);
const refreshed = await refresh.json();
assert.equal(refreshed.user_id, device.localId);
assert.ok(refreshed.id_token && refreshed.refresh_token && Number(refreshed.expires_in) >= 120);
check("device REST token refresh response matches firmware contract", { status: 200 }, true);

check("anonymous current PUT denied", await db("PUT", `${root}/current`, payload), false);
check("ordinary assigned user current PUT denied", await db("PUT", `${root}/current`, payload, person.idToken), false);
check("mapped device current PUT allowed", await db("PUT", `${root}/current`, payload, refreshed.id_token), true);
check("mapped device history POST allowed", await db("POST", `${root}/history`, payload, device.idToken), true);
check("mapped device history sample create allowed", await db("PUT", `${root}/history/immutable`, payload, device.idToken), true);
check("device history overwrite denied", await db("PUT", `${root}/history/immutable`, payload, device.idToken), false);
check("other-device current PUT denied", await db("PUT", `${root}/current`, payload, otherDevice.idToken), false);
check("device cross-device current PUT denied", await db("PUT", "devices/emulator_other_device/current", payload, device.idToken), false);
check("anonymous current read denied", await db("GET", `${root}/current`), false);
check("assigned user current read allowed", await db("GET", `${root}/current`, undefined, person.idToken), true);
check("assigned user history query allowed", await db("GET", `${root}/history`, undefined, person.idToken), true);
check("unassigned user current read denied", await db("GET", `${root}/current`, undefined, stranger.idToken), false);
check("device cannot grant assignments", await db("PUT", `deviceUsers/${id}/${device.localId}`, true, device.idToken), false);
check("ordinary user cannot self-assign", await db("PUT", `deviceUsers/${id}/${stranger.localId}`, true, stranger.idToken), false);
check("ordinary user cannot claim device identity", await db("PUT", `deviceIdentities/${person.localId}`, id, person.idToken), false);
check("device cannot read users/registrations", await db("GET", `users/${person.localId}`, undefined, device.idToken), false);
check("device cannot write alert state", await db("PUT", `${root}/alerts/air_temperature/state`, { latestEvent: {} }, device.idToken), false);
check("ordinary user cannot write detector state", await db("PUT", `${root}/alerts/air_temperature/state`, {}, person.idToken), false);
check("ordinary user cannot forge event", await db("PUT", `${root}/alerts/events/forged`, event, person.idToken), false);
check("ordinary user cannot write receipts", await db("PUT", `${root}/alerts/notificationReceipts/forged`, { status: "sent" }, person.idToken), false);
check("event revision without action denied", await db("PUT", `${root}/alerts/events/${event.id}/revision`, 2, person.idToken), false);
check("event severity overwrite denied", await db("PUT", `${root}/alerts/events/${event.id}/severity`, "info", person.idToken), false);
const registration = { fid: "emulator-installation", platform: "android", updatedAt: { ".sv": "timestamp" } };
check("own FID registration allowed", await db("PUT", `users/${person.localId}/fcmTokens/key`, registration, person.idToken), true);
check("other user's registration denied", await db("PUT", `users/${person.localId}/fcmTokens/other`, registration, stranger.idToken), false);
check("registration cannot spoof UID metadata", await db("PUT", `users/${person.localId}/fcmTokens/forged`, { ...registration, uid: stranger.localId }, person.idToken), false);
check("profile child PATCH compatible", await db("PATCH", `users/${person.localId}`, {
  uid: person.localId, name: "Updated profile", email: person.email, createdAt: new Date().toISOString(),
}, person.idToken), true);
assert.equal((await db("GET", `users/${person.localId}/fcmTokens/key`, undefined, person.idToken)).value.fid, registration.fid);
check("profile PATCH preserves existing FID", { status: 200 }, true);
check("broad profile PUT cannot bypass child rules", await db("PUT", `users/${person.localId}`, { uid: person.localId, name: "Overwrite" }, person.idToken), false);
check("own registration logout removal allowed", await db("DELETE", `users/${person.localId}/fcmTokens/key`, undefined, person.idToken), true);
const requestPath = `${root}/alerts/air_temperature/ack_requests/emulator-event/${person.localId}/request`;
check("assigned temperature acknowledgment request allowed", await db("PUT", requestPath, { at: now, priority: 3 }, person.idToken), true);
check("temperature request overwrite denied", await db("PUT", requestPath, { at: now, priority: 2 }, person.idToken), false);
check("assigned temperature presentation request allowed", await db("PUT", `${root}/alerts/air_temperature/presentation_requests/emulator-event/${person.localId}/request`, { at: now, priority: 3 }, person.idToken), true);
check("request impersonation denied", await db("PUT", `${root}/alerts/air_temperature/ack_requests/emulator-event/${stranger.localId}/request`, { at: now, priority: 3 }, person.idToken), false);
check("unassigned action denied", await db("PUT", `${root}/alerts/air_temperature/ack_requests/emulator-event/${stranger.localId}/request`, { at: now, priority: 3 }, stranger.idToken), false);
check("legacy records remain intact (admin only)", await db("GET", "sensors/legacyRecord", undefined, undefined, true), true);
check("legacy shared authenticated writer denied", await db("PUT", "sensors/legacyRecord", "forged", person.idToken), false);

// Exact Flutter FirebaseService system alert PATCH verification
check("assigned system alert acknowledgment PATCH allowed", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/isAcknowledged`]: true,
  [`events/${event.id}/acknowledgedAt`]: now,
  [`system_state/active/${event.alertKey}/isAcknowledged`]: true,
  [`system_state/active/${event.alertKey}/acknowledgedAt`]: now,
  [`events/${event.id}/revision`]: 2,
  [`system_state/active/${event.alertKey}/revision`]: 2,
}, person.idToken), true);

check("acknowledgment without revision increment denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/isAcknowledged`]: true,
  [`events/${event.id}/acknowledgedAt`]: now,
  [`system_state/active/${event.alertKey}/isAcknowledged`]: true,
  [`system_state/active/${event.alertKey}/acknowledgedAt`]: now,
}, person.idToken), false);

check("acknowledgment without acknowledgedAt timestamp denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/isAcknowledged`]: true,
  [`system_state/active/${event.alertKey}/isAcknowledged`]: true,
  [`events/${event.id}/revision`]: 2,
  [`system_state/active/${event.alertKey}/revision`]: 2,
}, person.idToken), false);

check("mismatched acknowledgment timestamps between event and active-state denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/isAcknowledged`]: true,
  [`events/${event.id}/acknowledgedAt`]: now,
  [`system_state/active/${event.alertKey}/isAcknowledged`]: true,
  [`system_state/active/${event.alertKey}/acknowledgedAt`]: now - 1000,
  [`events/${event.id}/revision`]: 2,
  [`system_state/active/${event.alertKey}/revision`]: 2,
}, person.idToken), false);

check("assigned system alert presentation PATCH allowed", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/presentedPriority`]: 3,
  [`events/${event.id}/revision`]: 3,
  [`system_state/active/${event.alertKey}/presentedPriority`]: 3,
  [`system_state/active/${event.alertKey}/revision`]: 3,
}, person.idToken), true);

check("presentedPriority modification without revision increment denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/presentedPriority`]: 3,
  [`system_state/active/${event.alertKey}/presentedPriority`]: 3,
}, person.idToken), false);

check("event-only acknowledgment without matching active-state update denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/isAcknowledged`]: true,
  [`events/${event.id}/acknowledgedAt`]: now,
  [`events/${event.id}/revision`]: 4,
}, person.idToken), false);

check("active-state-only acknowledgment without matching event update denied", await db("PATCH", `${root}/alerts`, {
  [`system_state/active/${event.alertKey}/isAcknowledged`]: true,
  [`system_state/active/${event.alertKey}/acknowledgedAt`]: now,
  [`system_state/active/${event.alertKey}/revision`]: 4,
}, person.idToken), false);

check("mismatched event and active-state identifiers denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/isAcknowledged`]: true,
  [`events/${event.id}/acknowledgedAt`]: now,
  [`system_state/active/different_alert_key/isAcknowledged`]: true,
  [`system_state/active/different_alert_key/acknowledgedAt`]: now,
  [`events/${event.id}/revision`]: 4,
  [`system_state/active/different_alert_key/revision`]: 4,
}, person.idToken), false);

check("unauthorized device account modifying alert state denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/isAcknowledged`]: true,
  [`events/${event.id}/acknowledgedAt`]: now,
  [`system_state/active/${event.alertKey}/isAcknowledged`]: true,
  [`system_state/active/${event.alertKey}/acknowledgedAt`]: now,
  [`events/${event.id}/revision`]: 4,
  [`system_state/active/${event.alertKey}/revision`]: 4,
}, device.idToken), false);

check("unauthorized or inconsistent partial update denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/presentedPriority`]: 3,
  [`events/${event.id}/revision`]: 4,
  [`system_state/active/${event.alertKey}/presentedPriority`]: 3,
  [`system_state/active/${event.alertKey}/revision`]: 5,
}, person.idToken), false);

check("system alert PATCH with invalid revision jump denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/revision`]: 10,
  [`system_state/active/${event.alertKey}/revision`]: 10,
}, person.idToken), false);

check("system alert PATCH by unassigned user denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/isAcknowledged`]: true,
  [`events/${event.id}/acknowledgedAt`]: now,
  [`events/${event.id}/revision`]: 4,
}, stranger.idToken), false);

check("system alert PATCH attempting severity change denied", await db("PATCH", `${root}/alerts`, {
  [`events/${event.id}/severity`]: "warning",
}, person.idToken), false);

console.log(`Security migration checks passed: ${passed}`);
