import { readFile } from 'node:fs/promises';
import { webcrypto } from 'node:crypto';
import { MonitoringDurableObject, testing } from '../src/index.mjs';

// Read-only preflight: never bootstrap an alarm, write RTDB, send FCM or deploy.
// Supply credentials through the local environment, never command arguments.
globalThis.crypto ??= webcrypto;
const configFile = JSON.parse(await readFile(new URL('../wrangler.jsonc', import.meta.url), 'utf8'));
const env = { ...configFile.vars, GOOGLE_SERVICE_ACCOUNT_JSON: process.env.GOOGLE_SERVICE_ACCOUNT_JSON };
const config = testing.readConfig(env);
const results = [];
const record = (check, status, detail) => results.push({ check, status, detail });
const read = async (path, token) => {
  const response = await fetch(testing.databaseUrl(config, path), {
    headers: token ? { authorization: `Bearer ${token}` } : {},
    signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) throw new Error(`http_${response.status}`);
  return response.json();
};

record('worker_disabled', env.MONITOR_ENABLED === 'false' ? 'PASSED' : 'FAILED',
  'Local configuration inspected; no activation performed.');
let token;
if (env.GOOGLE_SERVICE_ACCOUNT_JSON) {
  const values = new Map();
  const monitor = new MonitoringDurableObject({ storage: {
    get: async (key) => values.get(key), put: async (key, value) => values.set(key, value),
  } }, env);
  try {
    token = await monitor.googleAccessToken(config);
    record('authenticated_access_token', 'PASSED', 'Credential project and OAuth exchange verified; credential not logged.');
  } catch {
    record('authenticated_access_token', 'BLOCKED', 'OAuth or credential verification failed; no credential details logged.');
  }
} else record('authenticated_access_token', 'BLOCKED', 'GOOGLE_SERVICE_ACCOUNT_JSON is unavailable in this process.');

try {
  const payload = await read(`devices/${config.deviceId}/current`, token);
  const timestamp = payload?.timestamp;
  const errors = payload?.sensorErrors ?? {};
  const range = (value, low, high) => typeof value === 'number' && Number.isFinite(value) && value >= low && value <= high;
  const valid = payload?.isDemo !== true && range(timestamp, Date.now() - 30000, Date.now() + 5000) &&
    range(payload?.airTemperature, -40, 80) && range(payload?.airHumidity, 0, 100) &&
    range(payload?.waterTemperature, -55, 125) && range(payload?.ph, 0, 14) && range(payload?.tds, 0, 3000) &&
    range(payload?.waterLevel?.percentage, 0, 100) && range(payload?.waterLevel?.distanceCm, 0, 400) &&
    !Object.values(errors).some((value) => value === true);
  record('current_real_telemetry', valid ? 'PASSED' : 'BLOCKED',
    valid ? 'One fresh valid snapshot observed; sustained on-device sampling remains pending.' :
      payload == null ? 'Current telemetry is absent.' : `Snapshot present; timestampIsEpochMs=${typeof timestamp === 'number' && timestamp > 946684800000}; fresh=${range(timestamp, Date.now() - 30000, Date.now() + 5000)}; validMeasurements=${[range(payload?.airTemperature, -40, 80), range(payload?.airHumidity, 0, 100), range(payload?.waterTemperature, -55, 125), range(payload?.ph, 0, 14), range(payload?.tds, 0, 3000), range(payload?.waterLevel?.percentage, 0, 100) ].filter(Boolean).length}/6; activeSensorFaults=${Object.values(errors).filter(value => value === true).length}.`);
} catch (error) {
  record('current_real_telemetry', 'BLOCKED', /^http_\d+$/.test(error.message) ? error.message : 'network_unavailable');
}

if (token) {
  try {
    const identities = await read('deviceIdentities', token);
    const assignments = await read(`deviceUsers/${config.deviceId}`, token) ?? {};
    const deviceUids = new Set(Object.entries(identities ?? {}).filter(([, device]) => device === config.deviceId).map(([uid]) => uid));
    const users = Object.entries(assignments).filter(([uid, assigned]) => assigned === true && !deviceUids.has(uid));
    record('device_identity', deviceUids.size > 0 ? 'PASSED' : 'BLOCKED', `${deviceUids.size} mapped device identities; no IDs logged.`);
    record('authorized_human_assignments', users.length > 0 ? 'PASSED' : 'BLOCKED', `${users.length} assigned human users; no IDs logged.`);
    let registrations = 0;
    for (const [uid] of users) {
      const tokens = await read(`users/${uid}/fcmTokens`, token);
      registrations += Object.values(tokens ?? {}).filter((value) => value?.platform === 'android' &&
        (typeof value.fid === 'string' || typeof value.token === 'string')).length;
    }
    record('android_registrations', registrations > 0 ? 'PASSED' : 'BLOCKED', `${registrations} registration records; delivery and permission not inferred.`);
  } catch {
    record('protected_assignments_and_registrations', 'BLOCKED', 'Authenticated read failed; no response or identity details logged.');
  }
} else record('protected_assignments_and_registrations', 'BLOCKED', 'Requires authenticated read access.');
record('physical_notification_delivery', 'PENDING', 'Requires an authorized real Android phone and approved backend readiness; no message sent.');
console.log(JSON.stringify({ results, deploymentPerformed: false, databaseWrites: false, notificationsSent: false }, null, 2));
process.exitCode = results.some((result) => ['FAILED', 'BLOCKED'].includes(result.status)) ? 2 : 0;
