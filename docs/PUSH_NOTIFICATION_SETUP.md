# LettuceGuard push notifications

> Before any Worker deployment, complete [the secure telemetry migration](SECURE_ESP32_TELEMETRY_MIGRATION.md). The database currently lacks device telemetry, per owner inspection. Authentication/rules/client fixes are local only, and a corrected mobile release requires separate approval. Do not activate notifications using fabricated measurements.

> Selected backend (2026-11-30): use [the Cloudflare Free runbook](CLOUDFLARE_FREE_BACKEND.md) for current account setup, secret/deployment safety and phone acceptance. The Functions implementation below is historical and remains undeployed. Do not enable Blaze/deploy Functions. See [current verification](FINAL_FREE_BACKEND_VERIFICATION.md).

## TASK

Document notification behavior and the exact preparation, deployment and physical verification steps for Firebase Cloud Messaging and Android.

## ROOT CAUSE

Push delivery requires a server-side evaluator and Firebase Cloud Messaging recipient registration; the previous local verification could not prove delivery to a physical phone. Production deployment and rule changes were explicitly out of scope. Client telemetry writes and proposed read rules also depend on a future ESP32 device-auth migration.

## IMPLEMENTED

The `onValueWritten` Cloud Function watches `/devices/{deviceId}/current`. It evaluates the existing air-temperature state machine and system alert conditions, stores event/state changes and then attempts notification delivery. Alert actions are requested by authenticated clients and processed by `processTemperatureAlertAction`; the function checks `/deviceUsers/{deviceId}/{uid}` before applying an action. Server state uses RTDB transactions to handle concurrent updates; the unit suite does not include a concurrent Functions execution race test.

Temperature behavior preserves 18°C and 26°C bounds, 30°C critical, 35°C extreme, three-reading confirmation/recovery, one-degree recovery hysteresis, 30-second freshness and 12-second maximum sample gap. Extreme temperature is immediate. Existing system alert classifications remain in use: pH 5.5–6.5, water temperature 18–22°C with the existing 23°C critical event, water level below 25%, sensor errors and ADC saturation. Humidity and TDS range values do not create new threshold alerts.

Only users assigned at `/deviceUsers/{deviceId}/{uid} = true` are considered for delivery. New clients register Firebase Installation IDs (FIDs) under `/users/{uid}/fcmTokens/{fidKey}` and remove their record at sign-out. Backend processing supports both FID records and legacy FCM `token` records during migration, and cleans up invalid installations/tokens. No public FCM topic is used. Firebase Admin SDK credentials are supplied by the Functions runtime, not embedded in app/firmware source.

The client requests notification permission, registers the FID, displays foreground notifications, installs the background handler, and routes taps to the existing Alerts screen after authentication. Android channels are `lettuceguard_warning_alerts_v1` (high importance) and `lettuceguard_critical_alerts_v1` (max importance), configured with default sound and vibration. The manifest includes `POST_NOTIFICATIONS` and enables Firebase installation-ID registration. Android user/device settings can mute a channel or suppress sound/vibration; confirm those settings on the phone.

Firebase Core initializes before auth/monitoring through the centralized startup service. Android `google-services.json` now includes the RTDB URL that matches Dart options. Notification setup remains optional, shares in-flight attempts and retries independently when the app resumes; permission/service failure does not block monitoring. Automated startup/config checks pass, but cold startup and FID registration after the repair still need physical confirmation. See `docs/FIREBASE_STARTUP_FIX.md`.

Receipt records keyed by alert ID/revision and transaction-based claims suppress normal duplicate writes and retries. A process failure after FCM accepts a message but before the receipt becomes `sent` can still lead to a duplicate. FCM is best effort; exactly-once delivery is not promised.

## FILES MODIFIED

Notification client: `lib/services/notification_service.dart`, `android/app/src/main/AndroidManifest.xml`, and the Flutter tests. Backend: `functions/src/index.js`, `functions/src/notification_targets.js`, `functions/package.json`, `functions/package-lock.json` and `functions/test/`. Rules/emulator and remaining file changes are listed in `docs/FINAL_IMPLEMENTATION_REPORT.md`.

## PROTECTED FEATURES

Existing Firebase project/app registration and Android package `com.example.lettuceguard`, authentication, existing Alerts navigation/history, thresholds and pump behavior remain intact. This task made no firmware edits; a working-tree ESP32 Wi-Fi configuration diff was preserved. No production functions, rules, data or billing were changed.

## PASSED

- `flutter analyze`: no issues found; `flutter test`: 76 passed, including startup config, concurrency, Retry-button and permission regressions.
- `npm.cmd test` in `functions`: 11 passed, 0 failed; lint/syntax passed.
- Firebase module load succeeded under Node 22.12.0, exporting `evaluateAirTemperature` and `processTemperatureAlertAction`.
- Isolated RTDB emulator authorization checks passed 7/7.
- Debug APK built; package metadata is `com.example.lettuceguard`, min SDK 24, target SDK 36. APK path, size and hash are in `docs/FINAL_IMPLEMENTATION_REPORT.md`.

The local emulator verification did not run the Cloud Functions emulator and did not deliver a notification to a phone.

## FAILED

No final local notification-related analysis, test, lint or build check remains failed. An initial APK package task exhausted the inherited 512 MB Java heap; the build passed after restarting the build daemon with a temporary 3 GB heap.

## PENDING

- Actual push delivery and sound/vibration in foreground, minimized, normally closed and locked-screen states.
- Physical cold startup and FID registration after the duplicate-app repair; no authorized Android device was attached.
- Notification tap behavior, duplicate behavior, acknowledgment and recovery on a physical app/device.
- Functions emulator or staging integration test, including concurrent trigger execution.
- Production user/device assignments and deployment.

## BLOCKERS

- Firebase Functions deployment requires owner authorization and Blaze billing confirmation.
- Proposed RTDB rules must not be deployed until the current ESP32 writer is migrated to a secure device identity; current firmware has no configured write credential. Do not deploy the proposed rules as part of the Functions deployment command.
- Local Node is 22.11.0, while the installed transitive `jwks-rsa@4.1.0` dependency requires Node >=22.12.0. Pure unit tests passed under Node 22.11.0; module loading was verified with temporary Node 22.12.0. Use Node >=22.12.0 for local Functions install/load and confirm the deployed Node 22 runtime satisfies package engines.
- No Android device/emulator was available for physical delivery verification.

## NEXT ACTION

### Firebase Console preparation

1. Open project `lettuceguard-bd1f4` and confirm the existing Android app registration/package is `com.example.lettuceguard`.
2. Confirm Firebase Authentication providers and Realtime Database instance are the intended production resources.
3. Confirm Cloud Messaging is enabled for the Android app and review current messaging configuration.
4. Have the project owner review/enable Blaze billing if Functions deployment is approved. No billing change was made here.
5. Through an Admin-only process, add the authorized user's UID at `/deviceUsers/lettuceguard_node_01/{FIREBASE_AUTH_UID} = true`. Do not assign users through public client writes.
6. Plan the ESP32 secure writer migration separately before any proposed database rules deployment.

### Windows PowerShell preparation

From the repository root, authenticate and select the existing Firebase project when authorized to inspect it:

```powershell
npm.cmd install --global firebase-tools
firebase login
firebase projects:list
firebase use lettuceguard-bd1f4
firebase database:instances:list --project lettuceguard-bd1f4
```

Use Node >=22.12.0 for local Functions dependency validation, then run these checks before deployment:

```powershell
node --version
Set-Location .\functions
npm.cmd ci
npm.cmd test
npm.cmd run lint
node -e "const f=require('./src/index'); console.log(Object.keys(f))"
Set-Location ..
```

### Deployment command — only after owner approval

This command deploys Functions only. It does not deploy the proposed RTDB rules. Run it only after billing, project selection, user/device assignment, function review and explicit production approval are confirmed:

```powershell
firebase deploy --only functions --project lettuceguard-bd1f4
```

The project is configured for Node 22 and Functions trigger region `us-central1`. The database URL is `https://lettuceguard-bd1f4-default-rtdb.firebaseio.com`; verify the actual database/region in Console before deployment. Cloud Functions deployment was not performed here. Do not run `firebase deploy --only database` until the ESP32 writer migration and production rules review are complete.

### Install the locally built APK

With Android platform tools installed and a USB-debugging-authorized phone connected:

```powershell
adb devices
adb install -r .\build\app\outputs\flutter-apk\app-debug.apk
```

Sign in, grant notification permission, and confirm the account has an Admin-managed device assignment. The app registers an FID under the signed-in user's token records. Check Android Settings → Apps → LettuceGuard → Notifications to enable both LettuceGuard channels, sound and vibration. Device mute, Do Not Disturb and OS notification policy may suppress alerts.

### Final physical acceptance checklist

1. Connect ESP32 to school/home Wi-Fi and verify live hardware upload is operating.
2. Connect the Android phone to mobile data with Wi-Fi disabled.
3. Confirm all six displayed measurements are actual sensor readings and current timestamps advance.
4. Confirm historical records load remotely.
5. Confirm demo mode and simulated controls are absent.
6. Safely stop ESP32 uploads; after 30 seconds verify stale/unavailable output and no fabricated readings.
7. Restore uploads and confirm the app recovers without restart.
8. With the app open, trigger a safe, controlled alert using actual sensors and confirm notification delivery.
9. Repeat with the app minimized.
10. Repeat with the app normally closed (not force-stopped).
11. Repeat with the screen locked.
12. Confirm warning/critical channel and audible sound at the configured device volume.
13. Confirm vibration.
14. Tap notification and confirm the existing Alerts screen opens after authentication; acknowledge, maintain abnormal conditions, then recover the sensor and confirm event state.
15. Keep one condition active across repeated three-second telemetry uploads and confirm no notification is sent for every sample; verify severity escalation and recovery behavior.
16. Disconnect internet using the established safe procedure and confirm the automatic pump still follows local thresholds and water-level/sensor protections.

No physical checklist item is marked passed in this report. The current deployment/setup status is preparation only.
