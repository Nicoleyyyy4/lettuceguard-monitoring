import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'dart:async';
import 'providers/sensor_provider.dart';
import 'services/notification_service.dart';
import 'services/firebase_startup_service.dart';
import 'screens/splash_screen.dart';
import 'screens/login_screen.dart';
import 'screens/register_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/history_screen.dart';
import 'screens/alerts_screen.dart';
import 'screens/settings_screen.dart';
import 'utils/app_theme.dart';
import 'utils/colors.dart';
import 'utils/routes.dart';
import 'widgets/temperature_alert_host.dart';

Future<void> _initializeFirebaseCore() async {
  await FirebaseStartupService.initialize();
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FirebaseStartupGate());
}

class FirebaseStartupGate extends StatefulWidget {
  const FirebaseStartupGate({
    super.key,
    this.initializeFirebase,
    this.appBuilder,
  });

  final Future<void> Function()? initializeFirebase;
  final WidgetBuilder? appBuilder;

  @override
  State<FirebaseStartupGate> createState() => _FirebaseStartupGateState();
}

class _FirebaseStartupGateState extends State<FirebaseStartupGate> {
  bool _isInitializing = true;
  bool _isReady = false;
  Object? _initializationError;
  String _initializationMessage =
      'LettuceGuard could not start Firebase. Check the app configuration and try again.';
  Future<void>? _startupAttempt;

  @override
  void initState() {
    super.initState();
    _initializeFirebase();
  }

  Future<void> _initializeFirebase() {
    final active = _startupAttempt;
    if (active != null) return active;

    late final Future<void> attempt;
    attempt = _runFirebaseInitialization();
    _startupAttempt = attempt;
    return attempt.whenComplete(() {
      if (identical(_startupAttempt, attempt) && !_isReady) {
        _startupAttempt = null;
      }
    });
  }

  Future<void> _runFirebaseInitialization() async {
    try {
      final initialize = widget.initializeFirebase ?? _initializeFirebaseCore;
      await initialize();
      if (!mounted) return;
      setState(() {
        _isReady = true;
        _isInitializing = false;
      });
    } catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('Firebase startup failed: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
      if (!mounted) return;
      setState(() {
        _initializationError = error;
        _initializationMessage = error is FirebaseStartupConfigurationException
            ? 'Firebase app configuration does not match the installed Android app. Review the Firebase project and platform configuration.'
            : 'LettuceGuard could not initialize Firebase Core. Check the app configuration and try again.';
        _isInitializing = false;
      });
    }
  }

  void _retryFirebaseInitialization() {
    if (_isInitializing || _startupAttempt != null) return;
    setState(() {
      _initializationError = null;
      _isInitializing = true;
    });
    _initializeFirebase();
  }

  @override
  Widget build(BuildContext context) {
    if (_isReady) {
      return widget.appBuilder?.call(context) ?? const LettuceGuardApp();
    }

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'LettuceGuard',
      theme: LettuceGuardTheme.light,
      home: Scaffold(
        backgroundColor: LettuceGuardColors.background,
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: _isInitializing
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [
                                LettuceGuardColors.primaryGreenDark,
                                LettuceGuardColors.primaryGreen,
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: LettuceGuardColors.primaryGreen
                                    .withValues(alpha: 0.24),
                                blurRadius: 24,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.eco_rounded,
                            size: 40,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 20),
                        const SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: LettuceGuardColors.primaryGreen,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Starting LettuceGuard…',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: LettuceGuardColors.textDark,
                          ),
                        ),
                      ],
                    )
                  : Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: LettuceGuardColors.borderLight,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: LettuceGuardColors.statusError.withValues(
                                alpha: 0.1,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.cloud_off_rounded,
                              size: 36,
                              color: LettuceGuardColors.statusError,
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Connection Issue',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: LettuceGuardColors.textDark,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _initializationMessage,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: LettuceGuardColors.textMuted,
                            ),
                          ),
                          const SizedBox(height: 12),
                          SelectableText(
                            _initializationError
                                    is FirebaseStartupConfigurationException
                                ? _initializationError.toString()
                                : 'Firebase Core initialization failed. See development logs for diagnostic details.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 11,
                              color: LettuceGuardColors.statusError,
                            ),
                          ),
                          const SizedBox(height: 18),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: _retryFirebaseInitialization,
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: const Text('Retry'),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class LettuceGuardApp extends StatefulWidget {
  const LettuceGuardApp({super.key});

  @override
  State<LettuceGuardApp> createState() => _LettuceGuardAppState();
}

class _LettuceGuardAppState extends State<LettuceGuardApp>
    with WidgetsBindingObserver {
  late final SensorProvider _sensorProvider;
  final _navigatorKey = GlobalKey<NavigatorState>();
  bool _notificationsAvailable = false;
  bool _notificationWarningShown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sensorProvider = SensorProvider();
    unawaited(_configureNotifications());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_notificationsAvailable) {
      unawaited(_retryNotificationSetup());
    }
  }

  Future<void> _configureNotifications() async {
    final service = NotificationService.instance;
    final available = await service.initialize(
      onAlertTap: (_) {
        _navigatorKey.currentState?.pushNamed(LettuceGuardRoutes.alerts);
      },
    );
    if (!mounted) return;
    _notificationsAvailable = available;
    if (!available) _showNotificationUnavailable(service);
  }

  Future<void> _retryNotificationSetup() async {
    final service = NotificationService.instance;
    final available = service.isInitialized
        ? await service.refreshAvailability()
        : await service.initialize(
            onAlertTap: (_) {
              _navigatorKey.currentState?.pushNamed(LettuceGuardRoutes.alerts);
            },
          );
    if (!mounted) return;
    _notificationsAvailable = available;
    if (!available) _showNotificationUnavailable(service);
  }

  void _showNotificationUnavailable(NotificationService service) {
    if (_notificationWarningShown) return;
    _notificationWarningShown = true;
    final message = service.isInitialized
        ? 'Push notifications are disabled. Enable LettuceGuard notifications in Android settings; monitoring remains available.'
        : 'Push notifications could not initialize. Monitoring remains available; setup will retry when the app resumes.';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _navigatorKey.currentContext;
      if (!mounted || context == null) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(message)));
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(NotificationService.instance.dispose());
    _sensorProvider.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SensorProviderScope(
      provider: _sensorProvider,
      child: ListenableBuilder(
        listenable: _sensorProvider,
        builder: (context, child) {
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            title: 'LettuceGuard',
            navigatorKey: _navigatorKey,
            builder: (context, child) => TemperatureAlertHost(
              provider: _sensorProvider,
              navigatorKey: _navigatorKey,
              child: child!,
            ),
            themeMode: _sensorProvider.themeMode,
            theme: LettuceGuardTheme.light,
            darkTheme: LettuceGuardTheme.dark,
            initialRoute: LettuceGuardRoutes.splash,
            routes: {
              LettuceGuardRoutes.splash: (_) => const SplashScreen(),
              LettuceGuardRoutes.login: (_) => const LoginScreen(),
              LettuceGuardRoutes.register: (_) => const RegisterScreen(),
              LettuceGuardRoutes.dashboard: (_) => const DashboardScreen(),
              LettuceGuardRoutes.history: (_) => const HistoryScreen(),
              LettuceGuardRoutes.alerts: (_) => const AlertsScreen(),
              LettuceGuardRoutes.settings: (_) => const SettingsScreen(),
            },
          );
        },
      ),
    );
  }
}
