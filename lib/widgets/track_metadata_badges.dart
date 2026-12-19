import 'package:flutter/material.dart';
import '../models/track.dart';
import 'audio_quality_badge.dart';

/// Badge compact indiquant la source du morceau (`M` pour YouTube Music, `Y` pour YouTube).
class TrackSourceBadge extends StatelessWidget {
  final String source;

  const TrackSourceBadge({super.key, required this.source});

  @override
  Widget build(BuildContext context) {
    final isMusic = source == 'music';
    return Container(
      margin: const EdgeInsets.only(right: 5),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
      decoration: BoxDecoration(
        color: isMusic ? const Color(0x3306B6D4) : const Color(0x33EF4444),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(
          color: isMusic ? const Color(0x4D06B6D4) : const Color(0x4DEF4444),
          width: 0.5,
        ),
      ),
      child: Text(
        isMusic ? 'M' : 'Y',
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          color: isMusic ? const Color(0xFF22D3EE) : const Color(0xFFF87171),
          height: 1.0,
        ),
      ),
    );
  }
}

/// Badge compact neutre indiquant un contenu explicite (`E`), sans conflit visuel avec le badge rouge `Y`.
class TrackExplicitBadge extends StatelessWidget {
  const TrackExplicitBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 5),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
      decoration: BoxDecoration(
        color: const Color(0x2EFFFFFF),
        borderRadius: BorderRadius.circular(3),
      ),
      child: const Text(
        'E',
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          color: Colors.white70,
          height: 1.0,
        ),
      ),
    );
  }
}

/// Ligne compacte des badges de métadonnées d'un morceau : Source (`M`/`Y`), Explicite (`E`) et Qualité audio mesurée.
class TrackBadgesRow extends StatelessWidget {
  final Track track;

  const TrackBadgesRow({super.key, required this.track});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TrackSourceBadge(source: track.source),
        if (track.isExplicit) const TrackExplicitBadge(),
        if (track.bitrate > 0) AudioQualityBadge(bitrate: track.bitrate),
      ],
    );
  }
}
