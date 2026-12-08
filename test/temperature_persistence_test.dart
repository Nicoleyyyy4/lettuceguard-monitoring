import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:lettuceguard/models/sensor_model.dart';
import 'package:lettuceguard/providers/sensor_provider.dart';
import 'package:lettuceguard/services/temperature_alert_service.dart';
import 'temperature_firebase_fixture.dart';

void main() {
  final now = DateTime.utc(2026, 11, 23, 1);
  TemperatureOperation action() =>
      TemperatureOperation.action('acknowledge', 'air_temperature_123', 4, now);

  test(
    'client never writes backend-owned detector state or event records',
    () async {
      final fixture = TemperatureFirebaseFixture();
      final service = fixture.service();
      addTearDown(service.dispose);
      await expectLater(
        service.applyTemperatureOperation(
          TemperatureOperation.reading(
            SensorData.fromJson({
              'timestamp': now.millisecondsSinceEpoch,
              'airTemperature': 36,
            }),
            now,
          ),
        ),
        throwsStateError,
      );
      expect(fixture.requests, isEmpty);
    },
  );

  test(
    'assigned client submits an immutable request using authenticated REST',
    () async {
      final fixture = TemperatureFirebaseFixture();
      final service = fixture.service();
      addTearDown(service.dispose);
      await service.applyTemperatureOperation(action());
      final write = fixture.requests.singleWhere((r) => r.method == 'PUT');
      expect(
        write.url.path,
        contains('/ack_requests/air_temperature_123/fixture-user/'),
      );
      expect(write.url.queryParameters['auth'], 'test-token');
      expect(fixture.events, isEmpty);
      expect(fixture.nodes['${fixture.root}/state'], isNull);
    },
  );

  test(
    'offline retry of a committed immutable request is idempotent',
    () async {
      final fixture = TemperatureFirebaseFixture();
      final service = fixture.service();
      addTearDown(service.dispose);
      await service.applyTemperatureOperation(action());
      await service.applyTemperatureOperation(action());
      expect(
        fixture.nodes.keys.where((key) => key.contains('/ack_requests/')),
        hasLength(1),
      );
    },
  );

  test(
    'sign-out and denied permissions cannot create alert records or requests',
    () async {
      final fixture = TemperatureFirebaseFixture();
      final signedOut = fixture.service(token: null);
      addTearDown(signedOut.dispose);
      await expectLater(
        signedOut.applyTemperatureOperation(action()),
        throwsStateError,
      );
      expect(fixture.requests, isEmpty);
      fixture.denyWrites = true;
      final service = fixture.service();
      addTearDown(service.dispose);
      await expectLater(
        service.applyTemperatureOperation(action()),
        throwsA(anything),
      );
      expect(fixture.nodes, isEmpty);
    },
  );

  test('provider restores canonical history without writing it', () async {
    final fixture = TemperatureFirebaseFixture();
    final detector = TemperatureAlertService();
    detector.apply(
      TemperatureOperation.reading(
        SensorData.fromJson({
          'timestamp': now.millisecondsSinceEpoch,
          'airTemperature': 36,
        }),
        now,
      ),
    );
    final event = detector.latestEvent!;
    fixture.nodes['${fixture.root}/state'] = detector.toJson();
    fixture.nodes['${fixture.root}/events/${event.id}'] = event.toJson();
    final stream = StreamController<SensorData>();
    final provider = SensorProvider(
      firebaseService: fixture.service(),
      sensorStreamOverride: stream.stream,
      clock: () => now,
    );
    addTearDown(provider.dispose);
    addTearDown(stream.close);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await provider.syncTemperatureAlerts();
    expect(provider.activeTemperatureAlert!.id, event.id);
    expect(provider.temperatureSyncError, isNull);
    expect(fixture.requests.where((r) => r.method != 'GET'), isEmpty);
  });

  test(
    'submitted acknowledgment stays local and pending until backend confirms',
    () async {
      final fixture = TemperatureFirebaseFixture();
      final detector = TemperatureAlertService();
      final reading = SensorData.fromJson({
        'timestamp': now.millisecondsSinceEpoch,
        'airTemperature': 36,
      });
      detector.apply(TemperatureOperation.reading(reading, now));
      final event = detector.latestEvent!;
      fixture.nodes['${fixture.root}/state'] = detector.toJson();
      fixture.nodes['${fixture.root}/events/${event.id}'] = event.toJson();
      final stream = StreamController<SensorData>.broadcast(sync: true);
      final provider = SensorProvider(
        firebaseService: fixture.service(),
        sensorStreamOverride: stream.stream,
        clock: () => now,
      );
      addTearDown(provider.dispose);
      addTearDown(stream.close);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      stream.add(reading);
      provider.acknowledgeTemperatureAlert(event.id);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await provider.syncTemperatureAlerts();
      expect(provider.activeTemperatureAlert!.isAcknowledged, isTrue);
      expect(provider.hasPendingTemperatureSync, isTrue);
      detector.apply(
        TemperatureOperation.action('acknowledge', event.id, 4, now),
      );
      fixture.nodes['${fixture.root}/state'] = detector.toJson();
      await provider.syncTemperatureAlerts();
      expect(provider.hasPendingTemperatureSync, isFalse);
      expect(provider.temperatureSyncError, isNull);
    },
  );
}
