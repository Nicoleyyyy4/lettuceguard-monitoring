import 'package:flutter/material.dart';
import '../providers/sensor_provider.dart';
import '../utils/colors.dart';

/// Motivating Gen-Z Botanical Bento hero card tracking the lettuce grow cycle & harvest countdown.
class HarvestJourneyCard extends StatelessWidget {
  final SensorProvider provider;
  final VoidCallback onPredictHarvest;

  const HarvestJourneyCard({
    super.key,
    required this.provider,
    required this.onPredictHarvest,
  });

  (String emoji, String label, String vibe) _stageInfo(
    int growDay,
    int daysLeft,
    bool hasErrors,
  ) {
    if (growDay >= SensorProvider.targetHarvestDays) {
      return (
        '🎉',
        'Harvest Ready',
        'Peak crunch unlocked — snip outer leaves or harvest the full head today!',
      );
    }
    if (growDay >= 25) {
      return (
        '🥬',
        'Head Building',
        hasErrors
            ? 'Almost harvest time — check flagged sensors so your lettuce stays crisp.'
            : 'Leaves are filling out fast — keep water cool for maximum sweetness.',
      );
    }
    if (growDay >= 11) {
      return (
        '🌿',
        'Leafy Surge',
        hasErrors
            ? 'Growth phase active — fix sensor alerts to keep nutrients dialed in.'
            : 'Your lettuce is in its main growth spurt — steady pH & TDS = big crunch.',
      );
    }
    return (
      '🌱',
      'Seedling Era',
      'Gentle roots are establishing — keep humidity cozy and water level topped up.',
    );
  }

  Future<void> _pickPlantingDate(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: provider.plantingDate.isAfter(now)
          ? now
          : provider.plantingDate,
      firstDate: now.subtract(const Duration(days: 90)),
      lastDate: now,
      helpText: 'When did you plant this lettuce batch?',
    );
    if (picked != null) {
      provider.setPlantingDate(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final growDay = provider.growDay;
    final daysLeft = provider.daysToHarvest;
    final progress = provider.harvestProgress;
    final score = provider.cropHealthScore;
    final hasLive = provider.currentData.hasValidTimestamp;
    final stage = _stageInfo(
      growDay,
      daysLeft,
      provider.currentData.hasSensorError,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LettuceGuardColors.heroGradient(context),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: LettuceGuardColors.primaryGreen.withValues(alpha: 0.24),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top badges row
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: LettuceGuardColors.accentLightGreen.withValues(
                    alpha: 0.20,
                  ),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: LettuceGuardColors.accentLightGreen.withValues(
                      alpha: 0.55,
                    ),
                  ),
                ),
                child: Text(
                  '${stage.$1}  ${stage.$2.toUpperCase()}',
                  style: const TextStyle(
                    color: LettuceGuardColors.accentLightGreen,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  hasLive ? 'Crop Vibe: $score / 100' : 'Day $growDay of ${SensorProvider.targetHarvestDays}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Main Headline + Harvest Countdown
          Text(
            daysLeft == 0
                ? 'Harvest Day is Here! 🥗'
                : 'Day $growDay of ${SensorProvider.targetHarvestDays} • $daysLeft ${daysLeft == 1 ? 'day' : 'days'} to harvest',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.5,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            stage.$3,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.86),
              fontSize: 13.5,
              height: 1.45,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 18),

          // Glowing Progress Bar + Stage Labels
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: Container(
              height: 10,
              width: double.infinity,
              color: Colors.white.withValues(alpha: 0.16),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: progress.clamp(0.05, 1.0),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LettuceGuardColors.limeGlowGradient(context),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '🌱 Seedling',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.78),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '🌿 Leafy',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.78),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '🥬 Filling',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.78),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Text(
                '🎉 Harvest',
                style: TextStyle(
                  color: LettuceGuardColors.accentLightGreen,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Action buttons
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: provider.isAiLoading ? null : onPredictHarvest,
                style: FilledButton.styleFrom(
                  backgroundColor: LettuceGuardColors.accentLightGreen,
                  foregroundColor: LettuceGuardColors.primaryGreenDark,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                ),
                icon: provider.isAiLoading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: LettuceGuardColors.primaryGreenDark,
                        ),
                      )
                    : const Icon(Icons.auto_awesome_rounded, size: 17),
                label: Text(
                  provider.isAiLoading
                      ? 'Predicting...'
                      : 'Predict Harvest & Vibe',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 13,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _pickPlantingDate(context),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(
                    color: Colors.white.withValues(alpha: 0.35),
                    width: 1.2,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 11,
                  ),
                ),
                icon: const Icon(Icons.calendar_today_rounded, size: 15),
                label: const Text('Set Planting Date'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
