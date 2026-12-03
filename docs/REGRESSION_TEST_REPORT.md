# LettuceGuard regression verification report

> Secure-device continuation (2026-11-30): 39 isolated security/Auth checks, actual provider-to-service PATCH emulator acceptance, 76 default Flutter tests (plus one emulator-only skip/pass separately), analysis, hardware-region protection, ESP32 compile and existing Worker/runtime checks passed. No app rebuild, flash or production migration. See [the repair report](SECURE_TELEMETRY_REPAIR_REPORT.md).

> Latest backend-only continuation (2026-11-30): Worker regressions **11/11**, existing JavaScript tests **11/11**, Wrangler dry build and real workerd/SQLite runtime **1/1** passed. Earlier Flutter/APK evidence below was retained without repeating completed phases. See [the free-backend report](FINAL_FREE_BACKEND_VERIFICATION.md) for exact pending live/phone/account checks.

## TASK

Repair the Flutter execution/build issue, review the changed application/backend behavior, run the feasible local test suite, and record remaining physical/deployment checks.

## ROOT CAUSE

- Physical startup report showed `[core/duplicate-app]`. Android `google-services.json` lacked `firebase_url`, while `DefaultFirebaseOptions.android` included the existing database URL. This native/Dart default-app mismatch triggers FlutterFire's duplicate-app compatibility error. The startup gate also had a 20-second timeout that could permit a retry to overlap uncancelled native initialization. Full device stack trace was not available because ADB had no connected phone.
- The only Flutter/Dart SDK on PATH is `C:\src\flutter` (Flutter 3.41.8, Dart 3.11.5). SDK cache/lockfile writes outside the workspace were blocked in the restricted command environment, which made early Flutter invocations appear stalled. With cache access available, Flutter commands completed and `flutter doctor -v` passed.
- Android APK packaging initially exhausted Java heap because inherited `_JAVA_OPTIONS=-Xmx512M` was used by a pre-existing Gradle daemon. A fresh daemon with temporary `_JAVA_OPTIONS=-Xmx3G` and serialized Gradle workers completed the build. Global settings were not altered. The first CMake metadata collision was also cleared by serializing Gradle workers.

## IMPLEMENTED

- Corrected notification API usage and added regression coverage for dashboard data, history, Firebase-backed alert behavior and Firebase initialization in widget tests.
- Added FID/legacy-token target partition tests and isolated Realtime Database emulator rule checks.
- Kept demo fixtures isolated to tests; production data path remains Firebase.
- Built and inspected a debug APK. This task made no firmware edits; the current working tree has a Wi-Fi configuration diff in the ESP32 firmware file, which was preserved.
- Added the native RTDB URL and centralized Firebase default-app initialization with compatibility validation, future coalescing and safe retry. Notification initialization remains optional and independently retriable.

## FILES MODIFIED

See `docs/FINAL_IMPLEMENTATION_REPORT.md` and `docs/FIREBASE_STARTUP_FIX.md` for the source/config/test file list. Startup-specific files are `android/app/google-services.json`, `lib/main.dart`, `lib/services/firebase_startup_service.dart`, `lib/services/notification_service.dart`, `test/firebase_startup_service_test.dart` and `test/firebase_startup_gate_test.dart`.

## PROTECTED FEATURES

Firmware/pump behavior, thresholds, sensor definitions, Firebase history paths, auth, package ID and release signing were preserved. No production Firebase writes/deployment or GitHub operation occurred.

## PASSED

| Check | Result and evidence |
|---|---|
| Flutter version | `flutter --version`: Flutter 3.41.8, Dart 3.11.5 |
| Flutter doctor | `flutter doctor -v`: no issues found |
| Dependency resolution | `flutter pub get`: completed (34 newer packages incompatible with current constraints) |
| Flutter analysis | `flutter analyze`: no issues found |
| Flutter tests | `flutter test`: 76 passed, including startup concurrency, Retry-button coalescing, permission classification and configuration consistency |
| Backend tests | `npm.cmd test` in `functions`: 11 passed, 0 failed |
| Backend lint/syntax | `npm.cmd run lint` and `node --check` for backend sources: passed |
| Functions module load | `require('./src/index')` succeeded under temporary Node 22.12.0; both RTDB handlers exported |
| RTDB rules emulator | `test/rtdb_rules_emulator.ps1`: 7/7 passed using project `demo-lettuceguard-regression` |
| Android build | `flutter build apk --debug`: passed; package `com.example.lettuceguard`, min SDK 24, target SDK 36 |
| APK integrity | 171,336,662 bytes; SHA-256 `12B3E2C1FD6D25B7149762CD91EE21BEDF853E3770A9C81D5366FA9E84EB37CC` |
| Firmware diff | This task made no firmware edits. A Wi-Fi configuration diff exists in the working tree and was left untouched; no pump/sensor logic was changed by this repair. |

Backend unit coverage includes temperature confirmation, stale/invalid/repeated/out-of-order readings, recovery hysteresis, acknowledgment/presentation idempotence, system alert recovery/deduplication, notification recipient partitioning, invalid target cleanup classification and 500-target chunking. Function state uses RTDB transactions, but a concurrent Functions execution race test was not run.

The RTDB emulator checks cover local admin seeding, assigned-user read, unassigned-user denial, own FID registration, client telemetry-write denial, assigned alert-action acceptance and unassigned alert-action denial. They do not emulate Cloud Functions or send actual FCM notifications.

## FAILED

- An initial APK build failed twice for environment reasons: first CMake metadata collision, then Java heap exhaustion during APK packaging under the 512 MB daemon. Serialized workers and a fresh 3 GB daemon resolved both; final debug build passed.
- No outstanding local verification command is marked failed.
- First clean APK attempt hit a transient CMake metadata file lock; the subsequent clean serialized build passed.

## PENDING

- No Android phone/emulator was available; physical mobile-data and notification acceptance has not been performed.
- The source/config repair and automated checks pass, but actual cold-start recovery from the reported duplicate-app error has not been confirmed on the phone. `adb devices -l` listed no attached device, so the original Android stack trace is also pending.
- A clean firmware-diff assertion is pending owner review because the ESP32 firmware file has a Wi-Fi configuration diff. This task did not edit or revert it.
- Cloud Functions are not deployed or tested in the Functions Emulator. Real FCM delivery, app-open/minimized/closed/locked behavior, audible sound/vibration and navigation remain pending.
- Release build/signing and production rules behavior remain pending.
- Concurrency is implemented with RTDB transactions, but needs a Functions emulator/integration race test before claiming concurrent delivery behavior verified.

## BLOCKERS

- Production deployment awaits explicit owner approval and Blaze billing confirmation. Rules deployment also awaits a secure ESP32 writer migration because the current firmware has no configured Firebase write credential; do not deploy proposed rules before that migration.
- System Node 22.11.0 is below a transitive dependency's 22.12.0 engine requirement. Local test suite passes under 22.11.0, but module-load validation was run with temporary Node 22.12.0. Cloud Functions runtime is configured as Node 22.

## NEXT ACTION

Follow the three-launch procedure in `docs/FIREBASE_STARTUP_FIX.md` when the phone is attached. Continue with `docs/REMOTE_MONITORING_SETUP.md` and `docs/PUSH_NOTIFICATION_SETUP.md` after physical checks and project-owner deployment approval are available.
