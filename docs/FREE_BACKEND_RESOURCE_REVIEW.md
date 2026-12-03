# Free backend resource review

Reviewed 2026-11-30, Asia/Manila, against current official documentation, for **one** device/SQLite Durable Object. Account plans and shared usage need owner confirmation. No billing was enabled. Estimates below do not establish production capacity.

> Secure-device continuation: the owner has now confirmed Spark/Free plans. [Prepared authenticated firmware](SECURE_ESP32_TELEMETRY_MIGRATION.md) requests silent successful upload responses and adds periodic Auth refresh; old firmware echo assumptions below are conservative for that future rollout. Actual telemetry/history/alert sizes and account-wide usage still need measurement after approved migration. Nothing was deployed/flashed, and capacity is not yet verified.

## Cloudflare

Workers Free currently allows 100,000 incoming requests/day, 10 ms CPU for the small Worker/Cron handler, 50 subrequests/invocation, six concurrent outgoing connections and five Cron entries. Detector work runs in the Durable Object, whose default CPU ceiling is 30 seconds. Local tests do not prove production CPU consumption. See [Workers limits](https://developers.cloudflare.com/workers/platform/limits/) and [DO limits](https://developers.cloudflare.com/durable-objects/platform/limits/).

SQLite DO Free includes 100,000 requests/day, 13,000 GB-s duration/day, 5 million rows read/day, 100,000 rows written/day and 5 GB stored/account. KV-style methods use SQLite rows; setAlarm and deletes each count as row writes. Free exhaustion fails operations rather than authorizing paid use. See [DO pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/).

| Resource | One-device estimate | Meaning |
| --- | --- | --- |
| Alarms | 86,400 / 3 = **28,800/day** | Nominal target before processing delays |
| Cron bootstrap DO requests | **1,440/day** | Enabled config only |
| Total nominal DO invocations | **30,240/day** | Original estimate validated |
| Conservative invocation reserve | 5,760 extra alarms (20%), 144 extra bootstraps (10%), 100 administrative invocations | **36,244/day** total |
| Worker Cron requests | 1,440/day | Public 404/bot traffic is additional |
| DO duration, continuously active | 86,400 x 0.125 = **10,800 GB-s/day**; 0.128 gives 11,059.2 | One fits 13,000 before other usage; two continuously active objects do not |
| Base SQLite reads | ~4/cycle + getAlarm/bootstrap = **116,640/day** | ~139,824 with the same alarm/bootstrap reserve, before caching |
| Base SQLite writes | 28,800 alarm writes + ~25 token-cache writes/day | Reserve: 34,560 alarms + 1,584 pessimistic bootstrap repairs + 25 token writes |
| Small busy-day write reserve | 300 alert revisions x 12 additional writes + 1,000 delivery batches/retries x 3 additional writes + 100 admin writes | ~**42,869 writes/day** total under these assumptions |
| Stored DO data | OAuth token, notification queue, current cursor | Normally small; backlog/registration growth must be measured |

The reserve assumes a few users/installations. It cannot bound unlimited registrations, persistent outages or arbitrary churn. Platform failures can also retry alarms: six retries for every nominal alarm would yield **203,040** DO requests/day including bootstrap, above Free. Caught normal errors schedule the next cycle; an uncaught platform failure may trigger automatic retries. See [alarm semantics](https://developers.cloudflare.com/durable-objects/api/alarms/).

Normal fresh samples require **five RTDB requests/cycle**: current GET, temperature-state GET/PUT, system-state GET/PUT. A retained temperature event adds a mirror GET; an active one adds assignment GET and two action GETs. Each system-state entry, including retained resolved entries, adds an event mirror GET. Nine system keys plus an active temperature event produce about **18 RTDB requests/cycle**, before new events, CAS, receipt, registration or OAuth work. This is roughly **144,000-518,400 outbound RTDB calls/day** at nominal cadence. They are not each incoming Worker/DO requests.

Conditional successful PUTs currently echo their state values. Closing the body prevents connection leaks; it cannot be assumed to eliminate Firebase egress. Each CAS retries at most five times. A cycle-wide 45-fetch guard prevents source fetches from silently multiplying past 50; redirects/platform accounting can add work, so production URLs must respond directly. Hitting the guard defers the remainder, potentially delaying an event.

OAuth tokens are cached until sixty seconds before expiry: with a usual 3,600-second token, budget ~25 refreshes/day, ~30 with 20% reserve, plus restarts/failures. Signing CPU/actual expiry remain live checks. Example FCM volume: 300 revisions x two installations = 600 sends/day, or 720 with 20% reserve. Four attempts/alarm limits a batch, not total queue size. Revalidation adds two database GETs/attempt; invalid cleanup adds GET/DELETE. At most five registration reads run concurrently.

App acknowledgment/presentation goes directly to Firebase and adds state/action/event traffic and possible CAS contention, not an independent public Worker/DO request. Account-wide dashboards must include all other Workers/DOs and user traffic.

## Poll cadence and confirmation requirement

`POLL_INTERVAL_MS=3000` is unchanged. Alarms schedule three seconds **after completion**, so spacing includes processing/runtime lateness. The local workerd test observed approximately three-second gaps with intercepted fast responses; this is not measured production latency. An eight-second shared network deadline aims to leave ~one second within the existing twelve-second sample gap after rescheduling; CPU/storage/runtime delays can still exceed it. There is no real-time guarantee.

Three distinct ordinary abnormal samples nominally span six seconds from first to third, plus poll phase, processing and FCM. Extreme temperature uses the existing immediate branch. It is incorrect to describe all alert latency as 0-3 seconds. Outages, stale readings, throttling or gaps can reset confirmation or miss short conditions. One-minute Cron evaluation would violate the gap semantics and was not substituted. FCM backoff delays delivery while evaluation continues.

## Firebase: actual size estimate is pending

Spark currently includes 1 GB RTDB stored, 10 GB downloaded/month and 100 simultaneous realtime connections. FCM is no-cost. REST requests differ from persistent realtime connections; phone SDK listeners and other clients still contribute. See [Firebase pricing](https://firebase.google.com/pricing).

The read-only request to the actual current node returned **Permission denied**. No authorized telemetry response size was measured. No credentials were created/searched for or readings fabricated. Therefore an **actual-payload-based monthly estimate cannot yet be completed**. The owner-run read-only script `cloudflare/scripts/measure-bandwidth.mjs` is ready; follow the [runbook](CLOUDFLARE_FREE_BACKEND.md).

Firebase counts payload, protocol and encryption traffic, including write responses. Its guide estimates ~3.5 KB for an initial TLS handshake; connection reuse determines frequency. Response body/header lengths alone do not measure billable wire traffic. Use [RTDB billing guidance](https://firebase.google.com/docs/database/usage/billing) and Console Usage to validate assumptions.

For thirty days, N=864,000 nominal polls. Let C=current bytes, T=temperature-state bytes, S=system-state bytes, E=event/action/assignment responses per cycle, R=requests/cycle, H=overhead/response and q=fraction opening a new TLS connection:

```text
B = C + 2T + 2S + E
Worker monthly GB = 1.20 x 864,000 x [B + R x (H + 3500q)] / 1,000,000,000
```

The 20% reserve is not a bound for arbitrary failures/growth. The script uses actual current response shapes, assumes H=500 bytes and reports q=0%, 1%, 100%. State transitions/action requests grow, so remeasure after alerts. It prints aggregate sizes only, without key material, UIDs, registrations or readings.

**Illustration only, not measured data:** C=800, T=250, S=100, E=0, R=5 gives B=1,500 bytes/cycle. With H=500:

| New TLS connection fraction | Worker GB/month including 20% reserve |
| --- | ---: |
| 0% | 4.147 |
| 1% | 4.329 |
| 100% | 22.291 |

Even basic polling can exceed Spark with frequent new connections. There is no evidence yet for choosing the favorable case. Retained events, large action trees and many targets add traffic.

The app polls current every three seconds and refreshes history/alerts every thirty seconds while open. Its current provider can fetch system-event history twice per refresh, directly and through temperature sync. Payload-only use per continuously open phone is approximately:

```text
864,000C + 86,400 x (history100 + temperatureEvents50 + 2 x systemEvents100 + temperatureState)
```

Multiply by foreground duty cycle/users; add HTTP/TLS, startup/reconnect and actions. Illustratively, a repeated 70,000-byte history window alone is **6.048 GB/month**. With 50,000 bytes of temperature events and two 80,000-byte system feeds, collection refresh payload alone is **24.192 GB/month**, before current readings/Worker. These are sensitivity examples, not observed history sizes.

ESP32 writes current every three seconds and history every five minutes (288 history records/day, ~8,640/thirty days). Its TLS/response echoes also consume shared download allowance. Multiply actual record size by retention for storage; alert history is additional. No records were deleted and no retention/firmware change was introduced. Console and other clients add usage too.

## Decision

**One-object Cloudflare estimates fit Free under the stated workload/reserve; Spark capacity remains unverified.** Keep billing and activation unchanged until authorized size results, actual Usage, expected foreground use/installation counts and shared Cloudflare usage are available.

If measured usage exceeds Spark, review reducing redundant unchanged state/event reads, using silent successful-write responses, connection reuse and unchanged history refreshes while preserving existing visible behavior. Such optimizations require a separately reviewed change/regression check; none was silently applied here. Preserve three-second evaluation and twelve-second gap semantics. Do not automatically choose slower polling, Blaze or paid Workers. No uncontrolled production load test is authorized.
