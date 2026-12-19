import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../models/track.dart';
import '../providers/audio_provider.dart';
import '../theme/app_theme.dart';
import 'app_network_image.dart';

class _MiniPlayerProgressBar extends StatelessWidget {
  final Color ambientColor;
  const _MiniPlayerProgressBar({required this.ambientColor});

  @override
  Widget build(BuildContext context) {
    final audio = context.read<AudioProvider>();
    final durationSeconds = context.select<AudioProvider, int>(
      (a) => a.duration.inSeconds > 0 ? a.duration.inSeconds : 1,
    );

    return ValueListenableBuilder<Duration>(
      valueListenable: audio.positionNotifier,
      builder: (context, pos, _) {
        final progress = (pos.inSeconds / durationSeconds).clamp(0.0, 1.0);
        return Container(
          height: 2.5,
          width: double.infinity,
          color: AppTheme.borderLight,
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: progress,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    AppTheme.primaryPink,
                    ambientColor,
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: ambientColor.withValues(alpha: 0.8),
                    blurRadius: 4,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Section mini-lecteur réutilisable, intégrée dans le dock `BottomNavBar`.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final track = context.select<AudioProvider, Track?>((a) => a.currentTrack);
    if (track == null) return const SizedBox.shrink();

    final isPlaying = context.select<AudioProvider, bool>((a) => a.isPlaying);
    final isLoadingStream = context.select<AudioProvider, bool>((a) => a.isLoadingStream);
    final ambientColor = AppTheme.parseHexColor(track.ambientColor);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Ligne de progression isolée pour 60 FPS sans rebuild du reste du dock
        _MiniPlayerProgressBar(ambientColor: ambientColor),

        // Ligne de contrôles et métadonnées
        InkWell(
          onTap: () => context.read<AudioProvider>().setIsFullPlayerOpen(true),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                AppNetworkImage(
                  imageUrl: track.effectiveCoverUrl,
                  width: 40,
                  height: 40,
                  borderRadius: 10,
                ),
                const SizedBox(width: 10),

                // Titre, artiste et état de chargement éventuel du flux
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
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: ambientColor,
                        ),
                      ),
                    ],
                  ),
                ),

                // Précédent
                IconButton(
                  onPressed: () => context.read<AudioProvider>().playPrevious(),
                  tooltip: 'Morceau précédent',
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  icon: const Icon(LucideIcons.skip_back, size: 18, color: Colors.white),
                ),

                // Lecture / Pause
                GestureDetector(
                  onTap: () => context.read<AudioProvider>().togglePlayPause(),
                  child: Container(
                    width: 36,
                    height: 36,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: ambientColor,
                      boxShadow: [
                        BoxShadow(
                          color: ambientColor.withValues(alpha: 0.6),
                          blurRadius: 10,
                        ),
                      ],
                    ),
                    child: Center(
                      child: isLoadingStream
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              isPlaying ? LucideIcons.pause : LucideIcons.play,
                              size: 16,
                              color: Colors.white,
                            ),
                    ),
                  ),
                ),

                // Suivant
                IconButton(
                  onPressed: () => context.read<AudioProvider>().playNext(),
                  tooltip: 'Morceau suivant',
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  icon: const Icon(LucideIcons.skip_forward, size: 18, color: Colors.white),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
