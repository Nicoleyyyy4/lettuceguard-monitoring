# LettuceGuard remote monitoring setup

> Current missing-device-path repair: use [the secure ESP32 migration](SECURE_ESP32_TELEMETRY_MIGRATION.md) and [task results](SECURE_TELEMETRY_REPAIR_REPORT.md). The owner confirmed production rules only support users/legacy sensors. A corrected proposal and authenticated firmware are now prepared but not deployed/flashed; earlier proposal/firmware limitations below are historical.

> Free-backend continuation (2026-11-30): [verification](FINAL_FREE_BACKEND_VERIFICATION.md), [Cloudflare setup](CLOUDFLARE_FREE_BACKEND.md), and [resource review](FREE_BACKEND_RESOURCE_REVIEW.md) supersede earlier paid Functions guidance. Keep Spark/Workers Free and proposed rules undeployed; physical/mobile-data checks remain pending.

## TASK

Document the existing Firebase remote monitoring path, freshness and unavailable behavior, owner-preparation steps, security migration, and on-device acceptance procedure.

## ROOT CAUSE

The production provider was previously able to start in demo mode and present generated values. The ESP32 already publishes live Firebase snapshots, but its firmware has no configured Firebase write credential. The demo path has been removed from production; production rules therefore cannot safely be tightened until device authentication is migrated.

## IMPLEMENTED

Firebase Realtime Database remains the default production source. The app uses the existing nodes:

- `/devices/lettuceguard_node_01/current`
- `/devices/lettuceguard_node_01/history`

The current snapshot contains six measurements: air temperature, water temperature, air humidity, pH, TDS and water level (percentage). The Flutter app polls current telemetry every three seconds and reloads historical records every 30 seconds. Phone and ESP32 need internet access, but do not need to share a Wi-Fi network. Local ESP32 HTTP remains an optional diagnostic source.

The client treats a sample as stale after 30 seconds. Missing/invalid measurements are shown as unavailable (`N/A`); no zero or synthetic value is substituted. The overall reading state is unavailable/error if required measurements are missing or invalid. A future timestamp more than five seconds ahead is not accepted for server alert evaluation. Polling retries after transport errors; status distinguishes permission, empty-node, transport and stale-sample cases where observable. History remains available separately from current freshness.

### Firebase startup

Android `google-services.json` now includes the existing RTDB URL so its native default app matches `DefaultFirebaseOptions.android`. A centralized startup service validates/reuses the compatible default app and coalesces concurrent/retried initialization. Core startup completes before auth and Firebase-backed monitoring are constructed. See `docs/FIREBASE_STARTUP_FIX.md` for the config comparison and device procedure. Automated checks pass; cold-launch verification on the reported phone is pending because no Android device was attached.

Firmware uploads every three seconds and writes Firebase server timestamps (`{ ".sv": "timestamp" }`) for current and history values. Preserve this behavior in any future authorized firmware work. Firebase reads succeeding does not prove the ESP32 is online; the sample timestamp is the freshness signal.

## FILES MODIFIED

Monitoring source changes are listed in `docs/FINAL_IMPLEMENTATION_REPORT.md`. Security/emulator preparation is in `database.rules.proposed.json`, `firebase.emulator.json` and `test/rtdb_rules_emulator.ps1`.

## PROTECTED FEATURES

The Firebase project and current/history paths, authentication, six dashboard cards, charts, history activity, polling interval and telemetry semantics are preserved. This task made no firmware edits, though the shared working tree has an ESP32 Wi-Fi configuration diff that was left untouched. No production telemetry was created or changed.

## PASSED

- Source review confirms Firebase is the default provider and the existing current/history paths remain in use.
- `flutter analyze`: no issues found; after the startup repair, `flutter test`: 76 passed, including Android/Dart Firebase configuration, concurrency and Retry checks.
- Local RTDB emulator rule checks: 7/7 passed. These test authorization rules only, not remote internet access from a physical phone.
- Latest debug APK built and metadata checked: 171,336,662 bytes, SHA-256 `12B3E2C1FD6D25B7149762CD91EE21BEDF853E3770A9C81D5366FA9E84EB37CC`. Install instructions are below.

## FAILED

No local remote-monitoring implementation check remains failed.

## PENDING

- Physical mobile-data access, actual sensor comparison, history, stale/reconnect states and pump behavior have not been tested on a phone and device.
- Reconnection and internet switching are covered by app logic/source and automated tests where applicable, but not by a live network acceptance run.

## BLOCKERS

The proposed rules in `database.rules.proposed.json` deny client writes to telemetry, allow assigned-user reads and scoped user alert actions, and validate FID/legacy token records. They are not deployed or wired into the production Firebase configuration. Current firmware has an empty `FIREBASE_AUTH` value and writes without a device credential. Deploying the proposed rules before migrating the ESP32 writer would stop current/history uploads.

Before rules deployment, review the actual production rules, design an authorized per-device write identity, test it against an isolated staging/emulator setup, and plan a supervised firmware migration with rollback. Keep sensor pins, calibration, pump behavior, relay polarity and local offline operation unchanged. Add each user's Admin-managed assignment at `/deviceUsers/{deviceId}/{uid} = true`; revoke assignments when access ends. Do not place reusable service credentials in firmware.

## NEXT ACTION

### Preparation only

Install Firebase CLI and authenticate/select the existing project only when the owner is ready to inspect it:

```powershell
npm.cmd install --global firebase-tools
firebase login
firebase projects:list
firebase use lettuceguard-bd1f4
firebase database:instances:list --project lettuceguard-bd1f4
```

Confirm the database instance, production rules and project billing state in Firebase Console. The configured database URL is `https://lettuceguard-bd1f4-default-rtdb.firebaseio.com`; Firebase's documented `*.firebaseio.com` URL form is associated with `us-central1`, which is the Functions region in this implementation. Confirm the actual instance/region in Console before deployment. [Firebase Realtime Database locations](https://firebase.google.com/docs/database/locations)

The local test setup uses project `demo-lettuceguard-regression`, Auth emulator port 9099 and RTDB emulator port 9000. It does not target the production project. Run the rules script only against these emulators:

```powershell
firebase emulators:start --config firebase.emulator.json --project demo-lettuceguard-regression --only auth,database
# In a second PowerShell window, from the repository root:
powershell -NoProfile -ExecutionPolicy Bypass -File test/rtdb_rules_emulator.ps1
```

### Physical remote-monitoring checklist

1. Connect the ESP32 to an internet-connected school/home Wi-Fi network.
2. Install the debug APK on an Android phone using the approved APK transfer method or `adb install -r .\build\app\outputs\flutter-apk\app-debug.apk`.
3. Disable phone Wi-Fi and enable mobile data.
4. Sign in with an authorized Firebase account.
5. Confirm the app shows the six actual hardware readings and their recent sample time.
6. Compare each displayed value with its sensor/device output; record the timestamp and test conditions.
7. Open history and confirm actual recent records load.
8. Confirm there are no demo mode controls.
9. Stop ESP32 uploads safely and wait more than 30 seconds; confirm a stale state appears without fabricated readings.
10. Restore uploads and confirm fresh values return without restarting the app.
11. Disable/re-enable phone internet and confirm the UI recovers when Firebase becomes reachable.
12. Confirm authentication and authorized-device access still work; test denial only in emulator/staging.
13. Confirm pump behavior locally with internet unavailable, using the existing hardware-safe procedure.

No physical monitoring or startup acceptance step above is marked passed in this report. No fabricated telemetry was sent to production.
