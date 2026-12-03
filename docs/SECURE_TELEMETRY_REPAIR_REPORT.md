# Secure telemetry and device authentication repair report

2026-11-30, Asia/Manila. **Local repair prepared; real telemetry restoration awaits owner-approved provisioning, rules/client rollout and flash.** [Migration instructions and operation audit](SECURE_ESP32_TELEMETRY_MIGRATION.md), [firmware review diff](ESP32_AUTHENTICATION_REVIEW.diff), [proposed rules](../database.rules.proposed.json).

## Task 1

TASK: Audit implementation against owner-confirmed production rules.

ROOT CAUSE: Production allows self-owned users and shared legacy sensors, while firmware/app use `/devices/lettuceguard_node_01`. Empty firmware auth and absent device rules prevent uploads; the owner confirms no devices node exists. Missing data explains the bandwidth script error. Earlier rules omitted complete system PATCH permissions.

IMPLEMENTED: Audited sketch, Firebase/Auth/notification services, provider, rules, Worker/config, size script and existing runbook. Mapped every active database operation, plus separate Firestore registration and dormant/test client-authority helpers. Found parent profile `.set()`, double revision increment and divergent archive/active acknowledgment revision.

FILES MODIFIED: Migration guide, current runbook/report links; size-script missing-snapshot diagnostic.

PROTECTED: Existing database/project/records, authentication and Worker pause configuration.

PASSED: Source/schema audit; no guessed production UID, key, device or serial port.

FAILED: No live telemetry recovery attempted; missing production telemetry is owner-reported and remains unresolved physically.

PENDING: Real post-migration current/history and handset checks; separate Firestore end-to-end registration policy.

BLOCKERS: Deployed rules/old firmware do not authorize current paths.

NEXT ACTION: Review exact audit and coordinated migration; do not manually seed fake telemetry.

## Task 2

TASK: Implement secure device authentication/transport locally.

ROOT CAUSE: Empty static auth and inline HTTP transport cannot authenticate the device; inline auth/network waits would delay the sensor/pump loop.

IMPLEMENTED: Dedicated email/password REST sign-in, expected UID check, RAM-only ID/refresh tokens, early refresh/rotation, bounded recovery/backoff, verified CA/hostname TLS, network time prerequisite, timeouts, sanitized diagnostics and separate network task with bounded zero-wait latest-packet queues. Kept PUT/POST paths and used silent successful responses. Migrated previous Wi-Fi literals to ignored local configuration; no device credential was created.

FILES MODIFIED: `firmware/lettuce_guard_esp32/lettuce_guard_esp32.ino`; new `secure_telemetry.cpp`, `secure_telemetry.h`, `device_config.h`, `secrets.example.h`; `.gitignore`; ignored `secrets.local.h` (not in review artifact).

PROTECTED: No service-account/private key or permanent ID token on ESP32; no production account/credential creation or hardware flash. Local sensor/pump functions are unchanged.

PASSED: ESP32 compile with empty review configuration; emulator Auth password login/refresh contract. All new tracked firmware/config/diff files exclude existing Wi-Fi literals.

FAILED: Initial source read included an existing Wi-Fi password in tool output. It was moved out of tracked source/redacted from the review diff; owner rotation is pending. The task did not change router credentials. No real device TLS/login/refresh runtime test was performed.

PENDING: Owner-controlled actual device identity/credentials, on-device TLS/time/refresh/retry/outage testing.

BLOCKERS: No approval to create credentials or flash hardware. The review binary deliberately disables uploads and must not be used as a provisioned build.

NEXT ACTION: Review source/diff, then approve owner setup using actual UID/credentials locally, never in chat.

## Task 3

TASK: Prepare corrected complete database rules and client compatibility.

ROOT CAUSE: No device authorization schema/current/history grants; broad old user write; incomplete/unsafe system metadata permissions.

IMPLEMENTED: Admin-only `deviceIdentities/{deviceAuthUid}` string mapping and `deviceUsers/{deviceId}/{humanUid}` booleans; device-owned validated current writes/append-only history; assigned human reads; owner-only validated FCM records; append-only own action requests; narrow existing-event acknowledgment/presentation/revision fields. No parent-level write grants. Auth profile now PATCHes children; provider passes original revisions and acknowledgment updates both active/archive revisions. Legacy sensors records are retained but shared authenticated access is frozen pending any external-consumer review.

FILES MODIFIED: `database.rules.proposed.json`, new `firebase.rules.migration.json`; `lib/services/auth_service.dart`, `lib/services/firebase_service.dart`, `lib/providers/sensor_provider.dart`.

PROTECTED: Authoritative state/events/receipts cannot be fabricated by ordinary users; no assignments can be self-granted; cross-device access denied; no record/rule deployment.

PASSED: Proposed rules loaded in emulator; 39 security/Auth checks and actual provider-to-service presentation/acknowledgment PATCH acceptance. Revisions persist consistently as 1 -> 2 -> 3 with no severity/recovery mutation.

FAILED: No final rule test failure. Old installed APK compatibility for all registration/system actions is not claimed.

PENDING: Separately approved corrected mobile build/install, actual legacy-consumer review and production migration approval.

BLOCKERS: User requested no app rebuild; APK remains unchanged. New rules must not be described as fully compatible with that older binary.

NEXT ACTION: Review proposal/client source together; coordinate client rollout before production acceptance.

## Task 4

TASK: Strict hardware protection and reviewable firmware diff.

ROOT CAUSE: Transport changes need to preserve existing local hardware safety exactly.

IMPLEMENTED: Pre-task protected-region hash manifest/test; full review diff against that working tree with normalized line endings and only the old Wi-Fi literals redacted. Network code contains no GPIO/sensor/relay control.

FILES MODIFIED: `test/firmware_protected_regions.json`, `test/firmware_protection_test.mjs`, `docs/ESP32_AUTHENTICATION_REVIEW.diff`; transport-only sketch changes under Task 2.

PROTECTED: DHT22 4, DS18B20 15, pH 34, TDS 35, trigger 5, echo 18, relay 26; polarity; 23°C/22°C/25%; all calibration/measurement algorithms, field formulas/names, device ID, sample/history intervals and pump safety/hysteresis helpers.

PASSED: Hash comparison to pre-task firmware for pin/calibration/pump limits, sensor algorithms/local pump call, telemetry formulas and complete pump/measurement helper functions. Compile succeeded; no upload/flash.

FAILED: No protected-region mismatch. Physical timing/offline pump operation is not proven by static hashes/compilation.

PENDING: Approved on-device outage/refresh safety observation.

BLOCKERS: Hardware flashing requires explicit approval and actual board/port selection.

NEXT ACTION: Review the diff and retain physical acceptance as pending.

## Task 5

TASK: Isolated migration tests, compile and regressions.

ROOT CAUSE: Syntax-only checks cannot establish rule authorization or actual Flutter multi-location PATCH behavior.

IMPLEMENTED: Fixed loopback/demo-project Auth/RTDB suite; provider -> FirebaseService -> real REST PATCH emulator test; runner excluding deployment credentials and using isolated CLI config; old PowerShell test entry forwards to the new suite. Reviewed compile uses empty secret configuration.

FILES MODIFIED: `test/secure_rtdb_rules.mjs`, `test/secure_rtdb_migration_test.dart`, `test/run_firebase_emulators.mjs`, `test/run_secure_migration_tests.ps1`, `test/rtdb_rules_emulator.ps1`, protection tests.

PROTECTED: Test data/accounts exist only in `demo-lettuceguard-regression` emulators. No production fixture injection. Existing APK SHA-256 remains `12B3E2C1FD6D25B7149762CD91EE21BEDF853E3770A9C81D5366FA9E84EB37CC`.

PASSED: **39 security/Auth emulator checks**, **1 provider/PATCH emulator test**, **76 Flutter tests** (emulator-only test skipped in the default suite and passed separately), Flutter analysis no issues, **11 Worker tests**, **11 existing JavaScript tests**, **1 firmware protection test**, **1 real workerd/SQLite runtime test**, Wrangler dry-run. Runtime mock alarm gaps 3,044/3,037 ms; no live latency claim. Final ESP32 compile: **904,736 bytes program (69%)**, **45,896 bytes globals (14%)**, no flash. Board/core `esp32:esp32:esp32`, Arduino-ESP32 3.3.12.

FAILED: Resolved environment/setup failures: sandboxed CLI/SDK cache access, stalled sandboxed Dart formatter, and occupied emulator port from this task's leftover Java process. The exact orphan was verified before stopping it; unrelated services were untouched. The first full-environment Firebase CLI debug mode was replaced with an isolated allowlisted-environment runner.

PENDING: Real hardware certificate/login/refresh, production Auth/RTDB/Firestore/phone acceptance, bandwidth remeasurement and real notification delivery.

BLOCKERS: Owner-controlled production setup/approvals and future corrected client release; these cannot be substituted by local tests.

NEXT ACTION: Use the guide's local commands to reproduce; perform only separately approved rollout steps.

## Task 6

TASK: Owner account, mapping, credentials, rules/firmware/client coordination and backend continuation.

ROOT CAUSE: Secure uploads require actual owner-managed identities and a coordinated rollout, not a fabricated device tree or a paid plan.

IMPLEMENTED: Exact Console steps for a dedicated non-admin Auth account/actual UID, admin mapping leaves, local secret configuration, rules-only deployment preparation, supervised approved flash, real current/history/mobile-data checks, existing service-account size measurement and paused Worker continuation. Explicit gates cover corrected client release and legacy permissions.

FILES MODIFIED: Migration guide, this report and linked existing deployment/monitoring/push documentation.

PROTECTED: Spark/Workers Free, no account/key/record/rule/Worker production changes, no paid service or Functions deployment, no flash, no app rebuild/demo restoration.

PASSED: Concrete source/rules/diff/commands ready for owner review. `MONITOR_ENABLED=false` unchanged.

FAILED: Actual remote telemetry and audible notifications are **not yet restored/verified**; no production activation attempted.

PENDING: Owner-approved device setup/mapping, local credential provisioning/rotation, corrected client release, rules deployment/flash, real readings/history, mobile data and updated measured resource estimate; only afterward paused Worker deployment/secret setup and separate activation/delivery verification.

BLOCKERS: Those explicit approval and physical/account dependencies.

NEXT ACTION: Review the guide, proposal and redacted diff; authorize specific owner setup steps before any production change. Do not paste credentials into chat.
