#pragma once
#include <stdint.h>

namespace lgnet {
inline bool reached(uint32_t now, uint32_t deadline) {
  return static_cast<int32_t>(now - deadline) >= 0;
}

// No Arduino dependencies: the same timing policy is exercised by host tests.
struct RetryPolicy {
  uint8_t attempts = 0;
  uint32_t nextAt = 0;
  bool waiting = false;
  bool ready(uint32_t now) const { return !waiting || reached(now, nextAt); }
  void started() { ++attempts; waiting = false; }
  uint32_t failed(uint32_t now) {
    const uint32_t delayMs = attempts >= 3 ? 300000 : attempts == 2 ? 15000 : 5000;
    if (attempts >= 3) attempts = 0;
    waiting = true;
    nextAt = now + delayMs;
    return delayMs;
  }
  void success() { attempts = 0; waiting = false; }
};

struct RateLimit {
  bool emitted = false;
  uint32_t nextAt = 0;
  bool allow(uint32_t now, uint32_t interval) {
    if (emitted && !reached(now, nextAt)) return false;
    emitted = true;
    nextAt = now + interval;
    return true;
  }
};

enum class ConnectionTimeout { None, Association, Dhcp };
inline ConnectionTimeout connectionTimeout(uint32_t now, uint32_t startedAt,
                                           bool associated, uint32_t associatedAt) {
  if (associated) return now - associatedAt >= 15000 ? ConnectionTimeout::Dhcp : ConnectionTimeout::None;
  return now - startedAt >= 20000 ? ConnectionTimeout::Association : ConnectionTimeout::None;
}

inline bool clockReady(bool synchronizedThisBoot, int64_t epoch, uint32_t now, uint32_t syncedAt) {
  // Plausible RTC alone is insufficient. Require a received SNTP update this boot
  // and expire that evidence after 24 hours. TLS still validates certificates.
  return synchronizedThisBoot && epoch >= 1700000000LL && epoch < 4102444800LL &&
         now - syncedAt < 86400000UL;
}

inline bool serverAccepted(int status) { return status == 200 || status == 204; }
}  // namespace lgnet
