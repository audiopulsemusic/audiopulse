import 'package:flutter/material.dart';

import '../models/track.dart';

/// Compact audiophile badge (`ECO`, `HQ`, `HI-FI`) displayed on track tiles
/// and action modals once a track's true audio bitrate has been measured.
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
          background: const Color(0x26F59E0B),
          border: const Color(0x59F59E0B),
          text: const Color(0xFFFBBF24),
        );
      case AudioQualityTier.hq:
        return (
          background: const Color(0x268B5CF6),
          border: const Color(0x598B5CF6),
          text: const Color(0xFFA78BFA),
        );
      case AudioQualityTier.hifi:
        return (
          background: const Color(0x2610B981),
          border: const Color(0x6610B981),
          text: const Color(0xFF34D399),
        );
      case AudioQualityTier.unmeasured:
        return (
          background: Colors.transparent,
          border: Colors.transparent,
          text: Colors.white54,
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
          letterSpacing: 0.35,
          color: palette.text,
          height: 1.0,
        ),
      ),
    );
  }
}
