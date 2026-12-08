# Sensor warnings and audible alarms: implementation and verification

Verification session: 2026-12-07–08, Asia/Manila. All production deployment and activation remain pending. This report supersedes earlier reports only for the alert and sound changes described here.

| Requested task | Result | Evidence and remaining work |
| --- | --- | --- |
| 1. Temperature synchronization | **PASSED locally; BLOCKED for live acceptance** | Removed forbidden client state/event writes. Authenticated clients submit immutable action requests; the backend retains canonical detection and ETag transactions. Pending actions remain visible until backend confirmation. Live authenticated rules, assignments and backend operation require unavailable credentials. |
| 2. Automatic warnings for six parameters | **PASSED automated; PENDING acoustic acceptance** | Central sound service uses fresh real readings and confirmed lifecycle events, supports priority, acknowledgment, recovery, escalation, deduplication and foreground repetition. Added humidity and TDS range events locally and in the backend. |
| 3. Android integration | **PASSED build; PENDING physical playback** | Kotlin MediaPlayer, MethodChannel, audio focus, native pause/disposal guards and three original PCM resources compile into the debug APK. |
| 4. Existing notifications | **PASSED local verification; PENDING real FCM delivery** | Preserved FID and legacy token handling. Versioned audible warning, critical and emergency channels agree across Dart, Kotlin and Worker payloads. Foreground notifications use a separate silent channel. |
| 5. Background/closed/locked phone | **BLOCKED for production** | Worker remains disabled. Live current telemetry exists but is stale and reports one sensor fault. Protected assignments, credentials and registrations cannot be verified without authenticated access. No deployment or notification send occurred. |
| 6. Protected features | **PASSED source/regression checks** | Dashboard, login/registration, history UI, calibration, firmware pins, pump code, thresholds, package ID, signing configuration, database rules and existing records were not changed by this repair. Existing working-tree changes were retained. |
| 7. Verification | **PASSED local checks; PENDING physical acceptance** | Results below. Physical audibility, vibration and notification delivery have not been marked passed. |

## Confirmed causes and synchronization repair

The Flutter service attempted conditional PUTs to `/devices/{deviceId}/alerts/air_temperature/state` and `/events/{eventId}`. The checked-in security rules reserve those records for the backend. Assigned human users can read alert data and append their own `ack_requests` and `presentation_requests`; they cannot create authoritative events. Retrying a forbidden PUT with a fresh ETag cannot grant permission. The old in-memory test fixture allowed those writes and therefore failed to model the production security contract. The new fixture rejects canonical client writes, and real Auth/RTDB emulator checks verify the permitted request and PATCH paths. See [Firebase REST conditional requests](https://firebase.google.com/docs/database/rest/save-data).

Local detection now continues without attempting to upload sensor operations through user credentials. Flutter reads canonical history and state, submits scoped user requests, and keeps pending acknowledgments/presentations visible until the backend confirms them. Request retries use stable IDs and recognize an already committed immutable request. Request timestamps refresh on offline retry to satisfy bounded server-time rules. History writes and ETag compare-and-swap remain in the existing Worker; no permission was widened.

Flutter options, Android `google-services.json`, the REST default and Worker configuration agree on project `lettuceguard-bd1f4`, its default RTDB URL and package `com.example.lettuceguard`. The emulator loads `database.rules.proposed.json`; its alert request and acknowledgment permissions match `database.rules.json`. The two files have existing differences in telemetry/AI read policy. Neither rules file was changed or deployed by this task.

System-alert acknowledgment updates only the permitted acknowledgment/time/revision leaves in both the archive and active projection. It reads the canonical revision first, because local popup presentation can advance a local revision independently. Emulator verification deliberately passes a local revision of nine and expects the server to advance from one to two.

Diagnostics report the exception category, HTTP status when available, database host, device ID, sign-in availability and expected writer. They exclude URL query strings, raw HTTP exception messages, response bodies, tokens and credentials. The existing synchronization error remains visible; a separate pending-backend explanation is used when canonical confirmation has not arrived. A disabled backend cannot archive incidents it never observed: local-only incidents are not claimed to have been persisted remotely, and no historical reading/event is fabricated to fill that gap.

Live acceptance is independently blocked. The read-only readiness script observed an epoch-millisecond snapshot with six physically plausible numeric parameter values, **fresh=false**, and **one active sensor fault**. No actual measurement values, user IDs, registrations or credentials were printed. This does not verify the deployed authenticated rules or any user's device membership. Prior repository migration reports describe earlier deployment problems; they are historical context, not proof of current protected production state.

## Implemented sound behavior

- Normal, stale, future-dated, history-key-derived, disconnected, invalid or demo inputs do not start an applicable threshold alarm. A parameter must be valid and currently abnormal to sound an active event. Hardware faults remain visible diagnostics.
- Air-temperature detection preserves 18–26°C, critical 30°C, emergency 35°C, three distinct confirmations, recovery confirmations and hysteresis.
- Humidity uses 50–70%, pH 5.5–6.5, TDS 560–840 ppm, water level below 25%, and water temperature 18–22°C with the existing critical start at 23°C and recovery at 22°C. Non-air range events retain the existing valid-snapshot confirmation behavior. Repeated snapshots cannot reopen or recover a system incident.
- Warning: one 2.5-second tone per incident/severity. Critical: 2.7-second alternating tone with a ten-second repetition interval. Emergency: 2.7-second urgent tone with a five-second interval. These intervals are foreground-only.
- One serialized audio owner selects the highest severity, stops the previous output before replacement, suppresses duplicates, stops on acknowledgment/recovery/unavailability and checks freshness again before every repeat. Pausing stops local playback in both Dart and Kotlin; resuming rechecks current data.
- The native player requests transient audio focus, releases MediaPlayer and focus after completion/error/stop, and disposes on Activity pause/destruction. It does not modify volume, add a foreground service or introduce custom JNI.
- `lg_warning.wav`, `lg_critical.wav` and `lg_emergency.wav` are original mathematical tone synthesis, generated without third-party recordings or samples. The generator is retained in `tools/generate-alert-sounds.py`. Files are mono, 22,050 Hz, 16-bit PCM; measured durations are 2.5, 2.7 and 2.7 seconds. All three resources were verified inside the APK.

Notification channel migration:

| Purpose | Channel | Sound |
| --- | --- | --- |
| Warning | `lettuceguard_warning_alerts_v2` | `lg_warning` |
| Critical | `lettuceguard_critical_alerts_v2` | `lg_critical` |
| Emergency | `lettuceguard_emergency_alerts_v2` | `lg_emergency` |
| Foreground FCM display | `lettuceguard_foreground_alerts_v1` | Silent; no vibration |

Kotlin creates channels on Application startup, including a background process start. Flutter declares the matching channels and resources; the manifest default points to warning v2. Old channels are retained. Notification permissions and user channel settings remain under Android control. Foreground FCM displays remain silent while the local detector owns audio. Foreground audio itself does not depend on Firebase synchronization or the push permission.

The Worker checks assignment and registration before delivery, cancels pending messages for canonical events that are acknowledged, recovered or superseded, expires queued alerts after 30 seconds from their measurement, and sets a matching bounded Android FCM TTL. Migration-era pending records without an expiry are expired conservatively. This intentionally discards obsolete alarm messages after an outage while preserving event history and a delivery receipt. Existing bounded network work, ETags, durable delivery cursor, OAuth scopes and Free backend architecture remain in place.

## Actual verification results

| Check | Result |
| --- | --- |
| `flutter pub get` | **PASSED**; existing dependency constraints/lock retained |
| `flutter analyze --no-pub` | **PASSED**, no issues |
| `flutter test --no-pub` | **PASSED**, 89 tests; one emulator-only test skipped in this invocation and run separately |
| Combined JS detectors, Worker and protected-firmware regressions | **PASSED**, 33/33 |
| Auth/RTDB demo-project emulator | **PASSED**, 53 rule checks and one Flutter integration test |
| Wrangler `deploy --dry-run` | **PASSED**, local bundle; `MONITOR_ENABLED=false`; no upload |
| Miniflare/workerd runtime | **PASSED**, 1/1; actual local SQLite alarms and OAuth signing with intercepted Google/RTDB/FCM services |
| `flutter build apk --debug --no-pub` | **PASSED**, final artifact at `build/app/outputs/flutter-apk/app-debug.apk` |
| WAV duration and APK resource inspection | **PASSED**, all three tones packaged |
| Live read-only readiness | **BLOCKED**, stale telemetry, one sensor fault, no service-account credential in this process |
| Physical Android audible/vibration/FCM acceptance | **PENDING**; an authorized vivo 1906 was enumerated by ADB, but this task did not install the APK or establish physical audibility/delivery |

Final APK: **172,636,750 bytes**, SHA-256 **`989C040DF73C7E3550658680082DC5B565B509C1C6FD2A816C07149AE934D022`**. The final source build completed successfully in 32.4 seconds.

The final local checks have no unresolved **FAILED** result. Earlier runs exposed an outdated v1 channel assertion, old history/dashboard test labels and pagination expectations, an asynchronous fixture that tried to read live AI state, and a fixture return-type mistake; these were corrected and rerun. Production UI was preserved. The first APK build encountered Kotlin incremental-cache warnings and succeeded through the tool's fallback; the subsequent build succeeded. A final emulator rerun initially found a leftover Java listener because the runner cleaned port 9000 instead of its configured 9035. The listener was matched to this workspace by exact emulator command, port and creation time, stopped, and the runner corrected; the strengthened real-rules regression then passed and cleanup left 9035 free. These tool results do not prove a speaker produced sound or that a real FCM notification arrived.

Reviewable command logs are in ignored workspace `build/alert-analyze.log`, `alert-flutter-test.log`, `alert-backend-test.log`, `alert-rules-test.log`, `alert-worker-build.log`, `alert-worker-runtime.log`, `alert-readiness.json` and `alert-apk-build.log`. Emulator tests use a fixed loopback demo namespace; workerd outbound requests are intercepted. No fixture was written to production.

## Files changed by this repair

Application and native integration:

- `lib/services/alert_sound_service.dart` — centralized foreground audio arbitration.
- `lib/services/firebase_service.dart` — backend ownership, scoped requests, canonical-revision system acknowledgment and safe diagnostics.
- `lib/services/notification_service.dart` — channel migration, silent foreground notification policy and sanitized error logging.
- `lib/providers/sensor_provider.dart` — six-parameter lifecycle integration, sound updates, fresh/distinct sample gating, synchronization and acknowledgment.
- `lib/models/alert_model.dart` — preserve lifecycle metadata for all typed range alerts.
- `lib/main.dart` — forward application foreground/pause state to the audio owner.
- `lib/screens/alerts_screen.dart` — reuse the acknowledgment action for non-temperature range warnings.
- `lib/services/deepseek_ai_service.dart` — one analyzer-required null-aware map entry correction.
- `android/app/src/main/AndroidManifest.xml` — Application channel initializer and warning v2 default.
- `android/app/src/main/kotlin/com/example/lettuceguard/MainActivity.kt` — MethodChannel and native lifecycle guards.
- `android/app/src/main/kotlin/com/example/lettuceguard/AlertAudioPlayer.kt` — MediaPlayer/audio focus owner.
- `android/app/src/main/kotlin/com/example/lettuceguard/LettuceGuardApplication.kt` — audible background and silent foreground channels.
- `android/app/src/main/res/raw/lg_warning.wav`, `lg_critical.wav`, `lg_emergency.wav` — original tones.
- `tools/generate-alert-sounds.py` — reproducible synthesis source.

Backend and verification:

- `functions/src/system_alert_detector.js` — humidity/TDS lifecycle and invalid/missing-value recovery guards; corrected water warning escalation/acknowledgment reset.
- `functions/test/system_alert_detector.test.js` — configured ranges, recovery, duplicate, invalid-data and water-escalation regressions.
- `cloudflare/src/index.mjs` — matching channel/sound payloads, expiry/TTL and canonical cancellation.
- `cloudflare/test/worker.test.mjs` — notification resource/channel, TTL, acknowledgment, recovery and expiry assertions.
- `cloudflare/scripts/verify-alert-readiness.mjs` — read-only readiness checker; never writes, sends, starts alarms or deploys.
- `test/alert_sound_service_test.dart` — warning/critical/emergency, priority, duplicate, escalation, acknowledgment/recovery, freshness/invalid input, lifecycle, permissions, native transport and all-six offline-sync coverage.
- `test/temperature_persistence_test.dart`, `test/temperature_firebase_fixture.dart` — backend-owned persistence/request contract and pending confirmation regressions.
- `test/temperature_alert_widget_test.dart` — local warnings remain pending until backend confirmation.
- `test/secure_rtdb_migration_test.dart` — real authenticated request and acknowledgment PATCH through FirebaseService.
- `test/run_firebase_emulators.mjs` — correct Windows emulator cleanup to use the configured loopback port 9035; process matching remains constrained to the invocation's creation window and emulator command line.
- `test/dashboard_regression_test.dart`, `test/history_screen_test.dart`, `test/history_test_helpers.dart` — align test assertions/fixtures with existing production labels, history cap and asynchronous behavior.
- This report.

The workspace was dirty at task start. Pre-existing sensor-model, provider and test changes were preserved. Pre-existing platform plugin registrant changes, `test/run_secure_migration_tests.ps1` and `test/sensor_history_model_test.dart` are not claimed as implementation changes from this repair. No commits, rule deployment, record deletion, firmware flash, subscription/billing changes or Worker activation were performed.

## Remaining deployment and physical acceptance

1. Restore continuously fresh **real ESP32 telemetry** and investigate the reported sensor fault. Check the existing secure telemetry migration/runbook against actual deployed rules and device identity. Never seed artificial production readings to clear readiness.
2. With owner-controlled credentials supplied locally, run `node cloudflare/scripts/verify-alert-readiness.mjs`. Verify the actual device identity mapping, strict boolean human assignments and each intended user's Android FID/token registration. Credentials must not be pasted into chat or stored in the source tree. This process had no `GOOGLE_SERVICE_ACCOUNT_JSON`, Firebase ID token or Cloudflare API token; remote secret availability is unverified.
3. Verify actual Spark/Workers Free plans, permissions, enabled APIs and account usage using the existing deployment runbook. FCM permission validation and a real delivery test are still required. No Firebase Blaze/Cloud Functions deployment is part of this architecture.
4. Install the final APK on the intended phone with a data-preserving update, e.g. `adb -s f4319ad2 install -r build/app/outputs/flutter-apk/app-debug.apk`, then launch normally. Keep the existing app data. If signing does not match, resolve signing before proceeding; do not uninstall to bypass the mismatch.
5. Sign in with the assigned account. Allow Android notifications, and inspect the warning/critical/emergency v2 channels for sound and vibration. Use audible alarm/notification volumes and record DND, battery and OEM restrictions for the test. Verify FID registration under the correct existing user.
6. Use a safe real-sensor bench setup to cross the **unchanged** configured ranges for all six parameters. Air high/critical confirmation requires three distinct fresh samples; emergency starts immediately. Check a 2.5-second warning, distinct repeating critical and emergency bursts, one highest-severity output during simultaneous warnings, acknowledgment, confirmed recovery, severity escalation and a new incident after recovery. Do not alter calibration, GPIOs, pump rules or production sensor records to simulate these events.
7. During a real warning, interrupt only the phone's Firebase connectivity while retaining fresh real local ESP32 data. Confirm local audio and acknowledgment work while synchronization remains visibly pending. Then restore connectivity and verify the backend request/confirmation paths. Stop telemetry or introduce a genuine sensor disconnect; confirm stale/invalid data cannot start an alarm or falsely confirm recovery.
8. Only after telemetry, authorization, credentials and channel/registration readiness pass, review and perform the coordinated Worker rollout separately. This task leaves it disabled and undeployed. Test foreground FCM silence, minimized, screen-locked, and normally closed delivery using real events; acknowledge/recover before a queued send to test cancellation. Deny notification permission and verify the expected background suppression. Record actual phone observations and delivery receipts before declaring success.

Android controls background notification display, permissions, DND and power restrictions. Normal closure differs from force-stop; do not promise delivery after a force-stop. Native audio focus is restricted to the top app or an appropriate foreground service on recent Android targets; this implementation uses foreground playback plus OS-managed background FCM notifications. See [Firebase Android receiving behavior](https://firebase.google.com/docs/cloud-messaging/android/receive-messages), [FCM troubleshooting](https://firebase.google.com/docs/cloud-messaging/troubleshooting), and [Android audio focus](https://developer.android.com/media/optimize/audio-focus).
