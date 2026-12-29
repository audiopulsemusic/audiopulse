import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../models/track.dart';
import '../providers/audio_provider.dart';
import '../theme/app_theme.dart';
import 'app_network_image.dart';
import 'track_tile.dart';

/// Composant unifié pour l'affichage complet de la scène / modale d'un album ou d'une playlist.
/// Utilisé de manière identique dans `FullScreenPlayer`, `HomeView` (pistes locales), `SearchView`, `ArtistView` et `TrackActionsModal`.
class AlbumPlaylistStage extends StatelessWidget {
  final String title;
  final String artist;
  final String coverUrl;
  final String genre;
  final Color ambientColor;
  final VoidCallback? onClose;
  final String closeLabel;
  final ValueChanged<Track>? onTrackTap;
  final List<Track>? localTracks;

  const AlbumPlaylistStage({
    super.key,
    required this.title,
    required this.artist,
    required this.coverUrl,
    this.genre = 'Album',
    this.ambientColor = AppTheme.accentPure,
    this.onClose,
    this.closeLabel = 'Glisser vers le bas pour fermer',
    this.onTrackTap,
    this.localTracks,
  });

  /// Ouvre la scène d'album sous forme de bottom sheet unifié (local ou en ligne).
  static Future<void> showAsBottomSheet(
    BuildContext context, {
    Track? matchTrack,
    List<Track>? localTracks,
    String? title,
    String? artist,
    String? coverUrl,
    String genre = 'Album',
    Color? ambientColor,
    String closeLabel = 'Glisser vers le bas pour fermer',
    ValueChanged<Track>? onTrackTap,
  }) {
    final audio = context.read<AudioProvider>();
    final seedTrack = matchTrack ?? localTracks?.firstOrNull;
    if (localTracks == null && matchTrack != null) {
      audio.loadAlbumTracks(matchTrack);
    }

    final effectiveColor = ambientColor ??
        (seedTrack != null
            ? AppTheme.parseHexColor(seedTrack.ambientColor)
            : AppTheme.accentPure);
    final effectiveTitle = (title != null && title.isNotEmpty)
        ? title
        : (seedTrack != null && seedTrack.album.isNotEmpty
            ? seedTrack.album
            : (seedTrack?.title ?? 'Album'));
    final effectiveArtist = (artist != null && artist.isNotEmpty)
        ? artist
        : (seedTrack?.artist ?? '');
    final effectiveCover = (coverUrl != null && coverUrl.isNotEmpty)
        ? coverUrl
        : (seedTrack?.effectiveCoverUrl ?? '');

    return showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.surfaceSheet,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (modalContext) {
        return FractionallySizedBox(
          heightFactor: 0.88,
          child: AlbumPlaylistStage(
            title: effectiveTitle,
            artist: effectiveArtist,
            coverUrl: effectiveCover,
            genre: genre,
            ambientColor: effectiveColor,
            closeLabel: closeLabel,
            localTracks: localTracks,
            onClose: () => Navigator.of(modalContext).pop(),
            onTrackTap: onTrackTap ??
                (localTracks != null
                    ? (track) {
                        Navigator.of(modalContext).pop();
                        audio.playTrack(track, localTracks);
                      }
                    : null),
          ),
        );
      },
    ).whenComplete(() {
      if (localTracks == null) {
        audio.cancelAlbumLoad();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isLocalMode = localTracks != null;
    final isLoading = isLocalMode
        ? false
        : context.select<AudioProvider, bool>((a) => a.isLoadingAlbumTracks);
    final tracks = isLocalMode
        ? localTracks!
        : context.select<AudioProvider, List<Track>>((a) => a.currentAlbumTracks);
    final isPlaylist = genre == 'Playlist' ||
        genre == 'Playlist Track' ||
        genre == 'Playlist Officielle';

    final downloadedCount = context.select<AudioProvider, int>((a) {
      int count = 0;
      for (final track in tracks) {
        final local = a.libraryController.trackById(track.id);
        final isDl = (local?.isDownloaded ?? track.isDownloaded) &&
            (local?.localFilePath ?? track.localFilePath) != null;
        if (isDl) count++;
      }
      return count;
    });
    final activeBatchCount = context.select<AudioProvider, int>((a) {
      int count = 0;
      for (final track in tracks) {
        if (a.downloadProgress.containsKey(track.id)) count++;
      }
      return count;
    });
    final isAllDownloaded = tracks.isNotEmpty && downloadedCount == tracks.length;
    final isBatchDownloading = activeBatchCount > 0;

    return SafeArea(
      child: Column(
        children: [
          // 1. Indicateur de fermeture / repliage supérieur
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 8),
            child: InkWell(
              onTap: onClose,
              child: Column(
                children: [
                  Icon(
                    LucideIcons.chevron_down,
                    size: 16,
                    color: ambientColor.withValues(alpha: 0.8),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    closeLabel,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textMuted,
                      letterSpacing: 1.1,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 2. En-tête : Jaquette 64x64 + Tag ALBUM/PLAYLIST + Titre + Artiste + Actions
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.surfaceCard,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0x22FFFFFF)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      AppNetworkImage(
                        imageUrl: coverUrl,
                        width: 64,
                        height: 64,
                        borderRadius: 14,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0x16FFFFFF),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: AppTheme.borderMedium,
                                      width: 0.7,
                                    ),
                                  ),
                                  child: Text(
                                    isPlaylist ? 'PLAYLIST' : 'ALBUM',
                                    style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.textSilver,
                                      letterSpacing: 1.2,
                                    ),
                                  ),
                                ),
                                if (!isLoading && tracks.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    '${tracks.length} ${tracks.length > 1 ? "titres" : "titre"}',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.white70,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (!isLoading && tracks.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () {
                              if (onTrackTap != null) {
                                onTrackTap!(tracks.first);
                              } else {
                                context.read<AudioProvider>().playTrack(tracks.first, tracks);
                              }
                            },
                            icon: const Icon(LucideIcons.play, size: 14),
                            label: const Text(
                              'Tout lire',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                            style: AppTheme.primaryCtaStyle(
                              borderRadius: 999,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10.5,
                              ),
                            ),
                          ),
                        ),
                        if (!kIsWeb) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: (isAllDownloaded || isBatchDownloading)
                                  ? null
                                  : () {
                                      context.read<AudioProvider>().downloadTracksBatch(
                                            tracks,
                                            albumTitle: title,
                                            coverUrl: coverUrl,
                                          );
                                    },
                              icon: isBatchDownloading
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppTheme.accentPure,
                                      ),
                                    )
                                  : Icon(
                                      isAllDownloaded
                                          ? LucideIcons.circle_check
                                          : LucideIcons.download,
                                      size: 14,
                                    ),
                              label: Text(
                                isAllDownloaded
                                    ? 'Téléchargé'
                                    : isBatchDownloading
                                        ? '$downloadedCount/${tracks.length}'
                                        : 'Tout télécharger',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isAllDownloaded
                                    ? const Color(0x22FFFFFF)
                                    : const Color(0x12FFFFFF),
                                disabledBackgroundColor: isAllDownloaded
                                    ? const Color(0x22FFFFFF)
                                    : const Color(0x0EFFFFFF),
                                foregroundColor: AppTheme.textPrimary,
                                disabledForegroundColor: isAllDownloaded
                                    ? AppTheme.textPrimary
                                    : AppTheme.textSecondary,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                  side: BorderSide(
                                    color: isAllDownloaded
                                        ? AppTheme.borderSpecular
                                        : const Color(0x2EFFFFFF),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

          // 3. Liste des morceaux de l'album
          Expanded(
            child: Builder(
              builder: (context) {
                if (isLoading) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: ambientColor),
                        const SizedBox(height: 12),
                        const Text(
                          'Chargement de l\'album complet...',
                          style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                        ),
                      ],
                    ),
                  );
                }

                if (tracks.isEmpty) {
                  return const Center(
                    child: Text(
                      'Aucune autre piste trouvée pour cet album.',
                      style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                    ),
                  );
                }

                return ListView.separated(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                  itemCount: tracks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final albumTrack = tracks[index];
                    return TrackTile(
                      track: albumTrack,
                      playlistContext: tracks,
                      showDownloadButton: true,
                      onTap: onTrackTap != null ? () => onTrackTap!(albumTrack) : null,
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
