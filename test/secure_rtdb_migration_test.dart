import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lettuceguard/models/alert_model.dart';
import 'package:lettuceguard/services/firebase_service.dart';
import 'package:lettuceguard/services/temperature_alert_service.dart';

void main() {
  test(
    'assigned users can submit alert requests but cannot modify alert records',
    () async {
      const base = 'http://127.0.0.1:9035';
      const authBase = 'http://127.0.0.1:9099';
      const namespace = 'demo-lettuceguard-regression-default-rtdb';
      const device = 'lettuceguard_node_01';
      const eventId = 'flutter-alert-request';
      final client = http.Client();
      addTearDown(client.close);

      final authResponse = await client.post(
        Uri.parse(
          '$authBase/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake-api-key',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'email':
              'flutter-${DateTime.now().microsecondsSinceEpoch}@example.test',
          'password': 'local-emulator-only-12345',
          'returnSecureToken': true,
        }),
      );
      expect(authResponse.statusCode, 200);
      final user = jsonDecode(authResponse.body) as Map<String, dynamic>;
      final token = user['idToken'] as String;
      final uid = user['localId'] as String;

      Uri databaseUri(String path, {String? auth}) => Uri.parse(
        '$base/$path.json',
      ).replace(queryParameters: {'ns': namespace, 'auth': ?auth});
      final event = {
        'id': eventId,
        'alertKey': 'water_temperature',
        'alertType': 'water_temperature',
        'isResolved': false,
        'isAcknowledged': false,
        'revision': 1,
        'peakPriority': 3,
        'presentedPriority': 0,
        'severity': 'critical',
      };
      final seeded = await client.put(
        databaseUri(''),
        headers: {
          'Authorization': 'Bearer owner',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'deviceUsers': {
            device: {uid: true},
          },
          'devices': {
            device: {
              'alerts': {
                'events': {eventId: event},
                'system_state': {
                  'active': {'water_temperature': event},
                },
              },
            },
          },
        }),
      );
      expect(seeded.statusCode, 200);

      final requestPath =
          'devices/$device/alerts/air_temperature/ack_requests/$eventId/$uid/request';
      final request = await client.put(
        databaseUri(requestPath, auth: token),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'at': DateTime.now().millisecondsSinceEpoch,
          'priority': 3,
        }),
      );
      expect(request.statusCode, 200);

      final service = FirebaseService(
        firebaseDbUrl: '$base?ns=$namespace',
        deviceId: device,
        tokenProvider: () async => token,
        uidProvider: () => uid,
      );
      addTearDown(service.dispose);
      await service.applyTemperatureOperation(
        TemperatureOperation.action('presented', eventId, 3, DateTime.now()),
      );
      final submitted = await client.get(
        databaseUri(
          'devices/$device/alerts/air_temperature/presentation_requests/$eventId/$uid',
          auth: token,
        ),
      );
      expect(submitted.statusCode, 200);
      expect(jsonDecode(submitted.body), isNotEmpty);
      // Local popup presentation must not make the server revision jump.
      await service.acknowledgeSystemAlert(
        AlertModel.fromJson(event, eventId).copyWith(revision: 9),
      );
      final acknowledged = await client.get(
        databaseUri('devices/$device/alerts/events/$eventId', auth: token),
      );
      expect((jsonDecode(acknowledged.body) as Map)['isAcknowledged'], isTrue);
      expect((jsonDecode(acknowledged.body) as Map)['revision'], 2);

      final forbidden = await client.patch(
        databaseUri('devices/$device/alerts', auth: token),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'events/$eventId/severity': 'info'}),
      );
      expect(forbidden.statusCode, anyOf(401, 403));
    },
    skip: Platform.environment['LG_RUN_EMULATOR_TESTS'] != 'true',
  );
}
