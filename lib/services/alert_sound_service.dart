import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/alert_model.dart';
import '../models/sensor_model.dart';
import '../utils/constants.dart';

abstract class AlertAudioOutput {
  Future<void> play(AlertSeverity severity);
  Future<void> stop();
}

class AndroidAlertAudioOutput implements AlertAudioOutput {
  static const channel = MethodChannel('lettuceguard/alert_audio');
  @override
  Future<void> play(AlertSeverity severity) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await channel.invokeMethod<void>('play', {'severity': severity.name});
  }

  @override
  Future<void> stop() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await channel.invokeMethod<void>('stop');
  }
}

/// One foreground audio owner. History/network failures never gate this service.
/// Only the provider's confirmed events, backed by fresh real measurements, enter.
class AlertSoundService {
  AlertSoundService({AlertAudioOutput? output, DateTime Function()? clock})
    : _output = output ?? AndroidAlertAudioOutput(),
      _clock = clock ?? DateTime.now;
  final AlertAudioOutput _output;
  final DateTime Function() _clock;
  final Map<String, AlertSeverity> _played = {};
  Future<void> _commands = Future<void>.value();
  Timer? _repeat;
  String? _selected;
  bool _foreground = true, _disposed = false;
  List<AlertModel> _events = [];
  SensorData? _reading;
  bool _real = false, _connected = false;
  String? lastFailure;

  bool _valid(AlertModel event) {
    final data = _reading;
    if (!_real ||
        !_connected ||
        data == null ||
        event.isDemo ||
        event.isResolved ||
        event.isAcknowledged ||
        !data.hasValidTimestamp ||
        data.timestampFromHistoryKey ||
        _clock().difference(data.timestamp) >
            LettuceGuardConstants.temperatureMaxAge ||
        data.timestamp.difference(_clock()) > const Duration(seconds: 5)) {
      return false;
    }
    return switch (event.alertType) {
      'air_temperature' =>
        data.hasValidAirTemperature && data.isAirTempOutOfRange,
      'water_temperature' =>
        data.hasValidWaterTemperature && data.isWaterTempOutOfRange,
      'air_humidity' =>
        data.hasValidAirHumidity && data.isAirHumidityOutOfRange,
      'ph_range' => data.hasValidPh && data.isPhOutOfRange,
      'tds_range' =>
        data.hasValidTds &&
            !data.adcSaturation &&
            data.tds <= 3000 &&
            data.isTdsOutOfRange,
      'water_level' => data.hasValidWaterLevel && data.isWaterLevelLow,
      _ => false,
    };
  }

  void update({
    required List<AlertModel> events,
    required SensorData reading,
    required bool isReal,
    required bool connected,
  }) {
    _events = List.of(events);
    _reading = reading;
    _real = isReal;
    _connected = connected;
    _select();
  }

  void setForeground(bool foreground) {
    _foreground = foreground;
    _select();
  }

  void _queue(Future<void> Function() action) {
    _commands = _commands.then((_) => action()).catchError((Object error) {
      lastFailure = 'audio_${error.runtimeType}';
      debugPrint('LettuceGuard alert audio: $lastFailure');
    });
  }

  void _select() {
    if (_disposed) return;
    final candidates =
        _events
            .where(
              (event) =>
                  _valid(event) &&
                  (event.severity == AlertSeverity.warning ||
                      event.severity == AlertSeverity.critical ||
                      event.severity == AlertSeverity.emergency),
            )
            .toList()
          ..sort((a, b) {
            final rank = b.severity.index.compareTo(a.severity.index);
            return rank != 0 ? rank : a.id.compareTo(b.id);
          });
    final event = _foreground ? candidates.firstOrNull : null;
    final token = event == null ? null : '${event.id}:${event.severity.name}';
    if (token == _selected) return;
    _repeat?.cancel();
    _repeat = null;
    _selected = token;
    _queue(_output.stop);
    if (event == null) return;
    final repeating = event.severity.index >= AlertSeverity.critical.index;
    if (repeating || _played[event.id] != event.severity) {
      _played[event.id] = event.severity;
      _queue(() async {
        if (!_disposed && _selected == token && _foreground && _valid(event)) {
          await _output.play(event.severity);
        }
      });
    }
    // Keep duplicate memory bounded without forgetting any active incident.
    final ids = _events.where((e) => !e.isResolved).map((e) => e.id).toSet();
    _played.removeWhere((id, _) => !ids.contains(id));
    if (repeating) {
      _repeat = Timer.periodic(
        Duration(seconds: event.severity == AlertSeverity.emergency ? 5 : 10),
        (_) {
          if (!_valid(event)) {
            _select();
            return;
          }
          _queue(() async {
            if (!_disposed &&
                _foreground &&
                _selected == token &&
                _valid(event)) {
              await _output.play(event.severity);
            }
          });
        },
      );
    }
  }

  Future<void> get settled => _commands;
  void dispose() {
    _disposed = true;
    _selected = null;
    _repeat?.cancel();
    _queue(_output.stop);
  }
}
