import 'package:flutter/material.dart';
import '../services/deepseek_ai_service.dart';
import '../utils/colors.dart';

/// Shared Gen-Z Bento presentation for AI insights & trend/harvest forecasts.
class AiInsightsBody extends StatelessWidget {
  final AiInterpretationResult result;
  final bool showTimestamp;

  const AiInsightsBody({
    super.key,
    required this.result,
    this.showTimestamp = true,
  });

  (Color color, String emoji, String label) _statusStyle(String status) {
    switch (status) {
      case 'Optimal':
        return (LettuceGuardColors.statusOk, '✨', 'THRIVING');
      case 'Critical':
        return (LettuceGuardColors.statusError, '🚨', 'ACTION NEEDED');
      default:
        return (LettuceGuardColors.statusWarning, '⚡', 'NEEDS ATTENTION');
    }
  }

  String _formatTime(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = LettuceGuardColors.isDark(context);
    final style = _statusStyle(result.overallStatus);
    final accent = style.$1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Status & timestamp pill strip
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: isDark ? 0.22 : 0.13),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: accent.withValues(alpha: 0.45)),
              ),
              child: Text(
                '${style.$2}  ${style.$3}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.6,
                  color: accent,
                ),
              ),
            ),
            if (showTimestamp)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: LettuceGuardColors.surfaceElevated(context),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Updated ${_formatTime(result.generatedAt)}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: LettuceGuardColors.textSecondary(context),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),

        // Highlighted Summary Callout Box
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDark ? 0.10 : 0.06),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: accent.withValues(alpha: 0.24)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 4,
                height: 44,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  result.summary,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.55,
                    fontWeight: FontWeight.w600,
                    color: LettuceGuardColors.textPrimary(context),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Key Findings Bento Cards
        if (result.keyFindings.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'KEY INSIGHTS',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
              color: LettuceGuardColors.textSecondary(context),
            ),
          ),
          const SizedBox(height: 8),
          ...result.keyFindings.map(
            (finding) => Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: LettuceGuardColors.surfaceElevated(context),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: LettuceGuardColors.border(context)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: LettuceGuardColors.secondaryTeal.withValues(
                        alpha: isDark ? 0.22 : 0.13,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.insights_rounded,
                      size: 14,
                      color: LettuceGuardColors.secondaryTeal,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      finding,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        fontWeight: FontWeight.w500,
                        color: LettuceGuardColors.textPrimary(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],

        // Numbered Action Plan Cards
        if (result.recommendations.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            'NEXT MOVES',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
              color: LettuceGuardColors.textSecondary(context),
            ),
          ),
          const SizedBox(height: 8),
          ...result.recommendations.asMap().entries.map((entry) {
            final idx = entry.key + 1;
            final action = entry.value;
            return Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: LettuceGuardColors.primary(context).withValues(
                  alpha: isDark ? 0.14 : 0.07,
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: LettuceGuardColors.primary(context).withValues(
                    alpha: 0.25,
                  ),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: LettuceGuardColors.primary(context),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$idx',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      action,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        fontWeight: FontWeight.w600,
                        color: LettuceGuardColors.textPrimary(context),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ],
    );
  }
}
