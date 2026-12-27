import 'dart:async';
import 'package:audio_session/audio_session.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'providers/audio_provider.dart';
import 'theme/app_theme.dart';
import 'utils/platform_env.dart';
import 'services/web/web_offline_media_store.dart';
import 'widgets/bottom_nav.dart';
import 'widgets/fullscreen_player.dart';
import 'widgets/queue_drawer.dart';
import 'views/home_view.dart';
import 'views/search_view.dart';
import 'views/artist_view.dart';
import 'views/settings_view.dart';
import 'views/queue_import_view.dart';
import 'views/share_view.dart';
import 'views/onboarding_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'widgets/apple_music_import_wizard.dart';
import 'widgets/ghost_candidate_picker_sheet.dart';
import 'widgets/unofficial_album_picker_sheet.dart';
import 'models/app_view.dart';
import 'services/app_update_service.dart';
import 'services/security/security_check_service.dart';
import 'services/audio_handler_registry.dart';
import 'services/audio_player_service.dart';
import 'widgets/pwa_install_prompt_sheet.dart';
import 'widgets/update_available_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Conformité RGPD / Play Store (TECH-03) : interdit tout téléchargement
  // dynamique de polices vers fonts.gstatic.com au runtime.
  GoogleFonts.config.allowRuntimeFetching = false;

  // Diagnostics d'intégrité non bloquants
  SecurityCheckService.runStartupDiagnostics();

  // Barre d'état & navigation transparentes (rendu OLED edge-to-edge Black Card)
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  // Optimisation du cache mémoire d'images Flutter : plafond RAM strict (48 Mo)
  // mais suffisamment d'entrées (150) pour ne pas évincer en boucle les petites
  // miniatures d'artistes (44x44 ~31 Ko chacune) lors des allers-retours Bibliothèque/Artiste.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 48 * 1024 * 1024; // 48 Mo max
  PaintingBinding.instance.imageCache.maximumSize = 150; // 150 images max

  // Parallélisation du démarrage à froid : préférences, orientation portrait et audio mobile/PWA
  final isMobile = PlatformEnv.isMobileNative;
  final playerService = AudioPlayerService();

  Future<void> initPlatformAudio() async {
    if (isMobile) {
      try {
        final session = await AudioSession.instance;
        await session.configure(const AudioSessionConfiguration.music());
      } catch (e) {
        debugPrint('AudioSession init failed: $e');
      }
    }

    // Active AudioService sur mobile natif ET sur Web PWA (audio_service_web -> navigator.mediaSession)
    if (isMobile || kIsWeb) {
      try {
        await initAudioService(playerService.player);
      } catch (e) {
        debugPrint('AudioService init failed: $e');
      }
    }

    if (kIsWeb) {
      unawaited(WebOfflineMediaStore.instance.requestPersistentStorage());
    }
  }

  final prefsFuture = SharedPreferences.getInstance();
  await Future.wait<Object?>([
    prefsFuture,
    AppUpdateService.init(),
    if (!kIsWeb)
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]),
    initPlatformAudio(),
  ]);
  final hasSeenOnboarding = (await prefsFuture).getBool('has_seen_onboarding') ?? false;
  // Instanciation immédiate (non-lazy) pour garantir le câblage d'AudioPulseHandler
  // même lors d'un démarrage headless depuis Android Auto sans Activity active.
  final audioProvider = AudioProvider(playerService);

  runApp(
    ChangeNotifierProvider<AudioProvider>.value(
      value: audioProvider,
      child: AudioPulseApp(initialHasSeenOnboarding: hasSeenOnboarding),
    ),
  );
}

class AudioPulseApp extends StatelessWidget {
  final bool? initialHasSeenOnboarding;

  const AudioPulseApp({super.key, this.initialHasSeenOnboarding});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Audio Pulse',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: MainLayout(initialHasSeenOnboarding: initialHasSeenOnboarding),
    );
  }
}

class MainLayout extends StatefulWidget {
  final bool? initialHasSeenOnboarding;

  const MainLayout({super.key, this.initialHasSeenOnboarding});

  @override
  State<MainLayout> createState() => _MainLayoutState();
}

class _MainLayoutState extends State<MainLayout> with WidgetsBindingObserver {
  late bool _showOnboarding;
  late bool _isLoading;
  bool _isCheckingUpdate = false;
  AudioProvider? _audioProvider;
  final Set<int> _visitedTabs = <int>{0};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final audio = context.read<AudioProvider>();
    if (_audioProvider != audio) {
      _audioProvider?.playbackErrorNotifier.removeListener(_onPlaybackError);
      _audioProvider?.ghostSelectionNotifier.removeListener(_onGhostSelectionRequested);
      _audioProvider?.unofficialAlbumSelectionNotifier
          .removeListener(_onUnofficialAlbumSelectionRequested);
      _audioProvider?.isGhostPickerAttached = false;
      _audioProvider?.isUnofficialAlbumPickerAttached = false;
      _audioProvider = audio;
      _audioProvider?.isGhostPickerAttached = true;
      _audioProvider?.isUnofficialAlbumPickerAttached = true;
      _audioProvider?.playbackErrorNotifier.addListener(_onPlaybackError);
      _audioProvider?.ghostSelectionNotifier.addListener(_onGhostSelectionRequested);
      _audioProvider?.unofficialAlbumSelectionNotifier
          .addListener(_onUnofficialAlbumSelectionRequested);
    }
  }

  void _onUnofficialAlbumSelectionRequested() {
    final audio = _audioProvider;
    if (!mounted || audio == null) return;
    final request = audio.unofficialAlbumSelectionNotifier.value;
    if (request == null || request.isCompleted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || request.isCompleted) return;
      unawaited(UnofficialAlbumPickerSheet.show(context, request));
    });
  }

  void _onGhostSelectionRequested() {
    final audio = _audioProvider;
    if (!mounted || audio == null) return;
    final request = audio.ghostSelectionNotifier.value;
    if (request == null || request.isCompleted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || request.isCompleted) return;
      unawaited(GhostCandidatePickerSheet.show(context, request));
    });
  }

  void _onPlaybackError() {
    final audio = _audioProvider;
    if (!mounted || audio == null) return;
    final message = audio.playbackErrorNotifier.value;
    if (message == null || message.isEmpty) return;
    audio.playbackErrorNotifier.value = null;
    AppTheme.showToast(context, message);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final initial = widget.initialHasSeenOnboarding;
    if (initial != null) {
      _showOnboarding = !initial;
      _isLoading = false;
      if (initial) {
        _requestNotificationPermissionPostFrame();
        _checkForUpdatesPostFrame();
        _showPwaInstallPromptPostFrame();
      }
    } else {
      _showOnboarding = false;
      _isLoading = true;
      _checkOnboarding();
    }
  }

  Future<void> _checkOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    final hasSeen = prefs.getBool('has_seen_onboarding') ?? false;
    if (mounted) {
      setState(() {
        _showOnboarding = !hasSeen;
        _isLoading = false;
      });
      if (hasSeen) {
        _requestNotificationPermissionPostFrame();
        _checkForUpdatesPostFrame();
        _showPwaInstallPromptPostFrame();
      }
    }
  }

  /// Vérifie de façon non bloquante les mises à jour GitHub (max 1 fois / 24h).
  void _checkForUpdatesPostFrame() {
    if (kIsWeb || _isCheckingUpdate) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _isCheckingUpdate) return;
      _isCheckingUpdate = true;
      try {
        final update = await AppUpdateService.instance.checkForUpdate();
        if (!mounted || update == null) return;
        await UpdateAvailableDialog.show(context, update);
      } finally {
        _isCheckingUpdate = false;
      }
    });
  }

  /// Propose une seule fois l'ajout sur l'écran d'accueil lorsque l'app est
  /// ouverte dans Safari iOS (hors mode standalone).
  void _showPwaInstallPromptPostFrame() {
    if (!kIsWeb) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(PwaInstallPromptSheet.showIfRelevant(context));
    });
  }

  /// Demande la permission `POST_NOTIFICATIONS` (Android 13+) uniquement après
  /// l'attachement de l'arbre UI et l'onboarding pour ne jamais figer le splash screen.
  void _requestNotificationPermissionPostFrame() {
    if (!PlatformEnv.isAndroid) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await Permission.notification.request();
      } catch (e) {
        debugPrint('Notification permission request failed: $e');
      }
    });
  }

  @override
  void dispose() {
    _audioProvider?.playbackErrorNotifier.removeListener(_onPlaybackError);
    _audioProvider?.ghostSelectionNotifier.removeListener(_onGhostSelectionRequested);
    _audioProvider?.unofficialAlbumSelectionNotifier
        .removeListener(_onUnofficialAlbumSelectionRequested);
    _audioProvider?.isGhostPickerAttached = false;
    _audioProvider?.isUnofficialAlbumPickerAttached = false;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed && !_isLoading && !_showOnboarding) {
      _checkForUpdatesPostFrame();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      // Nettoyage ou synchronisation de sécurité lors de la mise en arrière-plan
    }
  }

  int _viewToIndex(AppView view) {
    switch (view) {
      case AppView.search:
        return 1;
      case AppView.artist:
        return 2;
      case AppView.settings:
        return 3;
      case AppView.queueImport:
        return 4;
      case AppView.share:
        return 5;
      case AppView.offline:
      case AppView.home:
      case AppView.album:
      case AppView.playlist:
        return 0;
    }
  }

  Future<void> _finishOnboarding({bool openAppleMusic = false, bool openCsv = false}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('has_seen_onboarding', true);
    if (!mounted) return;
    setState(() => _showOnboarding = false);
    _requestNotificationPermissionPostFrame();
    _checkForUpdatesPostFrame();
    if (openAppleMusic || openCsv) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (openCsv) {
          AppleMusicImportWizard.showCsv(context);
        } else {
          AppleMusicImportWizard.show(context);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: AppTheme.background,
        body: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppTheme.accentPure,
            ),
          ),
        ),
      );
    }
    
    if (_showOnboarding) {
      return OnboardingView(
        onComplete: (bool triggerImport) => _finishOnboarding(openAppleMusic: triggerImport),
        onCompleteWithCsv: () => _finishOnboarding(openCsv: true),
      );
    }

    final activeView = context.select<AudioProvider, AppView>((a) => a.activeAppView);
    final canPopRoot = context.select<AudioProvider, bool>((a) => a.canPopRoot);
    final activeIndex = _viewToIndex(activeView);
    _visitedTabs.add(activeIndex);

    return PopScope(
      canPop: canPopRoot,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        context.read<AudioProvider>().handleBackNavigation();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SizedBox.expand(
          child: Align(
            alignment: Alignment.topCenter,
            child: Container(
              width: double.infinity,
              height: double.infinity,
              constraints: const BoxConstraints(maxWidth: 640),
              color: Colors.black,
              child: Stack(
                children: [
                  // Main Scrollable Area with IndexedStack (Preserves Scroll & Prevents Rebuilds)
                  Positioned.fill(
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: IndexedStack(
                          index: activeIndex,
                          children: [
                            const HomeView(),
                            _visitedTabs.contains(1) ? const SearchView() : const SizedBox.shrink(),
                            activeIndex == 2 ? const ArtistView() : const SizedBox.shrink(),
                            activeIndex == 3 ? const SettingsView() : const SizedBox.shrink(),
                            activeIndex == 4 ? const QueueImportView() : const SizedBox.shrink(),
                            activeIndex == 5 ? const ShareView() : const SizedBox.shrink(),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Unified Floating Glass Dock (MiniPlayer + Bottom Navigation Bar)
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: BottomNavBar(),
                  ),

                  // Modal & Drawer Overlays
                  const FullScreenPlayer(),
                  const QueueDrawer(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
