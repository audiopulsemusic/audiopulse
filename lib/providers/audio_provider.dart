import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide SearchController;
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/track.dart';
import '../models/album.dart';
import '../models/artist.dart';
import '../models/playlist.dart';
import '../models/user_profile.dart';
import '../data/mock_data.dart';
import '../utils/file_image_compat.dart';
import '../utils/io_compat.dart';
import '../utils/platform_env.dart';
import '../services/audio_handler.dart';
import '../services/audio_player_service.dart';
import '../services/database_service.dart';
import '../services/audio_fetch_service.dart';
import '../services/fuzzy_matcher.dart';
import '../services/local_artwork_service.dart';
import '../services/playback_resumption_store.dart';
import '../services/network/cancel_token.dart';
import '../services/network/network_guard.dart';
import '../theme/app_theme.dart';
import '../widgets/ghost_candidate_picker_sheet.dart';
import '../widgets/unofficial_album_picker_sheet.dart';
import '../models/search_engine_response.dart';
import '../models/app_view.dart';
import 'library_controller.dart';
import 'download_controller.dart';
import 'search_controller.dart';
import 'playback_controller.dart';
import 'navigation_controller.dart';
export 'managers/navigation_manager.dart';

import '../services/audio_handler_registry.dart';
class AudioProvider extends ChangeNotifier {
  final AudioPlayerService _playerService;
  final DatabaseService _dbService = DatabaseService.instance;
  final AudioFetchService _fetchService = AudioFetchService.instance;
  final LibraryController libraryController = LibraryController();
  final NavigationController navigationController = NavigationController();
  late final DownloadController downloadController;
  late final SearchController searchController;
  late final PlaybackController playbackController;

  // Playback state
  Track? _currentTrack;
  Color? _currentTrackAccentColor;
  String _lastAccentCoverUrl = '';
  final Map<String, Color> _accentPaletteCache = {};
  bool _isPlaying = false;
  Duration _currentPosition = Duration.zero;
  final ValueNotifier<Duration> positionNotifier = ValueNotifier<Duration>(Duration.zero);
  Duration _duration = const Duration(seconds: 218);
  double _volume = 0.85;
  bool _isMuted = false;
  String _repeatMode = 'off'; // 'off' | 'all' | 'one'
  bool _isShuffle = false;
  List<Track> _queue = [];
  int _queueIndex = 0;
  final String _audioQuality = 'hi-fi';

  // User Settings (Default to true)
  bool _autoDownload = false;
  bool _autoPlayNext = true;

  // Navigation & Views
  AppView _activeView = AppView.home;
  final ValueNotifier<String?> pendingSearchQuery = ValueNotifier<String?>(null);
  final ValueNotifier<String?> playbackErrorNotifier = ValueNotifier<String?>(null);
  final ValueNotifier<GhostResolutionRequest?> ghostSelectionNotifier =
      ValueNotifier<GhostResolutionRequest?>(null);
  bool isGhostPickerAttached = false;

  final ValueNotifier<UnofficialAlbumPickerRequest?>
      unofficialAlbumSelectionNotifier =
      ValueNotifier<UnofficialAlbumPickerRequest?>(null);
  bool isUnofficialAlbumPickerAttached = false;

  @visibleForTesting
  Future<List<Track>> Function(String query)? debugGhostCandidateOverride;

  @visibleForTesting
  Duration sourceRetryInterval = NetworkGuard.defaultRetryInterval;

  @visibleForTesting
  Future<
    ({
      Artist officialArtist,
      String uploaderChannelId,
      List<Album> candidateAlbums,
    })?
  > Function(Track track)? debugUnofficialResolutionOverride;

  final Map<String, Future<Track>> _inFlightUnofficialResolutions = {};
  Artist? _selectedArtist;
  bool _isArtistLibraryOnly = false;
  AppView _artistReturnView = AppView.search;
  Album? _selectedAlbum;
  Playlist? _selectedPlaylist;

  // Overlays
  bool _isFullPlayerOpen = false;
  bool _isQueueOpen = false;
  bool _isCreatePlaylistOpen = false;

  // Spectrum Visualizer
  List<double> _audioFrequencyData = List.filled(16, 15.0);
  Timer? _visualizerTimer;

  // Data Stores
  final UserProfile _user = mockCurrentUser;

  List<Track> _currentAlbumTracks = [];
  bool _isLoadingAlbumTracks = false;
  SearchEngineResponse? _lastSearchResults;

  // Downloading State
  final Map<String, double> _downloadProgress = {};
  bool _isDisposed = false;

  // Stream Retrieval State
  bool _isLoadingStream = false;
  String? _loadingTrackId;
  String _streamStatusMessage = '';
  int _currentPlayRequestId = 0;
  int _playbackTransitionId = 0;
  int? _handledCompletionTransitionId;
  String? _currentStreamUrl;
  CancelToken? _activePlayToken;
  CancelToken? _albumLoadToken;
  int _albumLoadGeneration = 0;

  bool get isLoadingStream => _isLoadingStream;
  String? get loadingTrackId => _loadingTrackId;
  String get streamStatusMessage => _streamStatusMessage;
  String? get currentStreamUrl => _currentStreamUrl;

  static const MethodChannel _voiceSearchChannel =
      MethodChannel('com.audiopulse/voice_search');
  static const MethodChannel _iosShortcutChannel =
      MethodChannel('com.audiopulse/ios_shortcuts');

  // Subscriptions
  StreamSubscription? _posSub;
  StreamSubscription? _durSub;
  StreamSubscription? _stateSub;
  StreamSubscription? _handlerEventSub;
  AudioPulseHandler? _attachedHandler;
  final Completer<void> _initialLoadCompleter = Completer<void>();
  Duration? _pendingResumePosition;
  int _lastSavedPositionSec = -1;

  AudioProvider([AudioPlayerService? playerService])
      : _playerService = playerService ?? AudioPlayerService() {
    final handler = audioHandler;
    if ((PlatformEnv.isMobileNative || kIsWeb) && handler != null) {
      attachAudioHandler(handler);
    }

    downloadController = DownloadController(library: libraryController);
    searchController = SearchController(service: _fetchService.searchService);
    playbackController = PlaybackController(player: _playerService);
    downloadController.addListener(_relayDownloadProgress);
    _autoDownload = false;
    _autoPlayNext = true;
    _loadPreferences();
    _queue = List.from(mockTracks);
    if (_queue.isNotEmpty) {
      _currentTrack = _queue[0];
    }
    _initAudioService();
    _initVoiceSearchBridge();
    _initIosShortcutBridge();
    _loadTracksFromDatabase();
  }

  AudioPulseHandler? get _activeHandler =>
      _attachedHandler ??
      ((PlatformEnv.isMobileNative || kIsWeb) ? audioHandler : null);

  Future<void> _ensureInitialLoadReady() async {
    if (!_initialLoadCompleter.isCompleted) {
      try {
        await _initialLoadCompleter.future.timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
  }

  /// Attache les commandes Android Auto / MediaSession (`AudioPulseHandler`) au provider.
  void attachAudioHandler(AudioPulseHandler handler) {
    _handlerEventSub?.cancel();
    _attachedHandler = handler;

    handler.onPlay = () async {
      await _ensureInitialLoadReady();
      if (!_isPlaying) {
        await togglePlayPause();
      }
    };
    handler.onPause = () => pause();
    handler.onSeek = (position) => seek(position);
    handler.onStop = () => _playerService.stop();
    handler.onSkipToNext = () => playNext();
    handler.onSkipToPrevious = () => playPrevious();
    handler.onSkipToQueueItem = (index) => skipToQueueItem(index);
    handler.onPlayTrackWithQueue = (track, queue) async {
      await _ensureInitialLoadReady();
      await playTrack(track, queue);
    };
    handler.onOnlineSearchFallback = (query) => searchOnline(query);
    handler.onToggleFavorite = () async {
      await _ensureInitialLoadReady();
      final active = _currentTrack;
      if (active != null) {
        await toggleFavorite(active.id);
      }
    };
    handler.onSetShuffleMode = (enabled) async {
      if (_isShuffle != enabled) {
        toggleShuffle();
      }
    };
    handler.onSetRepeatMode = (mode) async {
      if (_repeatMode != mode) {
        _repeatMode = mode;
        _syncHandlerOptions();
        unawaited(PlaybackResumptionStore.saveSession(repeatMode: _repeatMode));
        notifyListeners();
      }
    };
    handler.onResumeOrShuffleLibrary = () async {
      await _ensureInitialLoadReady();
      if (_currentTrack != null) {
        if (!_isPlaying) {
          await togglePlayPause();
        }
        return;
      }
      final tracks = libraryController.tracks;
      if (tracks.isNotEmpty) {
        final shuffled = List<Track>.from(tracks)..shuffle();
        await playTrack(shuffled.first, shuffled);
      }
    };

    _handlerEventSub = handler.customEvent.listen((event) {
      if (_isDisposed || event is! Map) return;
      final action = event['action'];
      if (action == 'playMediaId') {
        final mediaId = event['mediaId'] as String?;
        final eventQueue = event['queue'];
        final queueList = eventQueue is List<Track> ? eventQueue : null;
        if (mediaId != null) {
          final track = libraryController.trackById(mediaId);
          if (track != null) {
            unawaited(playTrack(track, queueList));
          }
        }
      } else if (action == 'skipToNext') {
        unawaited(playNext());
      } else if (action == 'skipToPrevious') {
        unawaited(playPrevious());
      } else if (action == 'skipToQueueItem') {
        final index = event['index'];
        if (index is int) {
          unawaited(skipToQueueItem(index));
        }
      }
    });

    _syncHandlerQueue();
    _syncHandlerOptions();
  }

  void _syncHandlerQueue() {
    _activeHandler?.syncQueue(_queue, currentIndex: _queueIndex);
  }

  void _syncHandlerOptions() {
    _activeHandler?.syncPlaybackOptions(
      isFavorite: _currentTrack?.isFavorite ?? false,
      isShuffle: _isShuffle,
      repeatMode: _repeatMode,
    );
  }

  void _initVoiceSearchBridge() {
    if (kIsWeb || !Platform.isAndroid) return;
    _voiceSearchChannel.setMethodCallHandler((call) async {
      if (_isDisposed) return null;
      if (call.method == 'onVoiceSearch' && call.arguments is Map) {
        await _dispatchNativeVoicePayload(call.arguments as Map);
      }
      return null;
    });
  }

  void _initIosShortcutBridge() {
    if (kIsWeb || !Platform.isIOS) return;
    _iosShortcutChannel.setMethodCallHandler((call) async {
      if (_isDisposed) return null;
      if (call.method == 'onShortcutAction' && call.arguments is String) {
        await handleIosShortcutAction(call.arguments as String);
      }
      return null;
    });
  }

  Future<void> _consumePendingIosShortcutIfAny() async {
    if (_isDisposed || kIsWeb || !Platform.isIOS) return;
    try {
      final pending = await _iosShortcutChannel.invokeMethod<String>(
        'consumePendingShortcutAction',
      );
      if (pending != null && pending.isNotEmpty && !_isDisposed) {
        await handleIosShortcutAction(pending);
      }
    } on MissingPluginException {
      // Canal absent hors environnement iOS natif.
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AudioProvider] consumePendingShortcutAction error: $e');
      }
    }
  }

  /// Exécute une action Siri / Raccourcis iOS (sans entitlement payant requis).
  Future<void> handleIosShortcutAction(String action) async {
    if (_isDisposed) return;
    await _ensureInitialLoadReady();
    switch (action) {
      case 'resume':
        if (_currentTrack != null) {
          if (!_isPlaying) await togglePlayPause();
        } else if (libraryController.tracks.isNotEmpty) {
          await playTrack(libraryController.tracks.first, libraryController.tracks);
        }
        break;
      case 'play_favorites':
        final favorites =
            libraryController.tracks.where((t) => t.isFavorite).toList();
        if (favorites.isNotEmpty) {
          final shuffled = List<Track>.from(favorites)..shuffle();
          await playTrack(shuffled.first, shuffled);
        }
        break;
      case 'shuffle_library':
        final tracks = libraryController.tracks;
        if (tracks.isNotEmpty) {
          final shuffled = List<Track>.from(tracks)..shuffle();
          if (!_isShuffle) toggleShuffle();
          await playTrack(shuffled.first, shuffled);
        }
        break;
    }
  }

  Future<void> _consumePendingVoiceSearchIfAny() async {
    if (_isDisposed || kIsWeb || !Platform.isAndroid) return;
    try {
      final pending = await _voiceSearchChannel.invokeMethod<Map<dynamic, dynamic>>(
        'consumePendingVoiceSearch',
      );
      if (pending != null && !_isDisposed) {
        await _dispatchNativeVoicePayload(pending);
      }
    } on MissingPluginException {
      // Canal absent hors environnement Android natif.
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AudioProvider] consumePendingVoiceSearch error: $e');
      }
    }
  }

  Future<void> _dispatchNativeVoicePayload(Map<dynamic, dynamic> rawPayload) async {
    await _ensureInitialLoadReady();
    final query = (rawPayload['query'] as String?) ?? '';
    final rawExtras = rawPayload['extras'];
    final extras = <String, dynamic>{};
    if (rawExtras is Map) {
      rawExtras.forEach((key, value) {
        if (key != null && value != null) {
          extras[key.toString()] = value;
        }
      });
    }
    final handler = _activeHandler;
    if (handler != null) {
      await handler.playFromSearch(query, extras.isEmpty ? null : extras);
    }
  }

  void _relayDownloadProgress() {
    if (_isDisposed) return;
    _downloadProgress
      ..clear()
      ..addAll(downloadController.progress);
    notifyListeners();
  }

  Future<void> _loadTracksFromDatabase() async {
    if (_isDisposed) {
      if (!_initialLoadCompleter.isCompleted) {
        _initialLoadCompleter.complete();
      }
      return;
    }
    try {
      final results = await Future.wait([
        LocalArtworkService.instance.initialize(),
        libraryController.refresh(),
        PlaybackResumptionStore.load(),
      ]);
      if (_isDisposed) return;
      final tracks = libraryController.tracks;
      final resumption = results[2] as PlaybackResumptionState;
      final byId = <String, Track>{for (final t in tracks) t.id: t};

      _isShuffle = resumption.isShuffle;
      _repeatMode = resumption.repeatMode;

      final restoredQueue = <Track>[
        for (final id in resumption.queueIds)
          if (byId.containsKey(id)) byId[id]!,
      ];
      _queue = restoredQueue.isNotEmpty ? restoredQueue : List.from(tracks);

      Track? restoredTrack;
      if (resumption.trackId != null) {
        restoredTrack = byId[resumption.trackId!];
      }
      if (restoredTrack != null) {
        _currentTrack = restoredTrack;
        final idx = _queue.indexWhere((t) => t.id == restoredTrack!.id);
        if (idx != -1) {
          _queueIndex = idx;
        } else {
          _queue = [restoredTrack, ..._queue];
          _queueIndex = 0;
        }
        final maxSec = restoredTrack.duration > 5 ? restoredTrack.duration - 2 : 0;
        final clampedSec = maxSec > 0
            ? resumption.positionSeconds.clamp(0, maxSec)
            : resumption.positionSeconds;
        if (clampedSec > 0) {
          _pendingResumePosition = Duration(seconds: clampedSec);
          _currentPosition = _pendingResumePosition!;
          positionNotifier.value = _currentPosition;
        }
      } else if (tracks.isNotEmpty) {
        _currentTrack = tracks.first;
        _queueIndex = 0;
      }

      if (_currentTrack != null) {
        _refreshCurrentTrackAccentColor(_currentTrack!);
        final handler = _activeHandler;
        if (handler != null && !_isPlaying) {
          handler.mediaItem.add(
            MediaItem(
              id: _currentTrack!.id,
              album: _currentTrack!.album.isNotEmpty ? _currentTrack!.album : 'Single',
              title: _currentTrack!.title,
              artist: _currentTrack!.artist,
              artUri: LocalArtworkService.instance.resolveArtUri(
                _currentTrack!.coverUrl,
                localCoverPath: _currentTrack!.localCoverPath,
              ),
              duration: _currentTrack!.duration > 0
                  ? Duration(seconds: _currentTrack!.duration)
                  : null,
            ),
          );
        }
      }
      _syncHandlerQueue();
      _syncHandlerOptions();
      notifyListeners();
      unawaited(_backfillDownloadedTrackArtwork(tracks));
    } catch (e) {
      if (_isDisposed) return;
      if (kDebugMode) debugPrint('Database load error, using fallback mock: $e');
      if (_queue.isEmpty) _queue = List.from(mockTracks);
      if (_currentTrack == null && _queue.isNotEmpty) {
        _currentTrack = _queue.first;
      }
      _syncHandlerQueue();
      _syncHandlerOptions();
      notifyListeners();
    } finally {
      if (!_initialLoadCompleter.isCompleted) {
        _initialLoadCompleter.complete();
      }
    }
    await _consumePendingVoiceSearchIfAny();
    await _consumePendingIosShortcutIfAny();
  }

  /// Ensures tracks downloaded before local artwork storage (or whose cover was
  /// cleared) automatically cache their track cover, artist avatar/banner, and
  /// album covers on disk for true offline rendering.
  Future<void> _backfillDownloadedTrackArtwork(List<Track> tracks) async {
    final downloadedArtistIds = <String>{};
    final downloadedArtistNames = <String>{};
    final downloadedAlbumIds = <String>{};

    for (final track in tracks) {
      if (_isDisposed) return;
      if (!track.isDownloaded) continue;
      if (track.artistId.trim().isNotEmpty) {
        downloadedArtistIds.add(track.artistId.trim());
      }
      if (track.artist.trim().isNotEmpty) {
        downloadedArtistNames.add(track.artist.trim().toLowerCase());
      }
      if (track.albumId.trim().isNotEmpty) {
        downloadedAlbumIds.add(track.albumId.trim());
      }
      if (track.artistAvatarUrl.isNotEmpty) {
        await LocalArtworkService.instance.downloadArtwork(track.artistAvatarUrl);
      }
      final existingCover = LocalArtworkService.instance.resolveLocalFileSync(
        track.coverUrl,
        explicitLocalPath: track.localCoverPath,
      );
      if (existingCover != null) {
        if (track.localCoverPath != existingCover.path) {
          final synced = track.copyWith(localCoverPath: existingCover.path);
          await libraryController.upsertTrack(synced);
          _replaceTrackInState(synced);
        }
        continue;
      }
      if (track.coverUrl.isEmpty) continue;
      final downloadedCover =
          await LocalArtworkService.instance.downloadArtwork(track.coverUrl);
      if (_isDisposed || downloadedCover == null) continue;
      final updated = track.copyWith(localCoverPath: downloadedCover);
      await libraryController.upsertTrack(updated);
      _replaceTrackInState(updated);
    }

    if (_isDisposed || (downloadedArtistIds.isEmpty && downloadedArtistNames.isEmpty)) {
      return;
    }

    // Rattrape également les avatars et bannières des artistes enregistrés en SQLite
    try {
      final artists = await _dbService.getAllArtists();
      for (final artist in artists) {
        if (_isDisposed) return;
        final matches = (artist.id.isNotEmpty && downloadedArtistIds.contains(artist.id)) ||
            downloadedArtistNames.contains(artist.name.trim().toLowerCase());
        if (!matches) continue;
        if (artist.avatarUrl.isNotEmpty) {
          await LocalArtworkService.instance.downloadArtwork(artist.avatarUrl);
        }
        if (artist.bannerUrl.isNotEmpty) {
          await LocalArtworkService.instance.downloadArtwork(artist.bannerUrl);
        }
      }
    } catch (_) {}

    // Rattrape les pochettes des albums liés aux morceaux et artistes téléchargés
    try {
      final albums = await _dbService.getAllAlbums();
      for (final album in albums) {
        if (_isDisposed) return;
        final matches = (album.id.isNotEmpty && downloadedAlbumIds.contains(album.id)) ||
            (album.artistId.isNotEmpty && downloadedArtistIds.contains(album.artistId)) ||
            downloadedArtistNames.contains(album.artist.trim().toLowerCase());
        if (!matches || album.coverUrl.isEmpty) continue;
        await LocalArtworkService.instance.downloadArtwork(album.coverUrl);
      }
    } catch (_) {}
  }

  void _replaceTrackInState(Track updated) {
    if (_isDisposed) return;
    bool changed = false;
    final qIdx = _queue.indexWhere((t) => t.id == updated.id);
    if (qIdx != -1) {
      _queue[qIdx] = updated;
      changed = true;
    }
    if (_currentTrack?.id == updated.id) {
      _currentTrack = updated;
      changed = true;
    }
    if (changed) {
      _syncHandlerQueue();
      notifyListeners();
    }
  }

  void _initAudioService() {
    _posSub = _playerService.positionStream.listen((pos) {
      final prevSeconds = _currentPosition.inSeconds;
      _currentPosition = pos;
      // Met à jour uniquement les écouteurs ciblés (barre de progression / scrubber)
      // sans déclencher notifyListeners() sur tout l'arbre de widgets chaque seconde.
      if (pos.inSeconds != prevSeconds || pos == Duration.zero) {
        positionNotifier.value = pos;
        if (kIsWeb && _playerService.isUsingWebIframe) {
          _activeHandler?.syncExternalState(
            playing: _isPlaying,
            processingState: _playerService.processingState,
            position: pos,
            duration: _duration > Duration.zero ? _duration : null,
          );
        }
        if (_isPlaying &&
            _currentTrack != null &&
            (pos.inSeconds - _lastSavedPositionSec).abs() >= 10) {
          _lastSavedPositionSec = pos.inSeconds;
          unawaited(
            PlaybackResumptionStore.saveSession(positionSeconds: pos.inSeconds),
          );
        }
      }
    });

    _durSub = _playerService.durationStream.listen((dur) {
      if (_currentTrack != null && _currentTrack!.duration > 0) {
        // Always trust exact track metadata duration over AVPlayer/ExoPlayer container estimation
        _duration = Duration(seconds: _currentTrack!.duration);
      } else if (dur != null && dur > Duration.zero) {
        _duration = dur;
      }
      notifyListeners();
    });

    _stateSub = _playerService.playerStateStream.listen((state) {
      final playing = state.playing;
      final processingState = state.processingState;

      if (_isPlaying != playing) {
        _isPlaying = playing;
        if (_isPlaying) {
          // Clear any lingering status/error message once audio is actually playing
          _streamStatusMessage = '';
          _isLoadingStream = false;
          _loadingTrackId = null;
          _startVisualizerSimulation();
          // A new playing state arms the next completion event. This also
          // re-arms repeat-one playback after seek(0) + play().
          _handledCompletionTransitionId = null;
          unawaited(_prefetchNextQueueTrack());
        } else {
          _stopVisualizerSimulation();
        }
        notifyListeners();
      }

      if (processingState == ProcessingState.completed) {
        unawaited(_handlePlaybackCompleted());
      }
      if (kIsWeb && _playerService.isUsingWebIframe) {
        _activeHandler?.syncExternalState(
          playing: playing,
          processingState: processingState,
          position: _currentPosition,
          duration: _duration > Duration.zero ? _duration : null,
        );
      }
    });
  }

  Future<void> _handlePlaybackCompleted() async {
    if (_isDisposed || _handledCompletionTransitionId == _playbackTransitionId) return;
    _handledCompletionTransitionId = _playbackTransitionId;
    try {
      if (_autoPlayNext) {
        await playNext();
      } else {
        await pause();
      }
    } catch (e) {
      if (_isDisposed) return;
      _streamStatusMessage = 'Erreur de fin de lecture';
      if (kDebugMode) debugPrint('[AudioProvider] completion transition failed: $e');
      notifyListeners();
    }
  }

  // Getters
  Track? get currentTrack => _currentTrack;
  Color? get currentTrackAccentColor => _currentTrackAccentColor;
  bool get isPlaying => _isPlaying;
  Duration get currentPosition => _currentPosition;
  Duration get duration => _duration;
  double get volume => _volume;
  bool get isMuted => _isMuted;
  String get repeatMode => _repeatMode;
  bool get isShuffle => _isShuffle;
  List<Track> get queue => List.unmodifiable(_queue);
  int get queueIndex => _queueIndex;
  String get audioQuality => _audioQuality;
  String get activeView => _activeView.id;
  AppView get activeAppView => _activeView;
  Artist? get selectedArtist => _selectedArtist;
  bool get isArtistLibraryOnly => _isArtistLibraryOnly;
  AppView get artistReturnView => _artistReturnView;
  Album? get selectedAlbum => _selectedAlbum;
  Playlist? get selectedPlaylist => _selectedPlaylist;

  Track? findLocalTrack(Track track) {
    // Identification stricte par ID unique du morceau
    for (final t in libraryController.tracks) {
      if (t.id == track.id) return t;
    }
    return null;
  }
  bool get isFullPlayerOpen => _isFullPlayerOpen;
  bool get isQueueOpen => _isQueueOpen;
  bool get isCreatePlaylistOpen => _isCreatePlaylistOpen;
  List<double> get audioFrequencyData => List.unmodifiable(_audioFrequencyData);
  List<Track> get allTracks => libraryController.tracks;
  List<Playlist> get allPlaylists => libraryController.playlists;
  UserProfile get user => _user;
  List<Track> get currentAlbumTracks => _currentAlbumTracks;
  bool get isLoadingAlbumTracks => _isLoadingAlbumTracks;
  SearchEngineResponse? get lastSearchResults => _lastSearchResults;
  Map<String, double> get downloadProgress => _downloadProgress;

  // Settings Getters & Toggles
  bool get autoDownload => _autoDownload;
  bool get autoPlayNext => _autoPlayNext;

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_isDisposed) return;
      _autoDownload = kIsWeb ? false : (prefs.getBool('pref_auto_download') ?? false);
      _autoPlayNext = prefs.getBool('pref_auto_play_next') ?? true;
      notifyListeners();
    } catch (_) {}
  }

  void setAutoDownload(bool val) {
    if (kIsWeb) return;
    _autoDownload = val;
    notifyListeners();
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool('pref_auto_download', val))
        .catchError((_) => false);
  }

  void toggleAutoDownload() {
    setAutoDownload(!_autoDownload);
  }

  void setAutoPlayNext(bool val) {
    _autoPlayNext = val;
    notifyListeners();
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool('pref_auto_play_next', val))
        .catchError((_) => false);
  }

  void toggleAutoPlayNext() {
    setAutoPlayNext(!_autoPlayNext);
  }

  Future<void> pause() async {
    if (_isDisposed) return;
    _lastSavedPositionSec = _currentPosition.inSeconds;
    unawaited(
      PlaybackResumptionStore.saveSession(
        positionSeconds: _currentPosition.inSeconds,
      ),
    );
    await _playerService.pause();
  }

  // Visualizer simulator (désactivé par défaut pour préserver la batterie et éviter 10 rebuilds/s inutiles)
  void _startVisualizerSimulation() {
    _visualizerTimer?.cancel();
    _visualizerTimer = null;
  }

  void _stopVisualizerSimulation() {
    _visualizerTimer?.cancel();
    _visualizerTimer = null;
    _audioFrequencyData = List.filled(16, 8.0);
  }

  // Navigation Setters
  void setActiveView(dynamic view) {
    final prevView = _activeView;
    if (view is AppView) {
      _activeView = view;
    } else if (view is String) {
      _activeView = AppView.fromString(view);
    }
    if (prevView == AppView.search && _activeView != AppView.search) {
      searchController.cancelActiveSearch();
    }
    if (_activeView != AppView.artist) {
      _isArtistLibraryOnly = false;
      _artistReturnView = AppView.search;
    }
    navigationController.setView(_activeView);
    notifyListeners();
  }

  void navigateToSearchWithQuery(String query) {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return;
    pendingSearchQuery.value = cleanQuery;
    setActiveView(AppView.search);
  }

  void setSelectedArtist(Artist artist) {
    _selectedArtist = artist;
    navigationController.selectArtist(artist);
    notifyListeners();
  }

  void setSelectedAlbum(Album album) {
    _selectedAlbum = album;
    navigationController.selectAlbum(album);
    notifyListeners();
  }

  void setSelectedPlaylist(Playlist playlist) {
    _selectedPlaylist = playlist;
    navigationController.selectPlaylist(playlist);
    notifyListeners();
  }

  void setIsFullPlayerOpen(bool isOpen) {
    _isFullPlayerOpen = isOpen;
    navigationController.setFullPlayerOpen(isOpen);
    notifyListeners();
  }

  void setIsQueueOpen(bool isOpen) {
    _isQueueOpen = isOpen;
    navigationController.setQueueOpen(isOpen);
    notifyListeners();
  }

  void setIsCreatePlaylistOpen(bool isOpen) {
    _isCreatePlaylistOpen = isOpen;
    notifyListeners();
  }

  /// Indique si le geste/bouton Retour Android peut quitter l'application
  /// (vrai uniquement sur l'écran d'accueil sans aucun panneau superposé).
  bool get canPopRoot =>
      !_isQueueOpen &&
      !_isFullPlayerOpen &&
      !_isCreatePlaylistOpen &&
      _activeView == AppView.home;

  /// Intercepte le geste/bouton Retour Android selon la hiérarchie visuelle :
  /// 1. Tiroir de file d'attente (`QueueDrawer`)
  /// 2. Lecteur plein écran (`FullScreenPlayer`)
  /// 3. Modale de création de playlist
  /// 4. Page Artiste -> retour à la Recherche
  /// 5. Tout autre onglet -> retour à la Bibliothèque (`AppView.home`)
  bool handleBackNavigation() {
    if (_isQueueOpen) {
      setIsQueueOpen(false);
      return true;
    }
    if (_isFullPlayerOpen) {
      setIsFullPlayerOpen(false);
      return true;
    }
    if (_isCreatePlaylistOpen) {
      setIsCreatePlaylistOpen(false);
      return true;
    }
    if (_activeView == AppView.artist) {
      setActiveView(_artistReturnView);
      return true;
    }
    if (_activeView != AppView.home) {
      setActiveView(AppView.home);
      return true;
    }
    return false;
  }

  static String _normalizeGhostField(String value) {
    final stripped = FuzzyMatcher.stripAccents(value)
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
    return stripped.isNotEmpty ? stripped : value.trim().toLowerCase();
  }

  @visibleForTesting
  static String buildGhostSearchQuery(Track track) {
    final artist = track.artist.trim();
    final title = track.title.trim();
    if (artist.isEmpty) return title;
    if (title.isEmpty) return artist;
    return '$artist $title';
  }

  @visibleForTesting
  static bool matchesGhostTriplet(Track expected, Track candidate) {
    return _normalizeGhostField(candidate.artist) ==
            _normalizeGhostField(expected.artist) &&
        _normalizeGhostField(candidate.title) ==
            _normalizeGhostField(expected.title);
  }

  static bool _needsGhostResolution(Track track) =>
      track.source == 'apple_import' ||
      (track.audioUrl.isEmpty && track.coverUrl.isEmpty);

  void _emitPlaybackError(String message) {
    _streamStatusMessage = message;
    playbackErrorNotifier.value = message;
    _activeHandler?.reportError(message);
  }

  static String _extractCandidateVideoKey(Track candidate) {
    final raw = candidate.audioUrl.trim();
    if (raw.startsWith('yt://')) {
      final key = raw.substring(5).trim();
      if (key.isNotEmpty) return key;
    }
    return candidate.id.trim();
  }

  /// Sélectionne et ordonne jusqu'à [maxCount] (3 par défaut) concurrents
  /// distincts et jouables pour laisser l'utilisateur orienter un titre ghost.
  @visibleForTesting
  static List<Track> selectTopGhostCompetitors(
    Track expected,
    Iterable<Track> candidates, {
    int maxCount = 3,
  }) {
    if (maxCount <= 0) return const [];
    final deduped = <String, Track>{};
    for (final candidate in candidates) {
      final hasPlayableRef = candidate.audioUrl.trim().isNotEmpty ||
          RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(candidate.id.trim());
      if (!hasPlayableRef) continue;
      final key = _extractCandidateVideoKey(candidate);
      if (key.isEmpty) continue;
      final existing = deduped[key];
      // Conserve en priorité la variante YouTube Music ('music') si doublon vidéo
      if (existing == null ||
          (existing.source != 'music' && candidate.source == 'music')) {
        deduped[key] = candidate;
      }
    }
    if (deduped.isEmpty) return const [];

    final expectedTitle = expected.title.trim();
    final expectedArtist = expected.artist.trim();
    final fullQuery = buildGhostSearchQuery(expected);

    final scored = deduped.values.map((c) {
      final titleScore = expectedTitle.isNotEmpty
          ? FuzzyMatcher.calculateScore(query: expectedTitle, title: c.title)
          : FuzzyMatcher.calculateScore(query: fullQuery, title: c.title);
      final artistScore = expectedArtist.isNotEmpty
          ? FuzzyMatcher.calculateScore(
              query: expectedArtist,
              title: c.artist,
              subtitle: c.album,
            )
          : 0.5;
      final combined = (titleScore * 0.65) + (artistScore * 0.35);
      final musicBonus = c.source == 'music' ? 0.03 : 0.0;
      return (track: c, score: combined + musicBonus);
    }).toList()
      ..sort((a, b) => b.score.compareTo(a.score));

    return scored.take(maxCount).map((e) => e.track).toList();
  }

  Track _applyGhostCandidate(Track originalGhost, Track officialTrack) {
    if (officialTrack.albumId.isNotEmpty) {
      final newAlbum = Album(
        id: officialTrack.albumId,
        title: officialTrack.album,
        artist: officialTrack.artist,
        artistId: officialTrack.artistId,
        coverUrl: officialTrack.coverUrl,
        releaseYear: officialTrack.releaseYear,
        tracksCount: 1,
        genre: officialTrack.genre,
        ambientColor: officialTrack.ambientColor,
      );
      unawaited(_dbService.saveAlbumsIndex([newAlbum]));
    }

    final resolvedAudioUrl = officialTrack.audioUrl.trim().isNotEmpty
        ? officialTrack.audioUrl
        : 'yt://${officialTrack.id.trim()}';

    return originalGhost.copyWith(
      title: officialTrack.title,
      artist: officialTrack.artist,
      album: officialTrack.album,
      coverUrl: officialTrack.coverUrl,
      audioUrl: resolvedAudioUrl,
      duration: officialTrack.duration > 0
          ? officialTrack.duration
          : originalGhost.duration,
      artistId: officialTrack.artistId.isNotEmpty
          ? officialTrack.artistId
          : originalGhost.artistId,
      albumId: officialTrack.albumId.isNotEmpty
          ? officialTrack.albumId
          : originalGhost.albumId,
      source: officialTrack.source == 'youtube' ? 'youtube' : 'music',
      ambientColor: officialTrack.ambientColor,
      isExplicit: officialTrack.isExplicit,
      uploaderChannelId: officialTrack.uploaderChannelId.isNotEmpty
          ? officialTrack.uploaderChannelId
          : originalGhost.uploaderChannelId,
    );
  }

  Future<({Track? resolved, bool wasCancelledByUser})> _resolveGhostTrack(
    Track track, {
    CancelToken? cancelToken,
    bool allowUserPrompt = false,
    VoidCallback? onBeforeUserPrompt,
  }) async {
    final query = buildGhostSearchQuery(track);
    final List<Track> collectedCandidates = [];

    // 1. Recherche principale YouTube Music : résolution automatique uniquement si match exact
    try {
      final candidates = debugGhostCandidateOverride != null
          ? await debugGhostCandidateOverride!(query)
          : await _fetchService.searchInnerTubeMusicTracks(
              query,
              limit: 20,
              cancelToken: cancelToken,
            );
      if (cancelToken?.isCancelled == true) {
        return (resolved: null, wasCancelledByUser: true);
      }
      if (kDebugMode) {
        debugPrint('[AudioProvider] 👻 Recherche ghost: $query (${candidates.length} candidats)');
      }
      for (final candidate in candidates) {
        if (matchesGhostTriplet(track, candidate)) {
          return (
            resolved: _applyGhostCandidate(track, candidate),
            wasCancelledByUser: false,
          );
        }
      }
      collectedCandidates.addAll(candidates);
    } catch (e) {
      if (kDebugMode) debugPrint('[AudioProvider] Erreur lors de la résolution JIT : $e');
    }

    // 2. Aucun match automatique exact : on complète si besoin jusqu'à 3 concurrents via recherche vidéo
    if (collectedCandidates.length < 3 &&
        debugGhostCandidateOverride == null &&
        cancelToken?.isCancelled != true) {
      try {
        final fallbackCandidates = await _fetchService.searchOnlineTracks(
          query,
          limit: 5,
          cancelToken: cancelToken,
        );
        if (cancelToken?.isCancelled == true) {
          return (resolved: null, wasCancelledByUser: true);
        }
        collectedCandidates.addAll(fallbackCandidates);
      } catch (e) {
        if (kDebugMode) debugPrint('[AudioProvider] Fallback vidéo ghost échoué : $e');
      }
    }

    final topCompetitors = selectTopGhostCompetitors(
      track,
      collectedCandidates,
      maxCount: 3,
    );

    if (topCompetitors.isEmpty) {
      return (resolved: null, wasCancelledByUser: false);
    }

    // Mode non-interactif (Android Auto / Siri / téléchargement par lot) :
    // sélectionne automatiquement le meilleur concurrent sans bloquer sur l'UI téléphone.
    if (!allowUserPrompt || !isGhostPickerAttached) {
      final resolvedTrack = _applyGhostCandidate(track, topCompetitors.first);
      unawaited(libraryController.upsertTrack(resolvedTrack).catchError((_) {}));
      _replaceTrackInState(resolvedTrack);
      return (resolved: resolvedTrack, wasCancelledByUser: false);
    }

    // 3. Propose les 3 concurrents à l'utilisateur pour orienter le choix
    onBeforeUserPrompt?.call();
    final request = GhostResolutionRequest(
      ghostTrack: track,
      candidates: topCompetitors,
    );
    if (cancelToken != null) {
      unawaited(cancelToken.trigger.then((_) => request.cancel()));
    }
    ghostSelectionNotifier.value = request;

    final chosen = await request.future;
    if (identical(ghostSelectionNotifier.value, request)) {
      ghostSelectionNotifier.value = null;
    }
    if (_isDisposed || cancelToken?.isCancelled == true || chosen == null) {
      return (resolved: null, wasCancelledByUser: true);
    }

    final resolvedTrack = _applyGhostCandidate(track, chosen);
    unawaited(libraryController.upsertTrack(resolvedTrack).catchError((_) {}));
    _replaceTrackInState(resolvedTrack);
    return (resolved: resolvedTrack, wasCancelledByUser: false);
  }

  /// Extrait une seule fois par morceau la couleur dominante de sa pochette
  /// (partagée entre `TrackTile` et `FullScreenPlayer`, sans décodage par tuile).
  void _refreshCurrentTrackAccentColor(Track track) {
    final coverUrl = track.effectiveCoverUrl;
    final fallback = AppTheme.parseHexColor(track.ambientColor);
    if (coverUrl.isEmpty) {
      _lastAccentCoverUrl = '';
      _currentTrackAccentColor = fallback;
      return;
    }
    if (coverUrl == _lastAccentCoverUrl && _currentTrackAccentColor != null) {
      return;
    }
    _lastAccentCoverUrl = coverUrl;

    final cached = _accentPaletteCache[coverUrl];
    if (cached != null) {
      _currentTrackAccentColor = cached;
      return;
    }

    _currentTrackAccentColor = fallback;
    final localFile = LocalArtworkService.instance.resolveLocalFileSync(coverUrl);
    if (localFile == null &&
        (coverUrl.startsWith('/') || coverUrl.startsWith('file://'))) {
      return;
    }

    final ImageProvider<Object> baseProvider = localFile != null
        ? createFileImageProvider(localFile.path)
        : NetworkImage(LocalArtworkService.normalizeArtworkUrl(coverUrl));

    final targetCover = coverUrl;
    unawaited(
      ColorScheme.fromImageProvider(
        provider: ResizeImage(baseProvider, width: 48, height: 48),
        brightness: Brightness.dark,
      ).timeout(const Duration(seconds: 2)).then((scheme) {
        if (_isDisposed) return;
        final extracted = scheme.primary;
        if (_accentPaletteCache.length >= 60) {
          _accentPaletteCache.remove(_accentPaletteCache.keys.first);
        }
        _accentPaletteCache[targetCover] = extracted;
        if (_lastAccentCoverUrl == targetCover &&
            _currentTrackAccentColor != extracted) {
          _currentTrackAccentColor = extracted;
          notifyListeners();
        }
      }).catchError((_) {}),
    );
  }

  // Playback Control Actions
  Future<void> playTrack(Track track, [List<Track>? newQueue]) async {
    final initialPosition = _pendingResumePosition != null &&
            _currentTrack?.id == track.id
        ? _pendingResumePosition
        : null;
    if (kDebugMode && AudioPlayerService.enableAudioLogs) {
      debugPrint('[AudioProvider] ▶️ Lecture demandée: ${track.title} (${track.artist})');
    }
    
    if (_isDisposed) return;

    // Every request owns a transition. Cancel the previous network resolution
    // immediately so rapid zapping never wastes bandwidth or CPU on stale tracks.
    _activePlayToken?.cancel();
    final playToken = CancelToken();
    _activePlayToken = playToken;
    final requestId = ++_currentPlayRequestId;
    final transitionId = ++_playbackTransitionId;
    _handledCompletionTransitionId = null;

    final existingTrack = libraryController.trackById(track.id);
    var effectiveTrack = (existingTrack != null && existingTrack.isDownloaded) ? existingTrack : track;

    if (!effectiveTrack.isDownloaded) {
      final localFile = await _fetchService.streamResolver.findExistingDownloadedFile(effectiveTrack);
      if (_isDisposed || requestId != _currentPlayRequestId || transitionId != _playbackTransitionId) return;
      if (localFile != null) {
        final localCover = LocalArtworkService.instance.resolveLocalFileSync(
          effectiveTrack.coverUrl,
          explicitLocalPath: effectiveTrack.localCoverPath,
        );
        effectiveTrack = effectiveTrack.copyWith(
          isDownloaded: true,
          localFilePath: localFile,
          localCoverPath: localCover?.path,
        );
      }
    }

    // --- RÉSOLUTION JUST-IN-TIME (Fantômes Apple Music / CSV) ---
    // Exécutée avant toute sélection : auto si match exact, sinon sous-liste de 3 concurrents.
    if (_needsGhostResolution(effectiveTrack)) {
      _isLoadingStream = true;
      _loadingTrackId = effectiveTrack.id;
      _streamStatusMessage = 'Résolution haute qualité...';
      notifyListeners();

      final ghostOutcome = await _resolveGhostTrack(
        effectiveTrack,
        cancelToken: playToken,
        allowUserPrompt: isGhostPickerAttached,
        onBeforeUserPrompt: () {
          if (_isDisposed || requestId != _currentPlayRequestId) return;
          _isLoadingStream = false;
          _loadingTrackId = null;
          _streamStatusMessage = '';
          notifyListeners();
        },
      );

      if (_isDisposed || requestId != _currentPlayRequestId || transitionId != _playbackTransitionId) return;

      if (ghostOutcome.resolved == null) {
        _isLoadingStream = false;
        _loadingTrackId = null;
        if (!ghostOutcome.wasCancelledByUser) {
          _emitPlaybackError('Connexion trop faible ou titre introuvable.');
        } else {
          _streamStatusMessage = '';
        }
        notifyListeners();
        return;
      }

      effectiveTrack = ghostOutcome.resolved!;
    }

    final hasSystemMediaSession = PlatformEnv.isMobileNative || kIsWeb;
    if (hasSystemMediaSession) {
      _activeHandler?.notifyTrackLoading(
        MediaItem(
          id: effectiveTrack.id,
          album: effectiveTrack.album.isNotEmpty ? effectiveTrack.album : 'Single',
          title: effectiveTrack.title,
          artist: effectiveTrack.artist,
          artUri: LocalArtworkService.instance.resolveArtUri(
            effectiveTrack.coverUrl,
            localCoverPath: effectiveTrack.localCoverPath,
          ),
          duration: effectiveTrack.duration > 0 ? Duration(seconds: effectiveTrack.duration) : null,
        ),
        isFavorite: effectiveTrack.isFavorite,
      );
    }

    // Sur Web / Safari iOS PWA : ne JAMAIS appeler stop() entre deux pistes car
    // just_audio_web détruit l'HTMLAudioElement déverrouillé et Safari bloque
    // l'auto-lecture de la piste suivante lorsque l'iPhone est verrouillé.
    if (!kIsWeb) {
      try {
        await _playerService.stop();
      } catch (e) {
        if (_isDisposed) return;
        _isLoadingStream = false;
        _loadingTrackId = null;
        _streamStatusMessage = 'Erreur d\'arrêt audio';
        if (kDebugMode) debugPrint('[AudioProvider] stop before transition failed: $e');
        audioHandler?.clearTransitionState();
        notifyListeners();
        return;
      }
    }

    _currentTrack = effectiveTrack;
    _refreshCurrentTrackAccentColor(effectiveTrack);
    _currentPosition = Duration.zero;
    positionNotifier.value = Duration.zero;
    _duration = Duration(seconds: effectiveTrack.duration > 0 ? effectiveTrack.duration : 200);

    if (newQueue != null && newQueue.isNotEmpty) {
      _queue = List.from(newQueue);
      _queueIndex = _queue.indexWhere((t) => t.id == effectiveTrack.id);
      if (_queueIndex == -1) _queueIndex = 0;
      _queue[_queueIndex] = effectiveTrack;
    } else if (_queue.isNotEmpty) {
      final existingIdx = _queue.indexWhere((t) => t.id == effectiveTrack.id);
      if (existingIdx != -1) {
        _queueIndex = existingIdx;
        _queue[_queueIndex] = effectiveTrack;
      }
    }
    _syncHandlerQueue();
    _syncHandlerOptions();
    _pendingResumePosition = null;
    _lastSavedPositionSec = initialPosition?.inSeconds ?? 0;
    unawaited(PlaybackResumptionStore.recordRecentTrack(effectiveTrack.id));
    unawaited(PlaybackResumptionStore.saveSession(
      trackId: effectiveTrack.id,
      queueIds: _queue.map((t) => t.id).toList(growable: false),
      positionSeconds: _lastSavedPositionSec,
      isShuffle: _isShuffle,
      repeatMode: _repeatMode,
    ));

    _isLoadingStream = true;
    _loadingTrackId = effectiveTrack.id;
    _streamStatusMessage = 'Chargement audio...';
    notifyListeners();

    // Persist or update track through the single library source (persists to
    // SQLite and updates the in-memory cache).
    unawaited(libraryController.upsertTrack(effectiveTrack).catchError((_) {}));

    // Indexer l'artiste et son ID en base locale
    unawaited(_dbService.saveArtistIndex(effectiveTrack.artist, artistId: effectiveTrack.artistId));

    // Résolution non bloquante de la page officielle et des playlists-albums de la chaîne non officielle
    if (effectiveTrack.source == 'youtube' &&
        !effectiveTrack.albumId.startsWith('PL') &&
        isGhostPickerAttached) {
      unawaited(
        resolveUnofficialTrackContext(effectiveTrack, allowUserPrompt: true)
            .catchError((_) => effectiveTrack),
      );
    }

    final sw = Stopwatch()..start();
    try {
      if (kDebugMode && AudioPlayerService.enableAudioLogs) {
        debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
        debugPrint('[AudioProvider] 🎶 [1/4] Démarrage: "${effectiveTrack.title}" par "${effectiveTrack.artist}" (id: ${effectiveTrack.id})');
      }

      final hasMediaSession = PlatformEnv.isMobileNative || kIsWeb;
      final mediaItem = hasMediaSession
          ? MediaItem(
              id: effectiveTrack.id,
              album: effectiveTrack.album.isNotEmpty ? effectiveTrack.album : 'Single',
              title: effectiveTrack.title,
              artist: effectiveTrack.artist,
              artUri: LocalArtworkService.instance.resolveArtUri(
                effectiveTrack.coverUrl,
                localCoverPath: effectiveTrack.localCoverPath,
              ),
              duration: effectiveTrack.duration > 0 ? Duration(seconds: effectiveTrack.duration) : null,
            )
          : null;

      if (hasMediaSession && mediaItem != null) {
        _activeHandler?.notifyTrackLoading(
          mediaItem,
          isFavorite: effectiveTrack.isFavorite,
        );
      }

      final sourceLoaded = await _loadSourceWithRetry(
        effectiveTrack,
        mediaItem,
        requestId,
        playToken,
      );
      if (!sourceLoaded) {
        if (requestId == _currentPlayRequestId) {
          _activeHandler?.clearTransitionState();
        }
        if (kDebugMode && AudioPlayerService.enableAudioLogs) {
          debugPrint('[AudioProvider] ⚠️ Lecture annulée: impossible d\'obtenir un flux valide pour "${effectiveTrack.title}".');
        }
        return;
      }
      if (_isDisposed || requestId != _currentPlayRequestId || transitionId != _playbackTransitionId) return;

      if (initialPosition != null && initialPosition > Duration.zero) {
        await _playerService.seek(initialPosition);
        if (_isDisposed || requestId != _currentPlayRequestId || transitionId != _playbackTransitionId) return;
      }

      await _playerService.play();
      if (!_isDisposed && requestId == _currentPlayRequestId && transitionId == _playbackTransitionId) {
        _streamStatusMessage = '';
        if (kDebugMode && AudioPlayerService.enableAudioLogs) {
          debugPrint('[Performance] ⚡ Total clic ➔ son : ${sw.elapsedMilliseconds} ms');
          debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
        }

        // Auto-download track in background for offline use if enabled
        if (kDebugMode && AudioPlayerService.enableAudioLogs) {
          debugPrint('[AutoDownload] ⚙️ Options: autoDownload=$_autoDownload | isDownloaded=${effectiveTrack.isDownloaded} | localFile=${effectiveTrack.localFilePath}');
        }
        if (_autoDownload && !effectiveTrack.isDownloaded) {
          if (kDebugMode) debugPrint('[AutoDownload] 📥 Lancement du téléchargement en arrière-plan pour "${effectiveTrack.title}"...');
          unawaited(toggleDownload(effectiveTrack.id, effectiveTrack).catchError((e) {
            if (kDebugMode) debugPrint('[AutoDownload] ⚠️ Erreur auto-téléchargement: $e');
          }));
        }
      }
    } catch (e, st) {
      if (!_isDisposed && requestId == _currentPlayRequestId && transitionId == _playbackTransitionId) {
        audioHandler?.clearTransitionState();
        if (kDebugMode && AudioPlayerService.enableAudioLogs) {
          debugPrint('[AudioProvider] ❌ playTrack error en ${sw.elapsedMilliseconds} ms: $e\n$st');
        }
        _streamStatusMessage = 'Erreur de lecture';
      }
    } finally {
      if (!_isDisposed && requestId == _currentPlayRequestId && transitionId == _playbackTransitionId) {
        _isLoadingStream = false;
        _loadingTrackId = null;
        notifyListeners();
      }
    }
  }

  // Stub retained for Flutter VM Hot Reload compatibility
  @pragma('vm:entry-point')
  void _startBackgroundCache(Track track) {}

  /// Résout puis charge la source audio de façon résiliente (jusqu'à 3 essais
  /// espacés d'1 seconde sur erreur réseau transitoire, annulables en 0 ms au zapping).
  Future<bool> _loadSourceWithRetry(
    Track track,
    MediaItem? mediaItem,
    int requestId,
    CancelToken playToken,
  ) async {
    const maxAttempts = NetworkGuard.defaultMaxAttempts;

    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (_isDisposed || requestId != _currentPlayRequestId || playToken.isCancelled) {
        return false;
      }
      try {
        final resolveSw = Stopwatch()..start();
        final source = await _fetchService.resolveAudioSource(
          track,
          tag: mediaItem,
          cancelToken: playToken,
          onBitrateResolved: (bitrate) {
            if (_isDisposed || requestId != _currentPlayRequestId) return;
            bool changed = false;
            if (_currentTrack != null &&
                _currentTrack!.id == track.id &&
                _currentTrack!.bitrate != bitrate) {
              _currentTrack = _currentTrack!.copyWith(bitrate: bitrate);
              changed = true;
              unawaited(libraryController.upsertTrack(_currentTrack!).catchError((_) {}));
            }
            if (changed && !kIsWeb && (Platform.isAndroid || Platform.isIOS) && mediaItem != null) {
              _activeHandler?.mediaItem.add(mediaItem);
            }
            final qIdx = _queue.indexWhere((t) => t.id == track.id);
            if (qIdx != -1 && _queue[qIdx].bitrate != bitrate) {
              _queue[qIdx] = _queue[qIdx].copyWith(bitrate: bitrate);
              changed = true;
            }
            if (changed) {
              notifyListeners();
            }
          },
        );
        final resolveTime = resolveSw.elapsedMilliseconds;
        if (kDebugMode) debugPrint('[Performance] ⏱️ resolveAudioSource a pris $resolveTime ms');

        if (_isDisposed || requestId != _currentPlayRequestId || playToken.isCancelled) {
          return false;
        }

        if (source == null) {
          _emitPlaybackError('Flux indisponible (connexion faible ou titre restreint).');
          notifyListeners();
          if (kDebugMode && AudioPlayerService.enableAudioLogs) {
            debugPrint('[AudioProvider] ❌ Impossible de résoudre le flux natif pour "${track.title}" (${track.id}).');
          }
          return false;
        }

        _streamStatusMessage = attempt > 0
            ? 'Reconnexion (${attempt + 1}/$maxAttempts)...'
            : 'Préparation du lecteur...';
        notifyListeners();

        final playerSw = Stopwatch()..start();
        await _playerService.setAudioSource(source, track: track);
        final playerTime = playerSw.elapsedMilliseconds;
        if (kDebugMode) debugPrint('[Performance] ⏱️ setAudioSource (moteur AVPlayer) a pris $playerTime ms');
        return true;
      } on RequestCancelledException {
        return false;
      } catch (e, st) {
        if (_isDisposed || requestId != _currentPlayRequestId || playToken.isCancelled) {
          return false;
        }
        final canRetry = NetworkGuard.isTransient(e) && attempt < maxAttempts - 1;
        if (canRetry) {
          _fetchService.streamResolver.evictCachedStream(track.id);
          _streamStatusMessage = 'Nouvelle tentative (${attempt + 2}/$maxAttempts)...';
          notifyListeners();
          try {
            await NetworkGuard.waitRetryInterval(
              interval: sourceRetryInterval,
              cancelToken: playToken,
            );
          } on RequestCancelledException {
            return false;
          }
          continue;
        }
        if (kDebugMode && AudioPlayerService.enableAudioLogs) {
          debugPrint('[AudioProvider] ⚠️ Erreur native de lecture pour ${track.title}: $e\n$st');
        }
        _emitPlaybackError('Impossible de démarrer la lecture (connexion faible).');
        notifyListeners();
        return false;
      }
    }
    return false;
  }

  Future<void> togglePlayPause() async {
    if (_isDisposed) return;
    if (_isPlaying) {
      await pause();
    } else {
      if (_currentTrack != null &&
          (_playerService.processingState == ProcessingState.idle ||
              !_playerService.hasActiveSource)) {
        await playTrack(_currentTrack!);
      } else {
        await _playerService.play();
      }
    }
  }

  Future<void> seek(Duration position) async {
    if (_isDisposed) return;
    await _playerService.seek(position);
  }

  Future<void> setVolumeLevel(double vol) async {
    _volume = vol.clamp(0.0, 1.0);
    if (_volume > 0 && _isMuted) {
      _isMuted = false;
    }
    await _playerService.setVolume(_isMuted ? 0.0 : _volume);
    notifyListeners();
  }

  Future<void> toggleMute() async {
    _isMuted = !_isMuted;
    await _playerService.setVolume(_isMuted ? 0.0 : _volume);
    notifyListeners();
  }

  Future<void> playNext() async {
    if (_isDisposed) return;
    if (_queue.isEmpty) return;

    if (_repeatMode == 'one') {
      await seek(Duration.zero);
      await _playerService.play();
      return;
    }

    int nextIdx = _queueIndex + 1;
    if (_isShuffle) {
      final rand = Random();
      nextIdx = rand.nextInt(_queue.length);
    }

    if (nextIdx < _queue.length) {
      _queueIndex = nextIdx;
      await playTrack(_queue[nextIdx]);
    } else if (_repeatMode == 'all') {
      _queueIndex = 0;
      await playTrack(_queue[0]);
    } else {
      await _playerService.pause();
    }
  }

  Future<void> playPrevious() async {
    if (_isDisposed) return;
    if (_currentPosition.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }
    final prevIdx = _queueIndex - 1;
    if (prevIdx >= 0) {
      _queueIndex = prevIdx;
      await playTrack(_queue[prevIdx]);
    } else {
      await seek(Duration.zero);
    }
  }

  void toggleRepeat() {
    const modes = ['off', 'all', 'one'];
    final currentIndex = modes.indexOf(_repeatMode);
    _repeatMode = modes[(currentIndex + 1) % modes.length];
    _syncHandlerOptions();
    unawaited(PlaybackResumptionStore.saveSession(repeatMode: _repeatMode));
    notifyListeners();
  }

  void toggleShuffle() {
    _isShuffle = !_isShuffle;
    _syncHandlerOptions();
    unawaited(PlaybackResumptionStore.saveSession(isShuffle: _isShuffle));
    notifyListeners();
  }

  Future<void> skipToQueueItem(int index) async {
    if (_isDisposed || index < 0 || index >= _queue.length) return;
    _queueIndex = index;
    await playTrack(_queue[index]);
  }

  // Queue Management
  void removeFromQueue(int index) {
    if (index >= 0 && index < _queue.length) {
      _queue.removeAt(index);
      if (index < _queueIndex) {
        _queueIndex--;
      }
      _syncHandlerQueue();
      notifyListeners();
    }
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _queue.length || newIndex < 0 || newIndex > _queue.length) return;
    
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    
    final Track? activeTrack = (_queueIndex >= 0 && _queueIndex < _queue.length) ? _queue[_queueIndex] : _currentTrack;
    final item = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, item);
    
    if (activeTrack != null) {
      final newIdx = _queue.indexWhere((t) => t.id == activeTrack.id);
      if (newIdx != -1) {
        _queueIndex = newIdx;
      }
    }
    _syncHandlerQueue();
    notifyListeners();
  }

  void moveQueueItemUp(int index) {
    if (index > 0 && index < _queue.length) {
      reorderQueue(index, index - 1);
    }
  }

  void moveQueueItemDown(int index) {
    if (index >= 0 && index < _queue.length - 1) {
      reorderQueue(index, index + 2);
    }
  }

  void addToQueue(Track track) {
    _queue.add(track);
    _syncHandlerQueue();
    notifyListeners();
  }

  void playNextTrack(Track track) {
    if (_queue.isEmpty || _queueIndex < 0) {
      _queue = [?_currentTrack, track];
      _queueIndex = 0;
    } else {
      final insertIndex = (_queueIndex + 1).clamp(0, _queue.length);
      _queue.insert(insertIndex, track);
    }
    _syncHandlerQueue();
    notifyListeners();
  }

  void clearQueue() {
    _queue.clear();
    _queueIndex = 0;
    _syncHandlerQueue();
    notifyListeners();
  }

  /// Mélange la file d'attente sans interrompre ni modifier le morceau en cours :
  /// le morceau actif reste en tête et les autres titres sont mélangés juste après.
  void shuffleQueueKeepCurrent() {
    if (_queue.length <= 1) return;

    final activeIdx = (_queueIndex >= 0 && _queueIndex < _queue.length)
        ? _queueIndex
        : (_currentTrack != null
            ? _queue.indexWhere((t) => t.id == _currentTrack!.id)
            : -1);

    if (activeIdx != -1) {
      final current = _queue[activeIdx];
      final rest = List<Track>.from(_queue)..removeAt(activeIdx);
      rest.shuffle();
      _queue = [current, ...rest];
      _queueIndex = 0;
    } else {
      _queue = List<Track>.from(_queue)..shuffle();
      _queueIndex = 0;
    }

    _syncHandlerQueue();
    notifyListeners();
  }

  /// Lance une liste en lecture aléatoire : si un morceau est déjà en cours,
  /// il continue sans interruption et la liste mélangée est placée juste après.
  Future<void> playShuffledAfterCurrent(List<Track> tracks) async {
    if (_isDisposed || tracks.isEmpty) return;

    final current = _currentTrack;
    if (current == null) {
      final shuffled = List<Track>.from(tracks)..shuffle();
      await playTrack(shuffled.first, shuffled);
      return;
    }

    final rest = tracks.where((t) => t.id != current.id).toList()..shuffle();
    _queue = [current, ...rest];
    _queueIndex = 0;
    _syncHandlerQueue();
    notifyListeners();
  }

  // Search Live YouTube & Online Music
  Future<List<Track>> searchOnline(String query) async {
    if (query.trim().isEmpty) return [];
    return await _fetchService.searchOnlineTracks(query);
  }

  Future<SearchEngineResponse> searchCatalogOnline(String query) async {
    if (query.trim().isEmpty) {
      searchController.clear();
      return SearchEngineResponse.empty();
    }
    await searchController.search(query);
    if (searchController.status == SearchStatus.error) {
      throw searchController.error!;
    }
    if (searchController.status != SearchStatus.success &&
        searchController.status != SearchStatus.empty) {
      // Annulé par changement d'onglet ou nouvelle requête : aucune écriture SQLite ni rebuild inutile.
      return SearchEngineResponse.empty();
    }
    final results = searchController.results;
    _lastSearchResults = results;

    // Indexer les artistes et albums croisés lors de la recherche (dédupliqués par nom)
    final seenArtists = <String>{};
    for (final artist in results.artists) {
      final key = artist.name.trim().toLowerCase();
      if (key.isEmpty || !seenArtists.add(key)) continue;
      unawaited(_dbService.saveArtistIndex(artist.name, artistId: artist.id, avatarUrl: artist.avatarUrl));
    }
    for (final track in results.tracks) {
      final key = track.artist.trim().toLowerCase();
      if (key.isEmpty || !seenArtists.add(key)) continue;
      unawaited(_dbService.saveArtistIndex(track.artist, artistId: track.artistId));
    }
    if (results.albums.isNotEmpty) {
      unawaited(_dbService.saveAlbumsIndex(results.albums));
    }

    notifyListeners();
    return results;
  }

  Future<({String title, String logoUrl, String bannerUrl})?> getChannelDetails(String channelId) async {
    return await _fetchService.getChannelDetails(channelId);
  }

  Future<({String title, String logoUrl, String bannerUrl})?> getArtistChannelDetails(
    String artistName, {
    String artistId = '',
  }) async {
    return await _fetchService.getArtistChannelDetails(artistName, artistId: artistId);
  }

  Future<({List<Album> releases, List<Album> playlists})> getArtistReleasesAndPlaylists(
    String artistName, {
    String artistId = '',
    int limit = 6,
  }) async {
    return await _fetchService.getArtistReleasesAndPlaylists(artistName, artistId: artistId, limit: limit);
  }

  void selectArtistAndNavigate(
    Artist artist, {
    bool libraryOnly = false,
    AppView? returnView,
  }) {
    _selectedArtist = artist;
    _isArtistLibraryOnly = libraryOnly;
    _artistReturnView =
        returnView ?? (_activeView == AppView.home ? AppView.home : AppView.search);
    _activeView = AppView.artist;
    navigationController.selectArtist(artist);
    notifyListeners();
  }

  void selectAlbumAndNavigate(Album album) {
    _selectedAlbum = album;
    notifyListeners();
  }

  Track _placeholderTrack(String trackId) {
    return Track(
      id: trackId,
      title: 'Piste',
      artist: 'Artiste',
      album: 'Single',
      duration: 180,
      coverUrl: '',
      audioUrl: 'yt://$trackId',
      genre: 'Hi-Fi',
    );
  }

  /// Deletes a track completely from the library/lists, playback queue, and local disk storage.
  Future<void> deleteTrack(String trackId, [Track? explicitTrack]) async {
    if (_isDisposed) return;
    final Track current = explicitTrack ??
        libraryController.trackById(trackId) ??
        (_currentTrack?.id == trackId
            ? _currentTrack!
            : (_queue.firstWhere((t) => t.id == trackId,
                    orElse: () => _lastSearchResults?.tracks.firstWhere(
                          (t) => t.id == trackId,
                          orElse: () => _placeholderTrack(trackId),
                        ) ??
                        _placeholderTrack(trackId))));

    // 1. Delete local audio file if present (native platforms only)
    if (!kIsWeb && current.localFilePath != null && current.localFilePath!.isNotEmpty) {
      try {
        final file = File(current.localFilePath!);
        if (await file.exists()) await file.delete();
      } catch (e) {
        if (kDebugMode) debugPrint('audio_provider: local file delete failed: $e');
      }
    }

    // 2. Remove from SQLite (library + playlists) and in-memory library state
    await libraryController.deleteTrack(trackId);

    // 3. Remove from playback queue and update current track state
    final wasCurrent = _currentTrack?.id == trackId;
    final removedBeforeCount = _queue
        .take(_queueIndex.clamp(0, _queue.length))
        .where((t) => t.id == trackId)
        .length;
    _queue = _queue.where((t) => t.id != trackId).toList();

    if (wasCurrent) {
      _currentPlayRequestId++;
      unawaited(_playerService.stop().catchError((_) {}));
      if (_queue.isNotEmpty) {
        _queueIndex = (_queueIndex - removedBeforeCount).clamp(0, _queue.length - 1);
        _currentTrack = _queue[_queueIndex];
      } else {
        _queueIndex = 0;
        _currentTrack = null;
      }
    } else if (_queue.isNotEmpty) {
      _queueIndex = (_queueIndex - removedBeforeCount).clamp(0, _queue.length - 1);
    } else {
      _queueIndex = 0;
    }

    // 4. Delete unreferenced local cover artwork
    await LocalArtworkService.instance.deleteIfUnreferenced(
      localCoverPath: current.localCoverPath,
      coverUrl: current.coverUrl,
      remainingDownloadedTracks: libraryController.tracks,
    );

    _syncHandlerQueue();
    unawaited(_activeHandler?.refreshBrowseTree());
    notifyListeners();
  }

  // Local Download & File Storage Action (routes through DownloadController)
  Future<void> toggleDownload(String trackId, [Track? explicitTrack]) async {
    if (_isDisposed || kIsWeb) return;
    final Track current = explicitTrack ??
        libraryController.trackById(trackId) ??
        (_currentTrack?.id == trackId
            ? _currentTrack!
            : (_queue.firstWhere((t) => t.id == trackId,
                    orElse: () => _lastSearchResults?.tracks.firstWhere(
                          (t) => t.id == trackId,
                          orElse: () => _placeholderTrack(trackId),
                        ) ??
                        _placeholderTrack(trackId))));

    if (current.isDownloaded) {
      if (current.localFilePath != null) {
        try {
          final file = File(current.localFilePath!);
          if (await file.exists()) await file.delete();
        } catch (e) {
          if (kDebugMode) debugPrint('audio_provider: local file delete failed: $e');
        }
      }
      await libraryController.setDownload(trackId, null, false);
      _queue = _queue
          .map((t) => t.id == trackId
              ? t.copyWith(
                  isDownloaded: false,
                  clearLocalFilePath: true,
                  clearLocalCoverPath: true,
                )
              : t)
          .toList();
      if (_currentTrack?.id == trackId) {
        _currentTrack = _currentTrack!.copyWith(
          isDownloaded: false,
          clearLocalFilePath: true,
          clearLocalCoverPath: true,
        );
      }
      await LocalArtworkService.instance.deleteIfUnreferenced(
        localCoverPath: current.localCoverPath,
        coverUrl: current.coverUrl,
        remainingDownloadedTracks: libraryController.tracks,
      );
      _syncHandlerQueue();
      notifyListeners();
      return;
    }

    Track targetToDownload = current;
    if (_needsGhostResolution(targetToDownload)) {
      _downloadProgress[trackId] = 0.0;
      notifyListeners();
      final ghostOutcome = await _resolveGhostTrack(
        targetToDownload,
        allowUserPrompt: true,
        onBeforeUserPrompt: () {
          if (_isDisposed) return;
          _downloadProgress.remove(trackId);
          notifyListeners();
        },
      );
      if (_isDisposed) return;
      if (ghostOutcome.resolved == null) {
        _downloadProgress.remove(trackId);
        if (!ghostOutcome.wasCancelledByUser) {
          _emitPlaybackError('Connexion trop faible ou titre introuvable.');
        }
        notifyListeners();
        return;
      }
      targetToDownload = ghostOutcome.resolved!;
    }

    if (targetToDownload.source == 'youtube' &&
        !targetToDownload.albumId.startsWith('PL')) {
      targetToDownload = await resolveUnofficialTrackContext(
        targetToDownload,
        allowUserPrompt: true,
      );
      if (_isDisposed) return;
    }

    final downloaded = await downloadController.download(targetToDownload);
    if (downloaded == null || _isDisposed) {
      notifyListeners();
      return;
    }

    Track updatedTrack = downloaded;
    final artistName = targetToDownload.artist.trim();
    final artistId = targetToDownload.artistId.trim();

    // Enrich metadata (including artistAvatarUrl & local disk cache) via artistId or artistName fallback.
    if (artistName.isNotEmpty || artistId.isNotEmpty) {
      try {
        final channelDetails = await _fetchService.getArtistChannelDetails(
          artistName,
          artistId: artistId,
        );
        if (channelDetails != null && channelDetails.logoUrl.isNotEmpty) {
          final effectiveArtistId = artistId.isNotEmpty
              ? artistId
              : 'artist_${artistName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_')}';
          await LocalArtworkService.instance.downloadArtwork(channelDetails.logoUrl);
          if (channelDetails.bannerUrl.isNotEmpty) {
            unawaited(LocalArtworkService.instance.downloadArtwork(channelDetails.bannerUrl));
          }
          updatedTrack = updatedTrack.copyWith(
            artistAvatarUrl: channelDetails.logoUrl,
          );
          await _dbService.insertOrUpdateArtist(Artist(
            id: effectiveArtistId,
            name: channelDetails.title.isNotEmpty ? channelDetails.title : artistName,
            avatarUrl: channelDetails.logoUrl,
            bannerUrl: channelDetails.bannerUrl,
            bio: 'Artiste Officiel',
            tracks: [],
            albums: [],
          ));
        } else if (updatedTrack.artistAvatarUrl.isNotEmpty) {
          await LocalArtworkService.instance.downloadArtwork(updatedTrack.artistAvatarUrl);
        }
      } catch (e) {
        if (kDebugMode) debugPrint('Error saving artist details: $e');
      }
      if (artistId.isNotEmpty) {
        try {
          final discography = await _fetchService.getArtistReleasesAndPlaylists(artistName, artistId: artistId);
          for (final release in discography.releases) {
            await _dbService.insertOrUpdateAlbum(release);
            if (release.coverUrl.isNotEmpty) {
              unawaited(LocalArtworkService.instance.downloadArtwork(release.coverUrl));
            }
          }
        } catch (e) {
          if (kDebugMode) debugPrint('Error saving artist releases: $e');
        }
      }
    }

    try {
      final match = await _fetchService.findMatchingReleaseTrack(targetToDownload);
      if (match.matchedTrack != null && match.matchedAlbum != null) {
        final matchedCoverUrl = match.matchedAlbum!.coverUrl;
        String? matchedLocalCover = updatedTrack.localCoverPath;
        if (matchedCoverUrl.isNotEmpty) {
          matchedLocalCover =
              await LocalArtworkService.instance.downloadArtwork(matchedCoverUrl) ??
                  matchedLocalCover;
        }
        updatedTrack = updatedTrack.copyWith(
          album: match.matchedAlbum!.title,
          albumId: match.matchedAlbum!.id,
          coverUrl: matchedCoverUrl.isNotEmpty ? matchedCoverUrl : updatedTrack.coverUrl,
          localCoverPath: matchedLocalCover,
          artistId: artistId.isNotEmpty ? artistId : match.matchedAlbum!.artistId,
        );
        await _dbService.insertOrUpdateAlbum(match.matchedAlbum!);
      } else if (targetToDownload.album.isNotEmpty && targetToDownload.album != 'Streaming Web' && targetToDownload.album != 'Single') {
        final generatedAlbumId = 'album_${artistName}_${targetToDownload.album}'.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_');
        updatedTrack = updatedTrack.copyWith(albumId: generatedAlbumId);
        await _dbService.insertOrUpdateAlbum(Album(
          id: generatedAlbumId,
          title: targetToDownload.album,
          artist: artistName,
          artistId: artistId,
          coverUrl: targetToDownload.coverUrl,
          releaseYear: DateTime.now().year,
          tracksCount: 1,
          genre: targetToDownload.genre,
          ambientColor: targetToDownload.ambientColor,
          tracks: [],
        ));
        if (targetToDownload.coverUrl.isNotEmpty) {
          unawaited(LocalArtworkService.instance.downloadArtwork(targetToDownload.coverUrl));
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('Error detecting track album on download: $e');
    }

    if ((updatedTrack.localCoverPath == null || updatedTrack.localCoverPath!.isEmpty) &&
        updatedTrack.coverUrl.isNotEmpty) {
      final fallbackLocalCover =
          await LocalArtworkService.instance.downloadArtwork(updatedTrack.coverUrl);
      if (fallbackLocalCover != null) {
        updatedTrack = updatedTrack.copyWith(localCoverPath: fallbackLocalCover);
      }
    }

    await libraryController.upsertTrack(updatedTrack);
    _queue = _queue.map((t) => t.id == trackId ? updatedTrack : t).toList();
    if (_currentTrack?.id == trackId) {
      _currentTrack = updatedTrack;
    }
    _syncHandlerQueue();
    unawaited(_activeHandler?.refreshBrowseTree(
      const [
        AudioPulseHandler.libraryNodeId,
        AudioPulseHandler.offlineNodeId,
      ],
    ));
    notifyListeners();
  }

  // Favorite toggle
  Future<void> toggleFavorite(String trackId) async {
    if (_isDisposed) return;
    final track = libraryController.trackById(trackId);
    if (track == null) return;
    final isFav = !track.isFavorite;
    await libraryController.setFavorite(trackId, isFav);
    if (_currentTrack?.id == trackId) {
      _currentTrack = _currentTrack!.copyWith(isFavorite: isFav);
      _syncHandlerOptions();
    }
    unawaited(_activeHandler?.refreshBrowseTree(
      const [AudioPulseHandler.favoritesNodeId],
    ));
    notifyListeners();
  }

  /// Télécharge un lot de pistes (album ou playlist) en local avec concurrence bornée (3 max)
  /// tout en mutualisant la résolution de pochette et de fiche artiste en une seule passe.
  Future<int> downloadTracksBatch(
    List<Track> tracks, {
    String? albumTitle,
    String? coverUrl,
  }) async {
    if (_isDisposed || kIsWeb || tracks.isEmpty) return 0;

    final pending = <Track>[];
    for (final track in tracks) {
      final local = libraryController.trackById(track.id);
      final alreadyDownloaded =
          (local?.isDownloaded ?? track.isDownloaded) &&
          (local?.localFilePath ?? track.localFilePath) != null;
      if (!alreadyDownloaded) {
        pending.add(track);
      }
    }
    if (pending.isEmpty) return 0;

    // 1. Mutualise le téléchargement de la pochette partagée et l'indexation de l'artiste
    String? sharedLocalCover;
    final effectiveCover = (coverUrl != null && coverUrl.isNotEmpty)
        ? coverUrl
        : pending.first.coverUrl;
    if (effectiveCover.isNotEmpty) {
      sharedLocalCover =
          await LocalArtworkService.instance.downloadArtwork(effectiveCover);
    }

    final primaryArtist = pending.first.artist.trim();
    final primaryArtistId = pending.first.artistId.trim();
    if (primaryArtist.isNotEmpty || primaryArtistId.isNotEmpty) {
      unawaited(() async {
        try {
          final details = await _fetchService.getArtistChannelDetails(
            primaryArtist,
            artistId: primaryArtistId,
          );
          if (details != null && details.logoUrl.isNotEmpty) {
            unawaited(LocalArtworkService.instance.downloadArtwork(details.logoUrl));
            if (details.bannerUrl.isNotEmpty) {
              unawaited(LocalArtworkService.instance.downloadArtwork(details.bannerUrl));
            }
            await _dbService.saveArtistIndex(
              details.title.isNotEmpty ? details.title : primaryArtist,
              artistId: primaryArtistId,
              avatarUrl: details.logoUrl,
              bannerUrl: details.bannerUrl,
            );
          }
        } catch (_) {}
      }());
    }

    // 2. Téléchargement borné à 3 flux simultanés pour ne pas saturer le CDN ou SQLite
    const maxConcurrent = 3;
    int completedCount = 0;
    int cursor = 0;

    Future<void> worker() async {
      while (!_isDisposed && cursor < pending.length) {
        var item = pending[cursor++];
        if (_needsGhostResolution(item)) {
          final ghostOutcome = await _resolveGhostTrack(item);
          if (ghostOutcome.resolved == null || _isDisposed) continue;
          item = ghostOutcome.resolved!;
        }
        final seeded = sharedLocalCover != null &&
                (item.localCoverPath == null || item.localCoverPath!.isEmpty)
            ? item.copyWith(localCoverPath: sharedLocalCover)
            : item;
        final downloaded = await downloadController.download(seeded);
        if (downloaded != null && !_isDisposed) {
          completedCount++;
          _replaceTrackInState(downloaded);
        }
      }
    }

    final workerCount = pending.length < maxConcurrent ? pending.length : maxConcurrent;
    await Future.wait(List.generate(workerCount, (_) => worker()));

    if (!_isDisposed) {
      notifyListeners();
    }
    return completedCount;
  }

  // Téléchargement complet d'un album ou d'une playlist
  Future<void> downloadAlbum(Album album) async {
    if (_isDisposed || kIsWeb) return;
    List<Track> tracksToDownload = album.tracks;
    if (tracksToDownload.isEmpty) {
      final details = await _fetchService.fetchAlbumDetailsAndTracks(Track(
        id: album.id,
        title: album.title,
        artist: album.artist,
        album: album.title,
        coverUrl: album.coverUrl,
        audioUrl: 'yt://${album.id}',
        duration: 180,
        genre: album.genre,
        ambientColor: album.ambientColor,
      ));
      tracksToDownload = details.tracks;
    }

    await downloadTracksBatch(
      tracksToDownload,
      albumTitle: album.title,
      coverUrl: album.coverUrl,
    );
  }

  // Playlist Management
  Future<void> createNewPlaylist(String title, String description) async {
    if (_isDisposed) return;
    await libraryController.createPlaylist(title, description);
    unawaited(_activeHandler?.refreshBrowseTree(
      const [AudioPulseHandler.playlistsNodeId],
    ));
    notifyListeners();
  }

  Future<void> addTrackToUserPlaylist(String playlistId, Track track) async {
    if (_isDisposed) return;
    final added = await libraryController.addToPlaylist(playlistId, track);
    if (added) {
      unawaited(_activeHandler?.refreshBrowseTree([
        AudioPulseHandler.playlistsNodeId,
        '${AudioPulseHandler.playlistPrefix}${Uri.encodeComponent(playlistId)}',
      ]));
      notifyListeners();
    }
  }

  /// Annule immédiatement le chargement d'album/playlist en cours
  /// (fermeture de modale ou changement d'album).
  void cancelAlbumLoad() {
    _albumLoadGeneration++;
    _albumLoadToken?.cancel();
    _albumLoadToken = null;
    if (_isLoadingAlbumTracks) {
      _isLoadingAlbumTracks = false;
      notifyListeners();
    }
  }

  Future<void> loadAlbumTracks(Track track) async {
    _albumLoadToken?.cancel();
    final token = CancelToken();
    _albumLoadToken = token;
    final gen = ++_albumLoadGeneration;

    _isLoadingAlbumTracks = true;
    _currentAlbumTracks = [];
    notifyListeners();

    try {
      var targetTrack = track;
      final needsUnofficialContext = targetTrack.source == 'youtube' &&
          !targetTrack.albumId.startsWith('PL') &&
          (targetTrack.album.isEmpty ||
              targetTrack.album == 'Streaming Web' ||
              targetTrack.album == 'Single');
      if (needsUnofficialContext) {
        targetTrack = await resolveUnofficialTrackContext(
          targetTrack,
          allowUserPrompt: true,
          cancelToken: token,
        );
        if (_isDisposed || gen != _albumLoadGeneration || token.isCancelled) return;
      }

      final result = await _fetchService.fetchAlbumDetailsAndTracks(
        targetTrack,
        cancelToken: token,
      );
      if (_isDisposed || gen != _albumLoadGeneration || token.isCancelled) return;
      _currentAlbumTracks = result.tracks;

      if (result.albumName != null && _currentTrack?.id == targetTrack.id) {
        final updated = _currentTrack!.copyWith(
          album: result.albumName!,
          albumId: targetTrack.albumId.isNotEmpty
              ? targetTrack.albumId
              : _currentTrack!.albumId,
          artist: targetTrack.artist.isNotEmpty
              ? targetTrack.artist
              : _currentTrack!.artist,
          artistId: targetTrack.artistId.isNotEmpty
              ? targetTrack.artistId
              : _currentTrack!.artistId,
        );
        _currentTrack = updated;
        await libraryController.upsertTrack(updated);
      }
    } on RequestCancelledException {
      return;
    } catch (e) {
      if (kDebugMode) debugPrint('Error loading album tracks: $e');
    } finally {
      if (!_isDisposed && gen == _albumLoadGeneration && !token.isCancelled) {
        _isLoadingAlbumTracks = false;
        _albumLoadToken = null;
        notifyListeners();
      }
    }
  }

  /// Résout un morceau YouTube non officiel vers son artiste officiel et promeut
  /// la playlist correspondante de la chaîne non officielle en album de l'artiste.
  Future<Track> resolveUnofficialTrackContext(
    Track track, {
    bool allowUserPrompt = true,
    CancelToken? cancelToken,
  }) async {
    if (_isDisposed ||
        track.source != 'youtube' ||
        (track.albumId.startsWith('PL') && track.artistId.startsWith('UC'))) {
      return track;
    }

    final existingInFlight = _inFlightUnofficialResolutions[track.id];
    if (existingInFlight != null) {
      return await existingInFlight;
    }

    final future = _performUnofficialTrackResolution(
      track,
      allowUserPrompt: allowUserPrompt,
      cancelToken: cancelToken,
    );
    _inFlightUnofficialResolutions[track.id] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightUnofficialResolutions[track.id], future)) {
        _inFlightUnofficialResolutions.remove(track.id);
      }
    }
  }

  Future<Track> _performUnofficialTrackResolution(
    Track track, {
    required bool allowUserPrompt,
    CancelToken? cancelToken,
  }) async {
    try {
      final resolution = debugUnofficialResolutionOverride != null
          ? await debugUnofficialResolutionOverride!(track)
          : await _fetchService.resolveUnofficialTrackToOfficialArtistAndAlbums(
              track,
              cancelToken: cancelToken,
            );
      if (_isDisposed || cancelToken?.isCancelled == true || resolution == null) {
        return track;
      }

      final official = resolution.officialArtist;
      var updatedTrack = track.copyWith(
        artist: official.name,
        artistId: official.id,
        artistAvatarUrl: official.avatarUrl.isNotEmpty
            ? official.avatarUrl
            : track.artistAvatarUrl,
        uploaderChannelId: resolution.uploaderChannelId.isNotEmpty
            ? resolution.uploaderChannelId
            : track.uploaderChannelId,
      );

      unawaited(
        _dbService.saveArtistIndex(
          official.name,
          artistId: official.id,
          avatarUrl: official.avatarUrl,
        ),
      );

      Album? chosenAlbum;
      final candidates = resolution.candidateAlbums;
      if (candidates.length == 1) {
        chosenAlbum = candidates.first;
      } else if (candidates.length > 1 &&
          allowUserPrompt &&
          (isUnofficialAlbumPickerAttached ||
              unofficialAlbumSelectionNotifier.hasListeners)) {
        final request = UnofficialAlbumPickerRequest(
          track: updatedTrack,
          officialArtist: official,
          candidates: candidates,
        );
        if (cancelToken != null) {
          unawaited(cancelToken.trigger.then((_) => request.cancel()));
        }
        unofficialAlbumSelectionNotifier.value = request;
        chosenAlbum = await request.future;
        if (identical(unofficialAlbumSelectionNotifier.value, request)) {
          unofficialAlbumSelectionNotifier.value = null;
        }
        if (_isDisposed || cancelToken?.isCancelled == true) {
          return updatedTrack;
        }
      }

      if (chosenAlbum != null) {
        await _dbService.insertOrUpdateAlbum(chosenAlbum);
        await _fetchService.invalidateArtistDiscographyCache(
          official.name,
          artistId: official.id,
        );
        updatedTrack = updatedTrack.copyWith(
          album: chosenAlbum.title,
          albumId: chosenAlbum.id,
          coverUrl: chosenAlbum.coverUrl.isNotEmpty
              ? chosenAlbum.coverUrl
              : updatedTrack.coverUrl,
          genre: 'Album',
        );
      }

      _replaceTrackInState(updatedTrack);
      final inLibrary = libraryController.trackById(updatedTrack.id) != null;
      if (inLibrary || _currentTrack?.id == updatedTrack.id) {
        await libraryController.upsertTrack(updatedTrack);
      }
      return updatedTrack;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AudioProvider] Unofficial resolution error: $e');
      }
      return track;
    }
  }

  /// Résout un morceau avant navigation vers la page de l'artiste officiel.
  Future<Artist> resolveUnofficialTrackForNavigation(Track track) async {
    final resolved = track.source == 'youtube'
        ? await resolveUnofficialTrackContext(track, allowUserPrompt: true)
        : track;
    return Artist(
      id: resolved.artistId.isNotEmpty ? resolved.artistId : resolved.artist,
      name: resolved.artist,
      avatarUrl: resolved.artistAvatarUrl,
      bannerUrl: '',
      bio: 'Artiste Officiel',
      tracks: const [],
      albums: const [],
    );
  }

  Future<void> clearTracksAndCache() async {
    _queue = [];
    _currentAlbumTracks = [];
    _fetchService.clearCache();
    await LocalArtworkService.instance.clearAllCovers();
    await _dbService.clearAllData();
    await PlaybackResumptionStore.clear();
    await libraryController.refresh();
    _syncHandlerQueue();
    _syncHandlerOptions();
    unawaited(_activeHandler?.refreshBrowseTree());
    notifyListeners();
  }

  Future<void> refreshTracksFromDatabase() async {
    if (_isDisposed) return;
    await libraryController.refresh();
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      super.notifyListeners();
    }
  }

  /// Pré-résout de façon légère et non bloquante le manifeste du titre suivant (N+1)
  /// afin de rendre l'enchaînement quasi instantané sans télécharger le fichier audio.
  Future<void> _prefetchNextQueueTrack() async {
    if (_isDisposed || _queue.isEmpty) return;
    final nextIdx = _queueIndex + 1;
    if (nextIdx < 0 || nextIdx >= _queue.length) return;
    final nextTrack = _queue[nextIdx];
    final local = libraryController.trackById(nextTrack.id);
    if (nextTrack.isDownloaded || (local?.isDownloaded ?? false)) return;
    try {
      final videoId = await _fetchService.streamResolver.resolveVideoId(nextTrack);
      if (_isDisposed || videoId == null || videoId.isEmpty) return;
      await _fetchService.streamResolver.getAudioStreamInfo(videoId);
    } catch (_) {}
  }

  @override
  void dispose() {
    _isDisposed = true;
    _activePlayToken?.cancel();
    _albumLoadToken?.cancel();
    unawaited(_posSub?.cancel() ?? Future<void>.value());
    unawaited(_durSub?.cancel() ?? Future<void>.value());
    unawaited(_stateSub?.cancel() ?? Future<void>.value());
    unawaited(_handlerEventSub?.cancel() ?? Future<void>.value());
    final handler = _attachedHandler;
    if (handler != null) {
      handler.onPlay = null;
      handler.onPause = null;
      handler.onSkipToNext = null;
      handler.onSkipToPrevious = null;
      handler.onSkipToQueueItem = null;
      handler.onPlayTrackWithQueue = null;
      handler.onResumeOrShuffleLibrary = null;
      handler.onOnlineSearchFallback = null;
      handler.onToggleFavorite = null;
      handler.onSetShuffleMode = null;
      handler.onSetRepeatMode = null;
      _attachedHandler = null;
    }
    _visualizerTimer?.cancel();
    positionNotifier.dispose();
    pendingSearchQuery.dispose();
    playbackErrorNotifier.dispose();
    ghostSelectionNotifier.value?.cancel();
    ghostSelectionNotifier.dispose();
    unofficialAlbumSelectionNotifier.value?.cancel();
    unofficialAlbumSelectionNotifier.dispose();
    _playerService.dispose();
    // Ne pas fermer AudioFetchService.instance ici : c'est un singleton partagé
    // (ex. entre tests ou recréation de provider) ; fermer ses clients HTTP
    // le rendrait définitivement inutilisable.
    libraryController.dispose();
    navigationController.dispose();
    downloadController.dispose();
    searchController.dispose();
    playbackController.dispose();
    super.dispose();
  }
}
