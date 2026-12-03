import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lettuceguard/main.dart';

void main() {
  testWidgets(
    'main app waits for Firebase and rapid Retry taps share one attempt',
    (tester) async {
      var calls = 0;
      final retry = Completer<void>();
      Future<void> initializeFirebase() {
        calls++;
        if (calls == 1) {
          return Future<void>.error(StateError('partial startup failure'));
        }
        return retry.future;
      }

      await tester.pumpWidget(
        FirebaseStartupGate(
          initializeFirebase: initializeFirebase,
          appBuilder: (_) => const MaterialApp(home: Text('Main app ready')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Connection Issue'), findsOneWidget);
      expect(find.text('Main app ready'), findsNothing);
      expect(calls, 1);

      final retryButton = find.text('Retry');
      await tester.tap(retryButton);
      await tester.tap(retryButton);
      expect(calls, 2);
      await tester.pump();
      expect(find.text('Main app ready'), findsNothing);

      retry.complete();
      await tester.pumpAndSettle();
      expect(find.text('Main app ready'), findsOneWidget);
      expect(calls, 2);
    },
  );
}
