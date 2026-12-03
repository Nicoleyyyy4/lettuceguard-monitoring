import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/chart_parameter.dart';
import '../models/sensor_model.dart';
import '../providers/sensor_provider.dart';
import '../services/deepseek_ai_service.dart';
import '../utils/colors.dart';
import '../utils/constants.dart';
import '../utils/responsive.dart';
import '../widgets/ai_insights_body.dart';
import '../widgets/chart_widget.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  ChartParameter _selectedParam = ChartParameter.ph;
  String? _selectedDateKey; // null means All Loaded Dates
  DateTimeRange? _customRange;
  bool _forecastMonthly = false; // false = 7-Day (Weekly), true = 30-Day (Monthly)

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String _dateKey(DateTime dt) {
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _formatDateLabel(String key) {
    final parts = key.split('-');
    if (parts.length != 3) return key;
    final year = int.tryParse(parts[0]) ?? 0;
    final month = int.tryParse(parts[1]) ?? 1;
    final day = int.tryParse(parts[2]) ?? 1;
    final now = DateTime.now();
    final todayKey = _dateKey(now);
    final yesterdayKey = _dateKey(now.subtract(const Duration(days: 1)));
    final monthName = _months[(month - 1).clamp(0, 11)];
    if (key == todayKey) return 'Today ($monthName $day)';
    if (key == yesterdayKey) return 'Yesterday ($monthName $day)';
    return '$monthName $day, $year';
  }

  Future<void> _pickDateRange(
    BuildContext context,
    List<SensorData> allHistory,
  ) async {
    final now = DateTime.now();
    final earliest = allHistory.isNotEmpty
        ? allHistory.first.timestamp.toLocal()
        : now.subtract(const Duration(days: 30));
    final firstDate = DateTime(earliest.year, earliest.month, earliest.day);
    final lastDate = DateTime(now.year, now.month, now.day);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: firstDate.isBefore(lastDate)
          ? firstDate
          : lastDate.subtract(const Duration(days: 30)),
      lastDate: lastDate,
      initialDateRange: _customRange,
      helpText: 'Select Historical Date Range',
    );
    if (picked != null && mounted) {
      setState(() {
        _customRange = picked;
        _selectedDateKey = null;
      });
    }
  }

  Future<void> _exportCsv(
    BuildContext context, {
    required List<SensorData> records,
    required String periodLabel,
    AiInterpretationResult? aiResult,
  }) async {
    final buffer = StringBuffer();
    buffer.writeln(
      'timestamp,air_temp_c,air_humidity_pct,water_temp_c,ph,tds_ppm,water_level_pct,water_pump_active,status',
    );
    String numOrEmpty(double v, int d) => v.isFinite ? v.toStringAsFixed(d) : '';
    for (final r in records) {
      buffer.writeln(
        [
          r.timestamp.toIso8601String(),
          numOrEmpty(r.airTemperature, 1),
          numOrEmpty(r.airHumidity, 1),
          numOrEmpty(r.waterTemperature, 1),
          numOrEmpty(r.ph, 2),
          r.hasValidTds ? r.tds.toStringAsFixed(0) : '',
          numOrEmpty(r.waterLevelPct, 1),
          r.waterPumpActive ? 'ON' : 'OFF',
          r.calculatedStatus,
        ].join(','),
      );
    }
    if (aiResult != null) {
      buffer.writeln();
      buffer.writeln('# AI Interpretation ($periodLabel)');
      buffer.writeln('# Status: ${aiResult.overallStatus}');
      buffer.writeln('# Summary: ${aiResult.summary.replaceAll('\n', ' ')}');
    }

    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Copied CSV for "$periodLabel" (${records.length} rows) to clipboard.',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = SensorProviderScope.of(context);
    return ListenableBuilder(
      listenable: provider,
      builder: (context, _) {
        final allHistory = provider.history;

        // Group available calendar dates newest-first so user can browse past days.
        final dateCounts = <String, int>{};
        for (final item in allHistory) {
          if (!item.hasValidTimestamp) continue;
          final key = _dateKey(item.timestamp);
          dateCounts[key] = (dateCounts[key] ?? 0) + 1;
        }
        final availableDates = dateCounts.keys.toList()
          ..sort((a, b) => b.compareTo(a));

        final activeDateKey =
            _customRange == null &&
                _selectedDateKey != null &&
                dateCounts.containsKey(_selectedDateKey)
            ? _selectedDateKey
            : null;

        final filteredHistory = _customRange != null
            ? allHistory.where((d) {
                final local = d.timestamp.toLocal();
                final day = DateTime(local.year, local.month, local.day);
                final start = DateTime(
                  _customRange!.start.year,
                  _customRange!.start.month,
                  _customRange!.start.day,
                );
                final end = DateTime(
                  _customRange!.end.year,
                  _customRange!.end.month,
                  _customRange!.end.day,
                );
                return !day.isBefore(start) && !day.isAfter(end);
              }).toList()
            : activeDateKey == null
            ? allHistory
            : allHistory
                  .where((d) => _dateKey(d.timestamp) == activeDateKey)
                  .toList();

        final periodLabel = _customRange != null
            ? '${_dateKey(_customRange!.start)} to ${_dateKey(_customRange!.end)}'
            : activeDateKey == null
            ? 'All Loaded History (${availableDates.length} ${availableDates.length == 1 ? 'day' : 'days'})'
            : _formatDateLabel(activeDateKey);

        final storageKey = _customRange != null
            ? 'range_${_dateKey(_customRange!.start)}_${_dateKey(_customRange!.end)}'
            : activeDateKey != null
            ? 'date_$activeDateKey'
            : 'all';

        final savedOrActiveAi =
            (provider.historyAiPeriodLabel == periodLabel
                ? provider.historyAiInterpretation
                : null) ??
            provider.savedAiInterpretationFor(storageKey);

        final visible = filteredHistory.reversed.take(50).toList();
        final param = _selectedParam;
        final validCount = filteredHistory
            .where((d) => param.valueOf(d) != null)
            .length;
        final isExpanded = LettuceGuardResponsive.isExpanded(context);

        return Scaffold(
          backgroundColor: LettuceGuardColors.canvas(context),
          body: SingleChildScrollView(
            child: ResponsiveContainer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Gen-Z Matcha-to-Teal Trend Analytics Hero Header
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: LettuceGuardColors.heroGradient(context),
                      borderRadius: BorderRadius.circular(26),
                      boxShadow: [
                        BoxShadow(
                          color: LettuceGuardColors.primaryGreen.withValues(
                            alpha: 0.22,
                          ),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: LettuceGuardColors.accentLightGreen
                                .withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            '📈  TREND & HARVEST ANALYTICS',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.7,
                              color: LettuceGuardColors.accentLightGreen,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Historical Parameter Trends',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.4,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Loaded ${allHistory.length} snapshots across ${availableDates.length} ${availableDates.length == 1 ? 'day' : 'days'} (up to ${provider.currentHistoryLimit} latest records).',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Colors.white.withValues(alpha: 0.85),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.35),
                                ),
                              ),
                              onPressed: allHistory.isEmpty
                                  ? null
                                  : () => _pickDateRange(context, allHistory),
                              icon: const Icon(
                                Icons.date_range_rounded,
                                size: 16,
                              ),
                              label: const Text('Date range'),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.35),
                                ),
                              ),
                              onPressed: filteredHistory.isEmpty
                                  ? null
                                  : () => _exportCsv(
                                        context,
                                        records: filteredHistory,
                                        periodLabel: periodLabel,
                                        aiResult: savedOrActiveAi,
                                      ),
                              icon: const Icon(
                                Icons.download_rounded,
                                size: 16,
                              ),
                              label: const Text('Export CSV'),
                            ),
                            if (provider.canLoadMoreHistory)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: BorderSide(
                                    color: Colors.white.withValues(alpha: 0.35),
                                  ),
                                ),
                                onPressed: provider.isHistoryLoading
                                    ? null
                                    : provider.loadMoreHistory,
                                icon: const Icon(
                                  Icons.history_rounded,
                                  size: 16,
                                ),
                                label: const Text('Load older'),
                              ),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    LettuceGuardColors.accentLightGreen,
                                foregroundColor:
                                    LettuceGuardColors.primaryGreenDark,
                              ),
                              onPressed: provider.isHistoryLoading
                                  ? null
                                  : provider.refreshHistory,
                              icon: const Icon(Icons.refresh_rounded, size: 17),
                              label: const Text('Refresh'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  if (provider.isHistoryLoading) ...[
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: const LinearProgressIndicator(minHeight: 4),
                    ),
                  ],

                  if (provider.historyError != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: LettuceGuardColors.statusError.withValues(
                          alpha: 0.1,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: LettuceGuardColors.statusError.withValues(
                            alpha: 0.35,
                          ),
                        ),
                      ),
                      child: Text(
                        '${provider.historyError} ${allHistory.isEmpty ? '' : 'Showing previously loaded records.'}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: LettuceGuardColors.statusError,
                        ),
                      ),
                    ),
                  ],

                  // Past Date Filter Bar
                  if (availableDates.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          if (_customRange != null) ...[
                            InputChip(
                              label: Text('Range: $periodLabel'),
                              selected: true,
                              onDeleted: () =>
                                  setState(() => _customRange = null),
                            ),
                            const SizedBox(width: 8),
                          ],
                          ChoiceChip(
                            label: Text('All Dates (${allHistory.length})'),
                            selected:
                                _customRange == null && activeDateKey == null,
                            onSelected: (_) => setState(() {
                              _customRange = null;
                              _selectedDateKey = null;
                            }),
                          ),
                          const SizedBox(width: 8),
                          ...availableDates.map(
                            (dateKey) => Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(
                                  '${_formatDateLabel(dateKey)} (${dateCounts[dateKey]})',
                                ),
                                selected:
                                    _customRange == null &&
                                    activeDateKey == dateKey,
                                onSelected: (_) => setState(() {
                                  _customRange = null;
                                  _selectedDateKey = dateKey;
                                }),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Period Summary (when records exist)
                  if (filteredHistory.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _buildPeriodSummaryCard(
                      context,
                      records: filteredHistory,
                      periodLabel: periodLabel,
                    ),
                  ],

                  // AI Historical Insights & Weekly/Monthly Forecast (always visible)
                  const SizedBox(height: 16),
                  _buildHistoryAiCard(
                    context,
                    provider: provider,
                    records: filteredHistory,
                    periodLabel: periodLabel,
                    storageKey: storageKey,
                    result: savedOrActiveAi,
                  ),
                  const SizedBox(height: 16),
                  _buildTrendForecastCard(
                    context,
                    provider: provider,
                    records: allHistory,
                  ),

                  const SizedBox(height: 18),

                  // Parameter Selector Chips
                  if (isExpanded)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: ChartParameter.values
                          .map((p) => _buildParamChip(context, p))
                          .toList(),
                    )
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: ChartParameter.values
                            .map(
                              (p) => Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: _buildParamChip(context, p),
                              ),
                            )
                            .toList(),
                      ),
                    ),

                  const SizedBox(height: 18),

                  // Split layout on desktop web, stacked on mobile/tablet
                  if (isExpanded)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 7,
                          child: ChartWidget(
                            dataPoints: filteredHistory,
                            selectedParameter: param,
                          ),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          flex: 5,
                          child: _buildActivityLogPanel(
                            context,
                            param: param,
                            history: filteredHistory,
                            visible: visible,
                            validCount: validCount,
                            isLoading: provider.isHistoryLoading,
                          ),
                        ),
                      ],
                    )
                  else ...[
                    ChartWidget(
                      dataPoints: filteredHistory,
                      selectedParameter: param,
                    ),
                    const SizedBox(height: 20),
                    _buildActivityLogPanel(
                      context,
                      param: param,
                      history: filteredHistory,
                      visible: visible,
                      validCount: validCount,
                      isLoading: provider.isHistoryLoading,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPeriodSummaryCard(
    BuildContext context, {
    required List<SensorData> records,
    required String periodLabel,
  }) {
    String statText(
      Iterable<double> values,
      int decimals,
      String unit,
    ) {
      final list = values.where((v) => v.isFinite).toList();
      if (list.isEmpty) return 'N/A';
      list.sort();
      final avg = list.reduce((a, b) => a + b) / list.length;
      final minStr = list.first.toStringAsFixed(decimals);
      final maxStr = list.last.toStringAsFixed(decimals);
      final avgStr = avg.toStringAsFixed(decimals);
      return '$avgStr$unit ($minStr–$maxStr)';
    }

    final tiles = [
      (
        'Air Temp',
        statText(
          records
              .where((r) => r.hasValidAirTemperature)
              .map((r) => r.airTemperature),
          1,
          '°C',
        ),
        LettuceGuardColors.airTempColor,
      ),
      (
        'Humidity',
        statText(
          records.where((r) => !r.dht22Error).map((r) => r.airHumidity),
          1,
          '%',
        ),
        LettuceGuardColors.humidityColor,
      ),
      (
        'Water Temp',
        statText(
          records.where((r) => !r.ds18b20Error).map((r) => r.waterTemperature),
          1,
          '°C',
        ),
        LettuceGuardColors.waterTempColor,
      ),
      (
        'pH',
        statText(
          records.where((r) => !r.phError && !r.adcSaturation).map((r) => r.ph),
          2,
          '',
        ),
        LettuceGuardColors.phColor,
      ),
      (
        'TDS',
        statText(
          records.where((r) => r.hasValidTds).map((r) => r.tds),
          0,
          ' ppm',
        ),
        LettuceGuardColors.tdsColor,
      ),
      (
        'Reservoir',
        statText(
          records.where((r) => !r.ultrasonicError).map((r) => r.waterLevelPct),
          1,
          '%',
        ),
        LettuceGuardColors.waterLevelColor,
      ),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: LettuceGuardColors.surface(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: LettuceGuardColors.border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.summarize_rounded,
                size: 18,
                color: LettuceGuardColors.primary(context),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Period Results • $periodLabel',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: LettuceGuardColors.textPrimary(context),
                  ),
                ),
              ),
              Text(
                '${records.length} samples',
                style: TextStyle(
                  fontSize: 11.5,
                  color: LettuceGuardColors.textSecondary(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: tiles.map((tile) {
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: LettuceGuardColors.surfaceElevated(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: LettuceGuardColors.border(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tile.$1,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: tile.$3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tile.$2,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: LettuceGuardColors.textPrimary(context),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 6),
          Text(
            'Values show period average (min–max). Targets: Air ${LettuceGuardConstants.minAirTemp}-${LettuceGuardConstants.maxAirTemp}°C • Water ${LettuceGuardConstants.minWaterTemp}-${LettuceGuardConstants.maxWaterTemp}°C • pH ${LettuceGuardConstants.minPh}-${LettuceGuardConstants.maxPh} • TDS ${LettuceGuardConstants.minTds.toStringAsFixed(0)}-${LettuceGuardConstants.maxTds.toStringAsFixed(0)} ppm',
            style: TextStyle(
              fontSize: 11,
              color: LettuceGuardColors.textSecondary(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryAiCard(
    BuildContext context, {
    required SensorProvider provider,
    required List<SensorData> records,
    required String periodLabel,
    required String storageKey,
    required AiInterpretationResult? result,
  }) {
    final isDark = LettuceGuardColors.isDark(context);
    final isAvailable = provider.hasDeepSeekApiKey;
    final isLoading = provider.isHistoryAiLoading;
    final error = provider.historyAiError;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: LettuceGuardColors.surface(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: LettuceGuardColors.border(context)),
        boxShadow: [
          BoxShadow(
            color: LettuceGuardColors.shadow(context),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: LettuceGuardColors.secondaryTeal.withValues(
                    alpha: isDark ? 0.22 : 0.12,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  color: LettuceGuardColors.secondaryTeal,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'AI Historical Insights',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: LettuceGuardColors.textPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Trend analysis & recommendations for $periodLabel',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: LettuceGuardColors.textSecondary(context),
                      ),
                    ),
                  ],
                ),
              ),
              if (isAvailable)
                FilledButton.icon(
                  onPressed: isLoading || records.isEmpty
                      ? null
                      : () => provider.requestHistoryAiInterpretation(
                            records: records,
                            periodLabel: periodLabel,
                            storageKey: storageKey,
                          ),
                  style: FilledButton.styleFrom(
                    backgroundColor: LettuceGuardColors.primary(context),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                  ),
                  icon: isLoading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          result == null
                              ? Icons.psychology_rounded
                              : Icons.refresh_rounded,
                          size: 16,
                        ),
                  label: Text(
                    isLoading
                        ? 'Analyzing...'
                        : (result == null ? 'Interpret Period' : 'Re-analyze'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (!isAvailable)
            Text(
              'AI insights are currently unavailable.',
              style: TextStyle(
                fontSize: 12.5,
                color: LettuceGuardColors.textSecondary(context),
              ),
            )
          else if (error != null && provider.historyAiPeriodLabel == periodLabel)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: LettuceGuardColors.statusError.withValues(
                  alpha: isDark ? 0.16 : 0.08,
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: LettuceGuardColors.statusError.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                error,
                style: TextStyle(
                  fontSize: 12.5,
                  color: LettuceGuardColors.textPrimary(context),
                ),
              ),
            )
          else if (result != null)
            _buildAiResultContent(context, result)
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: LettuceGuardColors.surfaceElevated(context),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: LettuceGuardColors.border(context)),
              ),
              child: Text(
                'Select any past date above and tap "Interpret Period" to get an AI summary of stability, out-of-range episodes, and corrective actions for those historical readings.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: LettuceGuardColors.textSecondary(context),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTrendForecastCard(
    BuildContext context, {
    required SensorProvider provider,
    required List<SensorData> records,
  }) {
    final isDark = LettuceGuardColors.isDark(context);
    final isAvailable = provider.hasDeepSeekApiKey;
    final isLoading = provider.isForecastLoading;
    final error = provider.forecastError;
    final result = provider.savedForecastFor(_forecastMonthly);
    final horizonTitle = _forecastMonthly
        ? '30-Day (Monthly) Outlook'
        : '7-Day (Weekly) Outlook';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: LettuceGuardColors.surface(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: LettuceGuardColors.border(context)),
        boxShadow: [
          BoxShadow(
            color: LettuceGuardColors.shadow(context),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: LettuceGuardColors.phColor.withValues(
                    alpha: isDark ? 0.22 : 0.12,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.trending_up_rounded,
                  color: LettuceGuardColors.phColor,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Trend Prediction & Outlook',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: LettuceGuardColors.textPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'What is happening in this trend • $horizonTitle',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: LettuceGuardColors.textSecondary(context),
                      ),
                    ),
                  ],
                ),
              ),
              if (isAvailable)
                FilledButton.icon(
                  onPressed: isLoading || records.isEmpty
                      ? null
                      : () => provider.requestTrendForecast(
                            records: records,
                            isMonthly: _forecastMonthly,
                          ),
                  style: FilledButton.styleFrom(
                    backgroundColor: LettuceGuardColors.phColor,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                  ),
                  icon: isLoading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          result == null
                              ? Icons.auto_graph_rounded
                              : Icons.refresh_rounded,
                          size: 16,
                        ),
                  label: Text(
                    isLoading
                        ? 'Forecasting...'
                        : (result == null
                            ? 'Predict ${_forecastMonthly ? 'Month' : 'Week'}'
                            : 'Refresh'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('7-Day (Weekly)'),
                selected: !_forecastMonthly,
                onSelected: (_) => setState(() => _forecastMonthly = false),
              ),
              ChoiceChip(
                label: const Text('30-Day (Monthly)'),
                selected: _forecastMonthly,
                onSelected: (_) => setState(() => _forecastMonthly = true),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (!isAvailable)
            Text(
              'Trend forecasting is currently unavailable.',
              style: TextStyle(
                fontSize: 12.5,
                color: LettuceGuardColors.textSecondary(context),
              ),
            )
          else if (error != null &&
              provider.activeForecastHorizon ==
                  (_forecastMonthly ? '30_days' : '7_days'))
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: LettuceGuardColors.statusError.withValues(
                  alpha: isDark ? 0.16 : 0.08,
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: LettuceGuardColors.statusError.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                error,
                style: TextStyle(
                  fontSize: 12.5,
                  color: LettuceGuardColors.textPrimary(context),
                ),
              ),
            )
          else if (result != null)
            _buildAiResultContent(context, result)
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: LettuceGuardColors.surfaceElevated(context),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: LettuceGuardColors.border(context)),
              ),
              child: Text(
                'Choose Weekly (7-Day) or Monthly (30-Day) and tap "Predict" to analyze parameter drift, explain what is happening in the trend, and forecast upcoming hydroponic lettuce risks.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: LettuceGuardColors.textSecondary(context),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAiResultContent(
    BuildContext context,
    AiInterpretationResult result,
  ) {
    return AiInsightsBody(result: result);
  }

  Widget _buildActivityLogPanel(
    BuildContext context, {
    required ChartParameter param,
    required List<SensorData> history,
    required List<SensorData> visible,
    required int validCount,
    required bool isLoading,
  }) {
    final isDark = LettuceGuardColors.isDark(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Activity Log • ${param.title}',
          key: const ValueKey('activity-log-title'),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: LettuceGuardColors.textPrimary(context),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          'Showing ${visible.length} of ${history.length} entries • $validCount valid ${param.chipLabel} readings',
          style: TextStyle(
            fontSize: 12,
            color: LettuceGuardColors.textSecondary(context),
          ),
        ),
        const SizedBox(height: 12),
        if (history.isEmpty && !isLoading)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: LettuceGuardColors.surface(context),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: LettuceGuardColors.border(context)),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.history_toggle_off_rounded,
                  size: 32,
                  color: LettuceGuardColors.textSecondary(
                    context,
                  ).withValues(alpha: 0.5),
                ),
                const SizedBox(height: 8),
                Text(
                  'No activity yet. Historical readings will appear here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: LettuceGuardColors.textSecondary(context),
                  ),
                ),
              ],
            ),
          ),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: visible.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final log = visible[index];
            final time = log.timestamp.toLocal();
            final timeStr =
                '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
            final val = param.valueOf(log);
            final inOptimal =
                val != null &&
                val >= param.minOptimal &&
                val <= param.maxOptimal;

            return Container(
              decoration: BoxDecoration(
                color: LettuceGuardColors.surface(context),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: LettuceGuardColors.border(context)),
              ),
              child: Material(
                type: MaterialType.transparency,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 2,
                  ),
                  leading: Container(
                    width: 42,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: param.color.withValues(
                        alpha: isDark ? 0.20 : 0.12,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      timeStr,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: param.color,
                      ),
                    ),
                  ),
                  title: Text(
                    param.reading(log),
                    key: ValueKey('activity-reading-$index'),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                      color: LettuceGuardColors.textPrimary(context),
                    ),
                  ),
                  subtitle: Text(
                    '${log.timestampFromHistoryKey ? 'Stored' : 'Recorded'}: ${historyTimestamp(time)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: LettuceGuardColors.textSecondary(context),
                    ),
                  ),
                  trailing: val == null
                      ? const Icon(
                          Icons.error_outline_rounded,
                          size: 16,
                          color: LettuceGuardColors.statusError,
                        )
                      : Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: inOptimal
                                ? LettuceGuardColors.statusOk
                                : LettuceGuardColors.statusWarning,
                          ),
                        ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildParamChip(BuildContext context, ChartParameter param) {
    final selected = _selectedParam == param;
    final surface = LettuceGuardColors.surface(context);
    final border = LettuceGuardColors.border(context);

    return FilterChip(
      key: ValueKey('parameter-${param.name}'),
      selected: selected,
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      avatar: Icon(
        param.icon,
        size: 16,
        color: selected ? Colors.white : param.color,
      ),
      label: Text(param.chipLabel),
      labelStyle: TextStyle(
        color: selected
            ? Colors.white
            : LettuceGuardColors.textPrimary(context),
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        fontSize: 12.5,
      ),
      selectedColor: param.color,
      backgroundColor: surface,
      side: BorderSide(color: selected ? param.color : border),
      onSelected: (_) => setState(() => _selectedParam = param),
    );
  }
}
