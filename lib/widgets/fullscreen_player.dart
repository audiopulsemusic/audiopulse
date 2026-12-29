import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../providers/audio_provider.dart';
import '../models/track.dart';
import '../services/local_artwork_service.dart';
import '../utils/file_image_compat.dart';
import '../theme/app_theme.dart';
import 'app_network_image.dart';
import 'album_playlist_stage.dart';
import 'bottom_nav.dart';
import 'glass_surface.dart';
import 'mini_player.dart';
import 'queue_drawer.dart';
import 'track_metadata_badges.dart';

class FullScreenPlayer extends StatefulWidget {
  const FullScreenPlayer({super.key});

  @override
  State<FullScreenPlayer> createState() => _FullScreenPlayerState();
}

class _FullScreenPlayerState extends State<FullScreenPlayer>
    with SingleTickerProviderStateMixin {
  final PageController _pageController = PageController(initialPage: 0);
  final GlobalKey _rootKey = GlobalKey();
  final GlobalKey _fullArtworkKey = GlobalKey();
  // Clé globale permettant à Flutter de reparenter l'UNIQUE AppNetworkImage
  // entre le disque de la page 0 et la couche en vol sans jamais le démonter.
  final GlobalKey _sharedArtworkKey = GlobalKey();
  final Map<String, Color> _paletteCache = {};
  Color? _extractedColor;
  String _lastCoverUrl = '';
  String _pendingCoverUrl = '';
  Color? _pendingFallbackColor;

  late final AnimationController _transitionController;
  bool _lastIsOpen = false;
  bool _shouldRender = false;
  bool _isDraggingDismiss = false;
  double _dragDistance = 0.0;
  Rect? _cachedMiniRect;
  Rect? _cachedFullRect;

  // État local de défilement fluide (zéro-latence à 60/120 FPS)
  bool _isDraggingScrubber = false;
  double _dragProgress = 0.0;
  // 0 = Album, 1 = File d'attente (Page 1 du PageView)
  int _secondaryPageMode = 0;

  @override
  void initState() {
    super.initState();
    _transitionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 480),
      reverseDuration: const Duration(milliseconds: 520),
    )..addStatusListener((status) {
        if (status == AnimationStatus.dismissed && !_lastIsOpen && mounted) {
          setState(() => _shouldRender = false);
        } else if (status == AnimationStatus.completed &&
            _lastIsOpen &&
            mounted &&
            _pendingCoverUrl.isNotEmpty) {
          final cover = _pendingCoverUrl;
          final fallback = _pendingFallbackColor ?? AppTheme.accentPure;
          _pendingCoverUrl = '';
          _extractColor(cover, fallback);
        }
      });

    // Si le lecteur est déjà ouvert au premier build (ex. test widget / deep-link),
    // on affiche immédiatement l'état ouvert sans animation initiale superflue.
    final initiallyOpen = context.read<AudioProvider>().isFullPlayerOpen;
    _lastIsOpen = initiallyOpen;
    if (initiallyOpen) {
      _shouldRender = true;
      _transitionController.value = 1.0;
    }
  }

  @override
  void dispose() {
    _transitionController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  Rect? _localRectOf(GlobalKey key) {
    final targetBox = key.currentContext?.findRenderObject() as RenderBox?;
    if (targetBox == null || !targetBox.hasSize) return null;
    final globalPos = targetBox.localToGlobal(Offset.zero);
    final rootBox = _rootKey.currentContext?.findRenderObject() as RenderBox?;
    final rootOffset = (rootBox != null && rootBox.hasSize)
        ? rootBox.localToGlobal(Offset.zero)
        : Offset.zero;
    return (globalPos - rootOffset) & targetBox.size;
  }

  void _captureRects() {
    final mini = _localRectOf(MiniPlayer.artworkGlobalKey);
    if (mini != null) _cachedMiniRect = mini;
    final atPageZero =
        !_pageController.hasClients || _pageController.offset.abs() < 1.0;
    if (atPageZero) {
      final full = _localRectOf(_fullArtworkKey);
      if (full != null) _cachedFullRect = full;
    }
  }

  Rect _resolvedMiniRect(Size size) {
    final live = _localRectOf(MiniPlayer.artworkGlobalKey);
    if (live != null) {
      _cachedMiniRect = live;
      return live;
    }
    if (_cachedMiniRect != null) return _cachedMiniRect!;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Rect.fromLTWH(
      22,
      size.height - safeBottom - 140,
      MiniPlayer.artworkSize,
      MiniPlayer.artworkSize,
    );
  }

  Rect _resolvedFullRect(Size size) {
    final atPageZero =
        !_pageController.hasClients || _pageController.offset.abs() < 1.0;
    if (atPageZero) {
      final live = _localRectOf(_fullArtworkKey);
      if (live != null) {
        _cachedFullRect = live;
        return live;
      }
    }
    if (_cachedFullRect != null) return _cachedFullRect!;
    final stageWidth = math.min(size.width, 640.0) - 28.0;
    final discSize = math.max(180.0, stageWidth - 28.0);
    final left = (size.width - discSize) / 2;
    final top = (size.height - discSize) / 2 - 24;
    return Rect.fromLTWH(left, top, discSize, discSize);
  }

  void _syncOpenState(bool isOpen) {
    if (isOpen == _lastIsOpen) return;
    _lastIsOpen = isOpen;

    if (isOpen) {
      _shouldRender = true;
      _isDraggingDismiss = false;
      _dragDistance = 0.0;
      _captureRects();
      _transitionController.forward(from: _transitionController.value);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_lastIsOpen) return;
        if (_pageController.hasClients && _pageController.offset.abs() > 1.0) {
          _pageController.jumpToPage(0);
        }
        _captureRects();
      });
    } else {
      _captureRects();
      _isDraggingDismiss = false;
      _dragDistance = 0.0;
      if (_transitionController.isDismissed) {
        _shouldRender = false;
      }
      // Ne jamais appeler jumpToPage de façon synchrone pendant build().
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _lastIsOpen) return;
        if (_pageController.hasClients && _pageController.offset.abs() > 1.0) {
          _pageController.jumpToPage(0);
        }
        if (_transitionController.isDismissed) {
          if (_shouldRender && mounted) {
            setState(() => _shouldRender = false);
          }
        } else {
          _transitionController.reverse();
        }
      });
    }
  }

  void _onDismissDragStart(DragStartDetails details) {
    _captureRects();
    _isDraggingDismiss = true;
    _dragDistance = 0.0;
  }

  void _onDismissDragUpdate(DragUpdateDetails details) {
    if (!_isDraggingDismiss) return;
    _dragDistance = math.max(0.0, _dragDistance + details.delta.dy);
    final progress = (1.0 - (_dragDistance / 320.0)).clamp(0.0, 1.0);
    _transitionController.value = progress;
  }

  void _closePlayer(AudioProvider audio) {
    if (!audio.isFullPlayerOpen &&
        !_lastIsOpen &&
        _transitionController.value <= 0.0) {
      return;
    }
    _captureRects();
    _isDraggingDismiss = false;
    _dragDistance = 0.0;
    _lastIsOpen = false;
    // Mettre à jour le provider immédiatement pour éviter qu'un rebuild en
    // cours d'animation (durée, lecture, couleur) ne ré-ouvre le plein écran.
    if (audio.isFullPlayerOpen) {
      audio.setIsFullPlayerOpen(false);
    }
    if (_pageController.hasClients && _pageController.offset.abs() > 1.0) {
      _pageController.jumpToPage(0);
    }
    if (_transitionController.isDismissed) {
      if (_shouldRender && mounted) {
        setState(() => _shouldRender = false);
      }
    } else {
      _transitionController.reverse();
    }
  }

  void _onDismissDragEnd(DragEndDetails details, AudioProvider audio) {
    if (!_isDraggingDismiss) return;
    _isDraggingDismiss = false;
    final velocity = details.primaryVelocity ?? 0.0;
    if (velocity > 520 || _transitionController.value < 0.78) {
      _closePlayer(audio);
    } else {
      _transitionController.forward();
    }
  }

  void _onDismissDragCancel() {
    if (!_isDraggingDismiss) return;
    _isDraggingDismiss = false;
    _transitionController.forward();
  }

  String _formatTime(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds < 10 ? '0' : ''}$seconds';
  }

  void _extractColor(String coverUrl, Color fallback) {
    if (coverUrl.isEmpty ||
        (coverUrl == _lastCoverUrl && _extractedColor != null)) {
      return;
    }
    _lastCoverUrl = coverUrl;

    if (_paletteCache.containsKey(coverUrl)) {
      setState(() => _extractedColor = _paletteCache[coverUrl]);
      return;
    }

    final localFile =
        LocalArtworkService.instance.resolveLocalFileSync(coverUrl);
    if (localFile == null &&
        (coverUrl.startsWith('/') || coverUrl.startsWith('file://'))) {
      setState(() => _extractedColor = fallback);
      return;
    }
    final ImageProvider<Object> baseProvider = localFile != null
        ? createFileImageProvider(localFile.path)
        : NetworkImage(LocalArtworkService.normalizeArtworkUrl(coverUrl));

    ColorScheme.fromImageProvider(
      provider: ResizeImage(baseProvider, width: 60, height: 60),
      brightness: Brightness.dark,
    ).timeout(const Duration(seconds: 2)).then((scheme) {
      final color = scheme.primary;
      _paletteCache[coverUrl] = color;
      if (mounted) {
        setState(() => _extractedColor = color);
      }
    }).catchError((_) {
      if (mounted) {
        setState(() => _extractedColor = fallback);
      }
    });
  }

  void _openSecondaryPage(AudioProvider audio, Track track, int mode) {
    setState(() => _secondaryPageMode = mode);
    if (mode == 0) {
      audio.loadAlbumTracks(track);
    }
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        1,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  Widget _buildSharedArtwork(
    String effectiveCover, {
    required double width,
    required double height,
    required BorderRadius borderRadius,
    required double glossOpacity,
  }) {
    return Stack(
      key: _sharedArtworkKey,
      fit: StackFit.expand,
      children: [
        AppNetworkImage(
          key: const ValueKey('shared_player_artwork'),
          imageUrl: effectiveCover,
          width: width,
          height: height,
          customBorderRadius: borderRadius,
        ),
        if (glossOpacity > 0.05)
          ClipRRect(
            borderRadius: borderRadius,
            child: Opacity(
              opacity: glossOpacity,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0x24FFFFFF),
                      Colors.transparent,
                      Color(0x47000000),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = context.read<AudioProvider>();
    final isOpen = context.select<AudioProvider, bool>((a) => a.isFullPlayerOpen);
    final track = context.select<AudioProvider, Track?>((a) => a.currentTrack);
    final isPlaying = context.select<AudioProvider, bool>((a) => a.isPlaying);
    final duration = context.select<AudioProvider, Duration>((a) => a.duration);
    final isShuffle = context.select<AudioProvider, bool>((a) => a.isShuffle);
    final repeatMode = context.select<AudioProvider, String>((a) => a.repeatMode);

    _syncOpenState(isOpen);

    if (!_shouldRender || track == null) return const SizedBox.shrink();

    final effectiveCover = track.effectiveCoverUrl;
    final sharedAccent =
        context.select<AudioProvider, Color?>((a) => a.currentTrackAccentColor);
    final fallbackColor =
        sharedAccent ?? AppTheme.parseHexColor(track.ambientColor);
    // Réutilise immédiatement la couleur d'accentuation partagée d'AudioProvider
    // (évite un second décodage bitmap à l'ouverture du plein écran).
    final dynamicAccentColor = sharedAccent ?? _extractedColor ?? fallbackColor;
    if (sharedAccent == null &&
        effectiveCover.isNotEmpty &&
        effectiveCover != _lastCoverUrl) {
      if (_paletteCache.containsKey(effectiveCover)) {
        _lastCoverUrl = effectiveCover;
        _extractedColor = _paletteCache[effectiveCover];
      } else if (_transitionController.status == AnimationStatus.completed) {
        _pendingCoverUrl = effectiveCover;
        _pendingFallbackColor = fallbackColor;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _pendingCoverUrl.isEmpty) return;
          final cover = _pendingCoverUrl;
          final fallback = _pendingFallbackColor ?? AppTheme.accentPure;
          _pendingCoverUrl = '';
          _extractColor(cover, fallback);
        });
      } else {
        _pendingCoverUrl = effectiveCover;
        _pendingFallbackColor = fallbackColor;
      }
    }

    return IgnorePointer(
      ignoring: !isOpen && !_isDraggingDismiss,
      child: Focus(
        autofocus: isOpen,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            _closePlayer(audio);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: LayoutBuilder(
          key: _rootKey,
          builder: (context, constraints) {
            final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);

            return AnimatedBuilder(
              animation: _transitionController,
              builder: (context, child) {
                final rawT = _transitionController.value;
                // closeT : 0.0 = plein écran ouvert, 1.0 = réduit sur MiniPlayer
                final closeT = 1.0 - rawT;

                // Acte 1 (0.00 -> 0.34) : le cercle néon & l'anneau se réduisent et s'estompent
                final ringProgress = 1.0 -
                    const Interval(0.00, 0.34, curve: Curves.easeInCubic)
                        .transform(closeT);
                // Acte 2 (0.08 -> 0.54) : le cadran puis l'interface disparaissent progressivement
                final dialProgress = 1.0 -
                    const Interval(0.08, 0.38, curve: Curves.easeInCubic)
                        .transform(closeT);
                final chromeProgress = 1.0 -
                    const Interval(0.16, 0.54, curve: Curves.easeInOutCubic)
                        .transform(closeT);
                final backdropProgress = 1.0 -
                    const Interval(0.32, 0.90, curve: Curves.easeInOutCubic)
                        .transform(closeT);
                // Acte 3 (0.24 -> 1.00) : l'UNIQUE image d'album se déplace, rétrécit
                // et se transforme du cercle en carré Golden Arc du MiniPlayer
                final flightT =
                    const Interval(0.24, 1.00, curve: Curves.easeInOutCubic)
                        .transform(closeT);
                final isInFlight = flightT > 0.001;

                final miniRect = _resolvedMiniRect(viewportSize);
                final fullRect = _resolvedFullRect(viewportSize);
                final currentRect = Rect.lerp(fullRect, miniRect, flightT)!;
                final fullRadius = BorderRadius.circular(fullRect.width / 2);
                final currentRadius = BorderRadius.lerp(
                  fullRadius,
                  MiniPlayer.artworkBorderRadius,
                  flightT,
                )!;

                return Stack(
                  children: [
                    // 1. Fond noir absolu unifié derrière les deux slides
                    Positioned.fill(
                      child: Opacity(
                        opacity: backdropProgress,
                        child: const ColoredBox(color: AppTheme.background),
                      ),
                    ),

                    // 2. PageView vertical : Page 0 = Lecteur autonome / Page 1 = Album ou File d'attente
                    Positioned.fill(
                      child: Material(
                        type: MaterialType.transparency,
                        child: NotificationListener<OverscrollNotification>(
                          onNotification: (notification) {
                            final atTop = _pageController.hasClients &&
                                (_pageController.page ?? 0) <= 0.01;
                            if (atTop &&
                                notification.overscroll < -6 &&
                                notification.dragDetails != null &&
                                !_isDraggingScrubber) {
                              _closePlayer(audio);
                              return true;
                            }
                            return false;
                          },
                          child: PageView(
                            controller: _pageController,
                            scrollDirection: Axis.vertical,
                            onPageChanged: (index) {
                              if (index == 1 && _secondaryPageMode == 0) {
                                audio.loadAlbumTracks(track);
                              }
                            },
                            children: [
                              // Page 0 : Lecteur autonome (fond glacé + néon + pochette + cadran soudés ensemble)
                              _buildPlayerSlide(
                                context,
                                audio,
                                track,
                                effectiveCover,
                                dynamicAccentColor,
                                isPlaying: isPlaying,
                                duration: duration,
                                isShuffle: isShuffle,
                                repeatMode: repeatMode,
                                backdropProgress: backdropProgress,
                                chromeProgress: chromeProgress,
                                ringProgress: ringProgress,
                                dialProgress: dialProgress,
                                artworkInFlight: isInFlight,
                              ),

                              // Page 1 : Album ou File d'attente sur fond noir absolu (#000000) strictement identique
                              ColoredBox(
                                color: AppTheme.background,
                                child: _secondaryPageMode == 0
                                    ? AlbumPlaylistStage(
                                        title: track.album.isNotEmpty
                                            ? track.album
                                            : track.title,
                                        artist: track.artist,
                                        coverUrl: effectiveCover,
                                        genre: track.genre,
                                        ambientColor: dynamicAccentColor,
                                        closeLabel:
                                            'Glisser vers le bas pour revenir au lecteur',
                                        onClose: () =>
                                            _pageController.animateToPage(
                                          0,
                                          duration:
                                              const Duration(milliseconds: 400),
                                          curve: Curves.easeInOutCubic,
                                        ),
                                      )
                                    : SafeArea(
                                        child: Column(
                                          children: [
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 14,
                                                bottom: 8,
                                              ),
                                              child: InkWell(
                                                onTap: () => _pageController
                                                    .animateToPage(
                                                  0,
                                                  duration: const Duration(
                                                    milliseconds: 400,
                                                  ),
                                                  curve: Curves.easeInOutCubic,
                                                ),
                                                child: Column(
                                                  children: [
                                                    Icon(
                                                      LucideIcons.chevron_down,
                                                      size: 16,
                                                      color: dynamicAccentColor
                                                          .withValues(
                                                        alpha: 0.8,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 4),
                                                    const Text(
                                                      'Glisser vers le bas pour revenir au lecteur',
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color:
                                                            AppTheme.textMuted,
                                                        letterSpacing: 1.1,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            const Expanded(
                                              child: QueueStageContent(
                                                showCloseButton: false,
                                                showBottomBar: false,
                                                showDragIndicator: false,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // 3. Acte 3 : Même instance d'image d'album reparentée en vol
                    // vers la vignette Golden Arc du MiniPlayer (uniquement pendant flightT > 0)
                    if (isInFlight)
                      Positioned.fromRect(
                        rect: currentRect,
                        child: IgnorePointer(
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: currentRadius,
                              border: Border.all(
                                color: const Color(0x26FFFFFF),
                                width: 0.8,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: dynamicAccentColor.withValues(
                                    alpha: 0.42 * ringProgress,
                                  ),
                                  blurRadius: 18 + 30 * ringProgress,
                                  spreadRadius: 2 * ringProgress,
                                ),
                                BoxShadow(
                                  color: Color.fromRGBO(0, 0, 0, 0.4 * flightT),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: _buildSharedArtwork(
                              effectiveCover,
                              width: currentRect.width,
                              height: currentRect.height,
                              borderRadius: currentRadius,
                              glossOpacity: rawT,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  // Slide 0 complet et autonome : fond glacé, néon, disque, cadran et contrôles
  // vivent tous dans le même arbre et ne peuvent jamais se désynchroniser.
  Widget _buildPlayerSlide(
    BuildContext context,
    AudioProvider audio,
    Track track,
    String effectiveCover,
    Color dynamicAccentColor, {
    required bool isPlaying,
    required Duration duration,
    required bool isShuffle,
    required String repeatMode,
    required double backdropProgress,
    required double chromeProgress,
    required double ringProgress,
    required double dialProgress,
    required bool artworkInFlight,
  }) {
    return Stack(
      children: [
        // Fond exclusif du slide lecteur : pochette floutée + glace polie translucide subtile
        Positioned.fill(
          child: Opacity(
            opacity: backdropProgress,
            child: Stack(
              children: [
                const Positioned.fill(
                  child: ColoredBox(color: AppTheme.background),
                ),
                Positioned.fill(
                  child: Opacity(
                    opacity: 0.28,
                    child: AppNetworkImage(
                      imageUrl: effectiveCover,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: ClipRect(
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0xA6000000),
                                Color(0x7A060608),
                                Color(0xB8000000),
                              ],
                              stops: [0.0, 0.48, 1.0],
                            ),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(0.0, -0.25),
                                radius: 1.0,
                                colors: [
                                  Color(0x14FFFFFF),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Contenu du lecteur
        SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                child: Column(
                  children: [
                    // Poignée supérieure (swipe vers le bas, clic ou Échap sur Mac)
                    Opacity(
                      opacity: chromeProgress,
                      child: Transform.translate(
                        offset: Offset(0, -(1.0 - chromeProgress) * 14),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: Tooltip(
                            message:
                                'Glisser vers le bas, cliquer ou Échap pour réduire',
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _closePlayer(audio),
                              onVerticalDragStart: _onDismissDragStart,
                              onVerticalDragUpdate: _onDismissDragUpdate,
                              onVerticalDragEnd: (details) =>
                                  _onDismissDragEnd(details, audio),
                              onVerticalDragCancel: _onDismissDragCancel,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                  horizontal: 36,
                                ),
                                child: Container(
                                  width: 42,
                                  height: 4.5,
                                  decoration: BoxDecoration(
                                    color: const Color(0x52FFFFFF),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Zone circulaire centrale + horodatage + titre / artiste
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          clipBehavior: Clip.none,
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: _buildLargeArtworkAndHeader(
                            track,
                            effectiveCover,
                            dynamicAccentColor,
                            audio,
                            isPlaying: isPlaying,
                            duration: duration,
                            isShuffle: isShuffle,
                            repeatMode: repeatMode,
                            chromeProgress: chromeProgress,
                            ringProgress: ringProgress,
                            dialProgress: dialProgress,
                            artworkInFlight: artworkInFlight,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Dock inférieur compact en glace translucide Golden Arc
                    Opacity(
                      opacity: chromeProgress,
                      child: Transform.translate(
                        offset: Offset(0, (1.0 - chromeProgress) * 18),
                        child: GlassSurface(
                          borderRadius: BottomNavBar.dockOuterRadius,
                          blurSigma: 16,
                          color: const Color(0x2E050507),
                          borderColor: const Color(0x4DFFFFFF),
                          borderWidth: BottomNavBar.dockBorderWidth,
                          padding: const EdgeInsets.all(BottomNavBar.dockInnerPad),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0xCC000000),
                              blurRadius: 28,
                              offset: Offset(0, 10),
                              blurStyle: BlurStyle.outer,
                            ),
                          ],
                          child: Row(
                            children: [
                              // Album (angles gauches concentriques = 21.0)
                              Expanded(
                                child: InkWell(
                                  onTap: () =>
                                      _openSecondaryPage(audio, track, 0),
                                  borderRadius: const BorderRadius.only(
                                    topLeft: Radius.circular(
                                      BottomNavBar.arcCornerRadius,
                                    ),
                                    topRight: Radius.circular(
                                      BottomNavBar.tightCornerRadius,
                                    ),
                                    bottomLeft: Radius.circular(
                                      BottomNavBar.arcCornerRadius,
                                    ),
                                    bottomRight: Radius.circular(
                                      BottomNavBar.tightCornerRadius,
                                    ),
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                      horizontal: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0x14FFFFFF),
                                      borderRadius: const BorderRadius.only(
                                        topLeft: Radius.circular(
                                          BottomNavBar.arcCornerRadius,
                                        ),
                                        topRight: Radius.circular(
                                          BottomNavBar.tightCornerRadius,
                                        ),
                                        bottomLeft: Radius.circular(
                                          BottomNavBar.arcCornerRadius,
                                        ),
                                        bottomRight: Radius.circular(
                                          BottomNavBar.tightCornerRadius,
                                        ),
                                      ),
                                      border: Border.all(
                                        color: const Color(0x24FFFFFF),
                                        width: 0.75,
                                      ),
                                    ),
                                    child: const Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          LucideIcons.disc,
                                          size: 14,
                                          color: AppTheme.textSilver,
                                        ),
                                        SizedBox(width: 5),
                                        Flexible(
                                          child: Text(
                                            'Album',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white,
                                              shadows: [
                                                Shadow(
                                                  color: Color(0xAA000000),
                                                  blurRadius: 6,
                                                ),
                                              ],
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),

                              const SizedBox(width: 6),

                              // File d'attente (angles droits concentriques sur Web sans bouton Télécharger)
                              Expanded(
                                child: InkWell(
                                  onTap: () =>
                                      _openSecondaryPage(audio, track, 1),
                                  borderRadius: kIsWeb
                                      ? const BorderRadius.only(
                                          topLeft: Radius.circular(
                                            BottomNavBar.tightCornerRadius,
                                          ),
                                          topRight: Radius.circular(
                                            BottomNavBar.arcCornerRadius,
                                          ),
                                          bottomLeft: Radius.circular(
                                            BottomNavBar.tightCornerRadius,
                                          ),
                                          bottomRight: Radius.circular(
                                            BottomNavBar.arcCornerRadius,
                                          ),
                                        )
                                      : BorderRadius.circular(
                                          BottomNavBar.tightCornerRadius,
                                        ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                      horizontal: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0x14FFFFFF),
                                      borderRadius: kIsWeb
                                          ? const BorderRadius.only(
                                              topLeft: Radius.circular(
                                                BottomNavBar.tightCornerRadius,
                                              ),
                                              topRight: Radius.circular(
                                                BottomNavBar.arcCornerRadius,
                                              ),
                                              bottomLeft: Radius.circular(
                                                BottomNavBar.tightCornerRadius,
                                              ),
                                              bottomRight: Radius.circular(
                                                BottomNavBar.arcCornerRadius,
                                              ),
                                            )
                                          : BorderRadius.circular(
                                              BottomNavBar.tightCornerRadius,
                                            ),
                                      border: Border.all(
                                        color: const Color(0x24FFFFFF),
                                        width: 0.75,
                                      ),
                                    ),
                                    child: const Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          LucideIcons.list_music,
                                          size: 14,
                                          color: AppTheme.textSilver,
                                        ),
                                        SizedBox(width: 5),
                                        Flexible(
                                          child: Text(
                                            'File d\'attente',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white,
                                              shadows: [
                                                Shadow(
                                                  color: Color(0xAA000000),
                                                  blurRadius: 6,
                                                ),
                                              ],
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),

                              if (!kIsWeb) ...[
                                const SizedBox(width: 6),

                                // Télécharger (angles droits concentriques = 21.0)
                              Expanded(
                                child: InkWell(
                                  onTap: () =>
                                      audio.toggleDownload(track.id, track),
                                  borderRadius: const BorderRadius.only(
                                    topLeft: Radius.circular(
                                      BottomNavBar.tightCornerRadius,
                                    ),
                                    topRight: Radius.circular(
                                      BottomNavBar.arcCornerRadius,
                                    ),
                                    bottomLeft: Radius.circular(
                                      BottomNavBar.tightCornerRadius,
                                    ),
                                    bottomRight: Radius.circular(
                                      BottomNavBar.arcCornerRadius,
                                    ),
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                      horizontal: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: track.isDownloaded
                                          ? const Color(0x26FFFFFF)
                                          : const Color(0x14FFFFFF),
                                      borderRadius: const BorderRadius.only(
                                        topLeft: Radius.circular(
                                          BottomNavBar.tightCornerRadius,
                                        ),
                                        topRight: Radius.circular(
                                          BottomNavBar.arcCornerRadius,
                                        ),
                                        bottomLeft: Radius.circular(
                                          BottomNavBar.tightCornerRadius,
                                        ),
                                        bottomRight: Radius.circular(
                                          BottomNavBar.arcCornerRadius,
                                        ),
                                      ),
                                      border: Border.all(
                                        color: track.isDownloaded
                                            ? const Color(0x52FFFFFF)
                                            : const Color(0x24FFFFFF),
                                        width: 0.75,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          track.isDownloaded
                                              ? LucideIcons.circle_check
                                              : LucideIcons.download,
                                          size: 14,
                                          color: track.isDownloaded
                                              ? AppTheme.textPrimary
                                              : AppTheme.textSilver,
                                        ),
                                        const SizedBox(width: 5),
                                        Flexible(
                                          child: Text(
                                            track.isDownloaded
                                                ? 'Téléchargé'
                                                : 'Télécharger',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: track.isDownloaded
                                                  ? FontWeight.w700
                                                  : FontWeight.w600,
                                              color: Colors.white,
                                              shadows: const [
                                                Shadow(
                                                  color: Color(0xAA000000),
                                                  blurRadius: 6,
                                                ),
                                              ],
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  double _distanceToCenter(Offset localPosition, double size) {
    final center = Offset(size / 2, size / 2);
    final dx = localPosition.dx - center.dx;
    final dy = localPosition.dy - center.dy;
    return math.sqrt(dx * dx + dy * dy);
  }

  double _calculateAngleFraction(Offset localPosition, double size) {
    final center = Offset(size / 2, size / 2);
    final dx = localPosition.dx - center.dx;
    final dy = localPosition.dy - center.dy;
    var angle = math.atan2(dy, dx) + (math.pi / 2);
    if (angle < 0) {
      angle += 2 * math.pi;
    }
    return (angle / (2 * math.pi)).clamp(0.0, 1.0);
  }

  void _onScrubberPanDown(
    DragDownDetails details,
    double scrubberSize,
    double artworkRadius,
  ) {
    final distance = _distanceToCenter(details.localPosition, scrubberSize);
    if (distance >= artworkRadius - 4) {
      _isDraggingScrubber = true;
      _dragProgress =
          _calculateAngleFraction(details.localPosition, scrubberSize);
      setState(() {});
    } else {
      _isDraggingScrubber = false;
    }
  }

  void _onScrubberPanUpdate(DragUpdateDetails details, double scrubberSize) {
    if (_isDraggingScrubber) {
      _dragProgress =
          _calculateAngleFraction(details.localPosition, scrubberSize);
      setState(() {});
    }
  }

  void _onScrubberPanEnd(DragEndDetails details, AudioProvider audio) {
    if (_isDraggingScrubber) {
      _isDraggingScrubber = false;
      final totalSeconds = audio.duration.inSeconds;
      if (totalSeconds > 0) {
        final targetSeconds =
            (_dragProgress * totalSeconds).toInt().clamp(0, totalSeconds);
        audio.seek(Duration(seconds: targetSeconds));
      }
      setState(() {});
    }
  }

  void _onScrubberPanCancel() {
    if (_isDraggingScrubber) {
      _isDraggingScrubber = false;
      setState(() {});
    }
  }

  void _onScrubberTapUp(
    TapUpDetails details,
    double scrubberSize,
    double artworkRadius,
    AudioProvider audio,
  ) {
    final distance = _distanceToCenter(details.localPosition, scrubberSize);
    if (distance < artworkRadius - 4) {
      audio.togglePlayPause();
    } else {
      final progress =
          _calculateAngleFraction(details.localPosition, scrubberSize);
      final totalSeconds = audio.duration.inSeconds;
      if (totalSeconds > 0) {
        final targetSeconds =
            (progress * totalSeconds).toInt().clamp(0, totalSeconds);
        audio.seek(Duration(seconds: targetSeconds));
      }
    }
  }

  Widget _buildLargeArtworkAndHeader(
    Track track,
    String effectiveCover,
    Color ambientColor,
    AudioProvider audio, {
    required bool isPlaying,
    required Duration duration,
    required bool isShuffle,
    required String repeatMode,
    required double chromeProgress,
    required double ringProgress,
    required double dialProgress,
    required bool artworkInFlight,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final scrubberSize = availableWidth;
        final artworkInnerSize = scrubberSize - 28;
        final artworkRadius = artworkInnerSize / 2;
        final durationSeconds = duration.inSeconds > 0 ? duration.inSeconds : 1;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // 1. Horodatage (Acte 2)
            Opacity(
              opacity: chromeProgress,
              child: Transform.translate(
                offset: Offset(0, -(1.0 - chromeProgress) * 10),
                child: ValueListenableBuilder<Duration>(
                  valueListenable: audio.positionNotifier,
                  builder: (context, pos, _) {
                    final currentSeconds = _isDraggingScrubber
                        ? (_dragProgress * durationSeconds).toInt()
                        : pos.inSeconds;
                    final displayPosition = Duration(seconds: currentSeconds);
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 5.5,
                      ),
                      decoration: AppTheme.polishedGlassPill(),
                      child: Text(
                        '${_formatTime(displayPosition)} | ${_formatTime(duration)}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textSilver,
                          letterSpacing: 0.9,
                          fontFamily: 'monospace',
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),

            const SizedBox(height: 18),

            // 2. Scrubber circulaire + néon + disque d'album + cadran glacé (tous soudés)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanDown: (details) =>
                  _onScrubberPanDown(details, scrubberSize, artworkRadius),
              onPanUpdate: (details) =>
                  _onScrubberPanUpdate(details, scrubberSize),
              onPanEnd: (details) => _onScrubberPanEnd(details, audio),
              onPanCancel: _onScrubberPanCancel,
              onTapUp: (details) =>
                  _onScrubberTapUp(details, scrubberSize, artworkRadius, audio),
              child: SizedBox(
                width: scrubberSize,
                height: scrubberSize,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Acte 1 : Anneau de progression circulaire
                    Positioned.fill(
                      child: Opacity(
                        opacity: ringProgress,
                        child: Transform.scale(
                          scale: 0.84 + 0.16 * ringProgress,
                          child: ValueListenableBuilder<Duration>(
                            valueListenable: audio.positionNotifier,
                            builder: (context, pos, _) {
                              final progress = _isDraggingScrubber
                                  ? _dragProgress
                                  : (pos.inSeconds / durationSeconds)
                                      .clamp(0.0, 1.0);
                              return CustomPaint(
                                painter: _CircularScrubberPainter(
                                  progress: progress,
                                  activeColor: ambientColor,
                                  trackColor: const Color(0x22FFFFFF),
                                  strokeWidth: 4.0,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),

                    // Acte 1 : Cercle néon d'accentuation
                    if (ringProgress > 0.01)
                      Opacity(
                        opacity: ringProgress,
                        child: Transform.scale(
                          scale: 0.84 + 0.16 * ringProgress,
                          child: Container(
                            width: artworkInnerSize,
                            height: artworkInnerSize,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: ambientColor.withValues(alpha: 0.72),
                                width: 1.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: ambientColor.withValues(alpha: 0.65),
                                  blurRadius: 18,
                                  spreadRadius: 1.5,
                                ),
                                BoxShadow(
                                  color: ambientColor.withValues(alpha: 0.34),
                                  blurRadius: 58,
                                  spreadRadius: 8,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                    // Disque de pochette (ancré ici à l'état ouvert, reparenté en vol pendant flightT > 0)
                    SizedBox(
                      key: _fullArtworkKey,
                      width: artworkInnerSize,
                      height: artworkInnerSize,
                      child: artworkInFlight
                          ? null
                          : _buildSharedArtwork(
                              effectiveCover,
                              width: artworkInnerSize,
                              height: artworkInnerSize,
                              borderRadius:
                                  BorderRadius.circular(artworkRadius),
                              glossOpacity: 1.0,
                            ),
                    ),

                    // Acte 2 : Cadran central circulaire en glace translucide
                    Opacity(
                      opacity: dialProgress,
                      child: Transform.scale(
                        scale: 0.86 + 0.14 * dialProgress,
                        child: SizedBox(
                          width: 172,
                          height: 172,
                          child: GlassSurface(
                            borderRadius: 86,
                            blurSigma: 16,
                            color: const Color(0x2E050507),
                            borderColor: const Color(0x4DFFFFFF),
                            borderWidth: 1.0,
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x99000000),
                                blurRadius: 24,
                                offset: Offset(0, 8),
                                blurStyle: BlurStyle.outer,
                              ),
                            ],
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                IconButton(
                                  onPressed: () => audio.toggleShuffle(),
                                  tooltip: 'Lecture aléatoire',
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints(
                                    minWidth: 32,
                                    minHeight: 32,
                                  ),
                                  padding: EdgeInsets.zero,
                                  style: IconButton.styleFrom(
                                    backgroundColor: isShuffle
                                        ? const Color(0x2EFFFFFF)
                                        : Colors.transparent,
                                    side: isShuffle
                                        ? const BorderSide(
                                            color: Color(0x52FFFFFF),
                                            width: 0.8,
                                          )
                                        : BorderSide.none,
                                  ),
                                  icon: Icon(
                                    LucideIcons.shuffle,
                                    size: 15,
                                    color: isShuffle
                                        ? AppTheme.textPrimary
                                        : AppTheme.textSilver,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    IconButton(
                                      onPressed: () => audio.playPrevious(),
                                      tooltip: 'Morceau précédent',
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints(
                                        minWidth: 36,
                                        minHeight: 36,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(
                                        LucideIcons.skip_back,
                                        size: 19,
                                        color: AppTheme.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    GestureDetector(
                                      onTap: () => audio.togglePlayPause(),
                                      child: Container(
                                        width: 56,
                                        height: 56,
                                        decoration: const BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: AppTheme.accentPure,
                                          boxShadow: [
                                            BoxShadow(
                                              color: Color(0x47FFFFFF),
                                              blurRadius: 16,
                                            ),
                                          ],
                                        ),
                                        child: Center(
                                          child: Icon(
                                            isPlaying
                                                ? LucideIcons.pause
                                                : LucideIcons.play,
                                            size: 24,
                                            color: AppTheme.inkInverse,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    IconButton(
                                      onPressed: () => audio.playNext(),
                                      tooltip: 'Morceau suivant',
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints(
                                        minWidth: 36,
                                        minHeight: 36,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(
                                        LucideIcons.skip_forward,
                                        size: 19,
                                        color: AppTheme.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                IconButton(
                                  onPressed: () => audio.toggleRepeat(),
                                  tooltip: 'Mode répétition',
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints(
                                    minWidth: 32,
                                    minHeight: 32,
                                  ),
                                  padding: EdgeInsets.zero,
                                  style: IconButton.styleFrom(
                                    backgroundColor: repeatMode != 'off'
                                        ? const Color(0x2EFFFFFF)
                                        : Colors.transparent,
                                    side: repeatMode != 'off'
                                        ? const BorderSide(
                                            color: Color(0x52FFFFFF),
                                            width: 0.8,
                                          )
                                        : BorderSide.none,
                                  ),
                                  icon: Icon(
                                    repeatMode == 'one'
                                        ? LucideIcons.repeat_1
                                        : LucideIcons.repeat,
                                    size: 15,
                                    color: repeatMode != 'off'
                                        ? AppTheme.textPrimary
                                        : AppTheme.textSilver,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 22),

            // 3. Titre & Artiste (Acte 2)
            Opacity(
              opacity: chromeProgress,
              child: Transform.translate(
                offset: Offset(0, (1.0 - chromeProgress) * 14),
                child: SizedBox(
                  width: availableWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.left,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.start,
                        children: [
                          TrackBadgesRow(track: track),
                          Flexible(
                            child: Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.left,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CircularScrubberPainter extends CustomPainter {
  final double progress;
  final Color activeColor;
  final Color trackColor;
  final double strokeWidth;

  _CircularScrubberPainter({
    required this.progress,
    required this.activeColor,
    required this.trackColor,
    this.strokeWidth = 4.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - (strokeWidth / 2);

    // Inactive track
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress > 0) {
      const startAngle = -math.pi / 2;
      final sweepAngle = (progress * 2 * math.pi).clamp(0.0, 2 * math.pi);

      // Active arc glow
      final glowPaint = Paint()
        ..color = activeColor.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth + 4.0
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        false,
        glowPaint,
      );

      // Active arc
      final activePaint = Paint()
        ..color = activeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        false,
        activePaint,
      );

      // Knob thumb at current position
      final knobAngle = startAngle + sweepAngle;
      final knobCenter = Offset(
        center.dx + radius * math.cos(knobAngle),
        center.dy + radius * math.sin(knobAngle),
      );

      final knobShadow = Paint()
        ..color = activeColor.withValues(alpha: 0.9)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6.0);
      canvas.drawCircle(knobCenter, 7.0, knobShadow);

      final knobPaint = Paint()..color = Colors.white;
      canvas.drawCircle(knobCenter, 5.5, knobPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _CircularScrubberPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.trackColor != trackColor;
  }
}
