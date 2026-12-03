import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = name => readFileSync(new URL(`../firmware/lettuce_guard_esp32/${name}`, import.meta.url), 'utf8');
const main = read('lettuce_guard_esp32.ino');
const radio = read('network_connectivity.cpp');
const cloud = read('secure_telemetry.cpp');

test('only the network task starts Wi-Fi and connection attempts have deadlines', () => {
  assert.doesNotMatch(main, /WiFi\.(?:begin|reconnect|scanNetworks|disconnect)\s*\(/);
  assert.equal((radio.match(/WiFi\.begin\s*\(/g) || []).length, 1);
  assert.match(radio, /WiFi\.setAutoReconnect\(false\)/);
  assert.match(radio, /lgnet::connectionTimeout/);
  assert.match(cloud, /void networkTask[\s\S]*startNetworkConnectivity\(\)/);
  assert.match(cloud, /xTaskCreatePinnedToCore\(networkTask/);
});

test('event callback only queues sanitized metadata, without blocking or logging', () => {
  const callback = radio.slice(radio.indexOf('void wifiEvent('), radio.indexOf('void clockSynced('));
  assert.match(callback, /xQueueSend\(events, &event, 0\)/);
  assert.doesNotMatch(callback, /Serial\.|WiFi\.|HTTP|delay\(|vTaskDelay|SSID|password/);
  assert.match(radio, /info\.wifi_sta_disconnected\.reason/);
  assert.match(radio, /reasonLog\.allow\(now, 10000\)/);
});

test('clock and TLS gates protect authentication and every telemetry attempt', () => {
  const auth = cloud.slice(cloud.indexOf('bool authenticate()'), cloud.indexOf('void upload('));
  const upload = cloud.slice(cloud.indexOf('void upload('), cloud.indexOf('void networkTask('));
  assert.match(auth, /!verifiedClockReady\(\)/);
  assert.match(upload, /!verifiedClockReady\(\)/);
  assert.match(cloud, /tls\.useBuiltinCACertBundle\(\)/);
  assert.doesNotMatch(cloud + radio, /\.setInsecure\s*\(/);
  assert.match(radio, /esp_sntp_set_time_sync_notification_cb\(clockSynced\)/);
  assert.match(radio, /lgnet::clockReady/);
});

test('only server-accepted writes produce rate-limited confirmation', () => {
  const upload = cloud.slice(cloud.indexOf('void upload('), cloud.indexOf('void networkTask('));
  assert.match(upload, /if \(lgnet::serverAccepted\(status\)\)[\s\S]*CONFIRMED by server/);
  assert.match(upload, /uploadSuccess\[index\]\.allow\(millis\(\), 60000\)/);
  assert.match(upload, /uploadErrors\.allow\(millis\(\), 30000\)/);
  assert.match(upload, /status == 403 \? 300000 : 30000/);
  assert.match(cloud, /uid != LG_DEVICE_EXPECTED_UID/);
});

test('diagnostics withhold credential-bearing values and raw remote messages', () => {
  const calls = [...(radio + cloud + main).matchAll(/Serial\.(?:print|println|printf)\(([\s\S]*?)\);/g)].map(match => match[1]);
  for (const call of calls) {
    assert.doesNotMatch(call, /LG_WIFI_|LG_FIREBASE_API_KEY|LG_DEVICE_|WIFI_SSID|WIFI_PASSWORD|idToken|refreshToken|url\.c_str|body\.c_str|uid\.c_str|message\.c_str/);
  }
  assert.match(cloud, /authErrorLabel\(message\)/);
  assert.match(cloud, /return "unclassified_error_details_withheld"/);
  assert.doesNotMatch(cloud, /Serial\.(?:print|println)\((?:response|message|body|url|uid)\)/);
  assert.match(main, /analog probe presence unverified/);
  assert.doesNotMatch(main, /Serial\.println\(jsonString\)/);
});
