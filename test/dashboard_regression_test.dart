import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:lettuceguard/models/sensor_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lettuceguard/providers/sensor_provider.dart';
import 'package:lettuceguard/screens/dashboard_screen.dart';
import 'package:lettuceguard/screens/settings_screen.dart';
import 'package:lettuceguard/widgets/bottom_nav.dart';
import 'history_test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    // Auth creates event subscriptions when instantiated; these tests don't log in.
    for (final stream in ['auth-state', 'id-token']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannel('plugins.flutter.io/firebase_auth/$stream/[DEFAULT]'),
            (_) async => null,
          );
    }
  });

  testWidgets(
    'dashboard, alerts, history, and settings navigation remain usable',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final samples = StreamController<SensorData>.broadcast(sync: true);
      addTearDown(samples.close);
      final now = DateTime(2026, 11, 23, 8, 10);
      final provider = SensorProvider(
        initialEsp32Url: '',
        firebaseService: fixtureService(null),
        clock: () => now,
        sensorStreamOverride: samples.stream,
      );
      await tester.pumpWidget(historyHost(provider, const DashboardScreen()));
      samples.add(SensorData.fromJson(readingJson(time: now)));
      await tester.pump();
      expect(find.text('LettuceGuard'), findsOneWidget);
      expect(find.text('TDS (Nutrient)'), findsOneWidget);
      final nav = tester.widget<LettuceGuardBottomNav>(
        find.byType(LettuceGuardBottomNav),
      );
      nav.onTap(1);
      await tester.pump();
      expect(
        find.text('Historical Parameter Trends').hitTestable(),
        findsOneWidget,
      );
      nav.onTap(2);
      await tester.pump();
      expect(
        find.text('All Hardware Sensors Operational').hitTestable(),
        findsOneWidget,
      );
      nav.onTap(3);
      await tester.pump();
      expect(
        find
            .text(
              'Manage your account, appearance, and hydroponic target thresholds.',
            )
            .hitTestable(),
        findsOneWidget,
      );
      provider.toggleThemeMode();
      await tester.pump();
      expect(provider.isDarkMode, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings has no production simulation controls', (tester) async {
    final provider = SensorProvider(
      initialEsp32Url: '',
      firebaseService: fixtureService(null),
    );
    await tester.pumpWidget(historyHost(provider, const SettingsScreen()));
    expect(find.text('Hardware Simulation / Demo Mode'), findsNothing);
    expect(find.textContaining('Simulate '), findsNothing);
    expect(provider.history, isEmpty);
    expect(provider.currentData.hasValidTds, isFalse);
  });

  testWidgets(
    'production dashboard waits for device data without retaining mock values',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = SensorProvider(
        initialEsp32Url: '',
        firebaseService: fixtureService(null),
      );
      await tester.pumpWidget(historyHost(provider, const DashboardScreen()));
      await tester.pump();
      expect(
        find
            .text(
              'Sign in with an authorized account to stream live sensor readings from Firebase.',
            )
            .hitTestable(),
        findsOneWidget,
      );
      expect(find.text('NaN'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
