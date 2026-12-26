import 'dart:async';
import 'dart:io' show ProcessInfo;
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../models/track.dart';
import '../providers/audio_provider.dart';
import '../theme/app_theme.dart';
import 'app_network_image.dart';
import 'bottom_nav.dart';

/// Peint la barre de progression le long de l'arc supérieur « Golden Arc »
/// du dock (`BottomNavBar`) afin d'épouser exactement ses arrondis latéraux.
class _GoldenArcProgressPainter extends CustomPainter {
  final double progress;
  final double cornerRadius;
  final double strokeWidth;

  const _GoldenArcProgressPainter({
    required this.progress,
    required this.cornerRadius,
    this.strokeWidth = 2.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final inset = BottomNavBar.dockBorderWidth + strokeWidth / 2;
    final maxR = math.max(
      0.0,
      math.min(cornerRadius - inset, (size.width / 2) - inset),
    );
    final yArc = math.min(maxR + inset, size.height - inset);

    final trackPath = Path()
      ..moveTo(inset, yArc)
      ..arcToPoint(
        Offset(inset + maxR, inset),
        radius: Radius.circular(maxR),
        clockwise: true,
      )
      ..lineTo(size.width - inset - maxR, inset)
      ..arcToPoint(
        Offset(size.width - inset, yArc),
        radius: Radius.circular(maxR),
        clockwise: true,
      );

    final trackPaint = Paint()
      ..color = AppTheme.borderSubtle
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(trackPath, trackPaint);

    if (progress <= 0) return;

    final clamped = progress.clamp(0.0, 1.0);
    for (final metric in trackPath.computeMetrics()) {
      final activePath = metric.extractPath(0, metric.length * clamped);

      final glowPaint = Paint()
        ..color = const Color(0x52FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth + 2.5
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.0);
      canvas.drawPath(activePath, glowPaint);

      final activePaint = Paint()
        ..color = AppTheme.accentPure
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(activePath, activePaint);
      break;
    }
  }

  @override
  bool shouldRepaint(covariant _GoldenArcProgressPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.cornerRadius != cornerRadius ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

class _MiniPlayerProgressBar extends StatelessWidget {
  final double outerRadius;
  const _MiniPlayerProgressBar({required this.outerRadius});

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
        return CustomPaint(
          painter: _GoldenArcProgressPainter(
            progress: progress,
            cornerRadius: outerRadius,
            strokeWidth: 2.0,
          ),
        );
      },
    );
  }
}

/// Compteur compact de consommation RAM du processus (rafraîchi toutes les 2 s
/// sans reconstruire le reste du mini-lecteur).
class _RamUsagePill extends StatefulWidget {
  const _RamUsagePill();

  @override
  State<_RamUsagePill> createState() => _RamUsagePillState();
}

class _RamUsagePillState extends State<_RamUsagePill>
    with WidgetsBindingObserver {
  Timer? _timer;
  String _formattedRss = '';
  bool _isForeground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sampleRam();
    _startTimerIfNeeded();
  }

  void _startTimerIfNeeded() {
    if (kIsWeb || !_isForeground || _timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _sampleRam());
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isNowForeground = state == AppLifecycleState.resumed;
    if (isNowForeground == _isForeground) return;
    _isForeground = isNowForeground;
    if (_isForeground) {
      _sampleRam();
      _startTimerIfNeeded();
    } else {
      // Coupe le polling en arrière-plan / écran verrouillé pour zéro drain batterie
      _stopTimer();
    }
  }

  void _sampleRam() {
    if (kIsWeb) return;
    try {
      final bytes = ProcessInfo.currentRss;
      final formatted = bytes > 0 ? _formatBytes(bytes) : '';
      // Ne déclenche setState (et le repaint du BackdropFilter) que si la valeur affichée change réellement
      if (mounted && formatted != _formattedRss) {
        setState(() => _formattedRss = formatted);
      }
    } catch (_) {
      // Silencieux si la plateforme n'expose pas currentRss
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTimer();
    super.dispose();
  }

  String _formatBytes(int bytes) {
    const mb = 1024 * 1024;
    const gb = mb * 1024;
    if (bytes >= gb) {
      return '${(bytes / gb).toStringAsFixed(2)} Go';
    }
    return '${(bytes / mb).round()} Mo';
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || _formattedRss.isEmpty) return const SizedBox.shrink();

    return Tooltip(
      message: 'Consommation RAM actuelle',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: AppTheme.polishedGlassPill(
          borderColor: const Color(0x28FFFFFF),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              LucideIcons.cpu,
              size: 9.5,
              color: AppTheme.textSecondary,
            ),
            const SizedBox(width: 3),
            Text(
              _formattedRss,
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.textSilver,
                letterSpacing: 0.1,
                fontFamily: 'monospace',
                fontFeatures: [FontFeature.tabularFigures()],
                height: 1.0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bouton latéral de transport aligné sur la hauteur de la pochette (44 px)
/// pour épouser exactement les angles Golden Arc du dock.
class _ArcTransportButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final BorderRadius borderRadius;

  const _ArcTransportButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: borderRadius,
        child: SizedBox(
          width: 34,
          height: 44,
          child: Center(
            child: Icon(
              icon,
              size: 16,
              color: AppTheme.textSilver,
            ),
          ),
        ),
      ),
    );
  }
}

/// Section mini-lecteur réutilisable, alignée sur les constantes géométriques
/// uniques de `BottomNavBar` (arc = 21.0, angles tendus = 8.0, marge = 8.0).
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  /// Clé globale permettant à `FullScreenPlayer` de morpher exactement
  /// la pochette circulaire vers la forme Golden Arc du mini-lecteur.
  static final GlobalKey artworkGlobalKey = GlobalKey();

  static const double artworkSize = 44.0;
  static const double _pad = BottomNavBar.dockInnerPad; // 8.0
  static const double _arc = BottomNavBar.arcCornerRadius; // 21.0
  static const double _tight = BottomNavBar.tightCornerRadius; // 8.0
  static const double _dockInnerRadius =
      BottomNavBar.dockOuterRadius - BottomNavBar.dockBorderWidth; // 29.0

  static const BorderRadius artworkBorderRadius = BorderRadius.only(
    topLeft: Radius.circular(_arc),
    topRight: Radius.circular(_tight),
    bottomLeft: Radius.circular(_tight),
    bottomRight: Radius.circular(_tight),
  );

  static const BorderRadius _prevBorderRadius = BorderRadius.all(
    Radius.circular(_tight),
  );

  static const BorderRadius _nextBorderRadius = BorderRadius.only(
    topLeft: Radius.circular(_tight),
    topRight: Radius.circular(_arc),
    bottomLeft: Radius.circular(_tight),
    bottomRight: Radius.circular(_tight),
  );

  @override
  Widget build(BuildContext context) {
    final track = context.select<AudioProvider, Track?>((a) => a.currentTrack);
    if (track == null) return const SizedBox.shrink();

    final isPlaying = context.select<AudioProvider, bool>((a) => a.isPlaying);
    final isLoadingStream =
        context.select<AudioProvider, bool>((a) => a.isLoadingStream);

    return Stack(
      children: [
        // 1. Contenu principal avec marges (8.0) et arrondis Golden Arc uniformes
        InkWell(
          onTap: () => context.read<AudioProvider>().setIsFullPlayerOpen(true),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(_dockInnerRadius),
          ),
          child: Padding(
            padding: const EdgeInsets.all(_pad),
            child: Row(
              children: [
                // Pochette carrée : uniquement topLeft=21.0 concentrique, autres=8.0
                Container(
                  key: artworkGlobalKey,
                  decoration: BoxDecoration(
                    borderRadius: artworkBorderRadius,
                    border: Border.all(
                      color: const Color(0x26FFFFFF),
                      width: 0.8,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x66000000),
                        blurRadius: 12,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: AppNetworkImage(
                    imageUrl: track.effectiveCoverUrl,
                    width: artworkSize,
                    height: artworkSize,
                    customBorderRadius: artworkBorderRadius,
                  ),
                ),
                const SizedBox(width: 10),

                // Titre, artiste et compteur RAM discret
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
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                          letterSpacing: -0.25,
                          shadows: [
                            Shadow(color: Color(0xB3000000), blurRadius: 8),
                          ],
                        ),
                      ),
                      const SizedBox(height: 2.5),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: AppTheme.textSilver,
                                shadows: [
                                  Shadow(
                                    color: Color(0xB3000000),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const _RamUsagePill(),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),

                // Contrôles de transport sans fond interne (flottent directement sur le verre du dock)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Précédent (angles tendus 8.0)
                    _ArcTransportButton(
                      icon: LucideIcons.skip_back,
                      tooltip: 'Morceau précédent',
                      onTap: () => context.read<AudioProvider>().playPrevious(),
                      borderRadius: _prevBorderRadius,
                    ),
                    const SizedBox(width: 2),

                    // Lecture / Pause central (contraste radical Blanc pur / Encre noire)
                    GestureDetector(
                      onTap: () =>
                          context.read<AudioProvider>().togglePlayPause(),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.accentPure,
                          boxShadow: [
                            BoxShadow(
                              color: Color(0x38FFFFFF),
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
                                    color: AppTheme.inkInverse,
                                  ),
                                )
                              : Icon(
                                  isPlaying
                                      ? LucideIcons.pause
                                      : LucideIcons.play,
                                  size: 16,
                                  color: AppTheme.inkInverse,
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),

                    // Suivant (miroir exact de la pochette : topRight=21.0 concentrique, autres=8.0)
                    _ArcTransportButton(
                      icon: LucideIcons.skip_forward,
                      tooltip: 'Morceau suivant',
                      onTap: () => context.read<AudioProvider>().playNext(),
                      borderRadius: _nextBorderRadius,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        // 2. Barre de progression courbe isolée suivant l'arc supérieur Golden Arc
        const Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: BottomNavBar.dockOuterRadius + 2,
          child: IgnorePointer(
            child: _MiniPlayerProgressBar(
              outerRadius: BottomNavBar.dockOuterRadius,
            ),
          ),
        ),
      ],
    );
  }
}
