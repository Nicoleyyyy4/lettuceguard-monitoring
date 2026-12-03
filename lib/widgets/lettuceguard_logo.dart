import 'package:flutter/material.dart';

/// Brand logo widget rendering the official LettuceGuard emblem.
class LettuceGuardLogo extends StatelessWidget {
  final double size;
  final double borderRadius;
  final bool showShadow;

  const LettuceGuardLogo({
    super.key,
    this.size = 44,
    this.borderRadius = 12,
    this.showShadow = false,
  });

  static const String assetPath = 'assets/images/lettuceguard_logo.png';

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: showShadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        assetPath,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
      ),
    );
  }
}
