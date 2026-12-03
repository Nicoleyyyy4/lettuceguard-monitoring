import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lettuceguard/services/firebase_startup_service.dart';
import 'package:lettuceguard/firebase_options.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:lettuceguard/services/notification_service.dart';

FirebaseOptions options({
  String projectId = 'lettuceguard-bd1f4',
  String appId = '1:640283536207:android:d902735a2b84d56518333a',
  String apiKey = 'test-api-key',
  String databaseUrl = 'https://lettuceguard-bd1f4-default-rtdb.firebaseio.com',
  String storageBucket = 'lettuceguard-bd1f4.firebasestorage.app',
}) => FirebaseOptions(
  apiKey: apiKey,
  appId: appId,
  messagingSenderId: '640283536207',
  projectId: projectId,
  databaseURL: databaseUrl,
  storageBucket: storageBucket,
);

void main() {
  test('notification permission denial does not count as delivery enabled', () {
    expect(
      notificationPermissionAllowsDelivery(AuthorizationStatus.denied),
      isFalse,
    );
    expect(
      notificationPermissionAllowsDelivery(AuthorizationStatus.authorized),
      isTrue,
    );
    expect(
      notificationPermissionAllowsDelivery(AuthorizationStatus.provisional),
      isTrue,
    );
  });

  group('FirebaseInitializationCoordinator', () {
    test(
      'initializes once and reuses the resolved default app value',
      () async {
        var calls = 0;
        final coordinator = FirebaseInitializationCoordinator<String>(() async {
          calls++;
          return 'default-app';
        });

        expect(await coordinator.initialize(), 'default-app');
        expect(await coordinator.initialize(), 'default-app');
        expect(calls, 1);
      },
    );

    test('concurrent callers share one in-progress initialization', () async {
      final gate = Completer<String>();
      var calls = 0;
      final coordinator = FirebaseInitializationCoordinator<String>(() {
        calls++;
        return gate.future;
      });

      final first = coordinator.initialize();
      final second = coordinator.initialize();
      expect(identical(first, second), isTrue);
      expect(calls, 1);
      gate.complete('default-app');
      expect(await first, 'default-app');
      expect(await coordinator.initialize(), 'default-app');
      expect(calls, 1);
    });

    test('clears a failed attempt so startup can retry', () async {
      var calls = 0;
      final coordinator = FirebaseInitializationCoordinator<String>(() async {
        calls++;
        if (calls == 1) throw StateError('temporary initialization failure');
        return 'default-app';
      });

      await expectLater(coordinator.initialize(), throwsStateError);
      expect(await coordinator.initialize(), 'default-app');
      expect(calls, 2);
    });
  });

  group('Firebase options compatibility', () {
    test('Android Google Services config matches the Dart app options', () {
      final config =
          jsonDecode(
                File('android/app/google-services.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
      final project = config['project_info'] as Map<String, dynamic>;
      final client = (config['client'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .singleWhere(
            (item) =>
                (item['client_info']
                    as Map<
                      String,
                      dynamic
                    >)['android_client_info']['package_name'] ==
                'com.example.lettuceguard',
          );
      final nativeClientInfo = client['client_info'] as Map<String, dynamic>;
      final nativeAndroidInfo =
          nativeClientInfo['android_client_info'] as Map<String, dynamic>;
      final nativeApiKey =
          ((client['api_key'] as List<dynamic>).first
                  as Map<String, dynamic>)['current_key']
              as String;
      final nativeOptions = FirebaseOptions(
        apiKey: nativeApiKey,
        appId: nativeClientInfo['mobilesdk_app_id'] as String,
        messagingSenderId: project['project_number'] as String,
        projectId: project['project_id'] as String,
        databaseURL: project['firebase_url'] as String?,
        storageBucket: project['storage_bucket'] as String?,
      );

      expect(nativeAndroidInfo['package_name'], 'com.example.lettuceguard');
      expect(
        firebaseOptionsMismatches(
          nativeOptions,
          DefaultFirebaseOptions.android,
        ),
        isEmpty,
      );
    });

    test('accepts the matching existing Android default app configuration', () {
      expect(firebaseOptionsMismatches(options(), options()), isEmpty);
    });

    test(
      'identifies project, registration, API key and endpoint mismatches',
      () {
        expect(
          firebaseOptionsMismatches(
            options(
              projectId: 'other-project',
              appId: 'other-app',
              apiKey: 'other-key',
              databaseUrl: 'https://other-project-default-rtdb.firebaseio.com',
              storageBucket: 'other-project.firebasestorage.app',
            ),
            options(),
          ),
          containsAll([
            'projectId',
            'appId',
            'apiKey',
            'databaseURL',
            'storageBucket',
          ]),
        );
      },
    );
  });
}
