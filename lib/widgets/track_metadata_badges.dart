import 'package:flutter/material.dart';
import '../models/track.dart';
import '../theme/app_theme.dart';
import 'audio_quality_badge.dart';

/// Badge compact monochrome indiquant la source du morceau (`M` pour YouTube Music, `Y` pour YouTube).
class TrackSourceBadge extends StatelessWidget {
  final String source;

  const TrackSourceBadge({super.key, required this.source});

  @override
  Widget build(BuildContext context) {
    if (source == 'apple_import' || source.isEmpty) {
      return const SizedBox.shrink();
    }
    final isMusic = source == 'music';
    return Container(
      margin: const EdgeInsets.only(right: 5),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
      decoration: BoxDecoration(
        color: isMusic ? const Color(0x1EFFFFFF) : const Color(0x0DFFFFFF),
        borderRadius: BorderRadius.circular(3.5),
        border: Border.all(
          color: isMusic ? const Color(0x47FFFFFF) : const Color(0x1FFFFFFF),
          width: 0.6,
        ),
      ),
      child: Text(
        isMusic ? 'M' : 'Y',
        style: TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          color: isMusic ? AppTheme.textPrimary : AppTheme.textSecondary,
          height: 1.0,
        ),
      ),
    );
  }
}

/// Badge compact neutre indiquant un contenu explicite (`E`).
class TrackExplicitBadge extends StatelessWidget {
  const TrackExplicitBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 5),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
      decoration: BoxDecoration(
        color: const Color(0x18FFFFFF),
        borderRadius: BorderRadius.circular(3.5),
        border: Border.all(
          color: const Color(0x24FFFFFF),
          width: 0.5,
        ),
      ),
      child: const Text(
        'E',
        style: TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          color: AppTheme.textSilver,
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
    final isGhost = track.source == 'apple_import' ||
        (track.source.isEmpty &&
            track.audioUrl.isEmpty &&
            track.coverUrl.isEmpty);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!isGhost) TrackSourceBadge(source: track.source),
        if (track.isExplicit) const TrackExplicitBadge(),
        if (track.bitrate > 0) AudioQualityBadge(bitrate: track.bitrate),
      ],
    );
  }
}
