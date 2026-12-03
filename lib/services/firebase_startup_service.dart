import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../firebase_options.dart';

/// Coalesces concurrent Firebase startup calls and permits a retry after failure.
class FirebaseInitializationCoordinator<T> {
  FirebaseInitializationCoordinator(this._initialize);

  final Future<T> Function() _initialize;
  Future<T>? _inFlight;
  T? _value;
  bool _hasValue = false;

  Future<T> initialize() {
    if (_hasValue) return Future<T>.value(_value as T);
    final active = _inFlight;
    if (active != null) return active;

    final completer = Completer<T>();
    final attempt = completer.future;
    _inFlight = attempt;
    Future<T>.sync(_initialize).then(
      (value) {
        if (identical(_inFlight, attempt)) {
          _value = value;
          _hasValue = true;
          _inFlight = null;
        }
        completer.complete(value);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_inFlight, attempt)) _inFlight = null;
        completer.completeError(error, stackTrace);
      },
    );
    return attempt;
  }
}

class FirebaseStartupConfigurationException implements Exception {
  FirebaseStartupConfigurationException(this.mismatchedFields);

  final List<String> mismatchedFields;

  @override
  String toString() =>
      'Firebase configuration mismatch in: ${mismatchedFields.join(', ')}.';
}

/// Validates and initializes the one intended default Firebase app.
class FirebaseStartupService {
  FirebaseStartupService._();

  static final FirebaseInitializationCoordinator<FirebaseApp> _coordinator =
      FirebaseInitializationCoordinator<FirebaseApp>(_initializeDefaultApp);

  static Future<FirebaseApp> initialize() => _coordinator.initialize();

  static Future<FirebaseApp> _initializeDefaultApp() async {
    final expected = DefaultFirebaseOptions.currentPlatform;
    _log('Firebase startup: initialization started.');

    final existing = _findDefaultApp();
    if (existing != null) {
      _validateCompatible(existing.options, expected);
      _log('Firebase startup: compatible default app reused.');
      _log('Firebase startup: configuration consistency verified.');
      _log('Firebase startup: initialization completed.');
      return existing;
    }

    try {
      final app = await Firebase.initializeApp(options: expected);
      _validateCompatible(app.options, expected);
      _log('Firebase startup: configuration consistency verified.');
      _log('Firebase startup: initialization completed.');
      return app;
    } on FirebaseException catch (error, stackTrace) {
      if (error.code == 'duplicate-app') {
        // Firebase.initializeApp first synchronizes native apps into Firebase.apps.
        // A duplicate is reusable only after verifying its configuration.
        final nativeDefault = _findDefaultApp();
        if (nativeDefault != null) {
          try {
            _validateCompatible(nativeDefault.options, expected);
            _log(
              'Firebase startup: compatible native default app reused after duplicate-app response.',
            );
            _log('Firebase startup: configuration consistency verified.');
            _log('Firebase startup: initialization completed.');
            return nativeDefault;
          } on FirebaseStartupConfigurationException {
            rethrow;
          }
        }
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  static FirebaseApp? _findDefaultApp() {
    for (final app in Firebase.apps) {
      if (app.name == defaultFirebaseAppName) return app;
    }
    return null;
  }

  static void _validateCompatible(
    FirebaseOptions actual,
    FirebaseOptions expected,
  ) {
    final mismatches = firebaseOptionsMismatches(actual, expected);
    if (mismatches.isNotEmpty) {
      throw FirebaseStartupConfigurationException(mismatches);
    }
  }

  static void _log(String message) {
    if (kDebugMode) debugPrint(message);
  }
}

/// Compares Firebase identity and service endpoints without exposing secrets.
List<String> firebaseOptionsMismatches(
  FirebaseOptions actual,
  FirebaseOptions expected,
) {
  final mismatches = <String>[];
  if (actual.projectId != expected.projectId) mismatches.add('projectId');
  if (actual.appId != expected.appId) mismatches.add('appId');
  if (actual.messagingSenderId != expected.messagingSenderId) {
    mismatches.add('messagingSenderId');
  }
  if (actual.apiKey != expected.apiKey) mismatches.add('apiKey');
  if (actual.databaseURL != expected.databaseURL) mismatches.add('databaseURL');
  if (actual.storageBucket != expected.storageBucket) {
    mismatches.add('storageBucket');
  }
  return mismatches;
}
