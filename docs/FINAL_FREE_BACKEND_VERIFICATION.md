# Final free backend configuration and verification

> Subsequent secure-device repair: the owner has confirmed Spark/Free account preparation, but actual device telemetry is absent. [Current repair results](SECURE_TELEMETRY_REPAIR_REPORT.md) and [migration steps](SECURE_ESP32_TELEMETRY_MIGRATION.md) supersede earlier firmware/rules prerequisites below. Those changes remain local, with no production rule deployment, flash, Worker activation or app rebuild.

2026-11-30, Asia/Manila. This continuation verifies the existing implementation; it does not repeat Flutter/firmware implementation, rebuild the APK, deploy resources, enable billing or change production data/rules. [Owner setup/runbook](CLOUDFLARE_FREE_BACKEND.md), [resource review](FREE_BACKEND_RESOURCE_REVIEW.md), [phone procedure](FIREBASE_STARTUP_FIX.md#physical-acceptance-for-the-free-backend).

## Priority 1

TASK: Physical Android startup and remote-monitoring acceptance.

IMPLEMENTED: Enumerated ADB devices, checked existing APK size/hash and documented exact data-preserving install/cold-launch/login/dashboard/history/mobile-data/demo-removal steps.

FILES MODIFIED: `docs/FIREBASE_STARTUP_FIX.md`, this report.

PROTECTED: Application ID `com.example.lettuceguard`, existing app data, authentication, dashboard/history and repaired APK.

PASSED: `adb devices -l` executed; APK remains 171,336,662 bytes, SHA-256 `12B3E2C1FD6D25B7149762CD91EE21BEDF853E3770A9C81D5366FA9E84EB37CC`. Targeted production demo-control/mock-source scan had no matches.

FAILED: No physical test was executed or marked passed.

PENDING: All physical startup/login/real telemetry/history/mobile-data/UI acceptance.

BLOCKERS: ADB listed no attached Android phone.

ESTIMATED COST: $0 for local verification; existing phone/mobile data usage is owner-dependent.

NEXT ACTION: Connect/authorize the actual phone and follow the linked install procedure; do not clear/uninstall app data.

## Priority 2

TASK: Compatible Cloudflare tooling, bundle and actual local runtime.

IMPLEMENTED: Pinned local Node 22.22.2, Wrangler 4.169.1, Miniflare 5.20261127.1-beta and lockfile. Added launcher scripts and a workerd/SQLite runtime test. Repaired queued-target revocation checks, trusted UID/key metadata, simultaneous event queuing, detection before delivery retry, response-body closure, bounded fetch/network work, FCM retry backoff, truthful failure receipts and a disabled-by-default pause switch.

FILES MODIFIED: `cloudflare/src/index.mjs`, `cloudflare/wrangler.jsonc`, `cloudflare/test/worker.test.mjs`, `cloudflare/test/runtime.test.mjs`, `cloudflare/package.json`, `cloudflare/package-lock.json`, `cloudflare/.gitignore`, `cloudflare/scripts/wrangler.mjs`, `cloudflare/scripts/run-node.mjs`, runbook and this report.

PROTECTED: Existing pure detector modules/thresholds, firmware, application code/config and database paths. No production resources changed.

PASSED: Worker mocks/regressions **11/11**; existing JS detector/target tests **11/11**; real workerd runtime **1/1**; Wrangler dry-run bundles entry/binding/migration successfully, without upload. The final runtime test exercised actual scheduled bootstrap/SQLite alarms, Web Crypto signing, cached OAuth token and FCM payload through fully intercepted external services: gaps **3,030 ms and 3,035 ms** across three polls, one OAuth exchange and one mock FCM acceptance. Final dry-run bundle: **44.85 KiB**, gzip **11.20 KiB**, SHA-256 `E9A8FF4BE75B05B4CCCA81CD8C00DDBC54DC5013E7320B7661176C9C2C99975A`. Source runtime/dry-run are distinct evidence, not syntax-only claims. JSON configurations and all sixteen local documentation links also passed inspection.

FAILED: Resolved setup issues: npm.ps1 execution policy, npm/Wrangler cache-log sandbox writes, and initial test harness mismatch with the installed Miniflare v5 API. `.cmd`, approved tool-cache access and the same v4-options adapter used by Wrangler resolved them. System Node 22.11.0 remains below Wrangler's engine requirement; project launchers use the supported local Node.

PENDING: Actual Cloudflare account CPU/latency/quota behavior, production migrations and live Google/FCM access.

BLOCKERS: Owner configuration and approval; the pinned Miniflare dependency is beta and must stay locked/reverified on upgrade.

ESTIMATED COST: $0 local tooling/runtime/build; no paid services enabled.

NEXT ACTION: Finish remaining account/phone/resource gates before requesting any production deployment.

## Priority 3

TASK: Verify Free/Spark resource requirements conservatively.

IMPLEMENTED: Reviewed current official limits, counted state/event/action/notification operations and retries, modeled duration/SQLite/HTTP/OAuth/FCM/app/firmware bandwidth. Prepared bounded read-only aggregate size measurement.

FILES MODIFIED: `docs/FREE_BACKEND_RESOURCE_REVIEW.md`, `cloudflare/scripts/measure-bandwidth.mjs`, runbook, this report.

PROTECTED: Three-second target, twelve-second confirmation-gap rule, current thresholds, Spark/Workers Free intent, existing history/records.

PASSED: Nominal **30,240 DO invocations/day** validated. Illustrative reserve gives **36,244/day**; one continuously active object is ~10,800 GB-s/day. Small-recipient storage reserve ~42,869 writes/day. Full assumptions/formulas and current official sources are in the resource review.

FAILED: Actual unauthenticated current-node read returned **Permission denied**. No telemetry response size or actual monthly production bandwidth was obtained; no fabricated size is described as real data.

PENDING: Authorized actual response sizes, Firebase Usage/storage, TLS reuse, foreground duty cycle, registration counts and account-shared Cloudflare usage. Pre-activation null/empty state sizes are incomplete forecasts and must be remeasured with representative state in staging/after approved observation.

BLOCKERS: Without those measurements Spark capacity cannot be asserted. Repeated history/state/event downloads and TLS overhead can exceed ten GB/month even if DO invocations fit Free.

ESTIMATED COST: $0 if actual usage fits confirmed Free/Spark plans; quota exhaustion can interrupt monitoring. No paid fallback authorized.

NEXT ACTION: Owner confirms plans and approves an existing dedicated credential/read-only measurement; review actual results before activation. Do not slow polling automatically.

## Priority 4

TASK: Secure service-account permissions and secret setup preparation.

IMPLEMENTED: Documented exact three OAuth scopes, per-operation IAM candidate permissions, Console procedure and stdin-based PowerShell secret staging. Added a three-permission custom-role template. Explicitly documented rules bypass, lack of path-level IAM, and that `wrangler secret put` immediately deploys a version.

FILES MODIFIED: `cloudflare/iam-role.json`, runbook, this report.

PROTECTED: No key/account/role/API changes; no Owner/Editor grant; no credential requested in chat or written to source.

PASSED: Scope/secret names matched source; official permissions/secrets documentation reviewed. Exactly one Google Worker secret: `GOOGLE_SERVICE_ACCOUNT_JSON`.

FAILED: No credential was created or live permission test attempted.

PENDING: Owner-approved dedicated account/custom-role creation, permission support/live access validation, key creation approval, secure secret provisioning/rotation plan.

BLOCKERS: Candidate minimum role is not live-proven; actual production authorization rules remain uninspected. Do not widen permissions automatically.

ESTIMATED COST: No billing change required for the documented identity/FCM path; no paid service enabled.

NEXT ACTION: Owner reviews the exact Console steps and permissions before authorizing account changes. Never paste a key into chat.

## Priority 5

TASK: Existing Firebase users, devices, registration and action schema.

IMPLEMENTED: Mapped implemented paths, actual configured device, strict assignments, app-generated FID registrations, temperature acknowledgment/presentation, system PATCH and detector-driven recovery. Provided single-child Console editing steps preserving existing records.

FILES MODIFIED: Runbook, this report.

PROTECTED: Device `lettuceguard_node_01`, existing UIDs/records/authentication and alert paths. No assignments/registrations/telemetry were written.

PASSED: Source schema/consumer inspection and assigned-user Worker action regression. Queued revocation/removal and forged path-metadata regressions pass.

FAILED: No production user identity or successful phone action was available to validate.

PENDING: Copy actual existing UIDs in Console, inspect existing device/current health and registrations, approve only required missing assignments, test complete app actions under actual rules.

BLOCKERS: No authorized live database/session. Proposed rules are incompatible with current credential-free ESP32 writes and lack some Flutter event PATCH fields; they must remain undeployed.

ESTIMATED COST: No direct setup charge; normal Firebase usage counts toward Spark.

NEXT ACTION: Inspect first, then approve only the specific necessary assignment child changes. Never invent UIDs/devices/tokens.

## Priority 6

TASK: Production deployment/rollback safety review.

IMPLEMENTED: Documented paused initial deployment, staged secret version, separately approved activation and emergency pause/rollback. Disabling Cron alone is insufficient because existing alarms self-reschedule. Updated earlier reports to point to the selected free path.

FILES MODIFIED: Runbook, implementation/remote/push/regression documentation, this report; pause flag/source listed under Priority 2.

PROTECTED: Spark/Workers Free, no Functions/rules/hardware deployment, all production data and current firmware.

PASSED: Local binding/migration/entry build and tests; default pause behavior tested. Firmware SHA-256 remained `C07D06EDD9F791FF76C589545ABF1FFBD2C92500125298937CEC17146A352817`; the pre-existing firmware working-tree diff was left untouched. APK hash unchanged. No app/Android/firmware source edits in this continuation.

FAILED: Production readiness is **not passed**; no production command was executed.

PENDING: Actual account plans, credentials, rules/actions, physical startup, resource headroom, inventory proof that only one evaluator will run, owner approval for each external change, real version IDs/rollback target.

BLOCKERS: The above owner/device gates. Code rollback cannot undo database/SQLite state or sent messages. Distributed state/queue/FCM writes are not atomic; crash windows allow missed or duplicate notification candidates.

ESTIMATED COST: $0 incurred by this task; continued free operation conditional on measured quotas.

NEXT ACTION: Finish prerequisites and request explicit approval for a concrete paused deployment, then activation separately. Do not request blanket production approval now.

## Priority 7

TASK: Actual audible/background notification delivery and latency acceptance.

IMPLEMENTED: Documented safe staging detector tests, separately approved presentation-only FCM testing, naturally occurring/hardware-safe real detector acceptance and per-state phone/latency records.

FILES MODIFIED: Runbook, phone procedure, this report.

PROTECTED: No fake production telemetry, no threshold/firmware/pump changes, no exactly-once claim.

PASSED: Existing local detector confirmation/hysteresis/escalation/recovery/idempotency tests and mock payload sound/vibration fields. These do not establish handset delivery.

FAILED: No actual delivery/latency observation; no missed production condition could be assessed.

PENDING: Live OAuth/telemetry/alarms, gap measurements, confirmation/recovery/actions, FCM acceptance, foreground/minimized/normal-close/locked delivery, sound, vibration and authenticated tap navigation, duplicate/missed/delayed outcomes.

BLOCKERS: No approved deployment/credentials or connected phone. An accepted FCM operation is not proof of display or sound.

ESTIMATED COST: FCM no-cost; existing mobile-data costs/quotas apply.

NEXT ACTION: Complete phone/account gates, approve deployment only when ready, then record each real acceptance outcome and measured latency separately.
