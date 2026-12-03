import 'package:flutter/material.dart';
import '../providers/sensor_provider.dart';
import '../utils/colors.dart';
import 'ai_insights_body.dart';

/// Dashboard card displaying AI interpretation of live hydroponic readings.
class AiInterpretationCard extends StatelessWidget {
  final SensorProvider provider;

  const AiInterpretationCard({
    super.key,
    required this.provider,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = LettuceGuardColors.isDark(context);
    final result = provider.aiInterpretation;
    final error = provider.aiError;
    final isLoading = provider.isAiLoading;
    final isAvailable = provider.hasDeepSeekApiKey;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: LettuceGuardColors.surface(context),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: LettuceGuardColors.primary(context).withValues(alpha: 0.30),
          width: 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: LettuceGuardColors.primary(context).withValues(
              alpha: isDark ? 0.16 : 0.08,
            ),
            blurRadius: 18,
            offset: const Offset(0, 6),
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
                      'AI Crop & Telemetry Insights',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: LettuceGuardColors.textPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Automated hydroponic health analysis & recommendations',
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
                  onPressed: isLoading ? null : provider.requestAiInterpretation,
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
                        : (result == null ? 'Interpret' : 'Re-analyze'),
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
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: LettuceGuardColors.surfaceElevated(context),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: LettuceGuardColors.border(context)),
              ),
              child: Text(
                'AI insights are currently unavailable.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: LettuceGuardColors.textSecondary(context),
                ),
              ),
            )
          else if (error != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: LettuceGuardColors.statusError.withValues(
                  alpha: isDark ? 0.16 : 0.08,
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: LettuceGuardColors.statusError.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    size: 18,
                    color: LettuceGuardColors.statusError,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      error,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: LettuceGuardColors.textPrimary(context),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (result != null)
            AiInsightsBody(result: result)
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
                'Tap "Interpret" to analyze current air, water, pH, TDS, reservoir, pump, and harvest readiness for an actionable grow plan.',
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
}
