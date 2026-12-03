# Production demo-mode removal

The production provider now starts with an empty `SensorData.fromJson({})` snapshot and Firebase as its default source. It no longer imports or runs `MockSensorService`, generates mock history, exposes demo toggles, changes simulated temperatures, or injects mock hardware errors.

The Settings screen keeps the existing cloud configuration and optional local ESP32 diagnostic source, while removing the demo switch, demo scenarios, and diagnostic fault bench. Dashboard and Alerts no longer show demo badges or simulated activity. The `SensorData.mock()` constructor and `lib/services/mock_sensor_service.dart` were removed.

Missing or invalid readings are represented by non-finite model values, rendered as `N/A`, and never converted to a normal system status. Freshness is checked independently from successful Firebase polling; a cached or stale `current` value is labeled with its actual timestamp. Existing Firebase history records are read only and are not relabeled or deleted.

Automated alert-widget tests keep synthetic values inside injected test streams and an in-memory Firebase fixture. The provider's `enableClientAlertSimulationForTests` dependency-injection flag defaults to false and is not enabled by production startup. This keeps generated measurements out of production Firebase.

## Manual verification

1. Confirm Settings has no demo switch, temperature scenario buttons, or simulated sensor fault controls.
2. Disconnect the ESP32 and wait for current telemetry to become stale.
3. Confirm the dashboard shows unavailable/stale status, six valid cards show `N/A` where applicable, and no simulated pump status appears.
4. Reconnect the ESP32 and confirm actual values return.
5. Confirm history continues to show stored Firebase records without purging or reclassifying them.
