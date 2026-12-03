# Secure ESP32 telemetry migration: review and owner procedure

2026-11-30, Asia/Manila. **Prepared and tested locally only.** The owner reports Spark confirmed, Cloudflare Free configured, a dedicated Worker service account/custom role/key prepared, Wrangler login successful, Worker undeployed and `MONITOR_ENABLED=false`. Those account steps do not need to be repeated. This task did not access that key, create a production device account, change records/rules, flash hardware or activate/deploy a Worker.

Read [task results](SECURE_TELEMETRY_REPAIR_REPORT.md), [firmware review diff](ESP32_AUTHENTICATION_REVIEW.diff) and the [proposed rules](../database.rules.proposed.json) before approving a production migration. The diff redacts only the two pre-existing Wi-Fi literals; other code changes are shown in full. Do not apply the redacted review artifact as a provisioning file.

## Root cause and operation audit

The owner supplied deployed rules allowing self-owned `/users/{uid}` and any authenticated access to legacy `/sensors`, with no `/devices` permission. The old firmware used an empty `FIREBASE_AUTH`, so its `/devices/lettuceguard_node_01/current` PUT and `/history` POST could not succeed. The owner inspected the database and found only `users`. The privileged size script's `current_snapshot_missing_or_invalid` means there is no usable snapshot at the configured path, not proof of a failed service-account setup. No empty device tree or fabricated measurements should be inserted to disguise this.

| Actual operation/source | Supplied production rules | Corrected proposal |
| --- | --- | --- |
| Auth email/password signup/sign-in, `AuthService` | Firebase Authentication API, independent of RTDB rules | Unchanged; no device account is automatically created |
| Firestore `/users/{uid}` profile write in registration | Governed by separate Firestore rules | Unchanged; Firestore end-to-end acceptance remains an owner check |
| RTDB profile `users/{uid}` | Old `.set()` allowed a full profile replacement | Narrow child PATCH with `uid`, `name`, `email`, ISO-string `createdAt`; no parent write grant; existing registrations preserved |
| SDK registration/delete `users/{uid}/fcmTokens/{key}` | Owner's broad self-parent grant allowed it without validation | Owner-only installation record write/delete; valid FID/legacy token, platform/time; UID/key spoofing fields rejected |
| Flutter current/history GET and bounded key queries | Denied under `/devices` | Assigned human reads via `deviceUsers`; mapped device may read its own telemetry |
| Firmware current PUT, history POST | Denied; also unauthenticated | Firebase ID token plus exact `deviceIdentities/{uid}` mapping; current replacement and append-only history sample creation |
| Temperature state/events GET | Denied | Assigned-user reads |
| Temperature acknowledgment/presentation request PUT | Denied | Assigned user's own append-only request, numeric time/priority, known fields only |
| System event/active-state acknowledgment and presentation PATCH | Denied; previous proposal omitted some event fields | Only existing unresolved events' acknowledgment/time, monotonic bounded presentation priority and action-associated revision increment |
| Old client temperature state/archive conditional-write helpers | Denied | Still denied to ordinary clients; production normally reads server state and submits requests; simulation/test helpers must not become a server authority |
| Worker assignments, registration GETs; state/events/receipts writes and invalid-token deletion | Privileged OAuth depends on IAM and can bypass rules | Same implemented paths/privileged model; no new client permission to write state/receipts |
| `deviceUsers/{deviceId}/{uid}` | No client permission | Admin-controlled assignment; a human may read their own leaf, never grant access |
| New `deviceIdentities/{deviceAuthUid}` | No client permission | Admin-controlled string device ID, self leaf read only; no client writes |
| Legacy `/sensors` | Any authenticated read/write | Data retained, ordinary access frozen; no active database consumer in this repository uses it |

Exact shared paths remain:

```text
/devices/lettuceguard_node_01/current
/devices/lettuceguard_node_01/history/{readingKey}
/devices/lettuceguard_node_01/alerts/air_temperature/state
/devices/lettuceguard_node_01/alerts/air_temperature/events/{eventId}
/devices/lettuceguard_node_01/alerts/air_temperature/ack_requests/{eventId}/{actualHumanUid}/{requestId}
/devices/lettuceguard_node_01/alerts/air_temperature/presentation_requests/{eventId}/{actualHumanUid}/{requestId}
/devices/lettuceguard_node_01/alerts/system_state/active/{alertKey}
/devices/lettuceguard_node_01/alerts/events/{eventId}
/devices/lettuceguard_node_01/alerts/notificationReceipts/{eventId}_{revision}
/users/{actualHumanUid}/fcmTokens/{appGeneratedKey}
/deviceUsers/lettuceguard_node_01/{actualHumanUid}
/deviceIdentities/{actualDeviceAuthUid}
```

There is no safe inferred per-device schema for the old shared `/sensors` node. It is not renamed, imported or deleted. Before approval, the owner must identify any separate legacy consumer outside this repository; its access needs a reviewed migration rather than restoring the old shared writer grant. Existing user fields not written by this app remain stored/readable to their owner; unknown profile fields are not newly writable.

RTDB grants cascade from parents; a child cannot revoke an already granted parent write. The proposal therefore has no `.write` grant at root, device, alerts or user-profile parent. Narrow profile PATCH permissions require the small `AuthService.update()` change. See [Firebase rule syntax](https://firebase.google.com/docs/database/security/core-syntax).

Two source fixes are necessary for complete system-action compatibility: the provider now passes the original event to the service, avoiding its previous double revision increment; acknowledgment PATCH updates both archive and active-state revisions. Revision-only or severity/state/receipt writes remain denied. The emulator exercises provider -> actual service -> REST PATCH -> rules -> persisted state, not just a hand-written imitation.

**APK rollout gate:** the existing APK was intentionally not rebuilt and retains the older profile write/revision behavior. Existing login/telemetry reads and temperature requests are unchanged, but do not claim new registration/system actions in that installed binary are compatible with the narrower proposal. A separately approved client build/install is required before accepting those flows under new production rules. No such build is authorized or performed in this task.

## Firmware transport and hardware protection

Only configuration and transport wiring in the sketch changed. `secure_telemetry.cpp` owns HTTPS, password login, volatile tokens, refresh and network time on a separate core-0 task. The sensor loop still samples every 3,000 ms and histories every 300,000 ms, invokes the original pump function from its measured values, constructs the same fields/formulas and performs only a zero-wait bounded queue copy. There is one latest packet slot for current and one for history. Network/clock/authentication delays do not run in that loop.

TLS uses Arduino-ESP32 3.3.12's built-in CA bundle and hostname verification, with no insecure/HTTP/fingerprint fallback or redirects. Network time must be established before TLS. Connect/read/handshake settings are bounded at 4/5/8 seconds respectively, not a promise of a single total DNS/network deadline. Missing clock/credentials leaves uploads unavailable while local processing continues. See [installed ESP32 TLS implementation](https://github.com/espressif/arduino-esp32/tree/3.3.12/libraries/NetworkClientSecure/src).

Authentication uses `accounts:signInWithPassword` and the Secure Token refresh endpoint. Tokens refresh sixty seconds early; rotated refresh tokens are retained only in RAM. The returned UID must match the locally configured expected UID. Recoverable invalid refresh responses discard tokens and retry password login; retries wait 5/10 seconds then five minutes after repeated failures. Uploads attempt at most three times, apply a cooldown after authorization denial and discard packets older than nine seconds before starting a send. Network/wire latency can still delay a server timestamp. This is bounded latest-data buffering, not an offline archive. See [Firebase Auth REST](https://firebase.google.com/docs/reference/rest/auth).

Current remains a PUT and history remains a POST. `print=silent` suppresses successful payload echoes; HTTP 204 is success. Ambiguous POST failures can duplicate a real history sample on retry; exactly-once history is not claimed. No payload is fabricated or replayed indefinitely. Credential-bearing URLs, bodies, ID/refresh tokens, passwords and UIDs are never printed by transport diagnostics. Library debug builds are rejected unless `CORE_DEBUG_LEVEL=0`.

Protected-region hashes compare the pre-task sketch with current pin/calibration constants, measurement code, telemetry formulas and all pump/measurement helper bodies (normalized line endings). GPIOs remain 4/15/34/35/5/18, relay 26, existing polarity, 23°C start, 22°C stop and 25% minimum level. Hash tests/compilation are local evidence, not physical timing or offline pump acceptance. On-device TLS, refresh, Wi-Fi-loss/auth-outage pump operation still require an explicitly approved flash and supervised test.

Security note: the initial source read exposed a pre-existing Wi-Fi password in tool output. Its existing value was moved to the ignored local header, without changing the network configuration, and is redacted from the review diff. The owner should rotate that password locally before sharing old code/logs. This task did not change router credentials. Ignoring a file does not encrypt it or erase old source/history/logs; provisioned binaries also contain device/Wi-Fi secrets and must stay private.

## Reproduce isolated tests and compile without flashing

From the repository root:

```powershell
# Auth/RTDB only, fixed demo namespace/loopback URLs. No deployment credentials
# are forwarded by this runner; it uses an isolated CLI configuration directory.
node test/run_firebase_emulators.mjs
node --test test/firmware_protection_test.mjs
flutter analyze --no-pub
flutter test --no-pub
```

The emulator runner uses the installed Firebase CLI and local supported Node; if CLI is installed elsewhere, set `FIREBASE_CLI_JS` to its JavaScript entry path. Do not pass production tokens/passwords on test command lines or enable debug environment dumps. `test/rtdb_rules_emulator.ps1` now forwards to the new suite; the old seven fixed-time checks are superseded.

The normal Flutter suite skips the emulator-only test; the runner enables it and executes it against proposed rules. Emulator Auth signup/login/refresh and profile PATCH pass. The full registration flow's separate Firestore write and physical handset acceptance are not established by those checks.

Compile on this machine, using empty review configuration:

```powershell
$arduino = 'C:\Program Files\Arduino IDE\resources\app\lib\backend\resources\arduino-cli.exe'
& $arduino compile --fqbn esp32:esp32:esp32 `
  --libraries 'C:\Users\JohnL_HCK\OneDrive\Documents\Arduino\libraries' `
  --build-path build/arduino-secure-telemetry `
  --build-property 'compiler.cpp.extra_flags=-DLG_COMPILE_ONLY=1 -DCORE_DEBUG_LEVEL=0' `
  firmware/lettuce_guard_esp32
```

`LG_COMPILE_ONLY` deliberately ignores local secrets and disables authenticated uploads in that review artifact. **It is not a provisioned deployment binary.** No upload/flash command is run. Network-task allocation failure also leaves the controller running and reports a sanitized error.

## Owner setup: stop at each production approval boundary

### 1. Create the device account only after explicit approval

Firebase Console > existing project **lettuceguard-bd1f4** > Authentication > Sign-in method: confirm Email/Password is enabled for the existing app. Do not change the app's provider configuration without approval. Authentication > Users > Add user: choose an owner-controlled unique device email, distinct from existing human accounts, and a strong password stored privately. Do not use an administrator/mobile operator identity or register the hardware through the app (which would also create human profile records).

Copy the new account's **actual UID** from its user detail. No UID or email is invented here. Do not send its password/token to chat. Firebase Authentication account identity is separate from Google IAM: grant no project Owner/Editor/admin role and no service-account key to the ESP32.

### 2. Add only approved mapping leaves

With production-record approval, Realtime Database > Data > add the single mapping:

```text
/deviceIdentities/{actualDeviceAuthUid} = "lettuceguard_node_01"  (string)
```

Use the actual dedicated UID; verify a missing child before adding and never overwrite the root/subtree or an existing mapping without review. This path is administered through Console/privileged tooling only. Do not store the mapping under the writable user profile.

Copy the existing human/mobile user's actual UID from Authentication and add only the approved boolean assignment:

```text
/deviceUsers/lettuceguard_node_01/{actualHumanUid} = true  (boolean)
```

Preserve all other assignments/users. Never assign every user, use the string `"true"`, or give the hardware account a human registration/notification role. Removing the identity mapping later revokes device database access even if a short-lived Auth token remains valid; mapping revocation is itself an approved production change.

### 3. Configure local credentials privately

`firmware/lettuce_guard_esp32/secrets.local.h` is Git-ignored and already preserves the previous Wi-Fi values. Populate its remaining empty fields **locally**, after credential-creation approval:

```cpp
#define LG_WIFI_SSID "<existing approved Wi-Fi>"
#define LG_WIFI_PASSWORD "<local password>"
#define LG_FIREBASE_API_KEY "<existing project Web API key>"
#define LG_DEVICE_EMAIL "<actual dedicated device email>"
#define LG_DEVICE_PASSWORD "<private device password>"
#define LG_DEVICE_EXPECTED_UID "<actual dedicated device UID>"
```

The API key is project client metadata, not the service-account JSON/private key. Find it in Project settings > General; API restrictions must permit the Auth and Secure Token APIs from the device. Do not remove existing Android restrictions or create/change API keys silently if they block REST access; obtain a reviewed owner decision.

Run `git check-ignore firmware/lettuce_guard_esp32/secrets.local.h`; it must list the file. Do not commit/attach/print it or use credential text in shell arguments. Use the nonsecret example header for templates. There is no permanent hardcoded ID token; no Cloudflare service-account material is copied to hardware. Local file/device flash secrecy still depends on owner physical/file access.

### 4. Review rules, client rollout and coordinated deployment

Keep `database.rules.proposed.json` **undeployed** until review, emulator checks, client-release readiness and explicit approval. `firebase.rules.migration.json` selects only the existing named database/rules file; `firebase.json` and production records remain unchanged. Save a private copy of current rules/required data and verify any external legacy client before approval. Data backup/restore is separate from changing security rules; never replace the database with fixture JSON.

A corrected mobile release/install needs separate approval because this task expressly did not rebuild the application. Existing APKs cannot be accepted for all new-registration/system-action paths under the revised rules.

Only after explicit approval to publish rules, the owner can run:

```powershell
# PRODUCTION RULE CHANGE: prepared command only, not executed.
firebase.cmd deploy --only database --project lettuceguard-bd1f4 --config firebase.rules.migration.json
```

This does not deploy Functions/hosting or enable Blaze. Keep the Worker paused. The old unauthenticated firmware remains unable to upload until the authenticated firmware is provisioned/flashed.

Only after separate approval for a provisioned build and hardware flash, compile the reviewed source **without** `LG_COMPILE_ONLY`, with `CORE_DEBUG_LEVEL=0`, to a private build directory. Verify the actual board/port and inspect the resulting build before separately authorizing upload. Use Arduino IDE's approved ESP32 board/actual port procedure or a reviewed CLI upload command with the exact port; no port is guessed here. Preserve the known local pump behavior/relay wiring and follow the owner's supervised power procedure. No flashing has occurred.

### 5. Verify real telemetry and monitoring

After approved rules/firmware/client rollout, observe sanitized serial auth success and current/history upload HTTP 204/200. An authorization error means inspect the actual UID mapping, project API key and deployed rule target; do not enable public writes or retry passwords rapidly.

In Console confirm the first actual upload creates `/devices/lettuceguard_node_01/current`, with all original fields and a recent numeric server timestamp. Wait for the unchanged five-minute history interval and confirm actual history children; compare a sample with real hardware output. Never insert a fake current/history record to make a measurement or screen pass.

Use the existing human account/approved assignment in the app. Verify login, actual values, stale/reconnect behavior, existing charts/history, FCM registration, temperature actions and system actions with the corrected client. Turn phone Wi-Fi off and use mobile data while ESP32 stays on its existing internet Wi-Fi. Separately, under supervised safe conditions, test local pump operation through Wi-Fi loss, Auth denial/refresh and Firebase outage; do not change thresholds/calibration or induce dangerous temperatures.

### 6. Repeat bandwidth measurement and resume the paused Worker plan

Use the existing securely stored Worker service-account file, without re-creating it or pasting its contents:

```powershell
Set-Location .\cloudflare
$previousCredentials = $env:GOOGLE_APPLICATION_CREDENTIALS
$env:GOOGLE_APPLICATION_CREDENTIALS = Read-Host 'Full local path to the existing approved Worker service-account JSON'
try { npm.cmd run measure:bandwidth }
finally {
    if ($null -eq $previousCredentials) { Remove-Item Env:GOOGLE_APPLICATION_CREDENTIALS -ErrorAction SilentlyContinue }
    else { $env:GOOGLE_APPLICATION_CREDENTIALS = $previousCredentials }
}
npm.cmd test
npm.cmd run build:dry
npm.cmd run test:runtime
```

The size script remains GET-only and now distinguishes a missing snapshot explicitly. Empty pre-Worker alert states make `stateShapeIncomplete=true`; those are not a full production alert-bandwidth forecast. Include representative alert/history sizes, retries, firmware/phone overhead and shared usage per [resource review](FREE_BACKEND_RESOURCE_REVIEW.md). Keep Spark/Free; do not silently slow evaluation or enable paid services.

When real telemetry, rules/actions, phone startup and resource gates pass, use the existing [paused Worker/secret runbook](CLOUDFLARE_FREE_BACKEND.md#deployment-and-rollback-approval-required) with new explicit approval for deployment/secret changes. `wrangler secret put` immediately deploys a version; staged version commands still change the account. No deployment is needed merely to fix the missing telemetry path. Keep only one production evaluator active and `MONITOR_ENABLED=false` until a separately approved activation/delivery acceptance phase.

If a migration step fails, pause further rollout, retain the rules/data/firmware evidence and inspect its sanitized status. Never restore telemetry by public writes, deleting users/history, flashing an unreviewed binary or reverting unrelated shared work. A rule rollback does not undo records or firmware; its effect on the authenticated writer needs review before execution.
