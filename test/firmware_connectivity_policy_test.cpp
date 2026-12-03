#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include "../firmware/lettuce_guard_esp32/connectivity_policy.h"

int main() {
  using namespace lgnet;
  RetryPolicy retries;
  assert(retries.ready(0));
  retries.started();
  assert(retries.attempts == 1 && retries.failed(100) == 5000);
  assert(!retries.ready(5099) && retries.ready(5100));
  retries.started();
  assert(retries.attempts == 2 && retries.failed(6000) == 15000);
  assert(!retries.ready(20999) && retries.ready(21000));
  retries.started();
  assert(retries.attempts == 3 && retries.failed(22000) == 300000);
  assert(retries.attempts == 0 && !retries.ready(321999) && retries.ready(322000));
  puts("PASS: three-attempt bursts and five-minute cooldown");

  retries.started(); retries.failed(400000); retries.success();
  assert(retries.attempts == 0 && retries.ready(400001));
  puts("PASS: successful IP assignment resets the retry burst");

  RetryPolicy wrap;
  wrap.started(); wrap.failed(UINT32_MAX - 1000);
  assert(!wrap.ready(UINT32_MAX - 1) && !wrap.ready(3998) && wrap.ready(3999));
  puts("PASS: retry deadline across millis rollover");

  assert(connectionTimeout(19999, 0, false, 0) == ConnectionTimeout::None);
  assert(connectionTimeout(20000, 0, false, 0) == ConnectionTimeout::Association);
  assert(connectionTimeout(21000, 0, true, 10000) == ConnectionTimeout::None);
  assert(connectionTimeout(24999, 0, true, 10000) == ConnectionTimeout::None);
  assert(connectionTimeout(25000, 0, true, 10000) == ConnectionTimeout::Dhcp);
  assert(connectionTimeout(14998, 0, true, UINT32_MAX) == ConnectionTimeout::None);
  assert(connectionTimeout(14999, 0, true, UINT32_MAX) == ConnectionTimeout::Dhcp);
  puts("PASS: separate association and DHCP deadlines, including rollover");

  assert(!clockReady(false, 1800000000, 1000, 0));
  assert(!clockReady(true, 1699999999, 1000, 0));
  assert(!clockReady(true, 4102444800LL, 1000, 0));
  assert(clockReady(true, 1800000000, 1000, 0));
  puts("PASS: plausible RTC alone cannot bypass SNTP and range checks");

  assert(clockReady(true, 1800000000, 86399999, 0));
  assert(!clockReady(true, 1800000000, 86400000, 0));
  assert(clockReady(true, 1800000000, 1000, UINT32_MAX - 1000));
  puts("PASS: verified clock expires after 24 hours and handles rollover");

  RateLimit logs;
  assert(logs.allow(0, 60000));
  for (uint32_t t = 1; t < 60000; t += 100) assert(!logs.allow(t, 60000));
  assert(logs.allow(60000, 60000) && !logs.allow(60001, 60000));
  puts("PASS: repeated loop ticks do not flood logs");

  RateLimit wrappedLogs;
  assert(wrappedLogs.allow(UINT32_MAX - 500, 1000));
  assert(!wrappedLogs.allow(498, 1000) && wrappedLogs.allow(499, 1000));
  puts("PASS: diagnostic rate limit across millis rollover");

  assert(serverAccepted(200) && serverAccepted(204));
  const int rejected[] = {-11, -1, 0, 201, 202, 301, 302, 400, 401, 403, 429, 500, 503};
  for (int status : rejected) assert(!serverAccepted(status));
  puts("PASS: failures/redirects cannot be reported as acknowledged writes");
  return 0;
}
