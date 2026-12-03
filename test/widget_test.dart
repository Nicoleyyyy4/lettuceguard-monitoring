import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lettuceguard/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  testWidgets('LettuceGuard app smoke test', (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.fuchsia;
    // Build LettuceGuardApp and trigger a frame.
    await tester.pumpWidget(const LettuceGuardApp());
    debugDefaultTargetPlatformOverride = null;

    // Verify that LettuceGuard title or splash is displayed.
    expect(find.text('LettuceGuard'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });
}
