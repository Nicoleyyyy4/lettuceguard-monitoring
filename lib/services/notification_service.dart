import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'firebase_startup_service.dart';

const warningAlertsChannelId = 'lettuceguard_warning_alerts_v2';
const criticalAlertsChannelId = 'lettuceguard_critical_alerts_v2';
const emergencyAlertsChannelId = 'lettuceguard_emergency_alerts_v2';
const foregroundAlertsChannelId = 'lettuceguard_foreground_alerts_v1';

// Foreground sound belongs exclusively to confirmed local sensor events.
bool shouldPlayNotificationSound({
  required bool foreground,
  required bool permissionGranted,
}) => permissionGranted && !foreground;

bool notificationPermissionAllowsDelivery(AuthorizationStatus status) =>
    status == AuthorizationStatus.authorized ||
    status == AuthorizationStatus.provisional;

@pragma('vm:entry-point')
Future<void> lettuceGuardFirebaseBackgroundHandler(
  RemoteMessage message,
) async {
  // Background isolates have their own Dart-side app cache and startup future.
  await FirebaseStartupService.initialize();
}

/// Owns FCM permission, token association, foreground presentation and taps.
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  void Function(Map<String, dynamic> data)? _onAlertTap;
  String? _registeredUid;
  String? _fid;
  String? _pendingFid;
  String? _fidUid;
  String? _registeringUid;
  bool _initialized = false;
  bool _permissionGranted = false;
  Future<bool>? _initialization;
  String? _initializationFailure;
  Map<String, dynamic>? _pendingTap;

  bool get isInitialized => _initialized;
  bool get permissionGranted => _permissionGranted;
  String? get initializationFailure => _initializationFailure;

  Future<bool> initialize({
    required void Function(Map<String, dynamic> data) onAlertTap,
  }) {
    if (_initialized) return Future<bool>.value(_permissionGranted);
    final active = _initialization;
    if (active != null) return active;
    _onAlertTap = onAlertTap;
    if (kDebugMode) {
      debugPrint('LettuceGuard notifications: initialization started.');
    }
    final attempt = _initializeServices();
    _initialization = attempt;
    return attempt.whenComplete(() {
      if (identical(_initialization, attempt)) _initialization = null;
    });
  }

  Future<bool> _initializeServices() async {
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        const android = AndroidInitializationSettings('@mipmap/ic_launcher');
        await _local.initialize(
          settings: const InitializationSettings(android: android),
          onDidReceiveNotificationResponse: (response) {
            final payload = response.payload;
            if (payload == null || payload.isEmpty) return;
            try {
              _route(jsonDecode(payload) as Map<String, dynamic>);
            } catch (_) {
              // Ignore malformed or old notification payloads.
            }
          },
        );
        final androidPlugin = _local
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        await androidPlugin?.createNotificationChannel(
          const AndroidNotificationChannel(
            warningAlertsChannelId,
            'Hydroponics warnings',
            description: 'Confirmed LettuceGuard warning alerts',
            importance: Importance.high,
            playSound: true,
            sound: RawResourceAndroidNotificationSound('lg_warning'),
            enableVibration: true,
          ),
        );
        await androidPlugin?.createNotificationChannel(
          const AndroidNotificationChannel(
            criticalAlertsChannelId,
            'Critical hydroponics alerts',
            description: 'Confirmed critical LettuceGuard alerts',
            importance: Importance.max,
            playSound: true,
            sound: RawResourceAndroidNotificationSound('lg_critical'),
            enableVibration: true,
          ),
        );
        await androidPlugin?.createNotificationChannel(
          const AndroidNotificationChannel(
            emergencyAlertsChannelId,
            'Emergency hydroponics alerts',
            description: 'Confirmed urgent LettuceGuard alerts',
            importance: Importance.max,
            playSound: true,
            sound: RawResourceAndroidNotificationSound('lg_emergency'),
            enableVibration: true,
          ),
        );
        await androidPlugin?.createNotificationChannel(
          const AndroidNotificationChannel(
            foregroundAlertsChannelId,
            'Foreground alert updates',
            importance: Importance.low,
            playSound: false,
            enableVibration: false,
          ),
        );
        await androidPlugin?.requestNotificationsPermission();
      }

      final permission = await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (kDebugMode) {
        debugPrint(
          'LettuceGuard notifications: permission ${permission.authorizationStatus.name}.',
        );
      }
      _permissionGranted = notificationPermissionAllowsDelivery(
        permission.authorizationStatus,
      );
      await _messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: false,
      );
      FirebaseMessaging.onBackgroundMessage(
        lettuceGuardFirebaseBackgroundHandler,
      );
      _subscriptions.add(FirebaseMessaging.onMessage.listen(_showForeground));
      _subscriptions.add(
        _messaging.onRegistered.listen((fid) {
          final uid = _registeredUid;
          if (uid == null) {
            _pendingFid = fid;
          } else {
            unawaited(_saveFid(uid, fid));
          }
        }),
      );
      _subscriptions.add(
        FirebaseMessaging.onMessageOpenedApp.listen((message) {
          _route(message.data);
        }),
      );
      final initial = await _messaging.getInitialMessage();
      if (initial != null) _pendingTap = initial.data;
      _subscriptions.add(
        FirebaseAuth.instance.authStateChanges().listen((user) {
          if (user == null) {
            unawaited(_removeRegisteredFid());
          } else {
            unawaited(registerForUser(user.uid));
            final pending = _pendingTap;
            if (pending != null) {
              _pendingTap = null;
              _route(pending);
            }
          }
        }),
      );
      _initialized = true;
      _initializationFailure = null;
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) await registerForUser(user.uid);
      if (kDebugMode) {
        debugPrint('LettuceGuard notifications: initialization completed.');
      }
      return _permissionGranted;
    } catch (error, stackTrace) {
      for (final subscription in _subscriptions) {
        await subscription.cancel();
      }
      _subscriptions.clear();
      _initialized = false;
      _permissionGranted = false;
      _initializationFailure = 'initialization_failed';
      if (kDebugMode) {
        debugPrint(
          'LettuceGuard notifications unavailable: ${error.runtimeType}',
        );
        debugPrintStack(stackTrace: stackTrace);
      }
      return false;
    }
  }

  Future<void> registerForUser(String uid) async {
    if (!_initialized && _onAlertTap == null) return;
    if (_registeredUid != null && _registeredUid != uid) {
      await _removeRegisteredFid();
    }
    _registeredUid = uid;
    final pendingFid = _pendingFid;
    if (pendingFid != null) {
      _pendingFid = null;
      await _saveFid(uid, pendingFid);
    }
    if (_fidUid == uid && _fid != null) return;
    if (_registeringUid == uid) return;
    _registeringUid = uid;
    try {
      await _messaging.register();
      if (kDebugMode) {
        debugPrint(
          'LettuceGuard notifications: FCM installation registration requested.',
        );
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          'FCM installation registration failed: ${error.runtimeType}',
        );
      }
    } finally {
      _registeringUid = null;
    }
  }

  Future<void> _saveFid(String uid, String fid) async {
    try {
      if (_fidUid == uid && _fid != null && _fid != fid) {
        await _fidReference(uid, _fid!).remove();
      }
      _fid = fid;
      _fidUid = uid;
      _registeredUid = uid;
      await _fidReference(uid, fid).set({
        'fid': fid,
        'platform': defaultTargetPlatform.name,
        'updatedAt': ServerValue.timestamp,
      });
      if (kDebugMode) {
        debugPrint(
          'LettuceGuard notifications: FCM installation association saved.',
        );
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          'FCM installation registration save failed: ${error.runtimeType}',
        );
      }
    }
  }

  DatabaseReference _fidReference(String uid, String fid) {
    final key = base64Url.encode(utf8.encode(fid)).replaceAll('=', '');
    return FirebaseDatabase.instance.ref('users/$uid/fcmTokens/$key');
  }

  Future<void> prepareForSignOut() => _removeRegisteredFid();

  Future<void> _removeRegisteredFid() async {
    final uid = _registeredUid;
    final fid = _fid;
    if (uid == null) return;
    try {
      if (fid != null && _fidUid == uid) {
        await _fidReference(uid, fid).remove();
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint('FCM installation cleanup failed: ${error.runtimeType}');
      }
    } finally {
      if (_registeredUid == uid) _registeredUid = null;
      if (_fidUid == uid) {
        _fid = null;
        _fidUid = null;
      }
    }
  }

  Future<void> _showForeground(RemoteMessage message) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!_permissionGranted) return;
    final notification = message.notification;
    final title = notification?.title ?? message.data['title']?.toString();
    final body = notification?.body ?? message.data['body']?.toString();
    if (title == null || body == null) return;
    final critical =
        message.data['severity'] == 'critical' ||
        message.data['severity'] == 'emergency';
    await _local.show(
      id: message.hashCode,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          foregroundAlertsChannelId,
          'Foreground alert updates',
          channelDescription: 'LettuceGuard sensor alerts',
          importance: critical ? Importance.max : Importance.high,
          priority: critical ? Priority.max : Priority.high,
          playSound: shouldPlayNotificationSound(
            foreground: true,
            permissionGranted: _permissionGranted,
          ),
          enableVibration: false,
          icon: '@mipmap/ic_launcher',
        ),
      ),
      payload: jsonEncode(message.data),
    );
  }

  void _route(Map<String, dynamic> data) {
    if (FirebaseAuth.instance.currentUser == null) {
      _pendingTap = data;
      return;
    }
    _onAlertTap?.call(data);
  }

  Future<bool?> areNotificationsEnabled() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    return _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.areNotificationsEnabled();
  }

  Future<bool> refreshAvailability() async {
    if (!_initialized) return false;
    try {
      final settings = await _messaging.getNotificationSettings();
      var allowed = notificationPermissionAllowsDelivery(
        settings.authorizationStatus,
      );
      if (await areNotificationsEnabled() == false) allowed = false;
      _permissionGranted = allowed;
      return allowed;
    } catch (_) {
      return false;
    }
  }

  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    _initialized = false;
    _permissionGranted = false;
    _initializationFailure = null;
    _onAlertTap = null;
  }
}
