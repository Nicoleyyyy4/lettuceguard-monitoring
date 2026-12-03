import 'package:flutter/material.dart';

/// Fresh Gen-Z Botanical Bento Palette for LettuceGuard
class LettuceGuardColors {
  // Brand & Accent Colors (Matcha Emerald + Electric Lime + Mint)
  static const Color primaryGreen = Color(0xFF0FA968);
  static const Color primaryGreenDark = Color(0xFF073B27);
  static const Color primaryGreenBright = Color(0xFF34D399);
  static const Color accentLightGreen = Color(0xFFA3E635); // Electric Lime Pop
  static const Color secondaryTeal = Color(0xFF06B6D4);
  static const Color accentCoral = Color(0xFFFB7185);
  static const Color accentLavender = Color(0xFFA78BFA);

  // Light Mode Surfaces (Soft Oat-Matcha Cream + Crisp Bento White)
  static const Color background = Color(0xFFF4F8EE);
  static const Color cardSurface = Color(0xFFFFFFFF);
  static const Color elevatedLight = Color(0xFFECF4E4);
  static const Color borderLight = Color(0xFFDCE8D2);

  // Dark Mode Surfaces (Deep Forest Obsidian)
  static const Color darkBackground = Color(0xFF07110C);
  static const Color darkSidebar = Color(0xFF0B1811);
  static const Color darkCardSurface = Color(0xFF102118);
  static const Color darkElevated = Color(0xFF172E22);
  static const Color darkBorder = Color(0xFF234232);

  // Retained for backward compatibility
  static const Color neuBackground = Color(0xFFECF4E4);
  static const Color neuShadowLight = Color(0xFFFFFFFF);
  static const Color neuShadowDark = Color(0xFFC5D5C9);

  // Juicy Sensor Category Colors
  static const Color airTempColor = Color(0xFFF43F5E); // Coral Sunset
  static const Color humidityColor = Color(0xFF0EA5E9); // Sky Splash
  static const Color waterTempColor = Color(0xFFF97316); // Tangerine
  static const Color phColor = Color(0xFF8B5CF6); // Electric Lavender
  static const Color tdsColor = Color(0xFFEAB308); // Honey Citrus
  static const Color waterLevelColor = Color(0xFF06B6D4); // Aqua Pop

  // Status & Warning Colors
  static const Color statusOk = Color(0xFF10B981);
  static const Color statusWarning = Color(0xFFF59E0B);
  static const Color statusError = Color(0xFFF43F5E);

  // Neutral Text Colors
  static const Color textDark = Color(0xFF0B1F14);
  static const Color textMuted = Color(0xFF526B5C);
  static const Color textLight = Color(0xFFF0F9F2);
  static const Color textMutedDark = Color(0xFF8FAEA0);

  // Brightness-aware semantic helpers
  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color primary(BuildContext context) =>
      isDark(context) ? primaryGreenBright : primaryGreen;

  static Color canvas(BuildContext context) =>
      isDark(context) ? darkBackground : background;

  static Color sidebar(BuildContext context) =>
      isDark(context) ? darkSidebar : cardSurface;

  static Color surface(BuildContext context) =>
      isDark(context) ? darkCardSurface : cardSurface;

  static Color surfaceElevated(BuildContext context) =>
      isDark(context) ? darkElevated : elevatedLight;

  static Color border(BuildContext context) =>
      isDark(context) ? darkBorder : borderLight;

  static Color textPrimary(BuildContext context) =>
      isDark(context) ? textLight : textDark;

  static Color textSecondary(BuildContext context) =>
      isDark(context) ? textMutedDark : textMuted;

  static Color shadow(BuildContext context) => isDark(context)
      ? Colors.black.withValues(alpha: 0.38)
      : const Color(0xFF0A3820).withValues(alpha: 0.06);

  static LinearGradient heroGradient(BuildContext context) => isDark(context)
      ? const LinearGradient(
          colors: [Color(0xFF082D1E), Color(0xFF0F5E3F), Color(0xFF0D766E)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        )
      : const LinearGradient(
          colors: [Color(0xFF063B27), Color(0xFF0E8F5B), Color(0xFF0D9488)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        );

  static LinearGradient limeGlowGradient(BuildContext context) =>
      const LinearGradient(
        colors: [Color(0xFF84CC16), Color(0xFF10B981), Color(0xFF06B6D4)],
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
      );
}
