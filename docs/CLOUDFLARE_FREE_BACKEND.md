# Cloudflare Free backend: owner setup and deployment runbook

Updated 2026-11-30, Asia/Manila. **Local verification passed; production activation is pending and unapproved.** See [task results](FINAL_FREE_BACKEND_VERIFICATION.md) and [resource calculations](FREE_BACKEND_RESOURCE_REVIEW.md). Earlier instructions to enable Blaze or deploy Functions are superseded for this selected backend.

> Secure telemetry continuation: the owner has now completed the Free/Spark account preparation, but the actual device node is missing. Follow [the secure ESP32 migration](SECURE_ESP32_TELEMETRY_MIGRATION.md) before deployment. It supplies the corrected undeployed rules, dedicated device identity, firmware diff and client-rollout gates. Do not repeat service-account creation or deploy/activate the Worker to hide missing sensor data.

## Implementation and local verification

The Worker imports the existing pure detectors from `functions/src`; it does not deploy Cloud Functions. Public HTTP requests return 404. Only the scheduled binding bootstraps the configured SQLite Durable Object. `wrangler.jsonc` uses entry `src/index.mjs`, binding `MONITOR`, class `MonitoringDurableObject`, migration `v1/new_sqlite_classes`, Cron `* * * * *`, and the existing Firebase/device IDs. `MONITOR_ENABLED` defaults to the string `false`.

When enabled, it reads live current telemetry, conditionally updates state with Firebase ETags, mirrors events and processes temperature actions. A durable queue retains simultaneous notification candidates while delivery advances across alarms. Assignment and registration are rechecked before each send; registration contents cannot override UID/key path metadata. Invalid-token cleanup checks the current value and ETag. Successful response bodies are closed to prevent connection leaks.

Detection precedes FCM retries. Each cycle permits four FCM attempts, at most five parallel user-registration reads, and 45 total source fetches. An eight-second shared network deadline bounds sequential requests; alarms reschedule three seconds after completion. These are targets, not timing guarantees. Network/429/5xx delivery errors retain the cursor and back off at least sixty seconds, doubling up to fifteen minutes and honoring longer Retry-After values. This reduces outage traffic but delays queued messages. The eight-second deadline is shorter than FCM's recommended ten-second send timeout, to constrain interference with the detector's twelve-second gap; ambiguous timeouts can lead to duplicates. See [FCM retry guidance](https://firebase.google.com/docs/cloud-messaging/scale-fcm).

System Node is 22.11.0 and npm is 10.9.0. Pinned Wrangler 4.169.1 requires Node >=22.12.0. Project-local Node 22.22.2 runs Wrangler/runtime tests without replacing system Node. Miniflare 5.20261127.1-beta matches Wrangler's exact dependency; workerd is 1.20261127.1. The beta simulator dependency is pinned: retain the lockfile and reverify tooling changes. PowerShell blocks npm.ps1 here; use `.cmd` without changing execution policy.

From the repository root:

```powershell
Set-Location .\cloudflare
npm.cmd ci --no-audit --no-fund
npm.cmd test
npm.cmd run build:dry
npm.cmd run test:runtime
```

Installation may warn about system Node; launchers run the supported local binary. The runtime test runs the actual dry-run bundle with SQLite storage, real scheduled alarms and ephemeral test keys. **All** outbound Google/Firebase/FCM traffic is intercepted. No fixtures reach production. `npm.cmd run dev` starts local Wrangler; keep the checked-in disabled flag and do not add live credentials for routine tests. A local Worker with live credentials can write the real database without any production deployment.

## Owner checks before credentials or deployment

1. Firebase Console > project `lettuceguard-bd1f4` > Usage and billing: confirm **Spark**, record plan/date and RTDB download/storage usage. Do not upgrade or link billing.
2. Cloudflare Dashboard > Workers & Pages/account subscription: confirm **Workers Free**, inspect account-wide usage and do not purchase a subscription. Local files do not establish actual account plans.
3. Complete [physical startup acceptance](FIREBASE_STARTUP_FIX.md#physical-acceptance-for-the-free-backend). No phone was attached in this task; retain the repaired APK.
4. Review actual deployed RTDB rules read-only. Only administrators may edit `deviceUsers`; users may manage only their own registrations; device reads/actions must require assignment. Anonymous GET of the actual current node returned Permission denied, which proves neither the rest of the rules nor current ESP32 upload health.

**Keep `database.rules.proposed.json` undeployed until the coordinated migration is explicitly approved.** The secure continuation corrects the earlier proposal's device writer and system PATCH permissions, and adds narrow profile rules. Hardware credentials, actual identity/user assignments, a separately approved corrected mobile release and real acceptance are still required; follow [the migration procedure](SECURE_ESP32_TELEMETRY_MIGRATION.md). Do not weaken rules to work around errors.

## Dedicated service account and minimum permissions

No account, key, role grant or API setting was created/changed. The following account changes require explicit owner approval. Never paste private keys, access tokens or registration IDs into chat.

The exact implemented scopes are:

```text
https://www.googleapis.com/auth/userinfo.email
https://www.googleapis.com/auth/firebase.database
https://www.googleapis.com/auth/firebase.messaging
```

The first two are documented [RTDB REST scopes](https://firebase.google.com/docs/database/rest/auth); the third is for [FCM HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api). Scopes do not substitute for IAM.

| Work performed | Permissions to validate |
| --- | --- |
| Read telemetry, user/device assignments, alert state/actions and registrations | `firebasedatabase.instances.get` |
| Write state, persistent events, receipts; conditionally delete invalid registrations | `firebasedatabase.instances.get`, `firebasedatabase.instances.update` |
| Send FCM HTTP v1 notifications | `cloudmessaging.messages.create` |

`cloudflare/iam-role.json` prepares a custom role containing only these three permissions. This is the minimum **candidate** derived from Google's [RTDB catalog](https://docs.cloud.google.com/iam/docs/roles-permissions/firebasedatabase) and [FCM catalog](https://docs.cloud.google.com/iam/docs/roles-permissions/firebasecloudmessaging). Data-plane permission mapping/custom-role availability and real access remain unverified. If rejected, investigate; do not silently grant Owner, Editor, Firebase Admin, Database Admin or service-agent roles. The source does not need user listing, rules management, instance creation/deletion, service-account key creation or Token Creator privileges.

Privileged service-account RTDB access **may bypass security rules**. These IAM permissions do not limit access to individual JSON paths/devices. The deployed code is an authorization boundary; another program with this key could access more of the database. A truly rules-restricted server identity requires a separately reviewed authentication/rules change. The Worker has no public control route, accepts only configured-device operations, checks strict boolean assignments for recipients/actions, and revalidates queued targets. Client identity/assignment enforcement still depends on actual deployed rules. Revocation cannot retract an in-flight or already accepted FCM message.

After owner approval:

1. Open [Google Cloud Console](https://console.cloud.google.com/), select existing project **lettuceguard-bd1f4**, and verify its ID. Do not create a replacement project.
2. IAM & Admin > Roles > Create role. Proposed title **LettuceGuard Alert Worker**, ID `lettuceguardAlertWorker`. Add only the three exact permissions from `cloudflare/iam-role.json`. If unavailable in custom roles, stop for review.
3. IAM & Admin > Service Accounts > Create service account. Proposed ID `lettuceguard-alert-worker`, description external monitor for the existing device. Grant only that custom role; leave optional user/admin access blank. Inspect inherited grants too.
4. APIs & Services > Enabled APIs: verify existing Realtime Database service and **Firebase Cloud Messaging API** (`fcm.googleapis.com`). Enabling a missing API requires approval. Do not enable unrelated services/Cloud Functions or billing; stop if a paid upgrade is demanded.
5. Only after explicit approval to create credentials, open that dedicated account > Keys > Add key > Create new key > JSON. Store the file in an owner-protected location **outside this repository/cloud sync**. If policy prohibits keys, stop; do not relax policy.
6. Never print/commit/upload the key to chat or put it in Dart, firmware or public Wrangler variables. Record its key ID/rotation date privately; rotate/revoke if exposed. Do not grant this runtime account permission to create keys or assign itself roles.

Google's [service-account creation](https://docs.cloud.google.com/iam/docs/service-accounts-create) and [key creation](https://docs.cloud.google.com/iam/docs/keys-create-delete) instructions describe the Console flow. A documented setup procedure is not approval for an agent to create credentials.

## Actual Firebase paths and assignments

The configured device is **lettuceguard_node_01**, also present in firmware paths. No live user UID was available. Replace every placeholder with a copied **existing** value; do not invent UIDs, devices or registration IDs. This backend implements no separate `authorizedUsers`/`userDevices` allowlist.

| Purpose | Existing database path |
| --- | --- |
| Authorize a user for the ESP32 | `/deviceUsers/lettuceguard_node_01/{actualUid}` = boolean `true` |
| User installation | `/users/{actualUid}/fcmTokens/{actualKey}` with `fid` or legacy `token`, `platform`, `updatedAt` |
| Telemetry/history | `/devices/lettuceguard_node_01/current`, `/devices/lettuceguard_node_01/history` |
| Temperature state/events | `/devices/lettuceguard_node_01/alerts/air_temperature/state`, `/devices/lettuceguard_node_01/alerts/air_temperature/events/{actualEventId}` |
| Temperature acknowledgment | `/devices/lettuceguard_node_01/alerts/air_temperature/ack_requests/{actualEventId}/{actualUid}/{requestId}` |
| Temperature presentation | `/devices/lettuceguard_node_01/alerts/air_temperature/presentation_requests/{actualEventId}/{actualUid}/{requestId}` |
| System state/events | `/devices/lettuceguard_node_01/alerts/system_state/active/{alertKey}`, `/devices/lettuceguard_node_01/alerts/events/{actualEventId}` |
| Delivery receipts | `/devices/lettuceguard_node_01/alerts/notificationReceipts/{actualEventId}_{revision}` |

Owner Console procedure after approval for the specific record changes:

1. Authentication > Users: locate the existing authorized account and copy its UID, not its email.
2. Realtime Database > Data: inspect `devices > lettuceguard_node_01 > current` and `history`; verify a recent real timestamp. Never import/replace the root or overwrite existing records.
3. Under `deviceUsers > lettuceguard_node_01`, inspect the copied UID's value. Add only that missing child as **boolean** true when approved; do not use the string `"true"`, grant every user or replace the subtree.
4. Open the app, sign in as that user and allow notifications. Inspect only their `fcmTokens` child. The app generates the base64url FID key without padding and stores the registration itself. Do not clone another user's record or manually invent tokens.
5. Repeat individually for explicitly authorized accounts. A user profile alone grants no notifications. Test denied/unassigned access and revocation in isolated staging/emulator first.
6. Let real telemetry create states/events/receipts. The app creates temperature requests containing numeric `at` epoch milliseconds and `priority`. Observe an actual acknowledgment request under the correct UID and the matching state/event `isAcknowledged`/`acknowledgedAt`. An acknowledged abnormal event remains unresolved until real recovery.
7. Verify a system acknowledgment separately: the app PATCHes both its persistent event and active system state. Local tests prove the Worker temperature processor, not authenticated handset writes or production rule compatibility. Do not manufacture production alert/recovery records to make this test pass.

## Secure secret configuration

The only Google secret read by the Worker is **`GOOGLE_SERVICE_ACCOUNT_JSON`**. Project/database/device IDs, interval and pause flag are public vars. A CLI `CLOUDFLARE_API_TOKEN`, if used, is a separate deployment credential, not a Worker binding. Prefer owner interactive login to putting a token in source/history.

**`wrangler secret put` immediately creates AND deploys a Worker version.** `wrangler versions secret put` stages a new version without switching traffic, but still changes the Cloudflare account. Both require approval. See [Cloudflare secrets](https://developers.cloudflare.com/workers/configuration/secrets/).

After approval, and after an initial **paused** Worker exists, run from `cloudflare`:

```powershell
npm.cmd run wrangler -- login
$keyPath = Read-Host 'Full path to approved service-account JSON outside this repo'
try {
    $keyDocument = Get-Content -LiteralPath $keyPath -Raw | ConvertFrom-Json
    if ($keyDocument.project_id -ne 'lettuceguard-bd1f4') { throw 'Wrong project' }
    $compactKey = $keyDocument | ConvertTo-Json -Depth 10 -Compress
    if ([Text.Encoding]::UTF8.GetByteCount($compactKey) -gt 5000) { throw 'Secret too large' }
    # Creates an account-side version; does not activate it.
    $compactKey | npm.cmd run wrangler -- versions secret put GOOGLE_SERVICE_ACCOUNT_JSON
    if ($LASTEXITCODE -ne 0) { throw 'Secret version upload failed' }
} finally {
    Remove-Variable keyDocument,compactKey -ErrorAction SilentlyContinue
}
```

Do not run PowerShell transcription during secret handling. The pipeline sends compact JSON through stdin without printing it or putting it in a command argument. The 5,000-byte guard is conservative relative to the platform's 5 KB limit. Never add a live `.dev.vars` file for routine tests.

After approval to deploy that **paused** secret-bearing version:

```powershell
$workerVersion = Read-Host 'Version ID returned by staged secret upload'
npm.cmd run wrangler -- versions deploy "${workerVersion}@100%"
```

This changes the deployed version; verify that version still has `MONITOR_ENABLED=false`. After separate approval for read-only access, measure actual response sizes without starting the monitor:

```powershell
$env:GOOGLE_APPLICATION_CREDENTIALS = $keyPath
try {
    npm.cmd run measure:bandwidth
} finally {
    Remove-Item Env:GOOGLE_APPLICATION_CREDENTIALS -ErrorAction SilentlyContinue
}
```

This script performs OAuth and bounded GETs only, prints aggregate sizes, and sends no FCM/writes. It never prints key material, UIDs, registrations or measurements. Current shapes are estimates; Firebase Usage is authoritative. No approved credential was available to execute this live measurement.

## Deployment and rollback: approval required

Collect owner-confirmed plans, actual phone startup, approved IAM, audited production authorization, actual size/usage headroom and proof that no other detector is active. Inspect Firebase Functions/Cloudflare Worker inventories; the earlier Functions code must remain undeployed, with no older alert Worker active. Normal `SensorProvider` evaluates only when its test-only simulation override is enabled; leave it off.

Re-run local checks on final source; retain config/bundle hash and real version IDs. Preserve database records/paths and the APK. Each phase below needs explicit approval:

1. **Paused infrastructure:** with `MONITOR_ENABLED=false`, `npm.cmd run wrangler -- deploy` creates/updates Worker, Cron and SQLite namespace/migration. This is a production change even when paused; it has not been run.
2. **Secret setup:** stage/deploy the paused secret version above. Execute approved read-only permissions/size checks. GET success proves only read access; writes/deletes/FCM still need separately approved isolated or safe acceptance tests.
3. **Activation:** after all gates pass and approval covers detection, database writes and FCM sends, edit only `vars.MONITOR_ENABLED` to `"true"`, review the diff and run `npm.cmd run wrangler -- deploy`. Keep the interval/thresholds unchanged. Verify actual Cron bootstrap/alarm execution; schedule propagation may delay first activation.
4. **Observe:** inspect sanitized logs/receipts, real timestamps, Usage, acknowledgment and phone presentation. `sent` indicates FCM acceptance for attempted recipients; `failed`/`partial_failure` record permanent errors, and `no_recipients` means no eligible send. None proves handset sound/display. Never dump the credential/token cache or publish raw logs.

Emergency stop after approval: set `MONITOR_ENABLED="false"` and deploy that reviewed config. The next alarm deletes its schedule and does not poll/rearm; disabled scheduled code does not restart it. Verify cessation. Removing only Cron is insufficient. In-flight accepted messages cannot be recalled. Preserve database/SQLite state, migrations and firmware.

After pausing, a code rollback can use `npm.cmd run wrangler -- rollback <recorded-version-id>` with an actual previously recorded good version after reviewing its bindings, secrets and pause behavior. This changes production and needs approval. It does not undo database writes, migrations/state or already sent notifications. A first deployment has no older good version: pause instead. Do not delete namespaces/records, deploy proposed rules, revert shared work or uninstall/clear phone data as a shortcut.

State writes, queue persistence, FCM acceptance and cursor writes cannot form one distributed atomic transaction. A crash between state commit and queue persistence can lose a transition; a crash after FCM acceptance can duplicate it. Stable tags/receipts suppress ordinary duplicates, without a formal no-loss or exactly-once guarantee. The live poller does not replay historical measurements; conditions missed during outages may never be evaluated. Old queued notifications can arrive after recovery. Record these limitations in acceptance results.

## Actual delivery acceptance after approved activation

Use isolated staging/emulator fixtures for confirmations, >12-second gap resets, hysteresis, escalation, duplicate readings, unauthorized recipients, token rotation, invalid-token cleanup, retries, recovery and actions. Never inject fabricated production telemetry, change thresholds/firmware/GPIO or heat equipment dangerously. Local detector tests do not establish live latency.

For presentation-only testing after approval, an owner may send an explicitly labeled test notification to the phone's actual authorized installation using FCM tooling supporting its existing FID/legacy token. Do not create fake telemetry/events. Real detector acceptance requires a natural or hardware-safe supervised real condition; unavailable conditions stay pending.

Record foreground, Home/minimized, normal swipe-away close, locked screen, audible sound, vibration and tap navigation to existing Alerts after authentication separately. Grant notification permission and check both existing warning/critical channels, phone volume/DND. Force-stop is not normal closure; reopen after cold-start tests before testing background delivery.

For each real alert record source/confirming `readingTimestamp`, event transition `at`, FCM attempt/receipt time, observed display/sound time, app state/network and outcome. Synchronize clocks and record uncertainty. Report sensor-to-notification and confirmation-to-notification separately, including missing display, late escalation and duplicate sound. Watch for sample gaps >=12 seconds, age >30 seconds, failed/partial receipts and stale queued messages. No actual production latency or physical notification result is available yet.
