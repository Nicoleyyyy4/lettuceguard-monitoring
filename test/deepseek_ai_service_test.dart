import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lettuceguard/models/sensor_model.dart';
import 'package:lettuceguard/providers/sensor_provider.dart';
import 'package:lettuceguard/services/deepseek_ai_service.dart';

void main() {
  group('DeepSeekAiService', () {
    test('builds telemetry context with readings, ranges, and faults', () {
      final service = DeepSeekAiService();
      final data = SensorData.mock(
        airTemp: 28.4,
        humidity: 58.0,
        waterTemp: 23.5,
        phValue: 6.8,
        tdsValue: 900.0,
        levelPct: 40.0,
        dht22Err: false,
        ds18b20Err: true,
      );

      final ctx = service.buildTelemetryContext(
        currentData: data,
        isDemoMode: true,
      );

      expect(ctx['mode'], 'demo_simulation');
      expect(ctx['readings']['airTemperature'], '28.4 °C');
      expect(ctx['readings']['ph'], '6.80');
      expect(ctx['hardwareFaults'], contains('DS18B20 SENSOR ERROR'));
      service.dispose();
    });

    test('parses structured JSON interpretation from DeepSeek response', () async {
      late http.Request capturedRequest;
      final client = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
          jsonEncode({
            'model': 'deepseek-flash',
            'usage': {'total_tokens': 245},
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'overallStatus': 'Attention Needed',
                    'summary':
                        'Air temperature is slightly elevated at 28.0 °C while nutrients and pH remain balanced.',
                    'keyFindings': [
                      'Air temperature (28.0 °C) is above the 18-26 °C target.',
                      'pH (6.10) and TDS (720 ppm) are within optimal range.',
                    ],
                    'recommendations': [
                      'Increase greenhouse ventilation or shade to lower air temp.',
                    ],
                  }),
                },
              },
            ],
          }),
          200,
        );
      });

      final service = DeepSeekAiService(
        client: client,
        clock: () => DateTime(2026, 12, 3, 9, 15),
      );

      final result = await service.interpretSensorData(
        apiKey: 'sk-test-key',
        currentData: SensorData.mock(airTemp: 28.0),
      );

      expect(capturedRequest.url.toString(), 'https://api.deepseek.com/chat/completions');
      expect(capturedRequest.headers['Authorization'], 'Bearer sk-test-key');
      final body = jsonDecode(capturedRequest.body) as Map<String, dynamic>;
      expect(body['model'], 'deepseek-flash');

      expect(result.overallStatus, 'Attention Needed');
      expect(result.summary, contains('28.0 °C'));
      expect(result.keyFindings.length, 2);
      expect(result.recommendations.length, 1);
      expect(result.totalTokens, 245);
      expect(result.model, 'deepseek-flash');
      service.dispose();
    });

    test('parses markdown-fenced JSON content gracefully', () {
      final result = AiInterpretationResult.fromContent(
        '```json\n{"overallStatus":"Optimal","summary":"All metrics healthy.","keyFindings":["pH 6.0"],"recommendations":["Keep monitoring."]}\n```',
        model: 'deepseek-flash',
      );
      expect(result.overallStatus, 'Optimal');
      expect(result.summary, 'All metrics healthy.');
      expect(result.keyFindings, ['pH 6.0']);
      expect(result.recommendations, ['Keep monitoring.']);
    });

    test('throws helpful error when API key is empty', () async {
      final service = DeepSeekAiService();
      await expectLater(
        service.interpretSensorData(
          apiKey: '   ',
          currentData: SensorData.mock(),
        ),
        throwsA(
          isA<DeepSeekAiException>().having(
            (e) => e.message,
            'message',
            contains('not configured'),
          ),
        ),
      );
      service.dispose();
    });

    test('maps 401 and 402 responses to clear DeepSeekAiException', () async {
      final client401 = MockClient((_) async => http.Response('{}', 401));
      final service401 = DeepSeekAiService(client: client401);
      await expectLater(
        service401.interpretSensorData(
          apiKey: 'sk-bad',
          currentData: SensorData.mock(),
        ),
        throwsA(
          isA<DeepSeekAiException>().having((e) => e.statusCode, 'code', 401),
        ),
      );
      service401.dispose();

      final client402 = MockClient((_) async => http.Response('{}', 402));
      final service402 = DeepSeekAiService(client: client402);
      await expectLater(
        service402.interpretSensorData(
          apiKey: 'sk-empty-balance',
          currentData: SensorData.mock(),
        ),
        throwsA(
          isA<DeepSeekAiException>().having((e) => e.statusCode, 'code', 402),
        ),
      );
      service402.dispose();
    });

    test('SensorProvider updates aiInterpretation state on request', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'model': 'deepseek-flash',
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'overallStatus': 'Optimal',
                    'summary': 'Hydroponic lettuce conditions are optimal.',
                    'keyFindings': ['All parameters within target range.'],
                    'recommendations': ['Maintain current dosing schedule.'],
                  }),
                },
              },
            ],
          }),
          200,
        ),
      );

      final provider = SensorProvider(
        deepSeekService: DeepSeekAiService(client: client),
        initialDeepSeekApiKey: 'sk-provider-test',
        initialDemoMode: true,
      );

      expect(provider.hasDeepSeekApiKey, isTrue);
      await provider.requestAiInterpretation();

      expect(provider.isAiLoading, isFalse);
      expect(provider.aiError, isNull);
      expect(provider.aiInterpretation?.overallStatus, 'Optimal');
      expect(
        provider.aiInterpretation?.summary,
        'Hydroponic lettuce conditions are optimal.',
      );

      await provider.requestHistoryAiInterpretation(
        records: [
          SensorData.mock(airTemp: 24.0, phValue: 6.0),
          SensorData.mock(airTemp: 25.5, phValue: 6.2),
        ],
        periodLabel: 'Yesterday',
      );

      expect(provider.isHistoryAiLoading, isFalse);
      expect(provider.historyAiError, isNull);
      expect(provider.historyAiPeriodLabel, 'Yesterday');
      expect(provider.historyAiInterpretation?.overallStatus, 'Optimal');

      provider.dispose();
    });
  });
}
