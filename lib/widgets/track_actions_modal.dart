import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';

import '../models/artist.dart';
import '../models/track.dart';
import '../providers/audio_provider.dart';
import '../theme/app_theme.dart';
import '../utils/platform_env.dart';
import 'album_playlist_stage.dart';
import 'app_network_image.dart';
import 'track_metadata_badges.dart';

/// Modal contextuel pour les morceaux de musique (appui long tactile / clic droit bureau)
class TrackActionsModal {
  TrackActionsModal._();

  /// Horodatage de fermeture du dernier modal / menu pour éviter les clics fantômes (ghost taps)
  static DateTime lastDismissedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Indique si un menu ou bottom sheet contextuel vient d'être fermé (protection anti-clic intempestif)
  static bool get wasRecentlyDismissed =>
      DateTime.now().difference(lastDismissedAt).inMilliseconds < 450;

  /// Affiche le menu contextuel selon la plateforme et la position du clic
  static Future<void> show(
    BuildContext context,
    Track track, {
    Offset? tapPosition,
  }) async {
    final isDesktop = PlatformEnv.isDesktopNative;

    if (isDesktop && tapPosition != null) {
      await _showDesktopMenu(context, track, tapPosition);
    } else {
      await _showMobileBottomSheet(context, track);
    }
  }

  /// Menu contextuel flottant pour Desktop (au curseur de la souris)
  static Future<void> _showDesktopMenu(
    BuildContext context,
    Track track,
    Offset position,
  ) async {
    final audio = context.read<AudioProvider>();
    final isDownloaded = audio.allTracks.any((t) => t.id == track.id && t.isDownloaded) || track.isDownloaded;
    final hasAlbum = track.album.isNotEmpty &&
        track.album != 'Single' &&
        track.album != 'Single Web' &&
        track.album != 'Streaming Web' &&
        track.album != 'Master Hi-Fi • 320k eq';

    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    final rect = overlay != null
        ? RelativeRect.fromRect(
            Rect.fromLTWH(position.dx, position.dy, 1, 1),
            Offset.zero & overlay.size,
          )
        : RelativeRect.fromLTRB(position.dx, position.dy, position.dx + 1, position.dy + 1);

    final action = await showMenu<String>(
      context: context,
      position: rect,
      color: AppTheme.surfaceElevated,
      elevation: 12,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0x26FFFFFF), width: 0.8),
      ),
      items: [
        // En-tête avec Jaquette, Titre, Artiste
        PopupMenuItem<String>(
          enabled: false,
          child: Row(
            children: [
              AppNetworkImage(
                imageUrl: track.effectiveCoverUrl,
                width: 38,
                height: 38,
                borderRadius: 8,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        TrackBadgesRow(track: track),
                        Expanded(
                          child: Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(height: 1),

        // 1. Lire juste après
        _buildPopupItem(
          value: 'play_next',
          icon: LucideIcons.list_plus,
          label: 'Lire juste après',
          iconColor: AppTheme.textPrimary,
        ),

        // 2. Ajouter à la file d'attente
        _buildPopupItem(
          value: 'add_to_queue',
          icon: LucideIcons.list_music,
          label: 'Ajouter à la file d\'attente',
          iconColor: AppTheme.textSilver,
        ),

        // 3. Télécharger ou Supprimer la musique (natif uniquement pour le téléchargement)
        if (!kIsWeb)
          _buildPopupItem(
            value: isDownloaded ? 'delete_track' : 'toggle_download',
            icon: isDownloaded ? LucideIcons.trash : LucideIcons.download,
            label: isDownloaded ? 'Supprimer la musique' : 'Télécharger (Studio)',
            iconColor: isDownloaded
                ? AppTheme.accentDestructiveSoft
                : AppTheme.textPrimary,
          ),

        // 4. Accéder à l'artiste
        _buildPopupItem(
          value: 'go_artist',
          icon: LucideIcons.user,
          label: 'Voir l\'artiste',
          iconColor: AppTheme.textSecondary,
        ),

        // 5. Accéder à l'album (si disponible)
        if (hasAlbum)
          _buildPopupItem(
            value: 'go_album',
            icon: LucideIcons.disc,
            label: 'Voir l\'album',
            iconColor: AppTheme.textSecondary,
          ),

        // 6. Infos & Qualité audio
        _buildPopupItem(
          value: 'info',
          icon: LucideIcons.info,
          label: 'Détails & Qualité audio',
          iconColor: AppTheme.textSilver,
        ),
      ],
    );

    lastDismissedAt = DateTime.now();

    if (action != null && context.mounted) {
      _handleAction(context, action, track, isDownloaded);
    }
  }

  static PopupMenuItem<String> _buildPopupItem({
    required String value,
    required IconData icon,
    required String label,
    required Color iconColor,
  }) {
    return PopupMenuItem<String>(
      value: value,
      height: 40,
      child: Row(
        children: [
          Icon(icon, size: 16, color: iconColor),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  /// Bottom Sheet moderne pour Mobile / Écran tactile
  static Future<void> _showMobileBottomSheet(BuildContext context, Track track) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surfaceSheet,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (modalContext) {
        final audio = modalContext.watch<AudioProvider>();
        final isDownloaded = audio.allTracks.any((t) => t.id == track.id && t.isDownloaded) || track.isDownloaded;
        final hasAlbum = track.album.isNotEmpty &&
            track.album != 'Single' &&
            track.album != 'Single Web' &&
            track.album != 'Streaming Web' &&
            track.album != 'Master Hi-Fi • 320k eq';

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Poignée de glissement
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // En-tête : Jaquette, Titre, Artiste, Badges
                Row(
                  children: [
                    AppNetworkImage(
                      imageUrl: track.effectiveCoverUrl,
                      width: 52,
                      height: 52,
                      borderRadius: 12,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              TrackBadgesRow(track: track),
                              Expanded(
                                child: Text(
                                  track.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(color: Color(0x1AFFFFFF), height: 1),
                const SizedBox(height: 8),

                // Liste des actions
                // 1. Lire juste après
                _buildActionTile(
                  context: modalContext,
                  icon: LucideIcons.list_plus,
                  label: 'Lire juste après',
                  subtitle: 'Insérer juste après la lecture en cours',
                  iconColor: AppTheme.textPrimary,
                  onTap: () {
                    Navigator.of(modalContext).pop();
                    _handleAction(context, 'play_next', track, isDownloaded);
                  },
                ),

                // 2. Ajouter à la file d'attente
                _buildActionTile(
                  context: modalContext,
                  icon: LucideIcons.list_music,
                  label: 'Ajouter à la file d\'attente',
                  subtitle: 'Placer à la fin de la file de lecture',
                  iconColor: AppTheme.textSilver,
                  onTap: () {
                    Navigator.of(modalContext).pop();
                    _handleAction(context, 'add_to_queue', track, isDownloaded);
                  },
                ),

                // 3. Télécharger ou Supprimer la musique (natif uniquement pour le téléchargement)
                if (!kIsWeb)
                  _buildActionTile(
                    context: modalContext,
                    icon: isDownloaded ? LucideIcons.trash : LucideIcons.download,
                    label: isDownloaded ? 'Supprimer la musique' : 'Télécharger (Studio)',
                    subtitle: isDownloaded
                        ? 'Supprimer de la liste et du stockage local'
                        : 'Audio haute fidélité pour une écoute sans connexion',
                    iconColor: isDownloaded
                        ? AppTheme.accentDestructiveSoft
                        : AppTheme.textPrimary,
                    onTap: () {
                      Navigator.of(modalContext).pop();
                      _handleAction(
                        context,
                        isDownloaded ? 'delete_track' : 'toggle_download',
                        track,
                        isDownloaded,
                      );
                    },
                  ),

                // 4. Accéder à l'artiste
                _buildActionTile(
                  context: modalContext,
                  icon: LucideIcons.user,
                  label: 'Voir l\'artiste',
                  subtitle: track.artist,
                  iconColor: AppTheme.textSecondary,
                  onTap: () {
                    Navigator.of(modalContext).pop();
                    _handleAction(context, 'go_artist', track, isDownloaded);
                  },
                ),

                // 5. Accéder à l'album
                if (hasAlbum)
                  _buildActionTile(
                    context: modalContext,
                    icon: LucideIcons.disc,
                    label: 'Voir l\'album',
                    subtitle: track.album,
                    iconColor: AppTheme.textSecondary,
                    onTap: () {
                      Navigator.of(modalContext).pop();
                      _handleAction(context, 'go_album', track, isDownloaded);
                    },
                  ),

                // 6. Infos & Qualité audio
                _buildActionTile(
                  context: modalContext,
                  icon: LucideIcons.info,
                  label: 'Détails & Qualité audio',
                  subtitle: 'Débit, format et conteneur du flux',
                  iconColor: AppTheme.textSilver,
                  onTap: () {
                    Navigator.of(modalContext).pop();
                    _handleAction(context, 'info', track, isDownloaded);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
    lastDismissedAt = DateTime.now();
  }

  static Widget _buildActionTile({
    required BuildContext context,
    required IconData icon,
    required String label,
    required String subtitle,
    required Color iconColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const Icon(LucideIcons.chevron_right, size: 16, color: Colors.white24),
          ],
        ),
      ),
    );
  }

  /// Exécute l'action sélectionnée
  static void _handleAction(
    BuildContext context,
    String action,
    Track track,
    bool isDownloaded,
  ) {
    final audio = context.read<AudioProvider>();

    switch (action) {
      case 'play_next':
        audio.playNextTrack(track);
        _showToast(context, 'Sera lu juste après : "${track.title}"');
        break;

      case 'add_to_queue':
        audio.addToQueue(track);
        _showToast(context, 'Ajouté à la file d\'attente : "${track.title}"');
        break;

      case 'delete_track':
        audio.deleteTrack(track.id, track);
        _showToast(
          context,
          kIsWeb
              ? 'Suppression de "${track.title}" de la bibliothèque...'
              : 'Suppression de "${track.title}" (liste et stockage local)...',
        );
        break;

      case 'toggle_download':
        audio.toggleDownload(track.id, track);
        _showToast(
          context,
          isDownloaded
              ? 'Suppression de "${track.title}" en cours...'
              : 'Téléchargement studio de "${track.title}" lancé...',
        );
        break;

      case 'go_artist':
        if (track.source == 'youtube') {
          audio.resolveUnofficialTrackForNavigation(track).then((artistObj) {
            audio.selectArtistAndNavigate(artistObj);
          });
        } else {
          final artistObj = Artist(
            id: track.artistId.isNotEmpty ? track.artistId : track.artist,
            name: track.artist,
            avatarUrl: track.artistAvatarUrl,
            bannerUrl: '',
            bio: 'Artiste Officiel',
            tracks: const [],
            albums: const [],
          );
          audio.selectArtistAndNavigate(artistObj);
        }
        break;

      case 'go_album':
        AlbumPlaylistStage.showAsBottomSheet(
          context,
          matchTrack: track,
          title: track.album,
          artist: track.artist,
        );
        break;

      case 'info':
        _showTrackInfoDialog(context, track);
        break;
    }
  }

  /// Boîte de dialogue présentant les détails techniques et la qualité audio du morceau
  static void _showTrackInfoDialog(BuildContext context, Track track) {
    final durationStr = AppTheme.formatDuration(track.duration);
    final isApple = PlatformEnv.prefersAppleAudio;
    final tier = track.qualityTier;
    final formatAndContainer = _describeAudioFormatAndContainer(track, isApple: isApple);

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: AppTheme.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0x26FFFFFF)),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0x14FFFFFF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.borderLight, width: 0.7),
                ),
                child: const Icon(LucideIcons.info, color: AppTheme.textPrimary, size: 18),
              ),
              const SizedBox(width: 10),
              const Text(
                'Détails & Qualité audio',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildInfoRow('Titre', track.title),
              _buildInfoRow('Artiste', track.artist),
              if (track.album.isNotEmpty) _buildInfoRow('Album', track.album),
              _buildInfoRow('Durée', durationStr),
              _buildInfoRow(
                'Qualité audio',
                track.bitrate > 0
                    ? '${tier.badgeLabel} • ${track.bitrate} kbps (Mesuré)'
                    : 'Non mesurée (en attente de lecture)',
                valueColor: track.bitrate > 0 ? AppTheme.textPrimary : AppTheme.textMuted,
              ),
              _buildInfoRow('Format audio', formatAndContainer.format),
              _buildInfoRow('Conteneur', formatAndContainer.container),
              _buildInfoRow(
                'Source',
                track.source == 'music' ? 'YouTube Music (Officiel)' : 'YouTube Vidéo Audio',
                valueColor: track.source == 'music' ? AppTheme.textPrimary : AppTheme.textSecondary,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text(
                'Fermer',
                style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );
  }

  static ({String format, String container}) _describeAudioFormatAndContainer(
    Track track, {
    required bool isApple,
  }) {
    final localPath = track.localFilePath?.trim().toLowerCase() ?? '';
    if (!kIsWeb && track.isDownloaded && localPath.isNotEmpty) {
      if (localPath.endsWith('.webm') || localPath.endsWith('.opus')) {
        return (format: 'Opus Audio (Pur)', container: '.webm / .opus (WebM Audio)');
      }
      if (localPath.endsWith('.ogg')) {
        return (format: 'Ogg / Opus Audio', container: '.ogg (Ogg Audio)');
      }
      if (localPath.endsWith('.mp3')) {
        return (format: 'MP3 Audio', container: '.mp3 (MPEG Audio)');
      }
      if (localPath.endsWith('.m4a') || localPath.endsWith('.aac') || localPath.endsWith('.mp4')) {
        return (format: 'AAC-LC Audio', container: '.m4a (MPEG-4 Audio)');
      }
    }
    if (!isApple && track.qualityTier == AudioQualityTier.hifi) {
      return (format: 'Opus / AAC Audio', container: 'Flux adaptatif (.webm / .m4a)');
    }
    return (format: 'AAC Audio', container: 'Flux progressif (.mp4 / .m4a)');
  }

  static Widget _buildInfoRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 95,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11, color: AppTheme.textMuted, fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 11.5,
                color: valueColor ?? Colors.white70,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static void _showToast(BuildContext context, String message) {
    AppTheme.showToast(context, message);
  }
}

