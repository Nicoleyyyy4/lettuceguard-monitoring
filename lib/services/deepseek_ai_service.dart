import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/alert_model.dart';
import '../models/sensor_model.dart';
import '../utils/constants.dart';

/// Structured hydroponic AI interpretation returned by DeepSeek.
class AiInterpretationResult {
  final String overallStatus; // Optimal, Attention Needed, Critical
  final String summary;
  final List<String> keyFindings;
  final List<String> recommendations;
  final String model;
  final DateTime generatedAt;
  final int? totalTokens;

  const AiInterpretationResult({
    required this.overallStatus,
    required this.summary,
    required this.keyFindings,
    required this.recommendations,
    required this.model,
    required this.generatedAt,
    this.totalTokens,
  });

  Map<String, dynamic> toJson() {
    return {
      'overallStatus': overallStatus,
      'summary': summary,
      'keyFindings': keyFindings,
      'recommendations': recommendations,
      'model': model,
      'generatedAt': generatedAt.millisecondsSinceEpoch,
      if (totalTokens != null) 'totalTokens': totalTokens,
    };
  }

  factory AiInterpretationResult.fromJson(Map<String, dynamic> json) {
    final tsRaw = json['generatedAt'];
    final generatedAt = tsRaw is num
        ? DateTime.fromMillisecondsSinceEpoch(tsRaw.toInt())
        : (tsRaw is String ? DateTime.tryParse(tsRaw) : null) ?? DateTime.now();
    final rawSummary = (json['summary']?.toString() ?? '').trim();
    final findings = _parseStringList(json['keyFindings']);
    final recommendations = _parseStringList(json['recommendations']);
    final model = json['model']?.toString() ?? DeepSeekAiService.defaultModel;
    final totalTokens = json['totalTokens'] is num
        ? (json['totalTokens'] as num).toInt()
        : null;

    // Auto-repair any previously saved record where raw JSON landed in summary.
    if (findings.isEmpty &&
        recommendations.isEmpty &&
        rawSummary.contains('{') &&
        rawSummary.contains('summary')) {
      return AiInterpretationResult.fromContent(
        rawSummary,
        model: model,
        generatedAt: generatedAt,
        totalTokens: totalTokens,
      );
    }

    return AiInterpretationResult(
      overallStatus: _normalizeStatus(json['overallStatus']?.toString()),
      summary: rawSummary,
      keyFindings: findings,
      recommendations: recommendations,
      model: model,
      generatedAt: generatedAt,
      totalTokens: totalTokens,
    );
  }

  factory AiInterpretationResult.fromContent(
    String rawContent, {
    required String model,
    DateTime? generatedAt,
    int? totalTokens,
  }) {
    final timestamp = generatedAt ?? DateTime.now();
    final cleaned = _stripMarkdownFences(rawContent).trim();

    // 1. Try direct JSON decode, or outermost {...} slice if wrapped in prose.
    final candidates = <String>[cleaned];
    final firstBrace = cleaned.indexOf('{');
    final lastBrace = cleaned.lastIndexOf('}');
    if (firstBrace != -1 && lastBrace > firstBrace) {
      candidates.add(cleaned.substring(firstBrace, lastBrace + 1));
    }

    for (final candidate in candidates) {
      final sanitized = candidate
          .replaceAll('\r', ' ')
          .replaceAll('\n', ' ')
          .replaceAll('“', '"')
          .replaceAll('”', '"');
      for (final attempt in [candidate, sanitized]) {
        try {
          final decoded = jsonDecode(attempt);
          if (decoded is Map<String, dynamic>) {
            final status = _normalizeStatus(
              decoded['overallStatus']?.toString(),
            );
            final summary = (decoded['summary']?.toString() ?? '').trim();
            final findings = _parseStringList(decoded['keyFindings']);
            final recommendations = _parseStringList(
              decoded['recommendations'],
            );

            if (summary.isNotEmpty ||
                findings.isNotEmpty ||
                recommendations.isNotEmpty) {
              return AiInterpretationResult(
                overallStatus: status,
                summary: summary.isNotEmpty
                    ? summary
                    : 'Analysis of the hydroponic telemetry is complete.',
                keyFindings: findings,
                recommendations: recommendations,
                model: model,
                generatedAt: timestamp,
                totalTokens: totalTokens,
              );
            }
          }
        } catch (_) {
          // Try next candidate or regex extraction below.
        }
      }
    }

    // 2. Regex fallback so raw JSON keys are never shown to the user.
    final statusMatch = RegExp(
      r'"overallStatus"\s*:\s*"([^"]+)"',
    ).firstMatch(cleaned);
    final summaryMatch = RegExp(
      r'"summary"\s*:\s*"((?:[^"\\]|\\.)*)"',
      dotAll: true,
    ).firstMatch(cleaned);
    final findings = _extractJsonArrayStrings(cleaned, 'keyFindings');
    final recommendations = _extractJsonArrayStrings(
      cleaned,
      'recommendations',
    );
    if (summaryMatch != null ||
        findings.isNotEmpty ||
        recommendations.isNotEmpty) {
      final extractedSummary = (summaryMatch?.group(1) ?? '')
          .replaceAll(r'\"', '"')
          .replaceAll(r'\n', ' ')
          .trim();
      return AiInterpretationResult(
        overallStatus: _normalizeStatus(statusMatch?.group(1)),
        summary: extractedSummary.isNotEmpty
            ? extractedSummary
            : 'Analysis of the hydroponic telemetry is complete.',
        keyFindings: findings,
        recommendations: recommendations,
        model: model,
        generatedAt: timestamp,
        totalTokens: totalTokens,
      );
    }

    return AiInterpretationResult(
      overallStatus: 'Attention Needed',
      summary: cleaned.isNotEmpty
          ? cleaned
          : 'No interpretation text returned.',
      keyFindings: const [],
      recommendations: const [],
      model: model,
      generatedAt: timestamp,
      totalTokens: totalTokens,
    );
  }

  static List<String> _extractJsonArrayStrings(String source, String key) {
    final arrayMatch = RegExp(
      '"$key"\\s*:\\s*\\[([^\\]]*)\\]',
      dotAll: true,
    ).firstMatch(source);
    if (arrayMatch == null) return const [];
    final body = arrayMatch.group(1) ?? '';
    return RegExp(r'"((?:[^"\\]|\\.)*)"')
        .allMatches(body)
        .map(
          (m) => (m.group(1) ?? '')
              .replaceAll(r'\"', '"')
              .replaceAll(r'\n', ' ')
              .trim(),
        )
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static String _stripMarkdownFences(String text) {
    final trimmed = text.trim();
    if (!trimmed.startsWith('```')) return trimmed;
    final firstNewline = trimmed.indexOf('\n');
    if (firstNewline == -1) return trimmed;
    var body = trimmed.substring(firstNewline + 1);
    if (body.trimRight().endsWith('```')) {
      final lastFence = body.lastIndexOf('```');
      body = body.substring(0, lastFence);
    }
    return body.trim();
  }

  static String _normalizeStatus(String? raw) {
    final lower = (raw ?? '').trim().toLowerCase();
    if (lower.contains('crit') || lower.contains('emerg') || lower == 'error') {
      return 'Critical';
    }
    if (lower.contains('opt') || lower == 'ok' || lower == 'healthy') {
      return 'Optimal';
    }
    return 'Attention Needed';
  }

  static List<String> _parseStringList(Object? value) {
    if (value is List) {
      return value
          .map((item) => item.toString().trim())
          .where((item) => item.isNotEmpty)
          .toList();
    }
    return const [];
  }
}

/// Exception thrown when DeepSeek AI interpretation fails.
class DeepSeekAiException implements Exception {
  final String message;
  final int? statusCode;

  const DeepSeekAiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// Client for DeepSeek's OpenAI-compatible Chat Completions API.
class DeepSeekAiService {
  static const String baseUrl = 'https://api.deepseek.com';
  static const String chatCompletionsPath = '/chat/completions';
  static const String defaultModel = 'deepseek-flash';
  static const List<String> supportedModels = [
    'deepseek-flash',
    'deepseek-v4-pro',
  ];

  /// Optional compile-time API key: `--dart-define=DEEPSEEK_API_KEY=sk-...`
  static const String envApiKey = String.fromEnvironment('DEEPSEEK_API_KEY');

  /// Optional deployed backend proxy URL: `--dart-define=DEEPSEEK_PROXY_URL=https://...`
  static const String envProxyUrl = String.fromEnvironment('DEEPSEEK_PROXY_URL');

  final http.Client _client;
  final Duration timeout;
  final DateTime Function() _clock;
  final String proxyUrl;
  final Future<String?> Function()? _authTokenProvider;

  DeepSeekAiService({
    http.Client? client,
    this.timeout = const Duration(seconds: 45),
    DateTime Function()? clock,
    this.proxyUrl = envProxyUrl,
    Future<String?> Function()? authTokenProvider,
  }) : _client = client ?? http.Client(),
       _clock = clock ?? DateTime.now,
       _authTokenProvider = authTokenProvider;

  bool get usesProxy => proxyUrl.trim().isNotEmpty;

  Uri get endpoint => usesProxy
      ? Uri.parse(proxyUrl.trim())
      : Uri.parse('$baseUrl$chatCompletionsPath');

  /// Builds a grounded telemetry snapshot map for the prompt.
  Map<String, dynamic> buildTelemetryContext({
    required SensorData currentData,
    List<SensorData> history = const [],
    List<AlertModel> alerts = const [],
    bool isDemoMode = false,
    int? growDay,
    int? daysToHarvest,
  }) {
    String fmt(double value, int decimals, String unit) =>
        value.isFinite ? '${value.toStringAsFixed(decimals)} $unit' : 'N/A';

    final activeFaults = <String>[
      if (currentData.dht22Error) LettuceGuardConstants.errDht22,
      if (currentData.ds18b20Error) LettuceGuardConstants.errDs18b20,
      if (currentData.phError) LettuceGuardConstants.errPhSensor,
      if (currentData.ultrasonicError) LettuceGuardConstants.errUltrasonic,
      if (currentData.tdsError) LettuceGuardConstants.errTdsSensor,
      if (currentData.adcSaturation) LettuceGuardConstants.errAdcSaturation,
      if (currentData.phUncalibrated) 'pH SENSOR UNCALIBRATED',
    ];

    final unresolvedAlerts = alerts
        .where((a) => !a.isResolved)
        .take(5)
        .map(
          (a) => {
            'title': a.title,
            'severity': a.severity.name,
            'source': a.sensorSource,
            'message': a.message,
          },
        )
        .toList();

    Map<String, dynamic>? recentTrend;
    final validHistory = history
        .where((item) => item.hasValidTimestamp)
        .toList();
    if (validHistory.length >= 2) {
      final oldest = validHistory.first;
      final newest = validHistory.last;
      double? delta(double a, double b) =>
          (a.isFinite && b.isFinite) ? double.parse((b - a).toStringAsFixed(2)) : null;
      recentTrend = {
        'sampleCount': validHistory.length,
        'airTempDeltaC': delta(oldest.airTemperature, newest.airTemperature),
        'humidityDeltaPct': delta(oldest.airHumidity, newest.airHumidity),
        'waterTempDeltaC': delta(
          oldest.waterTemperature,
          newest.waterTemperature,
        ),
        'phDelta': delta(oldest.ph, newest.ph),
        'tdsDeltaPpm': delta(oldest.tds, newest.tds),
        'waterLevelDeltaPct': delta(oldest.waterLevelPct, newest.waterLevelPct),
      };
    }

    return {
      'mode': isDemoMode ? 'demo_simulation' : 'live_production',
      'systemStatus': currentData.calculatedStatus,
      'timestamp': currentData.hasValidTimestamp
          ? currentData.timestamp.toIso8601String()
          : 'unavailable',
      'readings': {
        'airTemperature': fmt(currentData.airTemperature, 1, '°C'),
        'airHumidity': fmt(currentData.airHumidity, 1, '%'),
        'waterTemperature': fmt(currentData.waterTemperature, 1, '°C'),
        'ph': currentData.ph.isFinite ? currentData.ph.toStringAsFixed(2) : 'N/A',
        'tds': fmt(currentData.tds, 0, 'ppm'),
        'waterLevelPct': fmt(currentData.waterLevelPct, 1, '%'),
        'waterLevelDistanceCm': fmt(currentData.waterLevelCm, 1, 'cm'),
        'reservoirDepthCm': fmt(currentData.reservoirDepthCm, 1, 'cm'),
        'waterPumpActive': currentData.waterPumpActive,
        'waterPumpReason': currentData.waterPumpReason,
      },
      'targetRanges': {
        'airTemperatureC':
            '${LettuceGuardConstants.minAirTemp}-${LettuceGuardConstants.maxAirTemp}',
        'airHumidityPct':
            '${LettuceGuardConstants.minAirHumidity}-${LettuceGuardConstants.maxAirHumidity}',
        'waterTemperatureC':
            '${LettuceGuardConstants.minWaterTemp}-${LettuceGuardConstants.maxWaterTemp}',
        'ph': '${LettuceGuardConstants.minPh}-${LettuceGuardConstants.maxPh}',
        'tdsPpm':
            '${LettuceGuardConstants.minTds.toStringAsFixed(0)}-${LettuceGuardConstants.maxTds.toStringAsFixed(0)}',
        'minWaterLevelPct': LettuceGuardConstants.minWaterLevelPct,
      },
      'hardwareFaults': activeFaults,
      'unresolvedAlerts': unresolvedAlerts,
      if (growDay != null)
        'harvestCycle': {
          'growDay': growDay,
          'estimatedDaysToHarvest': daysToHarvest ?? 0,
        },
      if (recentTrend != null) 'recentTrend': recentTrend,
    };
  }

  /// Builds a grounded summary of historical Firebase records for a date/period.
  Map<String, dynamic> buildHistoryContext({
    required List<SensorData> records,
    required String periodLabel,
  }) {
    final valid = records.where((r) => r.hasValidTimestamp).toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    Map<String, dynamic>? stats(Iterable<double> values, int decimals) {
      final list = values.where((v) => v.isFinite).toList();
      if (list.isEmpty) return null;
      list.sort();
      final sum = list.reduce((a, b) => a + b);
      return {
        'min': double.parse(list.first.toStringAsFixed(decimals)),
        'avg': double.parse((sum / list.length).toStringAsFixed(decimals)),
        'max': double.parse(list.last.toStringAsFixed(decimals)),
        'count': list.length,
      };
    }

    // Pick up to 8 evenly spaced chronological samples so the model sees progression.
    final sampled = <Map<String, dynamic>>[];
    if (valid.isNotEmpty) {
      final step = valid.length <= 8 ? 1 : (valid.length - 1) / 7;
      final indices = <int>{};
      for (var i = 0; i < (valid.length <= 8 ? valid.length : 8); i++) {
        indices.add((i * step).round().clamp(0, valid.length - 1));
      }
      final sortedIndices = indices.toList()..sort();
      for (final idx in sortedIndices) {
        final r = valid[idx];
        sampled.add({
          'time': r.timestamp.toIso8601String(),
          'airTempC': r.airTemperature.isFinite
              ? double.parse(r.airTemperature.toStringAsFixed(1))
              : null,
          'humidityPct': r.airHumidity.isFinite
              ? double.parse(r.airHumidity.toStringAsFixed(1))
              : null,
          'waterTempC': r.waterTemperature.isFinite
              ? double.parse(r.waterTemperature.toStringAsFixed(1))
              : null,
          'ph': r.ph.isFinite ? double.parse(r.ph.toStringAsFixed(2)) : null,
          'tdsPpm': r.hasValidTds ? r.tds.round() : null,
          'waterLevelPct': r.waterLevelPct.isFinite
              ? double.parse(r.waterLevelPct.toStringAsFixed(1))
              : null,
          'status': r.calculatedStatus,
        });
      }
    }

    return {
      'periodLabel': periodLabel,
      'recordCount': valid.length,
      'startTime': valid.isNotEmpty
          ? valid.first.timestamp.toIso8601String()
          : null,
      'endTime': valid.isNotEmpty
          ? valid.last.timestamp.toIso8601String()
          : null,
      'summaryStats': {
        'airTemperatureC': stats(
          valid.where((r) => r.hasValidAirTemperature).map((r) => r.airTemperature),
          1,
        ),
        'airHumidityPct': stats(
          valid.where((r) => !r.dht22Error).map((r) => r.airHumidity),
          1,
        ),
        'waterTemperatureC': stats(
          valid.where((r) => !r.ds18b20Error).map((r) => r.waterTemperature),
          1,
        ),
        'ph': stats(
          valid.where((r) => !r.phError && !r.adcSaturation).map((r) => r.ph),
          2,
        ),
        'tdsPpm': stats(
          valid.where((r) => r.hasValidTds).map((r) => r.tds),
          0,
        ),
        'waterLevelPct': stats(
          valid.where((r) => !r.ultrasonicError).map((r) => r.waterLevelPct),
          1,
        ),
      },
      'outOfRangeCounts': {
        'airTemp': valid.where((r) => r.isAirTempOutOfRange).length,
        'airHumidity': valid.where((r) => r.isAirHumidityOutOfRange).length,
        'waterTemp': valid.where((r) => r.isWaterTempOutOfRange).length,
        'ph': valid.where((r) => r.isPhOutOfRange).length,
        'tds': valid.where((r) => r.isTdsOutOfRange).length,
        'lowWaterLevel': valid.where((r) => r.isWaterLevelLow).length,
        'sensorFaults': valid.where((r) => r.hasSensorError).length,
      },
      'targetRanges': {
        'airTemperatureC':
            '${LettuceGuardConstants.minAirTemp}-${LettuceGuardConstants.maxAirTemp}',
        'airHumidityPct':
            '${LettuceGuardConstants.minAirHumidity}-${LettuceGuardConstants.maxAirHumidity}',
        'waterTemperatureC':
            '${LettuceGuardConstants.minWaterTemp}-${LettuceGuardConstants.maxWaterTemp}',
        'ph': '${LettuceGuardConstants.minPh}-${LettuceGuardConstants.maxPh}',
        'tdsPpm':
            '${LettuceGuardConstants.minTds.toStringAsFixed(0)}-${LettuceGuardConstants.maxTds.toStringAsFixed(0)}',
        'minWaterLevelPct': LettuceGuardConstants.minWaterLevelPct,
      },
      'sampledProgression': sampled,
    };
  }

  /// Computes early-vs-late drift metrics and requests a 7-day or 30-day trend & harvest forecast.
  Future<AiInterpretationResult> predictTrendHorizon({
    required String apiKey,
    required List<SensorData> records,
    required String horizon, // '7_days' or '30_days'
    int? growDay,
    int? daysToHarvest,
    String model = defaultModel,
  }) async {
    final trimmedKey = apiKey.trim();
    if (!usesProxy && trimmedKey.isEmpty) {
      throw const DeepSeekAiException(
        'DeepSeek API key is not configured.',
      );
    }
    if (records.isEmpty) {
      throw const DeepSeekAiException(
        'No historical records available yet to generate a trend forecast.',
      );
    }

    final isMonthly = horizon == '30_days';
    final horizonLabel = isMonthly ? '30-Day (Monthly)' : '7-Day (Weekly)';
    final valid = records.where((r) => r.hasValidTimestamp).toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

    final spanHours = valid.length >= 2
        ? valid.last.timestamp.difference(valid.first.timestamp).inMinutes /
              60.0
        : 0.0;

    Map<String, dynamic>? driftOf(
      double Function(SensorData) selector,
      bool Function(SensorData) isValid,
      int decimals,
    ) {
      final filtered = valid
          .where((r) => isValid(r) && selector(r).isFinite)
          .map(selector)
          .toList();
      if (filtered.length < 2) return null;
      final split = (filtered.length / 2).floor().clamp(1, filtered.length - 1);
      final early = filtered.sublist(0, split);
      final late = filtered.sublist(split);
      final earlyAvg = early.reduce((a, b) => a + b) / early.length;
      final lateAvg = late.reduce((a, b) => a + b) / late.length;
      final delta = lateAvg - earlyAvg;
      return {
        'earlyAvg': double.parse(earlyAvg.toStringAsFixed(decimals)),
        'lateAvg': double.parse(lateAvg.toStringAsFixed(decimals)),
        'shift': double.parse(delta.toStringAsFixed(decimals)),
        'direction': delta.abs() < 0.05
            ? 'stable'
            : (delta > 0 ? 'rising' : 'falling'),
      };
    }

    final historyContext = buildHistoryContext(
      records: valid,
      periodLabel: horizonLabel,
    );

    final forecastPayload = {
      ...historyContext,
      'forecastHorizon': horizonLabel,
      'observedSpanHours': double.parse(spanHours.toStringAsFixed(1)),
      if (growDay != null)
        'harvestCycle': {
          'growDay': growDay,
          'estimatedDaysToHarvest': daysToHarvest ?? 0,
        },
      'trendDrift': {
        'airTemperatureC': driftOf(
          (r) => r.airTemperature,
          (r) => r.hasValidAirTemperature,
          2,
        ),
        'airHumidityPct': driftOf(
          (r) => r.airHumidity,
          (r) => !r.dht22Error,
          1,
        ),
        'waterTemperatureC': driftOf(
          (r) => r.waterTemperature,
          (r) => !r.ds18b20Error,
          2,
        ),
        'ph': driftOf(
          (r) => r.ph,
          (r) => !r.phError && !r.adcSaturation,
          2,
        ),
        'tdsPpm': driftOf(
          (r) => r.tds,
          (r) => r.hasValidTds,
          0,
        ),
        'waterLevelPct': driftOf(
          (r) => r.waterLevelPct,
          (r) => !r.ultrasonicError,
          1,
        ),
      },
    };

    final requestBody = {
      'model': model,
      'temperature': 0.3,
      'max_tokens': 1500,
      'response_format': {'type': 'json_object'},
      'messages': [
        {
          'role': 'system',
          'content':
              'You are LettuceGuard AI, an expert hydroponic lettuce agronomy forecaster. '
              'Analyze what is currently happening in the historical telemetry trend (rising, falling, or stable drift) '
              'and provide a grounded $horizonLabel outlook for the hydroponic lettuce crop. '
              'If the observedSpanHours is short compared to the forecast horizon, mention that projection assumes current trends continue. '
              'Focus on practical risks and harvest predictive analytics: estimated harvest readiness/quality, leaf crispness, pH drift, nutrient/TDS accumulation or depletion, water/air heat stress, tip-burn/bolting risk, and reservoir refill cadence. '
              'Respond ONLY with a valid JSON object with keys: '
              '"overallStatus" (one of "Optimal", "Attention Needed", "Critical"), '
              '"summary" (2-4 clear sentences explaining what is happening in the trend and the $horizonLabel outlook), '
              '"keyFindings" (array of 3-4 concise bullet strings describing observed trend directions and projected $horizonLabel impacts), '
              '"recommendations" (array of 3-4 concrete preventive actions for the upcoming ${isMonthly ? 'month' : 'week'}).',
        },
        {
          'role': 'user',
          'content':
              'Explain what is happening in this trend and generate a $horizonLabel forecast:\n${jsonEncode(forecastPayload)}',
        },
      ],
    };

    return _sendCompletionRequest(
      trimmedKey: trimmedKey,
      model: model,
      requestBody: requestBody,
    );
  }

  /// Sends a historical Firebase telemetry period to DeepSeek for trend interpretation.
  Future<AiInterpretationResult> interpretHistoryPeriod({
    required String apiKey,
    required List<SensorData> records,
    required String periodLabel,
    String model = defaultModel,
  }) async {
    final trimmedKey = apiKey.trim();
    if (!usesProxy && trimmedKey.isEmpty) {
      throw const DeepSeekAiException(
        'DeepSeek API key is not configured.',
      );
    }
    if (records.isEmpty) {
      throw const DeepSeekAiException(
        'No historical records available to interpret for this period.',
      );
    }

    final context = buildHistoryContext(
      records: records,
      periodLabel: periodLabel,
    );

    final requestBody = {
      'model': model,
      'temperature': 0.3,
      'max_tokens': 1500,
      'response_format': {'type': 'json_object'},
      'messages': [
        {
          'role': 'system',
          'content':
              'You are LettuceGuard AI, an expert hydroponic lettuce agronomy and IoT diagnostics assistant. '
              'Interpret the provided HISTORICAL hydroponic dataset strictly based on the statistics and samples given. '
              'Highlight stability, drift, recurring out-of-range episodes, and any sensor faults over the period. '
              'Respond ONLY with a valid JSON object with keys: '
              '"overallStatus" (one of "Optimal", "Attention Needed", "Critical"), '
              '"summary" (2-3 clear sentences summarizing crop conditions across this period), '
              '"keyFindings" (array of 2-4 concise bullet strings citing exact min/avg/max or trends), '
              '"recommendations" (array of 2-4 concrete, prioritized actions for the grower).',
        },
        {
          'role': 'user',
          'content':
              'Interpret this LettuceGuard historical dataset for "$periodLabel":\n${jsonEncode(context)}',
        },
      ],
    };

    return _sendCompletionRequest(
      trimmedKey: trimmedKey,
      model: model,
      requestBody: requestBody,
    );
  }

  /// Sends the current hydroponic readings to DeepSeek and parses the interpretation.
  Future<AiInterpretationResult> interpretSensorData({
    required String apiKey,
    required SensorData currentData,
    List<SensorData> history = const [],
    List<AlertModel> alerts = const [],
    bool isDemoMode = false,
    int? growDay,
    int? daysToHarvest,
    String model = defaultModel,
  }) async {
    final trimmedKey = apiKey.trim();
    if (!usesProxy && trimmedKey.isEmpty) {
      throw const DeepSeekAiException(
        'DeepSeek API key is not configured.',
      );
    }

    final telemetry = buildTelemetryContext(
      currentData: currentData,
      history: history,
      alerts: alerts,
      isDemoMode: isDemoMode,
      growDay: growDay,
      daysToHarvest: daysToHarvest,
    );

    final requestBody = {
      'model': model,
      'temperature': 0.3,
      'max_tokens': 1500,
      'response_format': {'type': 'json_object'},
      'messages': [
        {
          'role': 'system',
          'content':
              'You are LettuceGuard AI, an expert hydroponic lettuce agronomy and IoT diagnostics assistant. '
              'Interpret the provided hydroponic sensor readings strictly based on the data given. '
              'Never invent values for N/A or faulted sensors. Distinguish hardware sensor faults from agronomic issues. '
              'Respond ONLY with a valid JSON object with keys: '
              '"overallStatus" (one of "Optimal", "Attention Needed", "Critical"), '
              '"summary" (2-3 clear sentences explaining plant health and system condition), '
              '"keyFindings" (array of 2-4 concise bullet strings citing exact readings), '
              '"recommendations" (array of 2-4 concrete, prioritized action strings for the grower).',
        },
        {
          'role': 'user',
          'content':
              'Interpret this LettuceGuard hydroponic telemetry snapshot:\n${jsonEncode(telemetry)}',
        },
      ],
    };

    return _sendCompletionRequest(
      trimmedKey: trimmedKey,
      model: model,
      requestBody: requestBody,
    );
  }

  Future<AiInterpretationResult> _sendCompletionRequest({
    required String trimmedKey,
    required String model,
    required Map<String, dynamic> requestBody,
  }) async {

    http.Response response;
    try {
      final headers = <String, String>{'Content-Type': 'application/json'};
      if (usesProxy) {
        final idToken = _authTokenProvider != null
            ? await _authTokenProvider()
            : null;
        if (idToken != null && idToken.isNotEmpty) {
          headers['Authorization'] = 'Bearer $idToken';
        }
      } else {
        headers['Authorization'] = 'Bearer $trimmedKey';
      }

      response = await _client
          .post(
            endpoint,
            headers: headers,
            body: jsonEncode(requestBody),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const DeepSeekAiException(
        'DeepSeek request timed out. Please try again.',
      );
    } catch (error) {
      throw DeepSeekAiException(
        'Could not reach DeepSeek API: $error',
      );
    }

    if (response.statusCode != 200) {
      final detail = _extractErrorMessage(response.body);
      if (response.statusCode == 401) {
        throw const DeepSeekAiException(
          'Invalid DeepSeek API key (401). Check your key in Settings.',
          statusCode: 401,
        );
      }
      if (response.statusCode == 402) {
        throw const DeepSeekAiException(
          'Insufficient DeepSeek balance (402). Top up your DeepSeek account.',
          statusCode: 402,
        );
      }
      if (response.statusCode == 429) {
        throw const DeepSeekAiException(
          'DeepSeek rate limit reached (429). Please wait a moment and retry.',
          statusCode: 429,
        );
      }
      throw DeepSeekAiException(
        'DeepSeek API error (${response.statusCode}): $detail',
        statusCode: response.statusCode,
      );
    }

    try {
      final payload = jsonDecode(response.body);
      if (payload is! Map<String, dynamic>) {
        throw const DeepSeekAiException('Unexpected response format from DeepSeek.');
      }
      final choices = payload['choices'];
      if (choices is! List || choices.isEmpty) {
        throw const DeepSeekAiException('DeepSeek returned no choices.');
      }
      final firstChoice = choices.first;
      final message = firstChoice is Map ? firstChoice['message'] : null;
      final content = message is Map ? message['content']?.toString() ?? '' : '';
      final usage = payload['usage'];
      final totalTokens = usage is Map && usage['total_tokens'] is num
          ? (usage['total_tokens'] as num).toInt()
          : null;
      final returnedModel = payload['model']?.toString() ?? model;

      return AiInterpretationResult.fromContent(
        content,
        model: returnedModel,
        generatedAt: _clock(),
        totalTokens: totalTokens,
      );
    } on DeepSeekAiException {
      rethrow;
    } catch (error) {
      throw DeepSeekAiException('Failed to parse DeepSeek response: $error');
    }
  }

  String _extractErrorMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        final msg = decoded['error']['message']?.toString();
        if (msg != null && msg.isNotEmpty) return msg;
      }
    } catch (_) {}
    final trimmed = body.trim();
    return trimmed.isEmpty ? 'Unknown error' : trimmed;
  }

  void dispose() {
    _client.close();
  }
}
