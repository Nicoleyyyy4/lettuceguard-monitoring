import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:lettuceguard/models/alert_model.dart';
import 'package:lettuceguard/models/sensor_model.dart';
import 'package:lettuceguard/providers/sensor_provider.dart';
import 'package:lettuceguard/services/alert_sound_service.dart';
import 'package:lettuceguard/services/notification_service.dart';
import 'temperature_firebase_fixture.dart';

class RecordingAudio implements AlertAudioOutput {
  final plays = <AlertSeverity>[];
  int stops = 0;
  @override
  Future<void> play(AlertSeverity severity) async {
    plays.add(severity);
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final start = DateTime.utc(2026, 12, 7);
  SensorData sample(DateTime at, [Map<String, dynamic> extra = const {}]) =>
      SensorData.fromJson({
        'timestamp': at.millisecondsSinceEpoch,
        'airTemperature': 36,
        'airHumidity': 60,
        'waterTemperature': 20,
        'ph': 6,
        'tds': 700,
        'waterLevel': {'percentage': 80, 'distanceCm': 6},
        ...extra,
      });
  AlertModel event(
    String id,
    AlertSeverity severity, {
    String type = 'air_temperature',
    bool acknowledged = false,
    bool resolved = false,
  }) => AlertModel(
    id: id,
    title: 'confirmed',
    message: 'test',
    sensorSource: 'test',
    severity: severity,
    timestamp: start,
    alertType: type,
    isAcknowledged: acknowledged,
    isResolved: resolved,
  );

  testWidgets(
    'warning plays once, critical repeats and emergency preempts without overlap',
    (tester) async {
      var now = start;
      final output = RecordingAudio();
      final service = AlertSoundService(output: output, clock: () => now);
      addTearDown(service.dispose);
      void update(List<AlertModel> events) => service.update(
        events: events,
        reading: sample(now),
        isReal: true,
        connected: true,
      );
      update([event('one', AlertSeverity.warning)]);
      await tester.pump();
      update([event('one', AlertSeverity.warning)]);
      await tester.pump();
      expect(output.plays, [AlertSeverity.warning]);
      update([event('one', AlertSeverity.critical)]);
      await tester.pump();
      expect(output.plays.last, AlertSeverity.critical);
      now = now.add(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 10));
      expect(
        output.plays.where((s) => s == AlertSeverity.critical),
        hasLength(2),
      );
      update([
        event('one', AlertSeverity.critical),
        event('two', AlertSeverity.emergency),
      ]);
      await tester.pump();
      expect(output.plays.last, AlertSeverity.emergency);
      expect(output.stops, greaterThanOrEqualTo(3));
      service.dispose();
    },
  );

  testWidgets(
    'acknowledgment and confirmed recovery stop the applicable alarm',
    (tester) async {
      final output = RecordingAudio();
      final service = AlertSoundService(output: output, clock: () => start);
      addTearDown(service.dispose);
      void update(List<AlertModel> events) => service.update(
        events: events,
        reading: sample(start),
        isReal: true,
        connected: true,
      );
      update([
        event('critical', AlertSeverity.critical),
        event('warning', AlertSeverity.warning),
      ]);
      await tester.pump();
      expect(output.plays, [AlertSeverity.critical]);
      update([
        event('critical', AlertSeverity.critical, acknowledged: true),
        event('warning', AlertSeverity.warning),
      ]);
      await tester.pump();
      expect(output.plays, [AlertSeverity.critical, AlertSeverity.warning]);
      final stops = output.stops;
      update([event('warning', AlertSeverity.warning, resolved: true)]);
      await tester.pump();
      expect(output.stops, stops + 1);
      service.dispose();
    },
  );

  testWidgets(
    'background stops local audio; resume requires fresh data; demo never sounds',
    (tester) async {
      var now = start;
      final output = RecordingAudio();
      final service = AlertSoundService(output: output, clock: () => now);
      addTearDown(service.dispose);
      service.update(
        events: [event('one', AlertSeverity.critical)],
        reading: sample(start),
        isReal: true,
        connected: true,
      );
      await tester.pump();
      service.setForeground(false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(output.plays, hasLength(1));
      now = start.add(const Duration(seconds: 40));
      service.setForeground(true);
      await tester.pump();
      expect(output.plays, hasLength(1));
      service.update(
        events: [event('one', AlertSeverity.critical)],
        reading: sample(now),
        isReal: false,
        connected: true,
      );
      await tester.pump();
      expect(output.plays, hasLength(1));
      service.update(
        events: [event('one', AlertSeverity.critical)],
        reading: sample(now),
        isReal: true,
        connected: true,
      );
      await tester.pump();
      expect(output.plays, hasLength(2));
      service.dispose();
    },
  );

  testWidgets(
    'invalid, stale, history-derived, disconnected and future samples stay silent',
    (tester) async {
      final output = RecordingAudio();
      final service = AlertSoundService(output: output, clock: () => start);
      addTearDown(service.dispose);
      for (final data in [
        sample(start, {'airTemperature': null}),
        sample(start, {'airTemperature': 90}),
        sample(start, {
          'sensorErrors': {'dht22Error': true},
        }),
        sample(start.subtract(const Duration(seconds: 31))),
        sample(start.add(const Duration(seconds: 6))),
        sample(start, {'airTemperature': 24}),
        SensorData.fromJson({'airTemperature': 36}, historyKeyTime: start),
      ]) {
        service.update(
          events: [event('one', AlertSeverity.emergency)],
          reading: data,
          isReal: true,
          connected: true,
        );
        await tester.pump();
      }
      service.update(
        events: [event('one', AlertSeverity.emergency)],
        reading: sample(start),
        isReal: true,
        connected: false,
      );
      await tester.pump();
      expect(output.plays, isEmpty);
    },
  );

  testWidgets(
    'all six real sensor warnings sound despite Firebase synchronization failure',
    (tester) async {
      for (final testCase in [
        ('air_temperature', {'airTemperature': 28}),
        ('air_humidity', {'airHumidity': 40}),
        ('water_temperature', {'waterTemperature': 24}),
        ('ph_range', {'ph': 5}),
        ('tds_range', {'tds': 900}),
        (
          'water_level',
          {
            'waterLevel': {'percentage': 10, 'distanceCm': 27},
          },
        ),
      ]) {
        var now = start;
        final stream = StreamController<SensorData>.broadcast(sync: true);
        final output = RecordingAudio();
        final sound = AlertSoundService(output: output, clock: () => now);
        final fixture = TemperatureFirebaseFixture()..offline = true;
        final provider = SensorProvider(
          firebaseService: fixture.service(),
          sensorStreamOverride: stream.stream,
          clock: () => now,
          alertSoundService: sound,
        );
        for (var i = 0; i < 3; i++) {
          now = now.add(const Duration(seconds: 3));
          stream.add(sample(now, {'airTemperature': 24, ...testCase.$2}));
          await tester.pump();
        }
        expect(provider.temperatureSyncError, isNotNull);
        expect(
          provider.alerts.any(
            (a) => a.alertType == testCase.$1 && !a.isResolved,
          ),
          isTrue,
        );
        expect(output.plays, [
          testCase.$1 == 'water_temperature'
              ? AlertSeverity.critical
              : AlertSeverity.warning,
        ], reason: testCase.$1);
        final id = provider.alerts
            .firstWhere((a) => a.alertType == testCase.$1 && !a.isResolved)
            .id;
        provider.acknowledgeTemperatureAlert(id);
        await tester.pump();
        final count = output.plays.length;
        await tester.pump(const Duration(seconds: 12));
        expect(
          output.plays,
          hasLength(count),
          reason: 'acknowledged ${testCase.$1}',
        );
        provider.dispose();
        await stream.close();
        await tester.pump();
      }
    },
  );

  testWidgets('Android transport uses the native method channel', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      AndroidAlertAudioOutput.channel,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        AndroidAlertAudioOutput.channel,
        null,
      ),
    );
    final audio = AndroidAlertAudioOutput();
    await audio.play(AlertSeverity.critical);
    await audio.stop();
    expect(calls.map((c) => c.method), ['play', 'stop']);
    expect(calls.first.arguments, {'severity': 'critical'});
  });

  test(
    'notification permissions and foreground sound ownership are explicit',
    () {
      for (final status in AuthorizationStatus.values) {
        final allowed = notificationPermissionAllowsDelivery(status);
        expect(
          allowed,
          status == AuthorizationStatus.authorized ||
              status == AuthorizationStatus.provisional,
        );
        expect(
          shouldPlayNotificationSound(
            foreground: true,
            permissionGranted: allowed,
          ),
          isFalse,
        );
        expect(
          shouldPlayNotificationSound(
            foreground: false,
            permissionGranted: allowed,
          ),
          allowed,
        );
      }
    },
  );
}
