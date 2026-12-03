#include <Arduino.h>
#include <ArduinoJson.h>
#include <HTTPClient.h>
#include <NetworkClientSecure.h>
#include <WiFi.h>
#include <freertos/FreeRTOS.h>
#include <freertos/queue.h>
#include <freertos/task.h>
#include <time.h>
#include "device_config.h"
#include "secure_telemetry.h"
#include "network_connectivity.h"
#include "connectivity_policy.h"

// Prevent HTTP library debugging from printing URLs containing ID tokens.
#if defined(CORE_DEBUG_LEVEL) && CORE_DEBUG_LEVEL > 0
#error "Secure telemetry requires CORE_DEBUG_LEVEL=0 (credentials must not be logged)."
#endif

extern const char* FIREBASE_HOST;
extern const char* DEVICE_ID;

namespace {
constexpr size_t PAYLOAD_BYTES = 1536;
constexpr uint32_t PACKET_MAX_AGE_MS = 9000;
constexpr uint32_t REQUEST_TIMEOUT_MS = 5000;
constexpr uint8_t MAX_UPLOAD_ATTEMPTS = 3;
struct Packet {
  uint32_t sampledAt;
  char payload[PAYLOAD_BYTES];
};
QueueHandle_t currentQueue = nullptr;
QueueHandle_t historyQueue = nullptr;
String idToken;
String refreshToken;
uint32_t refreshAt = 0;
uint32_t authRetryAt = 0;
uint8_t authFailures = 0;
uint32_t nextUploadAt = 0;
lgnet::RateLimit uploadErrors;
lgnet::RateLimit uploadSuccess[2];
uint32_t confirmedUploads[2] = {0, 0};

bool reached(uint32_t now, uint32_t deadline) {
  return static_cast<int32_t>(now - deadline) >= 0;
}

String formEncode(const String& value) {
  const char* hex = "0123456789ABCDEF";
  String result;
  result.reserve(value.length() * 3);
  for (size_t i = 0; i < value.length(); i++) {
    const uint8_t c = static_cast<uint8_t>(value[i]);
    if (isalnum(c) || c == '-' || c == '_' || c == '.' || c == '~') result += char(c);
    else { result += '%'; result += hex[c >> 4]; result += hex[c & 15]; }
  }
  return result;
}

bool beginVerified(HTTPClient& http, NetworkClientSecure& tls, const String& url) {
  // Arduino-ESP32 3.3.12's built-in CA bundle validates chain AND hostname.
  // Never fall back to setInsecure(), HTTP, a fingerprint or an IP endpoint.
  tls.useBuiltinCACertBundle();
  tls.setHandshakeTimeout(8);
  http.setConnectTimeout(4000);
  http.setTimeout(REQUEST_TIMEOUT_MS);
  http.setFollowRedirects(HTTPC_DISABLE_FOLLOW_REDIRECTS);
  http.useHTTP10(true);  // Auth stream parsing does not need chunk framing.
  return http.begin(tls, url);
}

void authFailed() {
  authFailures = min<uint8_t>(authFailures + 1, 3);
  // Three bounded attempts (5s, 10s, then 5-minute cooldown), not a busy loop.
  const uint32_t delayMs = authFailures >= 3 ? 300000 : 5000UL << (authFailures - 1);
  authRetryAt = millis() + delayMs;
  Serial.printf("[firebase] auth backoff=%lu ms; no token/credentials logged\n", static_cast<unsigned long>(delayMs));
}

// Remote messages are untrusted and may echo account information. Only return
// fixed local labels; never print raw response bodies or credential-bearing URLs.
const char* authErrorLabel(const String& message) {
  if (message.startsWith("API key not valid.")) return "API_KEY_INVALID";
  static const char* const allowed[] = {
    "INVALID_LOGIN_CREDENTIALS", "EMAIL_NOT_FOUND", "INVALID_PASSWORD", "USER_DISABLED",
    "API_KEY_INVALID", "INVALID_API_KEY", "OPERATION_NOT_ALLOWED", "TOO_MANY_ATTEMPTS_TRY_LATER",
    "INVALID_REFRESH_TOKEN", "TOKEN_EXPIRED", "USER_NOT_FOUND", "PROJECT_NUMBER_MISMATCH",
    "CONFIGURATION_NOT_FOUND", "API_KEY_SERVICE_BLOCKED", "API_KEY_HTTP_REFERRER_BLOCKED"
  };
  for (const char* label : allowed) {
    const size_t length = strlen(label);
    if (message == label || (message.startsWith(label) &&
        (message[length] == ' ' || message[length] == ':'))) return label;
  }
  return "unclassified_error_details_withheld";
}

void reportTransportFailure(const char* stage, int status, NetworkClientSecure& tls) {
  char withheld[64];
  const int tlsCode = tls.lastError(withheld, sizeof(withheld));
  Serial.printf("[firebase] %s transport_status=%d TLS_error_code=%d; check DNS/TCP/TLS/timeout diagnostics\n", stage, status, tlsCode);
}

bool authenticate() {
  if (WiFi.status() != WL_CONNECTED || !verifiedClockReady()) return false;
  if (idToken.length() && !reached(millis(), refreshAt)) return true;
  if (!reached(millis(), authRetryAt)) return false;
  const bool refreshing = refreshToken.length() > 0;
  Serial.printf("[firebase] %s attempt; verified-clock gate satisfied\n", refreshing ? "token_refresh" : "password_auth");
  String url;
  String body;
  if (refreshing) {
    url = String("https://securetoken.googleapis.com/v1/token?key=") + formEncode(LG_FIREBASE_API_KEY);
    body = String("grant_type=refresh_token&refresh_token=") + formEncode(refreshToken);
  } else {
    url = String("https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=") + formEncode(LG_FIREBASE_API_KEY);
    StaticJsonDocument<1024> credentials;
    credentials["email"] = LG_DEVICE_EMAIL;
    credentials["password"] = LG_DEVICE_PASSWORD;
    credentials["returnSecureToken"] = true;
    if (credentials.overflowed()) { authFailed(); return false; }
    serializeJson(credentials, body);
  }
  NetworkClientSecure tls;
  HTTPClient http;
  if (!beginVerified(http, tls, url)) {
    Serial.println("[firebase] auth HTTPS initialization failed; TLS remains required");
    authFailed(); return false;
  }
  http.addHeader("Content-Type", refreshing ? "application/x-www-form-urlencoded" : "application/json");
  const int status = http.POST(body);
  body = "";
  if (status != 200) {
    if (status < 0) reportTransportFailure("auth", status, tls);
    else {
      StaticJsonDocument<128> filter;
      filter["error"]["message"] = true;
      DynamicJsonDocument errorResponse(1024);
      const bool oversized = http.getSize() > 4096;
      const DeserializationError parseError = oversized ? DeserializationError(DeserializationError::NoMemory) :
          deserializeJson(errorResponse, http.getStream(), DeserializationOption::Filter(filter), DeserializationOption::NestingLimit(6));
      const String message = errorResponse["error"]["message"] | "";
      Serial.printf("[firebase] auth HTTP=%d category=%s\n", status,
          parseError ? "unavailable_or_invalid_error_body" : authErrorLabel(message));
    }
    if (refreshing && (status == 400 || status == 401 || status == 403)) {
      refreshToken = "";
      idToken = "";  // Next bounded attempt performs a fresh password login.
    }
    http.end();
    authFailed();
    return false;
  }
  DynamicJsonDocument response(8192);
  const DeserializationError error = deserializeJson(response, http.getStream(), DeserializationOption::NestingLimit(8));
  http.end();
  const String uid = response[refreshing ? "user_id" : "localId"] | "";
  const String nextId = response[refreshing ? "id_token" : "idToken"] | "";
  const String nextRefresh = response[refreshing ? "refresh_token" : "refreshToken"] | "";
  const uint32_t ttl = response[refreshing ? "expires_in" : "expiresIn"].as<uint32_t>();
  if (error || uid != LG_DEVICE_EXPECTED_UID || nextId.length() == 0 ||
      nextRefresh.length() == 0 || ttl < 120 || ttl > 86400) {
    const char* category = error ? "JSON_parse_failed" : uid != LG_DEVICE_EXPECTED_UID ? "UID_mismatch" :
        nextId.length() == 0 || nextRefresh.length() == 0 ? "token_fields_missing" : "token_TTL_invalid";
    Serial.printf("[firebase] auth HTTP=200 rejected: %s; token acquisition NOT confirmed\n", category);
    idToken = "";
    refreshToken = "";
    authFailed();
    return false;
  }
  idToken = nextId;
  refreshToken = nextRefresh;  // Refresh tokens can rotate; never persist to Git/NVS.
  refreshAt = millis() + (ttl - 60) * 1000UL;
  authRetryAt = millis();
  authFailures = 0;
  Serial.printf("[firebase] auth HTTP=200; %s; expected UID verified; token acquired; TTL=%lu s\n",
      refreshing ? "token_refreshed" : "device_authenticated", static_cast<unsigned long>(ttl));
  return true;
}

void upload(const Packet& packet, bool history) {
  for (uint8_t attempt = 0; attempt < MAX_UPLOAD_ATTEMPTS; attempt++) {
    // Do not upload delayed old samples with a new Firebase server timestamp.
    if (WiFi.status() != WL_CONNECTED || !verifiedClockReady() || !authenticate()) return;
    if (millis() - packet.sampledAt > PACKET_MAX_AGE_MS) return;
    NetworkClientSecure tls;
    HTTPClient http;
    const String url = String(FIREBASE_HOST) + "/devices/" + DEVICE_ID +
      (history ? "/history.json?auth=" : "/current.json?auth=") + formEncode(idToken) + "&print=silent";
    if (!beginVerified(http, tls, url)) {
      nextUploadAt = millis() + 30000;
      if (uploadErrors.allow(millis(), 30000)) Serial.println("[firebase] telemetry HTTPS initialization failed; no insecure fallback");
      return;
    }
    http.addHeader("Content-Type", "application/json");
    const int status = history ? http.POST(String(packet.payload)) : http.PUT(String(packet.payload));
    if (lgnet::serverAccepted(status)) {
      http.end();
      nextUploadAt = millis();
      const size_t index = history ? 1 : 0;
      ++confirmedUploads[index];
      if (uploadSuccess[index].allow(millis(), 60000)) Serial.printf("[firebase] %s authenticated write CONFIRMED by server; HTTP=%d; total_accepted=%lu\n",
          history ? "history" : "current", status, static_cast<unsigned long>(confirmedUploads[index]));
      return;
    }
    if (uploadErrors.allow(millis(), 30000)) {
      if (status < 0) reportTransportFailure("telemetry", status, tls);
      else Serial.printf("[firebase] %s write NOT confirmed; HTTP=%d%s\n", history ? "history" : "current", status,
          status == 403 ? "; authorization denied: inspect device mapping/rules; no rules changed" : "");
    }
    http.end();
    nextUploadAt = millis() + (status == 403 ? 300000 : 30000);
    if (status == 403) return;  // Do not create a password-login storm for denied rules.
    if (status == 401) {
      idToken = "";
      refreshAt = 0;
      // Missing mapping/rules are not repaired by rapid repeated password logins.
      authRetryAt = millis() + 30000;
      return;
    }
    if (status > 0 && status != 408 && status != 429 && status < 500) return;
    // Retry at most twice, on this network task only. Uncertain POST results
    // can duplicate a history record; do not claim exactly-once history writes.
    vTaskDelay(pdMS_TO_TICKS(500UL << attempt));
  }
}

void networkTask(void*) {
  startNetworkConnectivity();
  const bool configured = strlen(LG_FIREBASE_API_KEY) && strlen(LG_DEVICE_EMAIL) &&
      strlen(LG_DEVICE_PASSWORD) && strlen(LG_DEVICE_EXPECTED_UID);
  if (!configured) Serial.println("[firebase] uploads disabled: local device configuration missing; Wi-Fi diagnostics remain active");
  Packet packet;
  lgnet::RateLimit waitingLog;
  for (;;) {
    const bool online = pollNetworkConnectivity();
    if (online && verifiedClockReady() && configured && reached(millis(), nextUploadAt)) {
      if (authenticate()) {
        if (xQueueReceive(currentQueue, &packet, 0) == pdTRUE) upload(packet, false);
        if (reached(millis(), nextUploadAt) && xQueueReceive(historyQueue, &packet, 0) == pdTRUE) upload(packet, true);
      }
    } else if (!online && waitingLog.allow(millis(), 60000)) {
      Serial.println("[firebase] waiting for Wi-Fi/IP; clock/authentication/telemetry not confirmed");
    }
    vTaskDelay(pdMS_TO_TICKS(100));
  }
}
}  // namespace

void startSecureTelemetry() {
  currentQueue = xQueueCreate(1, sizeof(Packet));
  historyQueue = xQueueCreate(1, sizeof(Packet));
  if (!currentQueue || !historyQueue ||
      xTaskCreatePinnedToCore(networkTask, "firebase_network", 12288, nullptr, 1, nullptr, 0) != pdPASS) {
    if (currentQueue) vQueueDelete(currentQueue);
    if (historyQueue) vQueueDelete(historyQueue);
    currentQueue = historyQueue = nullptr;
    Serial.println("Firebase network task unavailable; local controller continues");
  }
}

void queueSecureTelemetry(const char* payload, bool history) {
  const QueueHandle_t queue = history ? historyQueue : currentQueue;
  if (!queue) return;
  const size_t length = strlen(payload);
  if (length >= PAYLOAD_BYTES) { Serial.println("Firebase payload exceeds transport capacity"); return; }
  Packet packet;
  packet.sampledAt = millis();
  memcpy(packet.payload, payload, length + 1);
  xQueueOverwrite(queue, &packet);  // Bounded storage; no backlog or network wait.
}
