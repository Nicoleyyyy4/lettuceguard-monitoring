# LettuceGuard final implementation report

> Latest secure-telemetry repair: [review report](SECURE_TELEMETRY_REPAIR_REPORT.md), [migration instructions](SECURE_ESP32_TELEMETRY_MIGRATION.md) and [firmware diff](ESP32_AUTHENTICATION_REVIEW.diff). Device authentication/rules/client source are prepared locally; production migration, hardware flash and a corrected mobile release remain unapproved/unperformed. Earlier unchanged-firmware statements below describe previous tasks.

> Current continuation (2026-11-30): use [the free-backend verification report](FINAL_FREE_BACKEND_VERIFICATION.md) and [Cloudflare runbook](CLOUDFLARE_FREE_BACKEND.md). The selected path preserves Spark/Workers Free; earlier Functions/Blaze blockers below are historical, not instructions to enable billing. Nothing was deployed. Physical startup and live delivery remain pending.

## TASK

Complete the local verification of the existing remote monitoring and notification implementation, repair the Flutter/Android build environment, preserve protected functionality, and document deployment and physical acceptance steps.

## ROOT CAUSE

- A later physical-device report exposed `[core/duplicate-app]` at startup. Inspection found `android/app/google-services.json` lacked `project_info.firebase_url`, while the Dart Android options specified the existing RTDB URL. FlutterFire rejects a native default app whose explicit default-app options differ. The original full Android stack trace was unavailable because no phone was attached to this workspace.
- The startup gate's 20-second timeout also allowed Retry to begin another initialization while native initialization could still be running. Initialization is now centralized, shared across callers and retriable after failure.
- Only one Flutter SDK was found: `C:\src\flutter` (Flutter 3.41.8, Dart 3.11.5). `where.exe flutter` and `where.exe dart` each resolved to that installation. Flutter commands initially stalled because the SDK cache is outside the workspace and the restricted execution environment denied its lock/cache writes. With cache access available, Flutter ran normally; `flutter doctor -v` reported no issues.
- The first serialized Android package build then failed in APK zip packaging because inherited `_JAVA_OPTIONS=-Xmx512M` overrode Gradle's larger project heap. An already running Gradle daemon retained that 512 MB setting even after a temporary environment override. Stopping the identified build daemon and starting a fresh daemon with a per-command 3 GB heap fixed the package step. No global Java setting was changed.
- An initial native CMake metadata collision was resolved by serializing Gradle workers; no source changes were needed for that collision.

## IMPLEMENTED

- Removed production demo startup, mock readings/history and user-facing simulation/fault controls. Missing, invalid and stale measurements render unavailable/stale states rather than fabricated values.
- Preserved Firebase as the default remote source, existing current/history paths, polling/reconnect behavior and existing dashboard/history UI.
- Completed Android notification setup and FID registration with logout cleanup, foreground presentation, background handler, tap routing and warning/critical channels. Backend remains backward compatible with legacy FCM token records.
- Added Cloud Functions for persistent temperature/system alert state, transition notification delivery, authorized recipients and alert actions. Added pure helper tests and local RTDB authorization emulator tests.
- Prepared proposed database rules and an isolated emulator configuration; neither changes production state.
- Added the existing RTDB URL to Android's Firebase config and centralized default-app initialization with compatibility checks, shared in-flight initialization and safe retries. Optional notification startup now follows Firebase Core and cannot block normal app use.
- Built and inspected the debug APK. Android package ID remains `com.example.lettuceguard`; metadata reports min SDK 24 and target SDK 36. Latest APK: `build/app/outputs/flutter-apk/app-debug.apk`, 171,336,662 bytes, SHA-256 `12B3E2C1FD6D25B7149762CD91EE21BEDF853E3770A9C81D5366FA9E84EB37CC`.

## FILES MODIFIED

Application and Android configuration: `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`, `android/build.gradle.kts`, `firebase.json`, `pubspec.yaml`, `pubspec.lock`, `lib/main.dart`, `lib/models/alert_model.dart`, `lib/models/sensor_model.dart`, `lib/providers/sensor_provider.dart`, `lib/screens/alerts_screen.dart`, `lib/screens/dashboard_screen.dart`, `lib/screens/history_screen.dart`, `lib/screens/settings_screen.dart`, `lib/services/auth_service.dart`, `lib/services/firebase_service.dart`, `lib/services/notification_service.dart`, `lib/services/temperature_alert_service.dart`, `lib/widgets/status_card.dart`, `lib/widgets/temperature_alert_banner.dart`, `lib/widgets/temperature_alert_host.dart`, and generated desktop plugin registrants.

Backend, configuration and tests: `database.rules.proposed.json`, `firebase.emulator.json`, `functions/package.json`, `functions/package-lock.json`, `functions/src/index.js`, `functions/src/notification_targets.js`, `functions/src/system_alert_detector.js`, `functions/src/temperature_detector.js`, `functions/test/notification_targets.test.js`, `functions/test/system_alert_detector.test.js`, `functions/test/temperature_detector.test.js`, and the changed Flutter tests under `test/`, including `test/rtdb_rules_emulator.ps1`.

Documentation: `docs/FIREBASE_STARTUP_FIX.md`, `docs/FINAL_IMPLEMENTATION_REPORT.md`, `docs/REGRESSION_TEST_REPORT.md`, `docs/REMOTE_MONITORING_SETUP.md`, `docs/PUSH_NOTIFICATION_SETUP.md`, and `docs/DEMO_MODE_REMOVAL.md`.

Startup repair also modified `android/app/google-services.json`, `lib/main.dart`, and `lib/services/notification_service.dart`; added `lib/services/firebase_startup_service.dart`, `test/firebase_startup_service_test.dart` and `test/firebase_startup_gate_test.dart`.

Removed `lib/services/mock_sensor_service.dart`. This startup repair made no firmware edits. A working-tree ESP32 firmware diff limited to Wi-Fi configuration was inspected and left untouched.

## PROTECTED FEATURES

- This task did not edit pump/sensor firmware logic, GPIO/calibration, relay GPIO 26 and active-high polarity, pump start/stop thresholds (23°C/22°C), 25% minimum water level, invalid-sensor protection or offline local pump operation. No remote pump control was added. The current working tree has a Wi-Fi configuration diff in the firmware file; it was preserved.
- Existing Firebase project (`lettuceguard-bd1f4`), Android application ID, authentication, six dashboard measurements, charts/history paths and configured alert thresholds remain in place.
- No production database records, database rules, Cloud Functions, billing settings or GitHub state were changed. No release signing configuration was changed.

## PASSED

- `flutter --version`: Flutter 3.41.8 / Dart 3.11.5.
- `flutter doctor -v`: no issues found.
- `flutter pub get`: completed; 34 newer packages are outside current dependency constraints.
- `flutter analyze`: no issues found.
- `flutter test`: 76 tests passed, including startup concurrency, Retry-button coalescing, permission classification and Android-to-Dart Firebase config checks.
- `functions`: `npm.cmd test` passed 11/11; `npm.cmd run lint`, source `node --check`, and module load passed. Module-load check used Node 22.12.0.
- Firebase Emulator RTDB authorization script: 7/7 passed, including assigned/unassigned reads, FID registration, forbidden client telemetry writes and assigned/unassigned alert-action requests.
- `flutter build apk --debug`: passed. Latest APK: 171,336,662 bytes, SHA-256 `12B3E2C1FD6D25B7149762CD91EE21BEDF853E3770A9C81D5366FA9E84EB37CC`.
- Reviewed the firmware diff: this task made no firmware edits; the existing Wi-Fi configuration diff remains and was preserved.

## FAILED

- The first APK packaging attempt failed with Java heap exhaustion at `PackageAndroidArtifact` under the inherited 512 MB heap. The corrected build passed; this is recorded as a resolved environment failure, not a remaining build failure.
- No final local test/build check remains failed. The first post-clean build hit a transient CMake metadata lock; the second build passed.

## PENDING

- Physical Android/ESP32 checks: real telemetry on mobile data, stale/reconnect behavior, foreground/minimized/closed/locked push, sound, vibration, tap navigation, duplicate behavior and pump operation without internet.
- The duplicate-app startup has a targeted config/startup repair and automated checks, but physical cold-launch verification remains pending; ADB listed no connected phone. The original full Android stack trace is unavailable.
- A clean firmware-diff assertion is not met because a firmware Wi-Fi configuration diff is present in the working tree. It was not altered by this repair.
- Actual FCM delivery and Functions-emulator integration: the local emulator run covered RTDB rules, not Cloud Functions or delivery to a phone.
- Release APK and production signing verification were not requested or attempted.

## BLOCKERS

- Cloud Functions deployment requires the project owner to enable/confirm Blaze billing and explicitly approve deployment. Functions were not deployed.
- The proposed rules deny client telemetry writes. Current ESP32 firmware has no configured write credential (`FIREBASE_AUTH` is empty), so rules must not be deployed until an authorized device-authentication migration is planned and validated.
- A physical Android device/emulator was not available in `flutter devices` (only Windows, Chrome and Edge appeared).
- `adb devices -l` showed no attached phone, so startup could not be confirmed on the user's device.
- The machine's installed Node is 22.11.0, while a transitive dependency (`jwks-rsa@4.1.0`) requires at least 22.12.0. Package install/test produced an engine warning under 22.11.0. Runtime module loading succeeded under temporary Node 22.12.0; Cloud Functions declares Node 22.

## NEXT ACTION

Use `docs/FIREBASE_STARTUP_FIX.md` to install the latest APK and complete three cold launches. Use `docs/REMOTE_MONITORING_SETUP.md` and `docs/PUSH_NOTIFICATION_SETUP.md` for Firebase setup and physical acceptance. Keep rules and Functions undeployed until their stated prerequisites and approval are complete.
