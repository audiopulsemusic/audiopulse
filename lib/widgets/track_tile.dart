import 'package:flutter/foundation.dart' show kIsWeb;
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
    final activeAccent = context.select<AudioProvider, Color?>(
      (a) => a.currentTrack?.id == track.id ? a.currentTrackAccentColor : null,
    );
    final effectiveAccent = isCurrent
        ? AppTheme.toMatteMineralColor(
            activeAccent ?? AppTheme.parseHexColor(effectiveTrack.ambientColor),
          )
        : null;
    final isDownloaded = (localTrack?.isDownloaded ?? effectiveTrack.isDownloaded) &&
        (localTrack?.localFilePath != null || effectiveTrack.localFilePath != null);
    final downloadProg = context.select<AudioProvider, double?>((a) => a.downloadProgress[effectiveTrack.id]);
    final isLoadingThisTrack = context.select<AudioProvider, bool>((a) => a.loadingTrackId == effectiveTrack.id);

    Offset? tapPosition;

    return InkWell(
      onTap: onTap ??
          (isCurrent
              ? () {}
              : () {
                  if (TrackActionsModal.wasRecentlyDismissed) return;
                  final audio = context.read<AudioProvider>();
                  audio.playTrack(effectiveTrack, playlistContext);
                }),
      onDoubleTap: (onTap == null && isCurrent)
          ? () {
              if (TrackActionsModal.wasRecentlyDismissed) return;
              context.read<AudioProvider>().seek(Duration.zero);
            }
          : null,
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
      borderRadius: BorderRadius.circular(18),
      child: CustomPaint(
        foregroundPainter: isCurrent && effectiveAccent != null
            ? _MatteChamferPainter(
                accentColor: effectiveAccent,
                borderRadius: 18,
              )
            : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: AppTheme.matteRoughGlassDecoration(
            borderRadius: 18,
            isActive: isCurrent,
            accentColor: effectiveAccent,
            borderColor: isCurrent
                ? null
                : const Color(0x1CFFFFFF),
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
                    Row(
                      children: [
                        if (isCurrent) ...[
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.only(right: 7),
                            decoration: BoxDecoration(
                              color: Color.lerp(
                                effectiveAccent ?? AppTheme.accentPure,
                                const Color(0xFFE4E4E7),
                                0.35,
                              ),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0x38000000),
                                width: 0.6,
                              ),
                            ),
                          ),
                        ],
                      Expanded(
                        child: Text(
                          effectiveTrack.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w600,
                            color: AppTheme.textPrimary,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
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
                            color: isCurrent
                                ? AppTheme.textSilver
                                : AppTheme.textSecondary,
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
                const SizedBox(
                  width: 36,
                  height: 36,
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.accentPure,
                      ),
                    ),
                  ),
                )
              else if (showDownloadButton && !kIsWeb)
                if (downloadProg != null)
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          value: downloadProg > 0 ? downloadProg : null,
                          strokeWidth: 2.2,
                          color: AppTheme.accentPure,
                          backgroundColor: AppTheme.borderLight,
                        ),
                      ),
                    ),
                  )
                else if (isDownloaded)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {},
                    onDoubleTap: () {},
                    child: const Tooltip(
                      message: 'Déjà téléchargé',
                      child: SizedBox(
                        width: 36,
                        height: 36,
                        child: Center(
                          child: Icon(
                            LucideIcons.circle_check,
                            size: 17,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      onPressed: () async {
                        final audio = context.read<AudioProvider>();
                        await audio.toggleDownload(
                          effectiveTrack.id,
                          effectiveTrack,
                        );
                      },
                      tooltip: 'Télécharger en local',
                      icon: const Icon(
                        LucideIcons.download,
                        size: 17,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ),
              Text(
                AppTheme.formatDuration(effectiveTrack.duration),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textMuted,
                  fontFamily: 'monospace',
                  fontFeatures: [FontFeature.tabularFigures()],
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
      ),
    );
  }
}

/// Peint un micro-chanfrein intérieur sec (arête supérieure poudrée + gorge
/// inférieure sombre, sans aucun reflet glossy) donnant l'épaisseur tactile
/// d'une plaque de verre dépoli sablé usinée.
class _MatteChamferPainter extends CustomPainter {
  final Color accentColor;
  final double borderRadius;

  const _MatteChamferPainter({
    required this.accentColor,
    required this.borderRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (rect.isEmpty) return;

    final innerRRect = RRect.fromRectAndRadius(
      rect.deflate(1.15),
      Radius.circular(borderRadius - 1.15),
    );

    // Arête supérieure sablée mate + assombrissement interne inférieur
    final chamferPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.lerp(accentColor, const Color(0xFFD4D4D8), 0.38)!
              .withValues(alpha: 0.24),
          const Color(0x00000000),
          const Color(0x52000000),
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(rect);

    canvas.drawRRect(innerRRect, chamferPaint);

    // Fin reflet satiné de polissage mat sur l'arête supérieure (fondu aux bords,
    // sans flou GPU ni brillance plastique).
    final edgeInset = borderRadius * 0.85;
    if (size.width > edgeInset * 2) {
      final topEdgeRect = Rect.fromLTWH(edgeInset, 0.9, size.width - edgeInset * 2, 0.75);
      final satinRimPaint = Paint()
        ..strokeWidth = 0.75
        ..strokeCap = StrokeCap.round
        ..shader = LinearGradient(
          colors: [
            const Color(0x00FFFFFF),
            Color.lerp(accentColor, Colors.white, 0.55)!.withValues(alpha: 0.30),
            const Color(0x00FFFFFF),
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(topEdgeRect);
      canvas.drawLine(
        Offset(edgeInset, 1.15),
        Offset(size.width - edgeInset, 1.15),
        satinRimPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MatteChamferPainter oldDelegate) {
    return oldDelegate.accentColor != accentColor ||
        oldDelegate.borderRadius != borderRadius;
  }
}
