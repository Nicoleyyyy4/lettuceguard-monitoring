#include <Arduino.h>
#include <WiFi.h>
#include <NetworkClient.h>
#include <esp_system.h>
#include <esp_wifi.h>
#include <esp_sntp.h>
#include <freertos/FreeRTOS.h>
#include <freertos/queue.h>
#include <freertos/task.h>
#include <atomic>
#include <time.h>
#include "device_config.h"
#include "connectivity_policy.h"
#include "network_connectivity.h"

extern const char* WIFI_SSID;
extern const char* WIFI_PASSWORD;
extern const char* FIREBASE_HOST;

// Do not enable core Wi-Fi/HTTP debug logs: SDK logs can include SSIDs/URLs.
#if defined(CORE_DEBUG_LEVEL) && CORE_DEBUG_LEVEL > 0
#error "Network diagnostics require CORE_DEBUG_LEVEL=0; credential values must not be logged."
#endif

namespace {
enum class Phase { Disabled, Backoff, Scanning, Connecting, Associated, Online };
Phase phase = Phase::Disabled;
lgnet::RetryPolicy retry;
lgnet::RateLimit statusLog, reasonLog, clockLog, healthLog;
uint32_t startedAt = 0, associatedAt = 0, scanAt = 0, probeAt = 0, ntpAt = 0;
bool probePending = false, ntpStarted = false, clockWasReady = false;
int previousStatus = -1;
uint16_t lastDisconnectReason = 0;
uint32_t pendingDisconnects = 0;
struct Event { WiFiEvent_t kind; uint16_t reason; };
QueueHandle_t events = nullptr;
std::atomic<uint32_t> droppedEvents{0};
std::atomic<bool> sntpReceived{false};
std::atomic<uint32_t> lastSyncAt{0};

const char* statusName(int status) {
  switch (status) {
    case WL_IDLE_STATUS: return "idle";
    case WL_NO_SSID_AVAIL: return "AP_not_available";
    case WL_SCAN_COMPLETED: return "scan_completed";
    case WL_CONNECTED: return "connected";
    case WL_CONNECT_FAILED: return "connect_failed";
    case WL_CONNECTION_LOST: return "connection_lost";
    case WL_DISCONNECTED: return "disconnected";
    case WL_NO_SHIELD: return "interface_unavailable";
    default: return "other";
  }
}

const char* reasonName(uint16_t reason) {
  switch (reason) {
    case WIFI_REASON_AUTH_EXPIRE: return "authentication_expired";
    case WIFI_REASON_AUTH_LEAVE: return "authentication_leave";
    case WIFI_REASON_ASSOC_LEAVE: return "association_leave";
    case WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT: return "four_way_handshake_timeout";
    case WIFI_REASON_BEACON_TIMEOUT: return "beacon_timeout_signal_or_AP";
    case WIFI_REASON_NO_AP_FOUND: return "AP_not_found";
    case WIFI_REASON_AUTH_FAIL: return "authentication_failed_check_credentials_and_security";
    case WIFI_REASON_ASSOC_FAIL: return "association_failed";
    case WIFI_REASON_HANDSHAKE_TIMEOUT: return "handshake_timeout_check_signal_security_and_credentials";
    case WIFI_REASON_CONNECTION_FAIL: return "connection_failed";
    case WIFI_REASON_NO_AP_FOUND_W_COMPATIBLE_SECURITY: return "AP_security_incompatible";
    case WIFI_REASON_NO_AP_FOUND_IN_AUTHMODE_THRESHOLD: return "AP_authmode_threshold";
    case WIFI_REASON_NO_AP_FOUND_IN_RSSI_THRESHOLD: return "AP_signal_threshold";
    default: return "other_see_ESP_IDF_reason_code";
  }
}

// Runs on the Arduino event task. Copy only nonsecret event data; no Serial,
// DNS, HTTP, reconnects, or dynamic strings from this callback.
void wifiEvent(WiFiEvent_t kind, WiFiEventInfo_t info) {
  if (kind != ARDUINO_EVENT_WIFI_STA_CONNECTED && kind != ARDUINO_EVENT_WIFI_STA_DISCONNECTED &&
      kind != ARDUINO_EVENT_WIFI_STA_GOT_IP && kind != ARDUINO_EVENT_WIFI_STA_LOST_IP &&
      kind != ARDUINO_EVENT_WIFI_STA_STOP) return;
  const Event event{kind, static_cast<uint16_t>(kind == ARDUINO_EVENT_WIFI_STA_DISCONNECTED ?
      info.wifi_sta_disconnected.reason : 0)};
  if (events && xQueueSend(events, &event, 0) != pdTRUE) ++droppedEvents;
}

void clockSynced(struct timeval*) {
  lastSyncAt.store(millis(), std::memory_order_relaxed);
  sntpReceived.store(true, std::memory_order_release);
}

void failed(const char* stage) {
  if (phase == Phase::Backoff || phase == Phase::Disabled) return;
  phase = Phase::Backoff;
  const uint32_t wait = retry.failed(millis());
  Serial.printf("[wifi] %s; next attempt in %lu ms (three-attempt bursts, then cooldown)\n", stage, static_cast<unsigned long>(wait));
  WiFi.disconnect(false, false, 0);  // Do not erase local configuration or wait.
}

void beginAttempt() {
  retry.started();
  phase = Phase::Connecting;
  startedAt = millis();
  Serial.printf("[wifi] connection attempt %u/3; association deadline=20s\n", retry.attempts);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
}

void startScan() {
  phase = Phase::Scanning;
  scanAt = millis();
  Serial.println("[wifi] checking configured AP visibility on 2.4 GHz; names withheld");
  const int result = WiFi.scanNetworks(true, true, false, 120);
  if (result == WIFI_SCAN_FAILED) {
    Serial.println("[wifi] AP scan could not start; visibility unknown; attempting configured AP");
    beginAttempt();
  }
}

void finishScan(int count) {
  int matches = 0, best = -128, channel = 0, security = -1;
  for (int i = 0; i < count; ++i) {
    if (WiFi.SSID(i) == WIFI_SSID) {
      ++matches;
      if (WiFi.RSSI(i) > best) {
        best = WiFi.RSSI(i); channel = WiFi.channel(i); security = WiFi.encryptionType(i);
      }
    }
  }
  if (count < 0) Serial.println("[wifi] AP scan failed/timed out; visibility unknown");
  else if (matches) Serial.printf("[wifi] configured AP discoverable; matches=%d best_RSSI=%d dBm channel=%d security_code=%d\n", matches, best, channel, security);
  else Serial.println("[wifi] configured AP not observed; check 2.4 GHz, range, channel and hidden-SSID settings; absence is not definitive");
  WiFi.scanDelete();
  beginAttempt();  // A hidden AP may still connect even when no scan match exists.
}

void online() {
  phase = Phase::Online;
  retry.success();
  const String ip = WiFi.localIP().toString(), gateway = WiFi.gatewayIP().toString();
  Serial.printf("[wifi] connected; DHCP/IP ready; IP=%s gateway=%s RSSI=%d dBm channel=%d\n",
      ip.c_str(), gateway.c_str(), WiFi.RSSI(), WiFi.channel());
  Serial.println("[network] IP assignment does not confirm DNS, internet, clock, or Firebase");
  probePending = true;
  probeAt = millis();
  ntpAt = millis();
  ntpStarted = true;
  configTime(0, 0, "time.cloudflare.com", "time.google.com");
  Serial.println("[clock] SNTP requested; waiting for a time-sync callback and plausible UTC");
}

void dnsProbe(const char* label, const char* host) {
  IPAddress address;
  const bool ok = WiFi.hostByName(host, address) == 1 && address != IPAddress(0, 0, 0, 0);
  Serial.printf("[dns] %s=%s\n", label, ok ? "resolved" : "FAILED_check_DNS_router_or_uplink");
}

void networkProbes() {
  // These bounded library/socket waits run ONLY on the dedicated network task.
  // Test TCP reachability independently of DNS and of the TLS clock gate. No
  // credentials or application data are sent over this diagnostic TCP socket.
  NetworkClient probe;
  const bool reachable = probe.connect(IPAddress(1, 1, 1, 1), 443, 2000) == 1;
  probe.stop();
  Serial.printf("[internet] public TCP/443=%s (reachability probe only; not Firebase/TLS proof)\n",
      reachable ? "reachable" : "FAILED_or_probe_destination_blocked");
  dnsProbe("ntp_primary", "time.cloudflare.com");
  dnsProbe("ntp_fallback", "time.google.com");
  dnsProbe("firebase_auth", "identitytoolkit.googleapis.com");
  String host(FIREBASE_HOST);
  if (host.startsWith("https://")) host.remove(0, 8);
  const int slash = host.indexOf('/');
  if (slash >= 0) host.remove(slash);
  dnsProbe("firebase_database", host.c_str());
}
}  // namespace

bool verifiedClockReady() {
  const bool received = sntpReceived.load(std::memory_order_acquire);
  const bool ready = lgnet::clockReady(received, static_cast<int64_t>(time(nullptr)), millis(), lastSyncAt.load());
  if (received && !ready) sntpReceived.store(false, std::memory_order_release);
  return ready;
}

void startNetworkConnectivity() {
  const bool wifiPopulated = strlen(WIFI_SSID) && strlen(WIFI_PASSWORD);
  const bool firebasePopulated = strlen(LG_FIREBASE_API_KEY) && strlen(LG_DEVICE_EMAIL) &&
      strlen(LG_DEVICE_PASSWORD) && strlen(LG_DEVICE_EXPECTED_UID);
  Serial.printf("[config] source=%s; Wi-Fi fields=%s; Firebase fields=%s; values withheld\n",
      LG_CONFIG_IS_LOCAL ? "secrets.local.h" : "empty_review_template",
      wifiPopulated ? "populated" : "MISSING", firebasePopulated ? "populated" : "MISSING");
  if (!wifiPopulated) {
    Serial.println("[wifi] disabled: provision local configuration; local controller continues");
    return;
  }
  events = xQueueCreate(12, sizeof(Event));
  if (!events) { Serial.println("[wifi] event queue allocation failed; local controller continues"); return; }
  WiFi.onEvent(wifiEvent);
  WiFi.persistent(false);
  // One owner: neither the sensor loop nor SDK autoreconnect restarts attempts.
  WiFi.setAutoReconnect(false);
  esp_sntp_set_time_sync_notification_cb(clockSynced);
  if (!WiFi.mode(WIFI_STA)) {
    Serial.println("[wifi] station initialization FAILED; local controller continues");
    return;
  }
  phase = Phase::Backoff;
}

bool pollNetworkConnectivity() {
  const uint32_t now = millis();
  if (phase == Phase::Disabled) return false;
  Event event;
  while (xQueueReceive(events, &event, 0) == pdTRUE) {
    if (event.kind == ARDUINO_EVENT_WIFI_STA_DISCONNECTED) {
      lastDisconnectReason = event.reason;
      ++pendingDisconnects;
      if (phase == Phase::Connecting || phase == Phase::Associated || phase == Phase::Online) failed("link disconnected");
    } else if (event.kind == ARDUINO_EVENT_WIFI_STA_CONNECTED && phase == Phase::Connecting) {
      phase = Phase::Associated; associatedAt = now;
      Serial.println("[wifi] associated with configured AP; waiting for DHCP/IP (15s deadline)");
    } else if (event.kind == ARDUINO_EVENT_WIFI_STA_LOST_IP && phase == Phase::Online) {
      failed("DHCP/IP lost");
    } else if (event.kind == ARDUINO_EVENT_WIFI_STA_STOP && phase != Phase::Backoff) {
      failed("station stopped unexpectedly");
    }
  }
  if (pendingDisconnects && reasonLog.allow(now, 10000)) {
    Serial.printf("[wifi] disconnected; latest_reason=%u (%s); events_since_report=%lu\n",
        lastDisconnectReason, reasonName(lastDisconnectReason), static_cast<unsigned long>(pendingDisconnects));
    pendingDisconnects = 0;
  }
  const int status = WiFi.status();
  if (status != previousStatus && statusLog.allow(now, 10000)) {
    Serial.printf("[wifi] status=%d (%s)\n", status, statusName(status)); previousStatus = status;
  }
  const bool hasIP = status == WL_CONNECTED && WiFi.localIP() != IPAddress(0, 0, 0, 0);
  if (hasIP && phase != Phase::Online) online();
  if (phase == Phase::Online && !hasIP) failed("IP connectivity lost");
  if (phase == Phase::Scanning) {
    const int count = WiFi.scanComplete();
    if (count != WIFI_SCAN_RUNNING) finishScan(count);
    else if (now - scanAt >= 10000) { esp_wifi_scan_stop(); finishScan(-1); }
  } else if (phase == Phase::Backoff && retry.ready(now)) {
    if (retry.attempts == 0) startScan(); else beginAttempt();
  } else if (phase == Phase::Connecting || phase == Phase::Associated) {
    const auto timeout = lgnet::connectionTimeout(now, startedAt, phase == Phase::Associated, associatedAt);
    if (timeout == lgnet::ConnectionTimeout::Dhcp) failed("DHCP timeout after association; inspect router lease pool/VLAN");
    else if (timeout == lgnet::ConnectionTimeout::Association) failed("association timeout; no DHCP stage reached");
  }
  if (phase != Phase::Online) return false;
  if (probePending && lgnet::reached(now, probeAt)) {
    probePending = false;
    networkProbes();
    probeAt = millis() + 60000;
  } else if (!probePending && lgnet::reached(now, probeAt)) probePending = true;
  const bool ready = verifiedClockReady();
  if (ready && !clockWasReady) Serial.println("[clock] VERIFIED prerequisite satisfied: SNTP update received this boot; UTC plausible; TLS remains mandatory");
  if (!ready && clockLog.allow(millis(), 60000)) Serial.println("[clock] NOT VERIFIED; Firebase gated; check NTP DNS and outbound UDP/123 (a plausible RTC alone is insufficient)");
  clockWasReady = ready;
  if (!ready && ntpStarted && millis() - ntpAt >= 60000) {
    ntpAt = millis();
    configTime(0, 0, "time.cloudflare.com", "time.google.com");
    Serial.println("[clock] bounded SNTP retry (60s); authentication remains gated");
  }
  if (healthLog.allow(millis(), 120000)) Serial.printf("[network] health: uptime_s=%lu free_heap=%u min_heap=%u stack_high_water=%u dropped_events=%lu\n",
      static_cast<unsigned long>(millis() / 1000), ESP.getFreeHeap(), ESP.getMinFreeHeap(),
      static_cast<unsigned>(uxTaskGetStackHighWaterMark(nullptr)), static_cast<unsigned long>(droppedEvents.load()));
  return WiFi.status() == WL_CONNECTED && WiFi.localIP() != IPAddress(0, 0, 0, 0);
}

void reportControllerReset() {
  const esp_reset_reason_t reason = esp_reset_reason();
  const char* name = "other_or_unknown";
  switch (reason) {
    case ESP_RST_POWERON: name = "power_on"; break;
    case ESP_RST_EXT: name = "external_reset"; break;
    case ESP_RST_SW: name = "software_restart"; break;
    case ESP_RST_PANIC: name = "panic_exception"; break;
    case ESP_RST_INT_WDT: name = "interrupt_watchdog"; break;
    case ESP_RST_TASK_WDT: name = "task_watchdog"; break;
    case ESP_RST_WDT: name = "other_watchdog"; break;
    case ESP_RST_BROWNOUT: name = "brownout_check_supply_relay_noise_and_grounding"; break;
    case ESP_RST_DEEPSLEEP: name = "deep_sleep_wakeup"; break;
    default: break;
  }
  Serial.printf("[boot] reset_reason=%d (%s); free_heap=%u\n", static_cast<int>(reason), name, ESP.getFreeHeap());
}
