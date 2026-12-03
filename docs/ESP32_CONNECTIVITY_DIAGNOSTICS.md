# ESP32 Wi-Fi and Firebase connectivity diagnostic repair

2026-12-01, Asia/Manila. **Implementation and regression tests passed; the clean
ESP32 build is in progress. Physical connectivity remains PENDING.**

## Root cause and limits of the evidence

The original firmware started Wi-Fi once, then called `WiFi.begin()` again every
ten seconds whenever `WiFi.status()` was not `WL_CONNECTED`. It never reported
association, assigned IP, disconnect reasons, or AP visibility. ESP32 core
3.3.12's installed `WiFiSTA.cpp` forwards each `begin()` to `STA.connect()`;
`STA.cpp` reconfigures the station and can disconnect an existing association.
Thus the ten-second loop could interrupt association/DHCP and competed with
the SDK's default automatic reconnection. This is a verified lifecycle defect;
whether it caused this particular physical failure is not yet established.

The Firebase worker combined Wi-Fi and clock into one condition and one repeated
message. It cannot authenticate while either prerequisite is missing. The
reported messages therefore do not prove a Firebase password, UID, database-rule,
or TLS failure. There was no evidence of a successful Wi-Fi/IP transition in the
reported serial output, and no separate evidence of an SNTP update.

The local configuration is selected for owner builds. All six required fields
are defined as nonempty strings, with no obvious placeholder or leading/trailing
whitespace. This verifies loading and syntax; it does not prove that the AP
password or device account is accepted by the respective server. Secrets were
not replaced. A plausible RTC value alone no longer satisfies the clock gate.

The physical cause (AP band/security/range, password, DHCP, router/DNS/NTP,
power/reset, or another hardware condition) remains PENDING until the new
diagnostics run on the ESP32. Previously successful flashing and initialization
were reported by the owner; this task has not reflashed or reset the board.

## Modified files

| File | Change |
|---|---|
| `firmware/lettuce_guard_esp32/lettuce_guard_esp32.ino` | Remove sensor-loop Wi-Fi restarts, log reset reason at boot, and rate-limit local sample summaries. |
| `firmware/lettuce_guard_esp32/device_config.h` | Add a nonsecret local/review configuration-source marker. |
| `firmware/lettuce_guard_esp32/secure_telemetry.cpp` | Own connectivity from the network task; enforce clock gating, sanitized auth/HTTP diagnostics, cooldowns and server-confirmed write reports. |
| `firmware/lettuce_guard_esp32/secure_telemetry.h` | Document network-task ownership. |
| `firmware/lettuce_guard_esp32/network_connectivity.cpp` | Implement event-driven Wi-Fi lifecycle, AP scan, DHCP/DNS/TCP/SNTP diagnostics, reset reporting and bounded logging. |
| `firmware/lettuce_guard_esp32/network_connectivity.h` | Declare the network-task-only diagnostics interface and boot reporter. |
| `firmware/lettuce_guard_esp32/connectivity_policy.h` | Share retry/deadline/clock/log/acknowledgement policy between firmware and native tests. |
| `tools/build-esp32-firmware.ps1` | Require the three new connectivity source/header files during preflight. |
| `test/firmware_connectivity_test.mjs` | Guard task isolation, callback safety, TLS/clock gates, sanitized logs and acknowledgement handling. |
| `test/firmware_connectivity_policy_test.cpp` | Execute native retry, DHCP, rollover, clock, log-limit and server-status cases. |
| `test/run_firmware_connectivity_tests.ps1` | Run JavaScript checks and compile/run the actual policy with the installed MSVC tools. |
| `docs/ESP32_CONNECTIVITY_DIAGNOSTICS.md` | Record findings, verification, serial interpretation and manual upload instructions. |
| `docs/ESP32_FIRMWARE_BUILD.md` | Link this diagnostic workflow from the existing build guide. |

`secrets.local.h`, `secrets.example.h`, all production Firebase rules, Cloudflare
configuration and the existing hardware test/expected hashes remain unchanged.

## Implemented behavior

The sensor loop now starts one core-0 network task and performs no Wi-Fi
connection, scan, DNS or TLS operation. The Wi-Fi event callback copies only
event IDs and disconnect reason codes into a bounded zero-wait queue; the
network task owns all diagnostics and recovery. SDK auto-reconnect is disabled
so the application owns scheduling. ESP-IDF can still perform its internal
initial retry/handshake exchanges; the three-attempt limit counts application
connection attempts, not individual radio frames.

| Stage | Behavior |
|---|---|
| Configuration | Report `secrets.local.h` versus empty review template, and populated/missing booleans only. |
| AP discovery | Async 2.4 GHz scan before each retry burst, ten-second scan deadline; report only matching-AP count, best RSSI, channel and security code. No SSID/BSSID/MAC values are logged. A hidden/unobserved AP is still attempted. |
| Association | One `WiFi.begin()` per application attempt, with a twenty-second association deadline. |
| DHCP/IP | After association, allow fifteen seconds independently for IP assignment; log assigned IP, gateway, RSSI and channel on success. |
| Recovery | Wait five seconds after attempt 1, fifteen seconds after attempt 2, then five minutes after attempt 3. A successful IP connection resets the burst. |
| Disconnects | Report numeric reason plus a fixed descriptive label. Rapid events are coalesced; the latest reason and event count are emitted at most once per ten seconds. |
| Internet reachability | Separate two-second TCP/443 probe to `1.1.1.1`, sending no credentials or application data. Success proves only that destination/port is reachable, not Firebase, TLS or unrestricted internet. Failure may mean that probe destination is blocked. |
| DNS | Separately report primary/fallback NTP, Firebase sign-in and database hostname resolution. Calls use the installed SDK's resolver and run only on the network task. |
| Clock | Start SNTP after IP assignment. Require an SNTP callback this boot, a plausible UTC range and sync evidence less than 24 hours old. Retry SNTP setup every sixty seconds while unverified. Never authenticate or upload through an unverified clock gate. |
| Firebase authentication | Report password-login/token-refresh stage and HTTP status. Report only allowlisted local error labels, never raw remote bodies, account identifiers, URLs or tokens. HTTP 200 alone is insufficient: UID, token fields and TTL must validate. |
| TLS | Built-in CA bundle and hostname verification remain enabled; TLS failures report numeric error codes only. No insecure fallback was added. |
| Telemetry | Only HTTP 200/204 from the authenticated request can produce a `CONFIRMED by server` message. The current/history queues, paths, stale-packet cutoff and bounded retries remain intact. |
| Upload failures | Thirty-second packet cooldown; HTTP 401 schedules bounded token recovery; HTTP 403 causes a five-minute upload cooldown without repeated password sign-ins or changing rules. Successful retries clear the packet cooldown. |
| Resets | Report `esp_reset_reason()` code/name once per boot, including brownout, panic and watchdog categories. No new restart call or reset mechanism is added. |

Clock verification here means evidence of a recent SNTP update and plausible
UTC; ordinary SNTP is not cryptographically authenticated. HTTPS still performs
certificate-chain and hostname verification. A public TCP probe never authorizes
Firebase traffic or substitutes for the clock/TLS/authentication gates.

Sensor summaries, successful current/history write summaries, and repeated
offline/clock messages are limited to once per minute. Error summaries use a
thirty-second limit, disconnect/status summaries ten seconds, and network health
(uptime, free/minimum heap, task stack watermark, dropped event count) two minutes.
Transition/attempt messages are bounded by the connection/authentication policy.
No complete sensor JSON document is repeatedly dumped to Serial.

## Reading the new serial diagnostics

These are diagnostic markers to look for after an authorized upload, not
observations claimed from the hardware:

| Marker / outcome | Interpretation and next check |
|---|---|
| Repeated `[boot]` lines | The controller is rebooting. Use its reset code; investigate power/grounding/relay noise for brownouts, or crash/watchdog evidence for those categories. Repeated Wi-Fi attempts without new boot lines are retries, not proof of resets. |
| `[config] source=secrets.local.h` | This running build selected the private local header. Values remain withheld. |
| AP not observed / reason 201 | Check the 2.4 GHz radio, exact locally configured SSID, channel, range and hidden-SSID settings. A scan miss does not prove the AP is absent. |
| Reason 202, 15 or 204 | Check credential agreement, AP security compatibility and signal; the code alone does not prove a wrong password. |
| Associated, then DHCP timeout | Wi-Fi association was reached; inspect DHCP lease availability, router/VLAN settings and gateway configuration. |
| IP present, public TCP probe fails | Investigate uplink/firewall/captive portal or a blocked probe destination; this is separate from DNS. |
| TCP reachable, DNS failures | Inspect DHCP-provided DNS, router DNS forwarding or name filtering. |
| DNS succeeds, clock remains unverified | Inspect outbound UDP/123, NTP access and router filtering. DNS/TCP success does not prove NTP delivery. |
| Clock verified, negative Firebase transport status | Use the numeric transport/TLS error, endpoint DNS checks and firewall/TLS conditions; never disable verification. |
| Auth HTTP 400/401 plus safe error category | Investigate API-key/project/account/provider configuration without copying secrets into logs or source. |
| HTTP 200 rejected for UID/token/TTL | The auth response failed device-identity or token validation. Inspect local provisioning; no ID token is accepted. |
| Authenticated write HTTP 403 | Inspect device mapping and existing published rules manually; no automatic rule repair/public access is attempted. |
| `authenticated write CONFIRMED by server` | A specific authenticated request received HTTP 200/204. Logged counters summarize accepted requests; they do not guarantee exactly-once history delivery. |

## Hardware and measurement preservation

The unchanged existing region-hash regression covers the GPIO definitions,
calibration constants, sensor algorithms, telemetry field formulas, local pump
call and complete pump/measurement helper functions. GPIOs remain DHT22=4,
DS18B20=15, pH=34, TDS=35, trigger=5, echo=18, relay=26. Relay polarity remains
active-high, pump start/stop 23/22 C, minimum level 25%, tank depth 30 cm,
sampling 3,000 ms and history 300,000 ms. Fail-safe pump shutdown and offline
operation remain in the sensor task.

Disconnected DHT/DS18B20/ultrasonic readings continue to use the existing error
flags and pump fail-safe paths. Error-marked zero placeholders in the existing
payload are not validated measurements. Floating analog inputs can look
plausible; pH/TDS probe presence and calibration remain explicitly **unverified**
until inspected on hardware. No simulated readings, probe-presence claims, new
calibration formulas or sensor-validity thresholds were introduced.

## Tests and actual compilation

Run the regression suite:

```powershell
powershell.exe -NoProfile -File .\test\run_firmware_connectivity_tests.ps1
```

Result: **six JavaScript tests and nine native C++ policy cases PASSED**. The
native tests execute the same header used by firmware, compiled with the
installed Visual Studio x64 C++ tools. Cases cover three-attempt bursts, cooldown,
successful-IP reset, association versus DHCP timing, 32-bit timer rollover,
SNTP/range/freshness gates, rate limiting and rejected HTTP status codes. The
existing hardware expected hashes were not changed.

Actual firmware build command:

```powershell
powershell.exe -NoProfile -File .\tools\build-esp32-firmware.ps1
```

Compilation result and exact generated binary: **PENDING current clean build**.
The build uses core 3.3.12, `esp32:esp32:esp32:UploadSpeed=115200`, a unique
user-local TEMP/TMP/build directory and two jobs. It verifies original source
hashes/timestamps and generated sources before marking the artifact successful.

## Security and verification checklist

The local secrets file is unchanged, ignored and untracked. Changed firmware
sources contain no local credential string literals. Core debug logging must
remain disabled because SDK Wi-Fi/HTTP logs can include SSIDs or credential-
bearing URLs. Provisioned binaries, copied headers and ELF/object files contain
private material and must not be shared publicly, even when build logs are
redacted. No production rules, deployments, database records or sensor data
were changed by the diagnostic implementation.

| Verification | Status | Evidence / remaining action |
|---|---|---|
| Local credential selection and syntax | PASSED | Local header selected, six nonempty values, no obvious placeholders/whitespace; no values printed. |
| Wi-Fi lifecycle / bounded retry implementation | PASSED | One network owner; policy/deadline/rollover tests pass. |
| AP/disconnect/IP/RSSI diagnostics | PASSED | Implemented with sanitized, rate-limited event/scan metadata. |
| Separate DHCP/DNS/TCP/NTP diagnostics | PASSED | Implemented on network task; no sensor-loop network waits. |
| Clock/authentication/TLS safeguards | PASSED | Strict SNTP gate, expected UID, token validation and CA verification preserved/tested. |
| Sanitized auth and server-acknowledged telemetry | PASSED | Safe local error labels and numeric codes; success gated by HTTP 200/204. |
| Reset reporting and log limiting | PASSED | Boot cause plus bounded health/status logs; no new resets. |
| Hardware/pump/calibration/interval preservation | PASSED | Existing hash-based hardware regression passes unchanged. |
| Local secrets protection | PASSED | Ignored, untracked, unchanged; no credential literals in changed firmware. |
| Full ESP32 compilation and generated binary | PENDING | Actual clean build running. |
| Host-only Firebase credential probe | PENDING | A Windows result, if available, must not be treated as ESP32 connectivity. |
| Actual ESP32 AP discovery and association | PENDING | Requires owner-authorized upload and new serial observations. |
| Actual DHCP/IP/RSSI, DNS and internet | PENDING | No physical connectivity success claimed. |
| Actual ESP32 SNTP synchronization | PENDING | Requires callback/gate confirmation on board. |
| Actual ESP32 Firebase auth and telemetry | PENDING | Require validated auth and server-acknowledged current/history requests. |
| Actual reset/power/sensor diagnosis | PENDING | Requires on-board reset cause and hardware observations; analog probes remain unverified. |
| Upload of this diagnostic firmware | PENDING | Not automatically performed. |

## Exact manual upload and next action

The exact command will be filled with the verified successful build directory
after compilation. Do not reuse the earlier pre-diagnostic firmware artifact.
No automatic upload, reset, production rule change or Cloudflare deployment is
part of this task. After manual upload, observe the diagnostic stages at 115200
baud and report only sanitized stage/reason/status lines.
