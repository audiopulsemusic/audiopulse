import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../models/track.dart';
import '../providers/audio_provider.dart';
import '../theme/app_theme.dart';
import 'app_network_image.dart';
import 'track_actions_modal.dart';
import 'track_metadata_badges.dart';

/// Reusable unified track item component used across all views of AudioPulse
class TrackTile extends StatelessWidget {
  final Track track;
  final List<Track>? playlistContext;
  final VoidCallback? onTap;
  final bool showDownloadButton;
  final Widget? trailing;

  const TrackTile({
    super.key,
    required this.track,
    this.playlistContext,
    this.onTap,
    this.showDownloadButton = true,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final currentTrack = context.select<AudioProvider, Track?>(
      (a) => a.currentTrack?.id == track.id ? a.currentTrack : null,
    );
    final localTrack = context.select<AudioProvider, Track?>(
      (a) => a.libraryController.trackById(track.id),
    );
    final baseTrack = currentTrack ?? localTrack ?? track;
    final measuredBitrate = baseTrack.bitrate > 0
        ? baseTrack.bitrate
        : ((currentTrack?.bitrate ?? 0) > 0
            ? currentTrack!.bitrate
            : ((localTrack?.bitrate ?? 0) > 0 ? localTrack!.bitrate : track.bitrate));
    final effectiveTrack = baseTrack.bitrate == measuredBitrate
        ? baseTrack
        : baseTrack.copyWith(bitrate: measuredBitrate);

    final isCurrent = currentTrack != null;
    final isDownloaded = (localTrack?.isDownloaded ?? effectiveTrack.isDownloaded) &&
        (localTrack?.localFilePath != null || effectiveTrack.localFilePath != null);
    final downloadProg = context.select<AudioProvider, double?>((a) => a.downloadProgress[effectiveTrack.id]);
    final isLoadingThisTrack = context.select<AudioProvider, bool>((a) => a.loadingTrackId == effectiveTrack.id);
    final ambientColor = AppTheme.parseHexColor(effectiveTrack.ambientColor);

    Offset? tapPosition;

    return InkWell(
      onTap: onTap ?? () {
        if (TrackActionsModal.wasRecentlyDismissed) return;
        final audio = context.read<AudioProvider>();
        audio.playTrack(effectiveTrack, playlistContext);
      },
      onTapDown: (details) {
        tapPosition = details.globalPosition;
      },
      onLongPress: () {
        TrackActionsModal.show(context, effectiveTrack, tapPosition: tapPosition);
      },
      onSecondaryTapDown: (details) {
        tapPosition = details.globalPosition;
      },
      onSecondaryTap: () {
        TrackActionsModal.show(context, effectiveTrack, tapPosition: tapPosition);
      },
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isCurrent ? const Color(0x26EC4899) : AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isCurrent
                ? AppTheme.primaryPink.withValues(alpha: 0.6)
                : const Color(0x1AFFFFFF),
          ),
        ),
        child: Row(
          children: [
            // Cover Artwork (Clean)
            AppNetworkImage(
              imageUrl: effectiveTrack.effectiveCoverUrl,
              width: 44,
              height: 44,
              borderRadius: 10,
            ),
            const SizedBox(width: 12),

            // Track Title & Artist Name
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    effectiveTrack.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: isCurrent ? AppTheme.primaryPink : Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      TrackBadgesRow(track: effectiveTrack),
                      Expanded(
                        child: Text(
                          effectiveTrack.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: isCurrent ? ambientColor : AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),

            // Trailing Actions (Loading Indicator / Download Button + Duration)
            if (trailing != null)
              trailing!
            else ...[
              if (isLoadingThisTrack)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.primaryPink,
                    ),
                  ),
                )
              else if (showDownloadButton)
                if (downloadProg != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        value: downloadProg > 0 ? downloadProg : null,
                        strokeWidth: 2.5,
                        color: AppTheme.accentEmerald,
                      ),
                    ),
                  )
                else
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      final audio = context.read<AudioProvider>();
                      if (!audio.allTracks.any((t) => t.id == effectiveTrack.id)) {
                        await audio.playTrack(effectiveTrack);
                      }
                      await audio.toggleDownload(effectiveTrack.id);
                    },
                    tooltip: 'Télécharger en local',
                    icon: Icon(
                      isDownloaded ? LucideIcons.circle_check : LucideIcons.download,
                      size: 17,
                      color: isDownloaded ? AppTheme.accentEmerald : AppTheme.textMuted,
                    ),
                  ),
              Text(
                AppTheme.formatDuration(effectiveTrack.duration),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textMuted,
                  fontFamily: 'monospace',
                ),
              ),
              const SizedBox(width: 4),
              // Bouton Options contextuelles 3-points (Clic gauche PC & tactile)
              Builder(
                builder: (btnContext) {
                  return IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                    tooltip: 'Options du morceau',
                    icon: const Icon(
                      LucideIcons.ellipsis_vertical,
                      size: 15,
                      color: AppTheme.textMuted,
                    ),
                    onPressed: () {
                      final renderBox = btnContext.findRenderObject() as RenderBox?;
                      final offset = renderBox?.localToGlobal(Offset.zero);
                      final position = offset != null
                          ? Offset(offset.dx, offset.dy + renderBox!.size.height)
                          : null;
                      TrackActionsModal.show(context, effectiveTrack, tapPosition: position);
                    },
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
