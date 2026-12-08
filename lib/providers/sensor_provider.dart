import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart' show Firebase;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../models/sensor_model.dart';
import '../models/alert_model.dart';
import '../services/deepseek_ai_service.dart';
import '../services/firebase_service.dart';
import '../services/mock_sensor_service.dart';
import '../utils/constants.dart';
import '../models/temperature_level.dart';
import '../services/temperature_alert_service.dart';
import '../services/alert_sound_service.dart';

enum LiveSensorSource { firebase, esp32 }

/// Core provider managing real-time sensor streams, alerts, history, theme mode, and mock hardware diagnostics.
class SensorProvider extends ChangeNotifier {
  FirebaseService _firebaseService;
  final DeepSeekAiService _deepSeekService;
  final MockSensorService _mockService = MockSensorService();
  final TemperatureAlertConfig temperatureConfig;
  final AlertSoundService alertSound;
  final Map<String, AlertModel> _systemPending = {};
  final DateTime Function() _clock;
  final Stream<SensorData>? _sensorStreamOverride;
  late TemperatureAlertService _temperature;
  late LiveSensorSource _liveSource;
  final List<TemperatureOperation> _temperaturePending = [];
  final Set<String> _persistedTemperatureIds = {};
  bool _temperatureRestored = false, _temperatureFlushing = false;
  String? _temperatureSyncError;
  Timer? _temperatureWatchdog;
  String? _lastTemperatureProblem;
  DateTime? _lastSystemReadingTime;

  StreamSubscription<SensorData>? _subscription;
  Timer? _wifiPollTimer; // Timer for ESP32 Wi-Fi HTTP polling
  Timer? _historyPollTimer;
  int _sourceGeneration = 0;
  bool _disposed = false;
  int? _historyRequestGeneration;
  bool _isHistoryLoading = false;
  String? _historyError;
  int _skippedHistoryRecords = 0;
  int _duplicateHistoryRecords = 0;
  static const int historyLimit = 1000;
  static const int maxHistoryLimit = 3000;
  int _currentHistoryLimit = historyLimit;
  final Map<String, AiInterpretationResult> _savedAiInterpretations = {};

  bool _isDemoMode = false;
  bool _isConnected = false;
  ThemeMode _themeMode = ThemeMode.light;

  String _firebaseUrl = LettuceGuardConstants.defaultFirebaseUrl;
  String _esp32Url = 'http://192.168.1.13/sensors';

  String _deepSeekApiKey = DeepSeekAiService.envApiKey;
  String _deepSeekModel = DeepSeekAiService.defaultModel;
  AiInterpretationResult? _aiInterpretation;
  bool _isAiLoading = false;
  String? _aiError;
  AiInterpretationResult? _historyAiInterpretation;
  bool _isHistoryAiLoading = false;
  String? _historyAiError;
  String? _historyAiPeriodLabel;
  bool _isForecastLoading = false;
  String? _forecastError;
  String _activeForecastHorizon = '7_days';
  DateTime _plantingDate = DateTime.now().subtract(const Duration(days: 17));
  static const int targetHarvestDays = 35;

  SensorData _currentData = SensorData.fromJson({});
  List<SensorData> _history = [];
  final List<AlertModel> _alerts = [];

  SensorProvider({
    String? initialFirebaseUrl,
    String? initialEsp32Url,
    FirebaseService? firebaseService,
    DeepSeekAiService? deepSeekService,
    AlertSoundService? alertSoundService,
    String? initialDeepSeekApiKey,
    bool initialDemoMode = false,
    LiveSensorSource? initialLiveSource,
    this.temperatureConfig = const TemperatureAlertConfig(),
    DateTime Function()? clock,
    Stream<SensorData>? sensorStreamOverride,
  }) : alertSound = alertSoundService ?? AlertSoundService(clock: clock),
       _clock = clock ?? DateTime.now,
       _sensorStreamOverride = sensorStreamOverride,
       _deepSeekService =
           deepSeekService ??
           DeepSeekAiService(
             clock: clock,
             authTokenProvider: () async => Firebase.apps.isEmpty
                 ? null
                 : await FirebaseAuth.instance.currentUser?.getIdToken(),
           ),
       _deepSeekApiKey = initialDeepSeekApiKey ?? DeepSeekAiService.envApiKey,
       _firebaseUrl =
           initialFirebaseUrl ?? LettuceGuardConstants.defaultFirebaseUrl,
       _esp32Url = initialEsp32Url ?? 'http://192.168.1.13/sensors',
       _firebaseService =
           firebaseService ??
           FirebaseService(
             firebaseDbUrl:
                 initialFirebaseUrl ?? LettuceGuardConstants.defaultFirebaseUrl,
           ) {
    _isDemoMode = initialDemoMode;
    _liveSource =
        initialLiveSource ??
        (initialEsp32Url == null
            ? LiveSensorSource.firebase
            : LiveSensorSource.esp32);
    _resetTemperatureState();
    _init();
    _temperatureWatchdog = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateAlertSound();
      final problem = temperatureDataProblem;
      if (_lastTemperatureProblem != problem) {
        _lastTemperatureProblem = problem;
        if (problem != null) {
          _applyTemperature(
            TemperatureOperation.action('unavailable', null, null, _clock()),
          );
        }
        notifyListeners();
      }
    });
  }

  // --- Getters ---
  SensorData get currentData => _currentData;
  List<SensorData> get history => _history;
  List<AlertModel> get alerts => _alerts;
  bool get isDemoMode => _isDemoMode;
  bool get isConnected => _isConnected;
  ThemeMode get themeMode => _themeMode;
  bool get isDarkMode => _themeMode == ThemeMode.dark;
  String get firebaseUrl => _firebaseUrl;
  String get esp32Url => _esp32Url;
  String get deepSeekApiKey => _deepSeekApiKey;
  bool get hasDeepSeekApiKey =>
      _deepSeekService.usesProxy || _deepSeekApiKey.trim().isNotEmpty;
  String get deepSeekModel => _deepSeekModel;
  AiInterpretationResult? get aiInterpretation =>
      _aiInterpretation ?? _savedAiInterpretations['live'];
  bool get isAiLoading => _isAiLoading;
  String? get aiError => _aiError;
  AiInterpretationResult? get historyAiInterpretation =>
      _historyAiInterpretation;
  bool get isHistoryAiLoading => _isHistoryAiLoading;
  String? get historyAiError => _historyAiError;
  String? get historyAiPeriodLabel => _historyAiPeriodLabel;
  bool get isForecastLoading => _isForecastLoading;
  String? get forecastError => _forecastError;
  String get activeForecastHorizon => _activeForecastHorizon;
  DateTime get plantingDate => _plantingDate;
  int get growDay =>
      (_clock().difference(_plantingDate).inDays + 1).clamp(1, 90);
  int get daysToHarvest =>
      (targetHarvestDays - growDay).clamp(0, targetHarvestDays);
  double get harvestProgress => (growDay / targetHarvestDays).clamp(0.0, 1.0);
  int get cropHealthScore {
    if (!_currentData.hasValidTimestamp) return 0;
    var score = 100;
    if (_currentData.hasSensorError) {
      score -= 18 * _currentData.activeErrorCount;
    }
    if (_currentData.isAirTempOutOfRange) score -= 12;
    if (_currentData.isAirHumidityOutOfRange) score -= 8;
    if (_currentData.isWaterTempOutOfRange) score -= 15;
    if (_currentData.isPhOutOfRange) score -= 15;
    if (_currentData.isTdsOutOfRange) score -= 12;
    if (_currentData.isWaterLevelLow) score -= 15;
    return score.clamp(10, 100);
  }

  void setPlantingDate(DateTime date) {
    _plantingDate = DateTime(date.year, date.month, date.day);
    notifyListeners();
  }

  AiInterpretationResult? savedForecastFor(bool isMonthly) =>
      savedAiInterpretationFor(isMonthly ? 'forecast_30d' : 'forecast_7d');
  int get currentHistoryLimit => _currentHistoryLimit;
  bool get canLoadMoreHistory => _currentHistoryLimit < maxHistoryLimit;

  AiInterpretationResult? savedAiInterpretationFor(String periodKey) {
    final safeKey = periodKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return _savedAiInterpretations[safeKey];
  }

  MockSensorService get mockService => _mockService;
  bool get isHistoryLoading => _isHistoryLoading;
  String? get historyError => _historyError;
  int get skippedHistoryRecords => _skippedHistoryRecords;
  int get duplicateHistoryRecords => _duplicateHistoryRecords;

  LiveSensorSource get liveSource => _liveSource;
  TemperatureLevel get temperatureLevel => _temperature.level;
  AlertModel? get activeTemperatureAlert {
    final active =
        _alerts
            .where((alert) => alert.isTemperatureAlert && !alert.isResolved)
            .toList()
          ..sort((a, b) => b.severity.index.compareTo(a.severity.index));
    return active.firstOrNull;
  }

  String? get temperatureSyncError => _temperatureSyncError;
  bool get temperatureReadyForPopup =>
      _isDemoMode || _temperatureRestored || _temperatureSyncError != null;
  String? get temperatureDataProblem => !_isConnected
      ? 'Sensor connection unavailable; recovery cannot be confirmed.'
      : _temperature.validationProblem(_currentData, _clock());
  bool get hasPendingTemperatureSync =>
      !_isDemoMode &&
      (_temperaturePending.isNotEmpty ||
          _systemPending.isNotEmpty ||
          _alerts.any(
            (a) =>
                a.isTemperatureAlert &&
                !a.isDemo &&
                !_persistedTemperatureIds.contains(a.id),
          ));

  void _resetTemperatureState() {
    _temperature = TemperatureAlertService(
      config: temperatureConfig,
      deviceId: _firebaseService.deviceId,
      isDemo: _isDemoMode,
    );
    _temperaturePending.clear();
    _systemPending.clear();
    _persistedTemperatureIds.clear();
    _temperatureRestored = false;
    _temperatureFlushing = false;
    _temperatureSyncError = null;
    _lastTemperatureProblem = null;
    _lastSystemReadingTime = null;
  }

  void _upsertTemperature(AlertModel? event) {
    if (event == null) return;
    final index = _alerts.indexWhere((a) => a.id == event.id);
    if (index == -1) {
      _alerts.insert(0, event);
    } else {
      _alerts[index] = event;
    }
  }

  void _applyTemperature(TemperatureOperation operation) {
    final before = _temperature.version;
    _upsertTemperature(_temperature.apply(operation));
    if (!_isDemoMode && _temperature.version != before) {
      // Readings drive local detection only; canonical writes belong to Worker.
      if (operation.kind == 'acknowledge' || operation.kind == 'presented') {
        _temperaturePending.add(operation);
      }
      unawaited(syncTemperatureAlerts());
    }
  }

  void acknowledgeTemperatureAlert(String id, {int? priority}) {
    final waterIndex = _alerts.indexWhere(
      (alert) => alert.id == id && alert.alertType != 'air_temperature',
    );
    if (waterIndex >= 0) {
      final alert = _alerts[waterIndex];
      if (!alert.isAcknowledged) {
        _alerts[waterIndex] = alert.copyWith(
          isAcknowledged: true,
          acknowledgedAt: _clock(),
          revision: alert.revision + 1,
          transitions: [
            ...alert.transitions,
            {'kind': 'acknowledged', 'at': _clock().millisecondsSinceEpoch},
          ],
        );
      }
      if (!_isDemoMode) {
        _systemPending[id] = alert;
        unawaited(syncTemperatureAlerts());
      }
      _updateAlertSound();
      notifyListeners();
      return;
    }
    _applyTemperature(
      TemperatureOperation.action(
        'acknowledge',
        id,
        priority ?? _temperature.latestEvent?.peakPriority,
        _clock(),
      ),
    );
    _updateAlertSound();
    notifyListeners();
  }

  void markTemperaturePopupPresented(String id, int priority) {
    final waterIndex = _alerts.indexWhere(
      (alert) => alert.id == id && alert.isWaterTemperatureAlert,
    );
    if (waterIndex >= 0) {
      final alert = _alerts[waterIndex];
      if (priority > alert.presentedPriority) {
        final at = _clock();
        _alerts[waterIndex] = alert.copyWith(
          presentedPriority: priority,
          revision: alert.revision + 1,
          transitions: [
            ...alert.transitions,
            {
              'kind': 'presented',
              'priority': priority,
              'at': at.millisecondsSinceEpoch,
            },
          ],
        );
      }
      notifyListeners();
      return;
    }
    _applyTemperature(
      TemperatureOperation.action('presented', id, priority, _clock()),
    );
    notifyListeners();
  }

  void _adoptTemperatureState(Map<String, dynamic> state) {
    if (state.isEmpty) return;
    final remote = TemperatureAlertService.fromJson(
      state,
      config: temperatureConfig,
      deviceId: _firebaseService.deviceId,
    );
    final local = _temperature;
    if (local.lastReadingTime == null ||
        (remote.lastReadingTime != null &&
            !remote.lastReadingTime!.isBefore(local.lastReadingTime!))) {
      _temperature = remote;
    } else if (remote.latestEvent?.id == local.latestEvent?.id &&
        remote.latestEvent?.isAcknowledged == true &&
        remote.latestEvent!.peakPriority == local.latestEvent!.peakPriority) {
      local.apply(
        TemperatureOperation.action(
          'acknowledge',
          local.latestEvent!.id,
          local.latestEvent!.peakPriority,
          remote.latestEvent!.acknowledgedAt ?? _clock(),
        ),
      );
    }
    _upsertTemperature(_temperature.latestEvent);
    for (final pending in _temperaturePending) {
      _upsertTemperature(_temperature.apply(pending));
    }
    _updateAlertSound();
  }

  Future<void> syncTemperatureAlerts() async {
    if (_disposed || _isDemoMode || _temperatureFlushing) return;
    final generation = _sourceGeneration;
    final service = _firebaseService;
    _temperatureFlushing = true;
    try {
      if (!_temperatureRestored) {
        final state = await service.loadTemperatureState();
        final events = await service.fetchTemperatureAlerts();
        final systemEvents = await service.fetchSystemAlerts();
        if (_disposed || generation != _sourceGeneration) return;
        for (final event in events.where(
          (a) => a.isTemperatureAlert && !a.isDemo,
        )) {
          _persistedTemperatureIds.add(event.id);
          _upsertTemperature(event);
        }
        for (final event in systemEvents) {
          // Local confirmation owns foreground alarms. Import history and merge
          // matching backend acknowledgment/recovery without inventing readings.
          final index = _alerts.indexWhere((a) => a.id == event.id);
          if (index < 0) {
            if (event.isResolved) _alerts.add(event);
          } else if (!_systemPending.containsKey(event.id) &&
              event.revision > _alerts[index].revision) {
            _alerts[index] = event;
          }
        }
        _adoptTemperatureState(state);
        _temperatureRestored = true;
        if (temperatureDataProblem != null) {
          _applyTemperature(
            TemperatureOperation.action('unavailable', null, null, _clock()),
          );
        }
      }
      for (final operation in _temperaturePending.toList()) {
        final state = await service.applyTemperatureOperation(
          operation,
          config: temperatureConfig,
        );
        if (_disposed || generation != _sourceGeneration) return;
        final raw = state['latestEvent'];
        if (raw is Map) {
          _persistedTemperatureIds.add(raw['id'] as String);
          final confirmed =
              raw['id'] == operation.eventId &&
              (operation.kind == 'acknowledge'
                  ? raw['isAcknowledged'] == true &&
                        raw['peakPriority'] == operation.priority
                  : (raw['presentedPriority'] as num? ?? 0) >=
                        (operation.priority ?? 1));
          if (confirmed) _temperaturePending.remove(operation);
        }
        _adoptTemperatureState(state);
      }
      for (final entry in _systemPending.entries.toList()) {
        await service.acknowledgeSystemAlert(entry.value);
        if (_disposed || generation != _sourceGeneration) return;
        _systemPending.remove(entry.key);
      }
      _temperatureSyncError = hasPendingTemperatureSync
          ? 'Temperature alerts are not synchronized. Local alerts remain active; backend confirmation is pending. Check the monitor configuration. Pending changes will retry while the app stays open.'
          : null;
    } catch (error) {
      service.logAlertSyncFailure(error);
      if (_disposed || generation != _sourceGeneration) return;
      _temperatureSyncError =
          'Temperature alerts are not synchronized. Check sign-in, Firebase URL, connection, and device permissions. Pending changes will retry while the app stays open.';
    } finally {
      if (!_disposed && generation == _sourceGeneration) {
        _temperatureFlushing = false;
        _updateAlertSound();
        notifyListeners();
      }
    }
  }

  void updateLiveSource(LiveSensorSource source) {
    if (_liveSource == source) return;
    _liveSource = source;
    if (!_isDemoMode) {
      _currentData = SensorData.fromJson({});
      _isConnected = false;
      _temperature.invalidate();
      _updateAlertSound();
      _startDataStream();
    }
    notifyListeners();
  }

  int get unresolvedAlertsCount => _alerts.where((a) => !a.isResolved).length;

  void _init() {
    _history = _isDemoMode
        ? List.unmodifiable(_mockService.generateMockHistory(count: 24))
        : [];
    if (!_isDemoMode) _currentData = SensorData.fromJson({});
    _startDataStream();
  }

  // --- Theme Mode Toggle ---
  void toggleThemeMode() {
    _themeMode = (_themeMode == ThemeMode.light)
        ? ThemeMode.dark
        : ThemeMode.light;
    notifyListeners();
  }

  void setThemeMode(ThemeMode mode) {
    _themeMode = mode;
    notifyListeners();
  }

  void _startDataStream() {
    final generation = ++_sourceGeneration;
    _subscription?.cancel();
    _mockService.stop();
    _wifiPollTimer?.cancel();
    _historyPollTimer?.cancel();
    _isHistoryLoading = false;

    if (_sensorStreamOverride != null) {
      _subscription = _sensorStreamOverride.listen(
        (data) {
          if (!_disposed && generation == _sourceGeneration) {
            _isConnected = true;
            _onNewSensorData(data);
          }
        },
        onError: (_) {
          if (!_disposed && generation == _sourceGeneration) {
            _sensorUnavailable();
          }
        },
      );
    } else if (_isDemoMode) {
      _isConnected = true;
      _subscription = _mockService.getSensorStream().listen((data) {
        if (!_disposed && generation == _sourceGeneration) {
          _onNewSensorData(data);
        }
      });
    } else if (_liveSource == LiveSensorSource.firebase) {
      _isConnected = false;
      _subscription = _firebaseService.getSensorStream().listen(
        (data) {
          if (!_disposed && generation == _sourceGeneration) {
            _isConnected = true;
            _onNewSensorData(data);
          }
        },
        onError: (_) {
          if (!_disposed && generation == _sourceGeneration) {
            _sensorUnavailable();
          }
        },
      );
    } else {
      _startWifiPolling();
    }
    if (!_isDemoMode) {
      refreshHistory();
      unawaited(syncTemperatureAlerts());
      _historyPollTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        refreshHistory();
        // Also refresh acknowledgments made by another foreground client.
        if (!_temperatureFlushing && _temperaturePending.isEmpty) {
          _temperatureRestored = false;
        }
        unawaited(syncTemperatureAlerts());
      });
    }
  }

  void _sensorUnavailable() {
    _isConnected = false;
    _updateAlertSound();
    _applyTemperature(
      TemperatureOperation.action('unavailable', null, null, _clock()),
    );
    notifyListeners();
  }

  // --- ESP32 Wi-Fi HTTP Polling ---
  void _startWifiPolling() {
    fetchEsp32Data();

    _wifiPollTimer = Timer.periodic(const Duration(seconds: 3), (timer) async {
      await fetchEsp32Data();
    });
  }

  Future<void> fetchEsp32Data() async {
    if (_isDemoMode || _disposed) return;
    final generation = _sourceGeneration;
    try {
      final uri = Uri.tryParse(_esp32Url);
      if (uri == null || !uri.hasScheme) {
        _sensorUnavailable();
        return;
      }

      final response = await http.get(uri).timeout(const Duration(seconds: 3));
      if (_disposed || generation != _sourceGeneration) return;

      if (response.statusCode == 200) {
        final Map<String, dynamic> jsonData = json.decode(response.body);

        final rawLevel = jsonData['waterLevel'];
        final waterLevelCm = SensorData.parseReading(
          rawLevel is Map
              ? rawLevel['distanceCm']
              : rawLevel ?? jsonData['waterLevelCm'],
        );

        const double maxReservoirDepth = 30.0;
        double calculatedPct =
            ((maxReservoirDepth - waterLevelCm) / maxReservoirDepth) * 100;
        calculatedPct = calculatedPct.clamp(0.0, 100.0);

        final newData = SensorData.fromJson({
          ...jsonData,
          // Keep the actual sensor timestamp; arrival time is not a sample ID.
          'timestamp': jsonData['timestamp'],
          'airTemperature': jsonData['airTemperature'] ?? jsonData['airTemp'],
          'waterTemperature':
              jsonData['waterTemperature'] ?? jsonData['waterTemp'],
          'waterLevelCm': waterLevelCm,
          'waterLevelPct': calculatedPct,
          'ph': jsonData['ph'] ?? jsonData['phValue'],
          'tds': jsonData['tds'] ?? jsonData['tdsValue'],
        });

        _isConnected = true;
        _onNewSensorData(newData);
      } else {
        _sensorUnavailable();
      }
    } catch (e) {
      if (_disposed || generation != _sourceGeneration) return;
      _sensorUnavailable();
    }
  }

  /// Only persisted Firebase snapshots populate production history.
  Future<void> refreshHistory() async {
    if (_disposed ||
        _isDemoMode ||
        _historyRequestGeneration == _sourceGeneration) {
      return;
    }
    final generation = _sourceGeneration;
    final service = _firebaseService;
    _historyRequestGeneration = generation;
    _isHistoryLoading = true;
    notifyListeners();
    try {
      final records = await service.fetchHistoryLogs(
        limit: _currentHistoryLimit,
      );
      if (_disposed || generation != _sourceGeneration) return;
      _history = List.unmodifiable(
        records.where((d) => d.hasValidTimestamp).toList()
          ..sort((a, b) => a.timestamp.compareTo(b.timestamp)),
      );
      _skippedHistoryRecords = service.skippedHistoryRecords;
      _duplicateHistoryRecords = service.duplicateHistoryRecords;
      _historyError = null;
      final savedAi = await service.fetchAiInterpretations();
      if (!_disposed && generation == _sourceGeneration && savedAi.isNotEmpty) {
        _savedAiInterpretations.addAll(savedAi);
      }
    } catch (_) {
      if (_disposed || generation != _sourceGeneration) return;
      _historyError =
          'Unable to load Firebase history. Check connection, sign-in, and database read permissions.';
    } finally {
      if (!_disposed && generation == _sourceGeneration) {
        _isHistoryLoading = false;
        _historyRequestGeneration = null;
        notifyListeners();
      }
    }
  }

  void updateEsp32Url(String url) {
    _esp32Url = url;
    if (!_isDemoMode) {
      _startDataStream();
    }
    notifyListeners();
  }

  void _onNewSensorData(SensorData data) {
    _currentData = data;

    if (_isDemoMode &&
        (_history.isEmpty ||
            data.timestamp.difference(_history.last.timestamp).inSeconds >
                15)) {
      final updated = [..._history, data];
      _history = List.unmodifiable(
        updated.skip(
          updated.length > historyLimit ? updated.length - historyLimit : 0,
        ),
      );
    }

    _applyTemperature(TemperatureOperation.reading(data, _clock()));
    _evaluateSystemAlerts(data);
    _updateAlertSound();
    notifyListeners();
  }

  void _evaluateSystemAlerts(SensorData data) {
    if (!_fresh(data) ||
        (_lastSystemReadingTime != null &&
            !data.timestamp.isAfter(_lastSystemReadingTime!))) {
      return;
    }
    _lastSystemReadingTime = data.timestamp;
    if (data.dht22Error) {
      _addAlertIfNotExist(
        id: 'err_dht22',
        title: 'DHT22 Sensor Error',
        message:
            'Air Temperature & Humidity sensor failed to read or disconnected.',
        source: 'DHT22',
        severity: AlertSeverity.error,
      );
    } else {
      _resolveAlert('err_dht22');
    }

    if (data.ds18b20Error) {
      _addAlertIfNotExist(
        id: 'err_ds18b20',
        title: 'DS18B20 Sensor Error',
        message:
            'Water Temperature probe disconnected or returned invalid value (-127°C / 85°C).',
        source: 'DS18B20',
        severity: AlertSeverity.error,
      );
    } else {
      _resolveAlert('err_ds18b20');
    }

    if (data.phError || data.phUncalibrated) {
      _addAlertIfNotExist(
        id: 'err_ph',
        title: 'pH Sensor Warning',
        message: data.phUncalibrated
            ? 'pH electrode reading uncalibrated voltage out of expected bounds.'
            : 'pH probe disconnected or ADC signal lost.',
        source: 'pH Sensor',
        severity: AlertSeverity.error,
      );
    } else {
      _resolveAlert('err_ph');
    }

    if (data.ultrasonicError) {
      _addAlertIfNotExist(
        id: 'err_ultrasonic',
        title: 'HC-SR04 Level Sensor Error',
        message:
            'Ultrasonic sensor pulse timeout or reservoir distance out of bounds.',
        source: 'HC-SR04',
        severity: AlertSeverity.error,
      );
    } else {
      _resolveAlert('err_ultrasonic');
    }

    if (data.adcSaturation) {
      _addAlertIfNotExist(
        id: 'err_adc',
        title: 'ADC Saturation Alert',
        message:
            'ESP32 analog input saturated (reading > 4090 or < 10 mV). Check wire connections.',
        source: 'ESP32 ADC',
        severity: AlertSeverity.warning,
      );
    } else {
      _resolveAlert('err_adc');
    }

    _rangeAlert(
      data,
      'ph_range',
      'pH Out of Optimal Range',
      'pH Level',
      data.hasValidPh,
      data.isPhOutOfRange,
      '${data.ph} (configured range 5.5-6.5)',
    );
    _rangeAlert(
      data,
      'air_humidity',
      'Air Humidity Warning',
      'DHT22',
      data.hasValidAirHumidity,
      data.isAirHumidityOutOfRange,
      '${data.airHumidity}% (configured range 50-70%)',
    );
    _rangeAlert(
      data,
      'tds_range',
      'TDS Out of Optimal Range',
      'TDS / EC Meter',
      data.hasValidTds && !data.adcSaturation && data.tds <= 3000,
      data.isTdsOutOfRange,
      '${data.tds} ppm (configured range 560-840 ppm)',
    );
    _rangeAlert(
      data,
      'water_level',
      'Low Water Level',
      'Water Level',
      data.hasValidWaterLevel,
      data.isWaterLevelLow,
      '${data.waterLevelPct}% (minimum 25%)',
    );
    _updateWaterTemperatureAlert(data);
    _rangeAlert(
      data,
      'water_temperature',
      'Water Temp Warning',
      'Water Temp',
      data.hasValidWaterTemperature,
      data.waterTemperature < 18 ||
          (data.waterTemperature > 22 && data.waterTemperature < 23),
      '${data.waterTemperature} C (configured range 18-22 C)',
    );
  }

  bool _fresh(SensorData data) =>
      data.hasValidTimestamp &&
      !data.timestampFromHistoryKey &&
      data.timestamp.difference(_clock()) <= const Duration(seconds: 5) &&
      _clock().difference(data.timestamp) <= temperatureConfig.maxAge;

  void _rangeAlert(
    SensorData data,
    String type,
    String title,
    String source,
    bool valid,
    bool abnormal,
    String message,
  ) {
    if (!_fresh(data) || !valid) return;
    final index = _alerts.indexWhere(
      (a) =>
          a.alertType == type &&
          !a.isResolved &&
          (type != 'water_temperature' || a.severity == AlertSeverity.warning),
    );
    if (abnormal && index < 0) {
      _alerts.insert(
        0,
        AlertModel(
          id: '${type}_${data.timestamp.millisecondsSinceEpoch}',
          title: title,
          message: message,
          sensorSource: source,
          severity: AlertSeverity.warning,
          timestamp: _clock(),
          deviceId: _firebaseService.deviceId,
          alertType: type,
          readingTimestamp: data.timestamp,
          isDemo: _isDemoMode,
          revision: 1,
          peakPriority: 1,
          transitions: [
            {'kind': 'started', 'at': _clock().millisecondsSinceEpoch},
          ],
        ),
      );
    } else if (!abnormal && index >= 0) {
      final event = _alerts[index];
      _alerts[index] = AlertModel.fromJson({
        ...event.toJson(),
        'isResolved': true,
        'status': 'resolved',
        'resolvedAt': data.timestamp.millisecondsSinceEpoch,
        'revision': event.revision + 1,
        'transitions': [
          ...event.transitions,
          {'kind': 'resolved', 'at': data.timestamp.millisecondsSinceEpoch},
        ],
      }, event.id);
    }
  }

  void _updateAlertSound() {
    alertSound.update(
      events: _alerts,
      reading: _currentData,
      isReal: !_isDemoMode,
      connected: _isConnected,
    );
  }

  void setAlertsForeground(bool foreground) {
    alertSound.setForeground(foreground);
    _updateAlertSound();
  }

  void _updateWaterTemperatureAlert(SensorData data) {
    final now = _clock();
    if (!data.hasValidWaterTemperature ||
        !data.hasValidTimestamp ||
        data.timestampFromHistoryKey ||
        data.timestamp.difference(now) > const Duration(seconds: 5) ||
        now.difference(data.timestamp) >
            LettuceGuardConstants.temperatureMaxAge) {
      return;
    }
    final activeIndex = _alerts.indexWhere(
      (alert) => alert.isWaterTemperatureAlert && !alert.isResolved,
    );

    if (data.waterTemperature >= LettuceGuardConstants.waterPumpStartTemp) {
      if (activeIndex >= 0) {
        if (_alerts[activeIndex].severity == AlertSeverity.critical) return;
        _alerts[activeIndex] = _alerts[activeIndex].copyWith(
          isResolved: true,
          revision: _alerts[activeIndex].revision + 1,
        );
      }
      final at = data.timestamp;
      final pumpMessage = data.waterPumpActive
          ? 'The automatic circulation pump is running and will stop at 22°C.'
          : switch (data.waterPumpReason) {
              'low_or_unavailable_water_level' =>
                'Pump is safely inhibited because the water level is low or unavailable.',
              'water_temperature_sensor_error' =>
                'Pump is off because the water temperature sensor reported an error.',
              'status_unavailable' =>
                'Pump status is unavailable. Update the ESP32 firmware to enable automatic control.',
              _ => 'Check the circulation pump and relay connection.',
            };
      final id = 'water_temperature_${at.millisecondsSinceEpoch}';
      _alerts.insert(
        0,
        AlertModel(
          id: id,
          title: 'WATER TEMPERATURE HIGH',
          message:
              'Nutrient water reached ${data.waterTemperature.toStringAsFixed(1)}°C (alert at ${LettuceGuardConstants.waterPumpStartTemp.toStringAsFixed(0)}°C). $pumpMessage',
          sensorSource: 'DS18B20',
          severity: AlertSeverity.critical,
          timestamp: at,
          deviceId: _firebaseService.deviceId,
          alertType: 'water_temperature',
          temperatureLevel: TemperatureLevel.critical,
          measuredTemperature: data.waterTemperature,
          configuredThreshold: LettuceGuardConstants.waterPumpStartTemp,
          readingTimestamp: at,
          isDemo: _isDemoMode,
          revision: 1,
          peakPriority: TemperatureLevel.critical.priority,
          transitions: [
            {
              'kind': 'started',
              'level': 'critical',
              'temperature': data.waterTemperature,
              'threshold': LettuceGuardConstants.waterPumpStartTemp,
              'readingTimestamp': at.millisecondsSinceEpoch,
              'at': at.millisecondsSinceEpoch,
            },
          ],
        ),
      );
      return;
    }

    if (data.waterTemperature <= LettuceGuardConstants.waterPumpStopTemp &&
        activeIndex >= 0 &&
        _alerts[activeIndex].severity == AlertSeverity.critical) {
      final alert = _alerts[activeIndex];
      final at = data.timestamp;
      _alerts[activeIndex] = AlertModel(
        id: alert.id,
        title: 'WATER TEMPERATURE RECOVERED',
        message:
            'Nutrient water cooled to ${data.waterTemperature.toStringAsFixed(1)}°C. Automatic pump is ${data.waterPumpActive ? 'still running' : 'off'}.',
        sensorSource: alert.sensorSource,
        severity: AlertSeverity.info,
        timestamp: alert.timestamp,
        isResolved: true,
        deviceId: alert.deviceId,
        alertType: alert.alertType,
        temperatureLevel: TemperatureLevel.normal,
        measuredTemperature: data.waterTemperature,
        configuredThreshold: LettuceGuardConstants.waterPumpStopTemp,
        readingTimestamp: at,
        isAcknowledged: alert.isAcknowledged,
        acknowledgedAt: alert.acknowledgedAt,
        resolvedAt: at,
        isDemo: alert.isDemo,
        revision: alert.revision + 1,
        peakPriority: alert.peakPriority,
        presentedPriority: alert.presentedPriority,
        transitions: [
          ...alert.transitions,
          {
            'kind': 'resolved',
            'level': 'normal',
            'temperature': data.waterTemperature,
            'threshold': LettuceGuardConstants.waterPumpStopTemp,
            'readingTimestamp': at.millisecondsSinceEpoch,
            'at': at.millisecondsSinceEpoch,
          },
        ],
      );
    }
  }

  void _addAlertIfNotExist({
    required String id,
    required String title,
    required String message,
    required String source,
    required AlertSeverity severity,
  }) {
    final existingIndex = _alerts.indexWhere((a) => a.id == id);
    if (existingIndex == -1) {
      _alerts.insert(
        0,
        AlertModel(
          id: id,
          title: title,
          message: message,
          sensorSource: source,
          severity: severity,
          timestamp: DateTime.now(),
        ),
      );
    }
  }

  void _resolveAlert(String id) {
    final index = _alerts.indexWhere((a) => a.id == id);
    if (index != -1 && !_alerts[index].isResolved) {
      _alerts[index] = AlertModel(
        id: _alerts[index].id,
        title: _alerts[index].title,
        message: _alerts[index].message,
        sensorSource: _alerts[index].sensorSource,
        severity: _alerts[index].severity,
        timestamp: _alerts[index].timestamp,
        isResolved: true,
      );
    }
  }

  void clearResolvedAlerts() {
    _alerts.removeWhere((a) => a.isResolved);
    notifyListeners();
  }

  void toggleDemoMode(bool value) {
    if (_isDemoMode == value) return;
    _isDemoMode = value;
    _isConnected = false;
    _historyError = null;
    _skippedHistoryRecords = 0;
    _duplicateHistoryRecords = 0;
    _alerts.clear();
    _history = value
        ? List.unmodifiable(_mockService.generateMockHistory(count: 24))
        : [];
    _currentData = value ? SensorData.mock() : SensorData.fromJson({});
    _resetTemperatureState();
    _updateAlertSound();
    _startDataStream();
    notifyListeners();
  }

  void updateFirebaseUrl(String url) {
    _firebaseUrl = url;
    _firebaseService.dispose();
    _firebaseService = FirebaseService(firebaseDbUrl: url);
    if (!_isDemoMode) {
      _alerts.clear();
      _resetTemperatureState();
      _history = [];
      _historyError = null;
      _skippedHistoryRecords = 0;
      _duplicateHistoryRecords = 0;
      _startDataStream();
    }
    notifyListeners();
  }

  void setDemoAirTemperature(double value) {
    if (!_isDemoMode) {
      throw StateError(
        'Temperature simulation is available only in demo mode.',
      );
    }
    if (!value.isFinite || value < -40 || value > 80) {
      throw ArgumentError.value(value);
    }
    _mockService.baseAirTemp = value;
    notifyListeners();
  }

  void setDemoWaterTemperature(double value) {
    if (!_isDemoMode) {
      throw StateError(
        'Temperature simulation is available only in demo mode.',
      );
    }
    if (!value.isFinite || value < -55 || value > 125) {
      throw ArgumentError.value(value);
    }
    _mockService.baseWaterTemp = value;
    notifyListeners();
  }

  void setDht22Error(bool err) {
    _mockService.forceDht22Error = err;
    notifyListeners();
  }

  void setDs18b20Error(bool err) {
    _mockService.forceDs18b20Error = err;
    notifyListeners();
  }

  void setPhError(bool err) {
    _mockService.forcePhError = err;
    notifyListeners();
  }

  void setUltrasonicError(bool err) {
    _mockService.forceUltrasonicError = err;
    notifyListeners();
  }

  void setAdcSaturation(bool err) {
    _mockService.forceAdcSaturation = err;
    notifyListeners();
  }

  void setPhUncalibrated(bool err) {
    _mockService.forcePhUncalibrated = err;
    notifyListeners();
  }

  /// Updates DeepSeek API key and/or model selection.
  void updateDeepSeekConfig({String? apiKey, String? model}) {
    if (apiKey != null) {
      _deepSeekApiKey = apiKey.trim();
    }
    if (model != null && DeepSeekAiService.supportedModels.contains(model)) {
      _deepSeekModel = model;
    }
    _aiError = null;
    notifyListeners();
  }

  /// Clears the cached AI interpretation and error state.
  void clearAiInterpretation() {
    _aiInterpretation = null;
    _aiError = null;
    notifyListeners();
  }

  /// Requests an AI interpretation of the current sensor readings via DeepSeek.
  Future<void> requestAiInterpretation() async {
    if (_isAiLoading || _disposed) return;
    _isAiLoading = true;
    _aiError = null;
    notifyListeners();

    try {
      final result = await _deepSeekService.interpretSensorData(
        apiKey: _deepSeekApiKey,
        currentData: _currentData,
        history: _history,
        alerts: _alerts,
        isDemoMode: _isDemoMode,
        growDay: growDay,
        daysToHarvest: daysToHarvest,
        model: _deepSeekModel,
      );
      if (_disposed) return;
      _aiInterpretation = result;
      _savedAiInterpretations['live'] = result;
      _aiError = null;
      if (!_isDemoMode) {
        unawaited(_firebaseService.saveAiInterpretation('live', result));
      }
    } on DeepSeekAiException catch (error) {
      if (_disposed) return;
      _aiError = error.message;
    } catch (error) {
      if (_disposed) return;
      _aiError = 'AI interpretation failed: $error';
    } finally {
      if (!_disposed) {
        _isAiLoading = false;
        notifyListeners();
      }
    }
  }

  /// Expands the Firebase history fetch limit (1000 -> 2000 -> 3000) and refreshes.
  Future<void> loadMoreHistory() async {
    if (!canLoadMoreHistory || _isHistoryLoading || _disposed) return;
    _currentHistoryLimit = (_currentHistoryLimit + 1000).clamp(
      historyLimit,
      maxHistoryLimit,
    );
    await refreshHistory();
  }

  /// Requests an AI interpretation of a historical Firebase dataset / date range.
  Future<void> requestHistoryAiInterpretation({
    required List<SensorData> records,
    required String periodLabel,
    String? storageKey,
  }) async {
    if (_isHistoryAiLoading || _disposed) return;
    _isHistoryAiLoading = true;
    _historyAiError = null;
    _historyAiPeriodLabel = periodLabel;
    notifyListeners();

    try {
      final result = await _deepSeekService.interpretHistoryPeriod(
        apiKey: _deepSeekApiKey,
        records: records,
        periodLabel: periodLabel,
        model: _deepSeekModel,
      );
      if (_disposed) return;
      _historyAiInterpretation = result;
      if (storageKey != null && storageKey.isNotEmpty) {
        final safeKey = storageKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
        _savedAiInterpretations[safeKey] = result;
        if (!_isDemoMode) {
          unawaited(_firebaseService.saveAiInterpretation(safeKey, result));
        }
      }
      _historyAiError = null;
    } on DeepSeekAiException catch (error) {
      if (_disposed) return;
      _historyAiError = error.message;
    } catch (error) {
      if (_disposed) return;
      _historyAiError = 'Historical AI interpretation failed: $error';
    } finally {
      if (!_disposed) {
        _isHistoryAiLoading = false;
        notifyListeners();
      }
    }
  }

  /// Requests a 7-day (weekly) or 30-day (monthly) trend forecast via DeepSeek.
  Future<void> requestTrendForecast({
    required List<SensorData> records,
    required bool isMonthly,
  }) async {
    if (_isForecastLoading || _disposed) return;
    final horizon = isMonthly ? '30_days' : '7_days';
    final storageKey = isMonthly ? 'forecast_30d' : 'forecast_7d';
    _activeForecastHorizon = horizon;
    _isForecastLoading = true;
    _forecastError = null;
    notifyListeners();

    try {
      final result = await _deepSeekService.predictTrendHorizon(
        apiKey: _deepSeekApiKey,
        records: records,
        horizon: horizon,
        growDay: growDay,
        daysToHarvest: daysToHarvest,
        model: _deepSeekModel,
      );
      if (_disposed) return;
      _savedAiInterpretations[storageKey] = result;
      _forecastError = null;
      if (!_isDemoMode) {
        unawaited(_firebaseService.saveAiInterpretation(storageKey, result));
      }
    } on DeepSeekAiException catch (error) {
      if (_disposed) return;
      _forecastError = error.message;
    } catch (error) {
      if (_disposed) return;
      _forecastError = 'Trend forecast failed: $error';
    } finally {
      if (!_disposed) {
        _isForecastLoading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    alertSound.dispose();
    _sourceGeneration++;
    _subscription?.cancel();
    _wifiPollTimer?.cancel();
    _historyPollTimer?.cancel();
    _temperatureWatchdog?.cancel();
    _firebaseService.dispose();
    _deepSeekService.dispose();
    _mockService.dispose();
    super.dispose();
  }
}

class SensorProviderScope extends InheritedNotifier<SensorProvider> {
  SensorProvider get provider => notifier!;

  const SensorProviderScope({
    super.key,
    required SensorProvider provider,
    required super.child,
  }) : super(notifier: provider);

  static SensorProvider of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<SensorProviderScope>();
    assert(scope != null, 'No SensorProviderScope found in context');
    return scope!.provider;
  }

  static SensorProvider? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<SensorProviderScope>()
        ?.provider;
  }
}
