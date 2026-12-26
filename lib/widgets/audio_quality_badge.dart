import 'package:flutter/material.dart';

import '../models/track.dart';
import '../theme/app_theme.dart';

/// Compact audiophile badge (`ECO`, `HQ`, `HI-FI`) styled in the
/// monochrome Black Card hierarchy once a track's true audio bitrate is measured.
class AudioQualityBadge extends StatelessWidget {
  final int bitrate;
  final EdgeInsetsGeometry margin;

  const AudioQualityBadge({
    super.key,
    required this.bitrate,
    this.margin = const EdgeInsets.only(right: 6),
  });

  static ({Color background, Color border, Color text}) colorsForTier(
    AudioQualityTier tier,
  ) {
    switch (tier) {
      case AudioQualityTier.eco:
        return (
          background: const Color(0x0DFFFFFF),
          border: const Color(0x24FFFFFF),
          text: AppTheme.textSecondary,
        );
      case AudioQualityTier.hq:
        return (
          background: const Color(0x1CFFFFFF),
          border: const Color(0x47FFFFFF),
          text: AppTheme.textPrimary,
        );
      case AudioQualityTier.hifi:
        return (
          background: AppTheme.accentPure,
          border: AppTheme.accentPure,
          text: AppTheme.inkInverse,
        );
      case AudioQualityTier.unmeasured:
        return (
          background: Colors.transparent,
          border: Colors.transparent,
          text: AppTheme.textMuted,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tier = AudioQualityTier.fromBitrate(bitrate);
    if (tier == AudioQualityTier.unmeasured) {
      return const SizedBox.shrink();
    }
    final palette = colorsForTier(tier);

    return Container(
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1.5),
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(3.5),
        border: Border.all(
          color: palette.border,
          width: 0.6,
        ),
      ),
      child: Text(
        tier.badgeLabel,
        style: TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.4,
          color: palette.text,
          height: 1.0,
        ),
      ),
    );
  }
}
