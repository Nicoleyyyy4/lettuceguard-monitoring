# Firebase startup repair

## TASK

Investigate and repair the reported Android `[core/duplicate-app] Firebase App named "[DEFAULT]" already exists` startup failure, preserve FCM and the normal monitoring flow, add regression coverage, and rebuild the debug APK.

## ROOT CAUSE

The Android and Dart Firebase configurations identify the same intended project, Android app registration and package, but differed in the Realtime Database URL:

- Project: `lettuceguard-bd1f4`
- Android package: `com.example.lettuceguard`
- Android app ID: `1:640283536207:android:d902735a2b84d56518333a`
- Sender ID: `640283536207`
- Storage bucket: `lettuceguard-bd1f4.firebasestorage.app`
- The Android API key matches the Dart option; the key is not included in this report.
- Dart Android options had the existing database URL `https://lettuceguard-bd1f4-default-rtdb.firebaseio.com`.
- Android `google-services.json` omitted `project_info.firebase_url`, so the native default app had no matching database URL.

There is one Android Firebase config file and no flavor-specific Firebase config; debug and release variants use the same Google Services configuration. The intended project/app registration was not changed.

FlutterFire first synchronizes native Firebase apps, then compares supplied default-app options with the native default. Its compatibility check treats an explicit differing database URL as `duplicate-app`. The Android app registration itself was correct; the missing native database URL was the mismatch. No API key values are printed by the comparison or tests.

A second startup hazard was present: the gate wrapped initialization in a 20-second timeout. Dart timeout does not cancel native initialization, so a user retry could overlap an operation still creating the default app. Source inspection found one foreground initialization call, a background-handler initialization in a separate isolate, and the notification service's redundant main-isolate fallback. The notification service is reached only after the gate, so it was not the original foreground initializer, but its fallback was removed to keep initialization centralized.

## IMPLEMENTED

- Added the already-configured Realtime Database URL to `project_info.firebase_url` in `android/app/google-services.json`. The generated Android resource now contains `firebase_database_url` matching the Dart option.
- Added `FirebaseStartupService` to centralize initialization, synchronize/reuse a compatible default app, validate project/app/sender/API key/database URL/storage bucket, and report mismatches by field name without printing values.
- Added a single-flight coordinator: concurrent callers share one future, a successful app is reused, and a failed attempt clears so a later retry can proceed. The gate no longer abandons native startup with a timeout. A duplicate response is reusable only if the discovered default app passes the same compatibility check; otherwise the startup fails with an explicit configuration mismatch.
- The Retry control remains loading during initialization and ignores repeated taps. Core initialization failure is distinct from an app configuration mismatch.
- Main application/auth/telemetry startup follows successful Firebase Core initialization. Notification startup is optional, starts afterward, shares concurrent attempts, cleans up subscriptions after partial failure, and retries after a later app resume. Permission denial/failure leaves sensor monitoring and auth available; an in-app message explains that push notifications need permission/setup. Background FCM handling remains a top-level entry point and uses the centralized initializer in its own isolate.
- Added development-only startup, reuse, config-validation, permission and FID-registration diagnostics. Logs do not print FIDs, API keys or auth credentials.

## ORIGINAL INITIALIZATION SEQUENCE

1. `main()` ensured Flutter bindings, then displayed `FirebaseStartupGate`.
2. The gate called `Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform)` with a 20-second timeout.
3. A timeout or failure exposed Retry, which called the initializer again without sharing an active attempt.
4. On success, `LettuceGuardApp` created the sensor/auth flow and started notification setup asynchronously.
5. The background handler had a separate `Firebase.apps.isEmpty` check and its own `initializeApp` fallback.

The original physical screen showed the duplicate-app exception. A full Android stack trace was not supplied with the report, and this workspace has no attached Android device from which to collect the original log. The code-level failure path is `FirebaseStartupGate` → `FirebaseStartupService`/`Firebase.initializeApp` → FlutterFire method-channel default-app compatibility validation. The precise original device stack frame remains uncollected.

## CORRECTED INITIALIZATION SEQUENCE

1. `main()` ensures Flutter bindings before rendering the startup gate.
2. `FirebaseStartupService.initialize()` coalesces callers and calls FlutterFire with the existing platform options.
3. FlutterFire synchronizes native default apps; compatible options are reused. Android's generated Realtime Database URL now matches Dart configuration.
4. A mismatch is reported by the differing field names; it is not hidden by creating a secondary app or deleting the native app.
5. The gate enters the normal existing app only after Firebase Core succeeds.
6. Notification setup starts independently. It cannot turn a messaging/permission failure into a Firebase Core connection error or prevent auth/monitoring. Its failure is visible and it may retry on app resume.
7. The background message handler repeats safe initialization inside its own isolate and retains `@pragma('vm:entry-point')`.

## FILES MODIFIED

- `android/app/google-services.json`
- `lib/main.dart`
- `lib/services/firebase_startup_service.dart` (new)
- `lib/services/notification_service.dart`
- `test/firebase_startup_service_test.dart` (new)
- `test/firebase_startup_gate_test.dart` (new)
- `docs/FIREBASE_STARTUP_FIX.md`
- Startup status/evidence additions in the four existing implementation, regression, remote-monitoring and push-notification reports.

## PROTECTED FEATURES

Firebase project, database, auth accounts, history/current/alert paths, package ID, dashboard/history/charts/settings, thresholds, sensor calibration, six parameters, demo removal, notification channels/background handler and pump behavior were not otherwise changed. This task made no firmware edits; a Wi-Fi configuration diff is present in the shared working tree and was left untouched. No production rules, Functions, billing, records or credentials were changed; no app data was uninstalled or cleared.

## PASSED

- Automated Android-to-Dart config test verifies package, project, app ID, sender, API key, database URL and storage bucket match without printing the API key.
- Startup tests: first/successful reuse, concurrent callers, retry following an initialization failure, matching existing configuration, identifying incompatible fields, multiple Retry taps and denied notification permission classification.
- `flutter clean`: passed.
- `flutter pub get`: passed; 34 newer packages remain outside current constraints.
- `flutter analyze`: no issues found.
- `flutter test`: **76 passed**.
- Backend: `npm.cmd test` **11/11 passed**; `npm.cmd run lint` passed.
- RTDB emulator rules: **7/7 passed** on the local `demo-lettuceguard-regression` project.
- Final debug APK build passed: `flutter build apk --debug` produced `build/app/outputs/flutter-apk/app-debug.apk`, 171,336,662 bytes, SHA-256 `12B3E2C1FD6D25B7149762CD91EE21BEDF853E3770A9C81D5366FA9E84EB37CC` (modified 2026-11-27 15:35:30 UTC).
- Generated Android resources contain the matching `firebase_database_url`, `google_app_id`, `project_id`, `gcm_defaultSenderId` and storage bucket.
- APK package is `com.example.lettuceguard`, min SDK 24, target SDK 36; size/hash as above.
- The repair did not edit firmware. The shared working tree has a firmware Wi-Fi configuration diff, which was preserved; no pump/sensor logic was edited by this task.

## FAILED

- First post-clean APK build stopped at CMake metadata generation because Windows reported the metadata file was in use. A second serialized build completed in 45.4 seconds. No code change was made to work around the transient CMake lock.
- The first RTDB emulator test attempt ran before the emulators reported ready and could not connect; rerunning after readiness passed all 7 checks.

## PENDING

- Physical startup verification is **not yet passed**. `adb devices -l` showed no attached device, and `flutter devices` listed only Windows, Chrome and Edge. Therefore cold-launch, repeated launch, notification permission, FID registration and actual absence of the duplicate exception remain to be confirmed on the phone.
- The exact original Android stack trace is pending because no device log was accessible.
- Closed-app push requires an approved server evaluator deployment and real delivery testing. The selected free continuation uses the Cloudflare Worker; do not enable Blaze or deploy Functions. See `CLOUDFLARE_FREE_BACKEND.md`.

## BLOCKERS

No startup source/config blocker remains. Device startup verification is pending because no Android device was attached. The firmware Wi-Fi configuration diff in the shared working tree also needs owner review before claiming the full working tree has no firmware changes. Production Functions/rules work remains subject to the existing approval, billing and ESP32-auth migration gates described in the other setup reports.

## NEXT ACTION

With the phone connected and USB debugging authorized, run the PowerShell procedure below. Preserve app data and do not uninstall or clear storage.

```powershell
$adb = "$env:LOCALAPPDATA\Android\sdk\platform-tools\adb.exe"
& $adb devices -l
& $adb install -r .\build\app\outputs\flutter-apk\app-debug.apk
```

For three cold launches without clearing data, keep a second PowerShell window open to capture logs (the command filters expected Firebase startup tags; do not share unredacted device logs if other private data appears):

```powershell
$adb = "$env:LOCALAPPDATA\Android\sdk\platform-tools\adb.exe"
& $adb logcat -v time -s Flutter FirebaseApp FirebaseInitProvider FirebaseMessaging AndroidRuntime
```

Then, in another PowerShell window:

```powershell
$adb = "$env:LOCALAPPDATA\Android\sdk\platform-tools\adb.exe"
for ($launch = 1; $launch -le 3; $launch++) {
  & $adb shell am force-stop com.example.lettuceguard
  & $adb shell monkey -p com.example.lettuceguard 1
  Start-Sleep -Seconds 10
}
```

Confirm each launch reaches the existing login/dashboard flow, no `duplicate-app` appears, and notification permission denial does not block monitoring. Keep app data and accounts intact.

## ROLLBACK

If the repaired app has a regression, use a reviewed source change to revert only the startup-service, gate, notification retry, and Android `firebase_url` changes listed above. Keep a copy of the current APK and project diff first. Do not uninstall/clear app data, delete Firebase apps, change production Firebase configuration, revert firmware, or remove FCM as a rollback method.

## 2026-11-28 continuation verification

- Rechecked Android `google-services.json` against `DefaultFirebaseOptions.android`: project ID, app ID, sender ID, API key, database URL, and storage bucket match. The comparison emitted only booleans; no credential values were printed.
- `flutter analyze --no-pub`: passed with no issues.
- `flutter test --no-pub`: **76 passed**.
- `flutter build apk --debug --no-pub`: passed. APK: `build/app/outputs/flutter-apk/app-debug.apk`, 171,336,662 bytes, SHA-256 `12B3E2C1FD6D25B7149762CD91EE21BEDF853E3770A9C81D5366FA9E84EB37CC` (modified 2026-11-28 19:27 Asia/Manila).
- `adb devices -l`: no attached Android device. Physical cold-launch/repeated-launch verification, actual mobile-data history verification, and background/closed-app sound/vibration testing remain pending. This rebuild is not presented as physical startup evidence.
- No Firebase production setting, database rule, function, record, Cloudflare resource, or firmware source was changed or deployed during this continuation.

## Physical acceptance for the free backend

2026-11-30: `adb devices -l` again returned an empty device list. Every physical step remains **pending**. APK size/hash still match the repaired build: 171,336,662 bytes; SHA-256 `12B3E2C1FD6D25B7149762CD91EE21BEDF853E3770A9C81D5366FA9E84EB37CC`. No rebuild or installation was repeated without a device.

1. Connect the authorized Android phone by USB, enable Developer options > USB debugging, unlock it, and accept the computer's RSA authorization dialog.
2. From the repository root, run the following. Choose the actual serial shown with status `device`; if multiple phones are attached, use only the intended one. `unauthorized` requires the phone's dialog; `offline` requires reconnecting. Neither is a passing result.

```powershell
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
& $adb devices -l
$phoneSerial = Read-Host 'Serial of the authorized test phone shown above'
& $adb -s $phoneSerial install -r .\build\app\outputs\flutter-apk\app-debug.apk
```

3. Require install `Success`. `-r` retains application data. If signature/version compatibility prevents updating, stop for a matching signed build; do not uninstall, clear data, or force a downgrade.
4. In a second PowerShell window set the same adb/serial variables and observe logs. Keep logs local; they can contain personal/device information.

```powershell
& $adb -s $phoneSerial logcat -v time -s flutter Flutter FirebaseApp FirebaseInitProvider FirebaseMessaging AndroidRuntime
```

5. Cold-launch three times by force-stopping **then reopening**, without clearing storage:

```powershell
for ($launch = 1; $launch -le 3; $launch++) {
    & $adb -s $phoneSerial shell am force-stop com.example.lettuceguard
    & $adb -s $phoneSerial shell monkey -p com.example.lettuceguard 1
    Start-Sleep -Seconds 10
}
```

6. Record the phone/Android version and each launch outcome. Confirm no duplicate-app error, no startup failure/retry screen, and the existing login/dashboard flow. Use the existing account, retaining its records. A logged-in app need not show login again; test existing authentication through its normal flow when appropriate.
7. Select the existing Firebase remote source. Confirm six actual sensor values and a recent timestamp against the real ESP32/current node; missing/stale values must not become fabricated values. Open history/charts and confirm existing historical records.
8. Leave ESP32 on its existing internet Wi-Fi, disable phone Wi-Fi and enable mobile data. Verify fresh readings and historical downloads continue. Briefly disable/re-enable phone internet and confirm recovery. Keep pump/firmware/hardware unchanged.
9. Inspect dashboard/settings/alerts for absence of demo mode or simulation controls. Local source scanning passed; actual phone UI inspection remains pending.
10. Reopen the app after force-stop testing, allow notification permission and check both existing channel sound/vibration settings. Background acceptance uses Home, normal swipe-away and screen lock, not force-stop. Follow the separate approved deployment/delivery procedure in [the free backend runbook](CLOUDFLARE_FREE_BACKEND.md).

Record each result as passed/failed/pending, with timestamp and sanitized error details. ADB enumeration, APK existence and automated tests alone do not establish physical startup or actual audible delivery.
