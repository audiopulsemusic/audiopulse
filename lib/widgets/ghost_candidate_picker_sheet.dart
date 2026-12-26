import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/track.dart';
import '../theme/app_theme.dart';
import 'app_network_image.dart';
import 'track_metadata_badges.dart';

/// Requête asynchrone demandant à l'utilisateur de départager jusqu'à 3 morceaux
/// concurrents lorsqu'un titre ghost (Apple Music / CSV) n'a pas de match exact.
class GhostResolutionRequest {
  final Track ghostTrack;
  final List<Track> candidates;
  final Completer<Track?> _completer = Completer<Track?>();

  GhostResolutionRequest({
    required this.ghostTrack,
    required List<Track> candidates,
  }) : candidates = List.unmodifiable(candidates.take(3));

  Future<Track?> get future => _completer.future;
  bool get isCompleted => _completer.isCompleted;

  void select(Track candidate) {
    if (!_completer.isCompleted) {
      _completer.complete(candidate);
    }
  }

  void cancel() {
    if (!_completer.isCompleted) {
      _completer.complete(null);
    }
  }
}

/// Feuille modale sobre (Black Card & Verre Mat Poli) présentant les 3 meilleurs
/// concurrents pour orienter la résolution d'un morceau ghost.
class GhostCandidatePickerSheet extends StatelessWidget {
  final GhostResolutionRequest request;

  const GhostCandidatePickerSheet({
    super.key,
    required this.request,
  });

  static Future<void> show(
    BuildContext context,
    GhostResolutionRequest request,
  ) async {
    if (request.isCompleted || request.candidates.isEmpty) {
      request.cancel();
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surfaceSheet,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: AppTheme.borderLight, width: 0.8),
      ),
      builder: (sheetContext) {
        return GhostCandidatePickerSheet(request: request);
      },
    ).whenComplete(request.cancel);
  }

  @override
  Widget build(BuildContext context) {
    final ghost = request.ghostTrack;
    final candidates = request.candidates;
    final countLabel = candidates.length > 1
        ? '${candidates.length} CONCURRENTS PROPOSÉS'
        : '1 CONCURRENT PROPOSÉ';
    final ghostSubtitle = (ghost.album.isNotEmpty && ghost.album != 'Single')
        ? '${ghost.artist} • ${ghost.album}'
        : ghost.artist;

    return SafeArea(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Poignée supérieure
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0x3DFFFFFF),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // En-tête du morceau ghost à orienter
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.surfaceCard,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppTheme.borderLight, width: 0.8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        LucideIcons.compass,
                        size: 13,
                        color: AppTheme.textSilver,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        countLabel,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textSilver,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ghost.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                      letterSpacing: -0.2,
                    ),
                  ),
                  if (ghostSubtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      ghostSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  const Text(
                    'Aucune correspondance exacte automatique. Choisissez la version à associer :',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textMuted,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            // Sous-liste des 3 concurrents
            for (var i = 0; i < candidates.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _GhostCompetitorTile(
                rank: i + 1,
                candidate: candidates[i],
                onTap: () {
                  request.select(candidates[i]);
                  Navigator.of(context).pop();
                },
              ),
            ],

            const SizedBox(height: 14),

            // Bouton Annuler sobre
            TextButton(
              onPressed: () {
                request.cancel();
                Navigator.of(context).pop();
              },
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.textSecondary,
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: AppTheme.borderSubtle, width: 0.8),
                ),
              ),
              child: const Text(
                'Annuler',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GhostCompetitorTile extends StatelessWidget {
  final int rank;
  final Track candidate;
  final VoidCallback onTap;

  const _GhostCompetitorTile({
    required this.rank,
    required this.candidate,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hasAlbum = candidate.album.isNotEmpty &&
        candidate.album != 'Single' &&
        candidate.album != 'Streaming Web';
    final subtitle = hasAlbum
        ? '${candidate.artist} • ${candidate.album}'
        : candidate.artist;

    return InkWell(
      key: ValueKey('ghost_competitor_$rank'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: AppTheme.matteRoughGlassDecoration(
          borderRadius: 18,
          borderColor: const Color(0x24FFFFFF),
        ),
        child: Row(
          children: [
            AppNetworkImage(
              imageUrl: candidate.effectiveCoverUrl,
              width: 46,
              height: 46,
              borderRadius: 10,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    candidate.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      TrackBadgesRow(track: candidate),
                      Expanded(
                        child: Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (candidate.duration > 0) ...[
              Text(
                AppTheme.formatDuration(candidate.duration),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textMuted,
                  fontFamily: 'monospace',
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 8),
            ],
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: const Color(0x18FFFFFF),
                shape: BoxShape.circle,
                border: Border.all(color: AppTheme.borderMedium, width: 0.8),
              ),
              child: const Icon(
                LucideIcons.play,
                size: 13,
                color: AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
