import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lettuceguard/models/alert_model.dart';
import 'package:lettuceguard/providers/sensor_provider.dart';
import 'package:lettuceguard/services/firebase_service.dart';

void main() {
  test(
    'actual FirebaseService PATCH operations pass proposed emulator rules',
    () async {
      // Fixed demo namespace/loopback endpoints; never read production config.
      const base = 'http://127.0.0.1:9000';
      const namespace = 'demo-lettuceguard-regression-default-rtdb';
      const device = 'lettuceguard_node_01';
      final client = http.Client();
      addTearDown(client.close);
      final email =
          'flutter-${DateTime.now().microsecondsSinceEpoch}@example.test';
      final authResponse = await client.post(
        Uri.parse(
          'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake-api-key',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'email': email,
          'password': 'local-emulator-only-12345',
          'returnSecureToken': true,
        }),
      );
      expect(authResponse.statusCode, 200);
      final user = jsonDecode(authResponse.body) as Map<String, dynamic>;
      final token = user['idToken'] as String;
      final uid = user['localId'] as String;
      final database = '$base/?ns=$namespace';
      final now = DateTime.now();
      final event = AlertModel(
        id: 'flutter-patch-event',
        deviceId: device,
        alertKey: 'water_temperature',
        alertType: 'water_temperature',
        title: 'Emulator fixture only',
        message: 'Not production telemetry',
        sensorSource: 'DS18B20',
        severity: AlertSeverity.critical,
        timestamp: now,
        revision: 1,
        peakPriority: 3,
      );
      final seeded = await client.patch(
        Uri.parse('$base/.json?ns=$namespace'),
        headers: {
          'Authorization': 'Bearer owner',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'deviceUsers/$device/$uid': true,
          'devices/$device/alerts/events/${event.id}': event.toJson(),
          'devices/$device/alerts/system_state/active/water_temperature': event
              .toJson(),
        }),
      );
      expect(seeded.statusCode, 200);
      final service = FirebaseService(
        firebaseDbUrl: database,
        tokenProvider: () async => token,
      );
      final provider = SensorProvider(
        initialFirebaseUrl: database,
        firebaseService: service,
      );
      addTearDown(provider.dispose);
      await provider.refreshServerAlerts();
      Future<void> waitForRevision(int revision) async {
        for (var attempt = 0; attempt < 100; attempt++) {
          final response = await client.get(
            Uri.parse(
              '$base/devices/$device/alerts/events/${event.id}.json?ns=$namespace&auth=$token',
            ),
          );
          if ((jsonDecode(response.body) as Map)['revision'] == revision) {
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        fail('Provider action did not persist expected event revision');
      }

      provider.markTemperaturePopupPresented(event.id, 3);
      await waitForRevision(2);
      provider.acknowledgeTemperatureAlert(event.id);
      await waitForRevision(3);
      final result = await client.get(
        Uri.parse(
          '$base/devices/$device/alerts/events/${event.id}.json?ns=$namespace&auth=$token',
        ),
      );
      expect(result.statusCode, 200);
      final updated = jsonDecode(result.body) as Map<String, dynamic>;
      expect(updated['revision'], 3);
      expect(updated['presentedPriority'], 3);
      expect(updated['isAcknowledged'], true);
      expect(updated['isResolved'], false);
      final activeResponse = await client.get(
        Uri.parse(
          '$base/devices/$device/alerts/system_state/active/water_temperature.json?ns=$namespace&auth=$token',
        ),
      );
      expect(activeResponse.statusCode, 200);
      expect((jsonDecode(activeResponse.body) as Map)['revision'], 3);
      // A malicious extension of the actual PATCH cannot alter authoritative data.
      final forbidden = await client.patch(
        Uri.parse(
          '$base/devices/$device/alerts.json?ns=$namespace&auth=$token',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'events/${event.id}/severity': 'info',
          'notificationReceipts/forged/status': 'sent',
        }),
      );
      expect(forbidden.statusCode, anyOf(401, 403));
    },
    skip: Platform.environment['LG_RUN_EMULATOR_TESTS'] != 'true',
  );
}
