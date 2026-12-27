import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/album.dart';
import '../models/artist.dart';
import '../models/track.dart';
import '../theme/app_theme.dart';
import 'app_network_image.dart';

/// Requête asynchrone demandant à l'utilisateur de choisir quelle playlist
/// d'une chaîne non officielle promouvoir en album pour l'artiste officiel.
class UnofficialAlbumPickerRequest {
  final Track track;
  final Artist officialArtist;
  final List<Album> candidates;
  final Completer<Album?> _completer = Completer<Album?>();

  UnofficialAlbumPickerRequest({
    required this.track,
    required this.officialArtist,
    required List<Album> candidates,
  }) : candidates = List.unmodifiable(candidates);

  Future<Album?> get future => _completer.future;
  bool get isCompleted => _completer.isCompleted;

  void select(Album album) {
    if (!_completer.isCompleted) {
      _completer.complete(album);
    }
  }

  void cancel() {
    if (!_completer.isCompleted) {
      _completer.complete(null);
    }
  }
}

/// Feuille modale sobre (Black Card & Verre Mat Poli) permettant de choisir
/// la playlist YouTube à associer comme album officiel pour un artiste.
class UnofficialAlbumPickerSheet extends StatelessWidget {
  final UnofficialAlbumPickerRequest request;

  const UnofficialAlbumPickerSheet({
    super.key,
    required this.request,
  });

  static Future<void> show(
    BuildContext context,
    UnofficialAlbumPickerRequest request,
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
        return UnofficialAlbumPickerSheet(request: request);
      },
    ).whenComplete(request.cancel);
  }

  @override
  Widget build(BuildContext context) {
    final candidates = request.candidates;
    final artistName = request.officialArtist.name;

    return SafeArea(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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

            // En-tête : morceau & artiste officiel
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
                        LucideIcons.disc_3,
                        size: 13,
                        color: AppTheme.textSilver,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${candidates.length} PLAYLISTS DÉTECTÉES SUR LA CHAÎNE',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textSilver,
                            letterSpacing: 1.1,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    request.track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    artistName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Ce titre apparaît dans plusieurs playlists de la chaîne qui l\'a publié. Choisissez celle à intégrer comme album de $artistName :',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textMuted,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            // Liste des playlists candidates
            for (var i = 0; i < candidates.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _UnofficialAlbumCandidateTile(
                index: i + 1,
                album: candidates[i],
                onTap: () {
                  request.select(candidates[i]);
                  Navigator.of(context).pop();
                },
              ),
            ],

            const SizedBox(height: 14),

            // Garder en single
            TextButton(
              key: const ValueKey('unofficial_album_keep_single'),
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
                'Garder en single',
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

class _UnofficialAlbumCandidateTile extends StatelessWidget {
  final int index;
  final Album album;
  final VoidCallback onTap;

  const _UnofficialAlbumCandidateTile({
    required this.index,
    required this.album,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final trackLabel = album.tracksCount > 1
        ? '${album.tracksCount} titres'
        : '${album.tracksCount} titre';

    return InkWell(
      key: ValueKey('unofficial_album_candidate_$index'),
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
              imageUrl: album.coverUrl,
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
                    album.title,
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
                  Text(
                    '${album.artist} • $trackLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: const Color(0x18FFFFFF),
                shape: BoxShape.circle,
                border: Border.all(color: AppTheme.borderMedium, width: 0.8),
              ),
              child: const Icon(
                LucideIcons.check,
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
