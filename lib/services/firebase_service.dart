import 'dart:async';
import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import '../models/sensor_model.dart';
import '../models/alert_model.dart';
import '../models/temperature_level.dart';
import 'temperature_alert_service.dart';
import 'deepseek_ai_service.dart';
import '../utils/constants.dart';

/// Cross-platform RTDB REST access. History reads never write sensor records.
class AlertSyncException implements Exception {
  const AlertSyncException(this.code, this.httpStatus);
  final String code;
  final int httpStatus;
}

class FirebaseService {
  final String firebaseDbUrl;
  final String deviceId;
  final http.Client _client;
  final Future<String?> Function()? _tokenProvider;
  final String? Function()? _uidProvider;
  StreamController<SensorData>? _sensorStreamController;
  Timer? _pollingTimer;
  bool _disposed = false;
  bool _pollingCurrent = false;
  int skippedHistoryRecords = 0;
  int duplicateHistoryRecords = 0;

  FirebaseService({
    this.firebaseDbUrl = LettuceGuardConstants.defaultFirebaseUrl,
    this.deviceId = LettuceGuardConstants.defaultDeviceId,
    http.Client? client,
    Future<String?> Function()? tokenProvider,
    String? Function()? uidProvider,
  }) : _client = client ?? http.Client(),
       _tokenProvider = tokenProvider,
       _uidProvider = uidProvider;

  Future<Uri> _uri(String node, [Map<String, String> query = const {}]) async {
    final base = Uri.parse(firebaseDbUrl.replaceFirst(RegExp(r'/+$'), ''));
    final token = _tokenProvider != null
        ? await _tokenProvider()
        : Firebase.apps.isEmpty
        ? null
        : await FirebaseAuth.instance.currentUser?.getIdToken();
    return base.replace(
      path:
          '${base.path.replaceFirst(RegExp(r'/+$'), '')}/devices/$deviceId/$node.json',
      queryParameters: {...base.queryParameters, ...query, 'auth': ?token},
    );
  }

  Future<Object?> _get(
    String node, [
    Map<String, String> query = const {},
  ]) async {
    final response = await _client
        .get(await _uri(node, query))
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw AlertSyncException(
        'read_denied_or_unavailable',
        response.statusCode,
      );
    }
    return jsonDecode(response.body);
  }

  Stream<SensorData> getSensorStream({
    Duration pollInterval = const Duration(seconds: 3),
  }) {
    _pollingTimer?.cancel();
    _sensorStreamController?.close();
    final controller = StreamController<SensorData>.broadcast();
    _sensorStreamController = controller;
    Future<void> poll() async {
      if (_disposed || _pollingCurrent) return;
      _pollingCurrent = true;
      try {
        final data = await fetchCurrentReadings();
        if (!controller.isClosed) {
          if (data != null) {
            controller.add(data);
          } else {
            controller.addError(
              StateError('No current Firebase sensor snapshot.'),
            );
          }
        }
      } catch (error) {
        if (!controller.isClosed) controller.addError(error);
      } finally {
        _pollingCurrent = false;
      }
    }

    _pollingTimer = Timer.periodic(pollInterval, (_) => poll());
    poll();
    return controller.stream;
  }

  Future<SensorData?> fetchCurrentReadings() async {
    final payload = await _get('current');
    if (payload == null) return null;
    if (payload is! Map) {
      throw const FormatException('Invalid Firebase current snapshot.');
    }
    return SensorData.fromJson(Map<String, dynamic>.from(payload));
  }

  /// Latest records by Firebase key, subsequently sorted by their recorded time.
  Future<List<SensorData>> fetchHistoryLogs({int limit = 100}) async {
    if (limit <= 0) throw ArgumentError.value(limit, 'limit');
    final payload = await _get('history', {
      'orderBy': '"\$key"',
      'limitToLast': '$limit',
    });
    skippedHistoryRecords = 0;
    duplicateHistoryRecords = 0;
    if (payload == null) return [];
    if (payload is! Map) {
      throw const FormatException('Invalid Firebase history snapshot.');
    }
    final records = <SensorData>[];
    final seen = <String>{};
    // Stable key order makes ties deterministic without dropping distinct samples.
    final keys = payload.keys.map((key) => key.toString()).toList()..sort();
    for (final key in keys) {
      final raw = payload[key];
      if (raw is! Map) {
        skippedHistoryRecords++;
        continue;
      }
      try {
        final data = Map<String, dynamic>.from(raw);
        final pushTime = historyKeyTimestamp(key);
        final parsed = SensorData.parseTimestamp(data['timestamp']);
        // Old firmware sent millis() (uptime), occasionally ambiguous with Unix
        // seconds. A push time far from such a number is the trustworthy fallback.
        final numeric = num.tryParse('${data['timestamp']}');
        if (pushTime != null && numeric != null) {
          if (numeric < 100000000000 &&
              (parsed == null ||
                  parsed.difference(pushTime).abs() >
                      const Duration(days: 1))) {
            data['timestamp'] = null;
          }
        }
        final record = SensorData.fromJson(data, historyKeyTime: pushTime);
        if (!record.hasValidTimestamp) {
          skippedHistoryRecords++;
          continue;
        }
        final identity = jsonEncode(record.toJson());
        if (!seen.add(identity)) {
          duplicateHistoryRecords++;
          continue;
        }
        records.add(record);
      } on FormatException {
        skippedHistoryRecords++;
      } on TypeError {
        skippedHistoryRecords++;
      }
    }
    records.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return List.unmodifiable(records);
  }

  /// Firebase push IDs encode creation time in their first eight base-64 chars.
  static DateTime? historyKeyTimestamp(String key) {
    const alphabet =
        '-0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ_abcdefghijklmnopqrstuvwxyz';
    if (key.length != 20 || key.split('').any((c) => !alphabet.contains(c))) {
      return null;
    }
    var ms = 0;
    for (final code in key.substring(0, 8).split('')) {
      ms = ms * 64 + alphabet.indexOf(code);
    }
    if (ms < 946684800000 || ms >= 4102444800000) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  // Temperature state is small; audit events are stored separately and retained.
  static const temperatureRoot = 'alerts/air_temperature';

  Future<Map<String, dynamic>> loadTemperatureState() async {
    final raw = await _get('$temperatureRoot/state');
    if (raw == null) return {};
    if (raw is! Map) {
      throw const FormatException('Invalid temperature alert state.');
    }
    return Map<String, dynamic>.from(raw);
  }

  Future<List<AlertModel>> fetchTemperatureAlerts({int limit = 50}) async {
    final raw = await _get('$temperatureRoot/events', {
      'orderBy': '"\$key"',
      'limitToLast': '$limit',
    });
    if (raw == null) return [];
    if (raw is! Map) {
      throw const FormatException('Invalid temperature alert history.');
    }
    return raw.entries
        .where((e) => e.value is Map)
        .map(
          (e) => AlertModel.fromJson(
            Map<String, dynamic>.from(e.value),
            e.key.toString(),
          ),
        )
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  Future<Uri> _authorizedAlertUri(String path) async {
    final uri = await _uri(path);
    if ((uri.queryParameters['auth'] ?? '').isEmpty) {
      throw StateError('Sign in is required to persist temperature alerts.');
    }
    return uri;
  }

  /// Canonical detector state/events belong to the backend. User credentials
  /// can only create scoped requests; an ETag never grants write permission.
  Future<Map<String, dynamic>> applyTemperatureOperation(
    TemperatureOperation operation, {
    TemperatureAlertConfig config = const TemperatureAlertConfig(),
  }) async {
    if (operation.kind == 'reading' || operation.kind == 'unavailable') {
      throw StateError('Canonical temperature detection is backend-owned.');
    }
    final uid = _uidProvider != null
        ? _uidProvider()
        : Firebase.apps.isEmpty
        ? null
        : FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      throw StateError('Sign in is required to submit alert requests.');
    }
    final kind = switch (operation.kind) {
      'acknowledge' => 'ack_requests',
      'presented' => 'presentation_requests',
      _ => throw ArgumentError('Unsupported alert operation'),
    };
    final id = operation.eventId;
    if (id == null || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id)) {
      throw ArgumentError('Invalid alert event ID');
    }
    final requestId =
        '${operation.at.microsecondsSinceEpoch}_${operation.priority}';
    final uri = await _authorizedAlertUri(
      '$temperatureRoot/$kind/$id/$uid/$requestId',
    );
    // Refresh request time on an offline retry; rules bound it to server time.
    final response = await _client
        .put(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'at': DateTime.now().millisecondsSinceEpoch,
            'priority': operation.priority ?? 1,
          }),
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      // A lost response may mean the immutable request already exists.
      final existing = await _get('$temperatureRoot/$kind/$id/$uid/$requestId');
      if (existing is! Map ||
          existing['priority'] != (operation.priority ?? 1)) {
        throw AlertSyncException(
          'request_denied_or_unavailable',
          response.statusCode,
        );
      }
    }
    return loadTemperatureState();
  }

  Future<List<AlertModel>> fetchSystemAlerts() async {
    final raw = await _get('alerts/events', {
      'orderBy': '"\$key"',
      'limitToLast': '100',
    });
    if (raw == null) return [];
    if (raw is! Map) {
      throw const FormatException('Invalid system alert history.');
    }
    return raw.entries
        .where((e) => e.value is Map)
        .map(
          (e) => AlertModel.fromJson(
            Map<String, dynamic>.from(e.value),
            e.key.toString(),
          ),
        )
        .toList();
  }

  /// Existing rules require the event and active projection to acknowledge
  /// together. Patch only the three allowed leaves; never rewrite an event.
  Future<void> acknowledgeSystemAlert(AlertModel event) async {
    final key = event.alertType;
    if (key == null || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(key)) return;
    final raw = await _get('alerts/events/${event.id}');
    if (raw is! Map) {
      throw const AlertSyncException('awaiting_backend_event', 404);
    }
    if (raw['isResolved'] == true || raw['isAcknowledged'] == true) return;
    final revision = (raw['revision'] as num?)?.toInt();
    if (revision == null) {
      throw const FormatException('System alert revision unavailable.');
    }
    final uri = await _authorizedAlertUri('alerts');
    final at = DateTime.now().millisecondsSinceEpoch;
    final patch = <String, dynamic>{};
    for (final path in ['events/${event.id}', 'system_state/active/$key']) {
      patch['$path/isAcknowledged'] = true;
      patch['$path/acknowledgedAt'] = at;
      // Presentation can increment the local revision independently. Rules
      // compare against the canonical revision, so read it before patching.
      patch['$path/revision'] = revision + 1;
    }
    final response = await _client
        .patch(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(patch),
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw StateError(
        'System acknowledgment failed (HTTP ${response.statusCode}).',
      );
    }
  }

  /// No exception text, URLs, query strings, bodies, tokens, or credentials.
  void logAlertSyncFailure(Object error) {
    final base = Uri.tryParse(firebaseDbUrl);
    debugPrint(
      'LettuceGuard alert sync: category=${error.runtimeType}; '
      'databaseHost=${base?.host}; device=$deviceId; '
      'signedIn=${_uidProvider != null ? _uidProvider() != null : Firebase.apps.isNotEmpty && FirebaseAuth.instance.currentUser != null}; '
      'canonicalWriter=backend; clientWrites=requests_only; '
      'httpStatus=${error is AlertSyncException ? error.httpStatus : 'unavailable'}',
    );
  }

  Future<bool> pushAlert(AlertModel alert) async {
    try {
      final response = await _client
          .post(
            await _uri('alerts'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(alert.toJson()),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  String _sanitizeAiKey(String key) =>
      key.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  /// Saves an AI interpretation report under `/devices/{deviceId}/ai_interpretations/{key}`.
  Future<bool> saveAiInterpretation(
    String periodKey,
    AiInterpretationResult result,
  ) async {
    try {
      final safeKey = _sanitizeAiKey(periodKey);
      final response = await _client
          .put(
            await _uri('ai_interpretations/$safeKey'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(result.toJson()),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Loads previously saved AI interpretations from Firebase RTDB.
  Future<Map<String, AiInterpretationResult>> fetchAiInterpretations() async {
    try {
      final raw = await _get('ai_interpretations');
      if (raw is! Map) return {};
      final results = <String, AiInterpretationResult>{};
      for (final entry in raw.entries) {
        if (entry.value is Map) {
          results[entry.key.toString()] = AiInterpretationResult.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        }
      }
      return results;
    } catch (_) {
      return {};
    }
  }

  void dispose() {
    _disposed = true;
    _pollingTimer?.cancel();
    _sensorStreamController?.close();
    _client.close();
  }
}
