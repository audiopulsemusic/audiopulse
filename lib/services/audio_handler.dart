import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../models/album.dart';
import '../models/playlist.dart';
import '../models/track.dart';
import '../utils/platform_env.dart';
import 'database_service.dart';
import 'fuzzy_matcher.dart';
import 'local_artwork_service.dart';
import 'playback_resumption_store.dart';

class _BrowsableAlbumEntry {
  final String key;
  final String title;
  final String artist;
  final String coverUrl;
  final List<Track> tracks;

  const _BrowsableAlbumEntry({
    required this.key,
    required this.title,
    required this.artist,
    required this.coverUrl,
    required this.tracks,
  });
}

class _BrowsableArtistEntry {
  final String name;
  final String coverUrl;
  final String? localCoverPath;
  final List<Track> tracks;

  const _BrowsableArtistEntry({
    required this.name,
    required this.coverUrl,
    required this.localCoverPath,
    required this.tracks,
  });
}

class AudioPulseHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  // Constantes officielles Android Auto MediaBrowser (Content Style, Badges & Search)
  static const String contentStyleSupportedKey =
      'android.media.browse.CONTENT_STYLE_SUPPORTED';
  static const String contentStyleBrowsableHintKey =
      'android.media.browse.CONTENT_STYLE_BROWSABLE_HINT';
  static const String contentStylePlayableHintKey =
      'android.media.browse.CONTENT_STYLE_PLAYABLE_HINT';
  static const String contentStyleGroupTitleHintKey =
      'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT';
  static const String searchSupportedKey =
      'android.media.browse.SEARCH_SUPPORTED';
  static const String downloadStatusKey =
      'android.media.extra.DOWNLOAD_STATUS';
  static const String isExplicitKey = 'android.media.IS_EXPLICIT';

  static const int contentStyleListItem = 1;
  static const int contentStyleGridItem = 2;
  static const int contentStyleCategoryListItem = 3;
  static const int contentStyleCategoryGridItem = 4;

  static const int downloadStatusNotDownloaded = 0;
  static const int downloadStatusDownloaded = 2;

  static const String androidPackageName = 'com.audiopulse.app';

  // Identifiants d'arborescence MediaBrowser
  static const String libraryNodeId = 'library';
  static const String favoritesNodeId = 'favorites';
  static const String playlistsNodeId = 'playlists';
  static const String albumsNodeId = 'albums';
  static const String offlineNodeId = 'offline';
  static const String recentHistoryNodeId = 'recent_history';
  static const String artistsNodeId = 'artists';
  static const String playlistPrefix = 'playlist:';
  static const String albumPrefix = 'album:';
  static const String artistPrefix = 'artist:';
  static const String searchTrackPrefix = 'search/';
  static const String actionShufflePrefix = 'action:shuffle:';

  // Actions personnalisées Android Auto (Now Playing)
  static const String customActionToggleFavorite = 'toggle_favorite';
  static const String customActionToggleShuffle = 'toggle_shuffle';
  static const String customActionCycleRepeat = 'cycle_repeat';

  static const double _minFuzzyScore = 55.0;
  static const int _maxTransientSearchCache = 50;

  final AudioPlayer _player;
  final DatabaseService _db;
  final Random _random = Random();

  /// Cache mémoire borné pour permettre à `playFromMediaId` et `getMediaItem`
  /// de lire immédiatement un titre issu d'une recherche en ligne Android Auto
  /// avant même qu'il ne soit persisté dans SQLite.
  final Map<String, Track> _transientSearchTracks = <String, Track>{};

  Future<void> Function()? onPlay;
  Future<void> Function()? onPause;
  Future<void> Function(Duration position)? onSeek;
  Future<void> Function()? onStop;
  Future<void> Function()? onSkipToNext;
  Future<void> Function()? onSkipToPrevious;
  Future<void> Function(int index)? onSkipToQueueItem;
  Future<void> Function(Track track, List<Track>? queue)? onPlayTrackWithQueue;
  Future<void> Function()? onResumeOrShuffleLibrary;
  Future<List<Track>> Function(String query)? onOnlineSearchFallback;
  Future<void> Function()? onToggleFavorite;
  Future<void> Function(bool enabled)? onSetShuffleMode;
  Future<void> Function(String repeatMode)? onSetRepeatMode;

  /// Indique qu'une résolution de flux ou transition de piste est en cours.
  /// Empêche `audio_service` de passer en `AudioProcessingState.idle` (ce qui
  /// appelle `stopSelf()` / `deactivateMediaSession()` sur Android et efface
  /// `MPNowPlayingInfoCenter` sur iOS) pendant le changement de morceau.
  bool _isTransitioningTrack = false;
  bool _hasActiveSession = false;
  int? _currentQueueIndex;
  bool _isFavorite = false;
  bool _isShuffle = false;
  String _repeatMode = 'off'; // 'off' | 'all' | 'one'
  String? _errorMessage;

  AudioPulseHandler(
    this._player, {
    DatabaseService? database,
  }) : _db = database ?? DatabaseService.instance {
    // Diffuse l'état du lecteur à Android / iOS / Android Auto (Buffering, Position, Index)
    _player.playbackEventStream.listen(
      _broadcastState,
      onError: (Object e, StackTrace st) {
        if (kDebugMode) {
          debugPrint('[AudioHandler] Player error: $e');
        }
      },
    );

    // CRITIQUE : playbackEventStream n'émet PAS lors des changements de `playing` (play/pause).
    // Sans écoute de playerStateStream, audio_service ne voit jamais playing=true et ne lance
    // jamais la notification média Android ni le widget MPNowPlayingInfoCenter sur iOS.
    _player.playerStateStream.listen((state) {
      if (state.playing && state.processingState == ProcessingState.ready) {
        _isTransitioningTrack = false;
        _errorMessage = null;
      }
      _broadcastState();
    });

    // Met à jour la durée dans le MediaItem dès que le flux audio la résout
    _player.durationStream.listen((duration) {
      if (duration != null && duration > Duration.zero) {
        final currentItem = mediaItem.valueOrNull;
        if (currentItem != null &&
            (currentItem.duration == null ||
                currentItem.duration == Duration.zero)) {
          mediaItem.add(currentItem.copyWith(duration: duration));
        }
        _broadcastState();
      }
    });

    // Initialise immédiatement les systemActions (dont playFromSearch) pour que
    // Google Assistant et Android Auto détectent le support vocal dès le démarrage.
    _broadcastState();
  }

  static Uri _drawableUri(String name) =>
      Uri.parse('android.resource://$androidPackageName/drawable/$name');

  /// Appelé par AudioProvider dès qu'un morceau est sélectionné (avant même la résolution réseau)
  /// pour maintenir la MediaSession active et afficher immédiatement les métadonnées.
  void notifyTrackLoading(MediaItem item, {bool? isFavorite}) {
    _hasActiveSession = true;
    _isTransitioningTrack = true;
    _errorMessage = null;
    if (isFavorite != null) {
      _isFavorite = isFavorite;
    }
    mediaItem.add(item);
    _broadcastState();
  }

  /// Appelé lorsque le chargement d'un flux est terminé ou a échoué.
  void clearTransitionState() {
    _isTransitioningTrack = false;
    _errorMessage = null;
    _broadcastState();
  }

  /// Remonte un message d'erreur lisible à l'écran voiture (Android Auto).
  void reportError(String message) {
    _isTransitioningTrack = false;
    _errorMessage = message;
    _broadcastState();
  }

  /// Synchronise la MediaSession lorsqu'un moteur externe (YouTube IFrame Web)
  /// assure la lecture à la place de `just_audio`.
  void syncExternalState({
    required bool playing,
    required ProcessingState processingState,
    required Duration position,
    Duration? duration,
  }) {
    if (playing && processingState == ProcessingState.ready) {
      _isTransitioningTrack = false;
      _errorMessage = null;
    }
    if (duration != null && duration > Duration.zero) {
      final currentItem = mediaItem.valueOrNull;
      if (currentItem != null &&
          (currentItem.duration == null ||
              currentItem.duration == Duration.zero)) {
        mediaItem.add(currentItem.copyWith(duration: duration));
      }
    }
    final AudioProcessingState mappedState = switch (processingState) {
      ProcessingState.idle =>
        _hasActiveSession ? AudioProcessingState.ready : AudioProcessingState.idle,
      ProcessingState.loading => AudioProcessingState.loading,
      ProcessingState.buffering => AudioProcessingState.buffering,
      ProcessingState.ready => AudioProcessingState.ready,
      ProcessingState.completed => AudioProcessingState.completed,
    };
    final effectivePlaying = playing || _isTransitioningTrack;
    playbackState.add(playbackState.value.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        if (effectivePlaying) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      playing: effectivePlaying,
      processingState:
          _isTransitioningTrack ? AudioProcessingState.loading : mappedState,
      updatePosition: position,
      bufferedPosition: position,
    ));
  }

  /// Synchronise les états favori / aléatoire / répétition vers la MediaSession.
  void syncPlaybackOptions({
    bool? isFavorite,
    bool? isShuffle,
    String? repeatMode,
  }) {
    bool changed = false;
    if (isFavorite != null && _isFavorite != isFavorite) {
      _isFavorite = isFavorite;
      changed = true;
    }
    if (isShuffle != null && _isShuffle != isShuffle) {
      _isShuffle = isShuffle;
      changed = true;
    }
    if (repeatMode != null && _repeatMode != repeatMode) {
      _repeatMode = repeatMode;
      changed = true;
    }
    if (changed) {
      _broadcastState();
    }
  }

  /// Synchronise la file d'attente `AudioProvider` vers la `MediaSession` Android Auto / iOS.
  void syncQueue(List<Track> tracks, {int? currentIndex}) {
    final items = tracks
        .map((track) => _trackToMediaItem(track))
        .toList(growable: false);
    queue.add(items);
    if (currentIndex != null && currentIndex >= 0 && currentIndex < items.length) {
      _currentQueueIndex = currentIndex;
    } else if (items.isEmpty) {
      _currentQueueIndex = null;
    }
    _broadcastState();
  }

  /// Notifie Android Auto de rafraîchir les listes parcourables après mutation
  /// (favoris, téléchargements, playlists, bibliothèque).
  Future<void> refreshBrowseTree([List<String>? parentIds]) async {
    if (!PlatformEnv.isAndroid) return;
    final targets = parentIds ??
        const <String>[
          AudioService.browsableRootId,
          libraryNodeId,
          favoritesNodeId,
          playlistsNodeId,
          albumsNodeId,
          offlineNodeId,
          recentHistoryNodeId,
          artistsNodeId,
        ];
    for (final parentId in targets) {
      try {
        // ignore: deprecated_member_use
        await AudioServiceBackground.notifyChildrenChanged(parentId);
      } catch (_) {
        // Ignore hors contexte AudioService.init (ex. tests unitaires).
      }
    }
  }

  // ==== HELPERS BASE DE DONNÉES & CONVERSIONS MEDIAITEM ====

  Future<List<Track>> _safeGetAllTracks() async {
    try {
      return await _db.getAllTracks();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AudioHandler] getAllTracks error: $e');
      }
      return const [];
    }
  }

  Future<List<Playlist>> _safeGetAllPlaylists() async {
    try {
      return await _db.getAllPlaylists();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AudioHandler] getAllPlaylists error: $e');
      }
      return const [];
    }
  }

  Future<List<Album>> _safeGetAllAlbums() async {
    try {
      return await _db.getAllAlbums();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AudioHandler] getAllAlbums error: $e');
      }
      return const [];
    }
  }

  void _rememberTransientTracks(Iterable<Track> tracks) {
    for (final track in tracks) {
      if (_transientSearchTracks.length >= _maxTransientSearchCache &&
          !_transientSearchTracks.containsKey(track.id)) {
        _transientSearchTracks.remove(_transientSearchTracks.keys.first);
      }
      _transientSearchTracks[track.id] = track;
    }
  }

  MediaItem _trackToMediaItem(
    Track track, {
    String? contextPrefix,
    String? groupTitle,
  }) {
    final encodedTrackId = Uri.encodeComponent(track.id);
    final itemId = (contextPrefix != null && contextPrefix.isNotEmpty)
        ? '$contextPrefix/$encodedTrackId'
        : track.id;

    return MediaItem(
      id: itemId,
      album: track.album.isNotEmpty ? track.album : 'Single',
      title: track.title,
      artist: track.artist,
      genre: track.genre.isNotEmpty ? track.genre : null,
      artUri: LocalArtworkService.instance.resolveArtUri(
        track.coverUrl,
        localCoverPath: track.localCoverPath,
      ),
      duration: track.duration > 0 ? Duration(seconds: track.duration) : null,
      playable: true,
      extras: <String, dynamic>{
        'trackId': track.id,
        downloadStatusKey: track.isDownloaded
            ? downloadStatusDownloaded
            : downloadStatusNotDownloaded,
        isExplicitKey: track.isExplicit ? 1 : 0,
        'contextPrefix': ?contextPrefix,
        contentStyleGroupTitleHintKey: ?groupTitle,
      },
    );
  }

  MediaItem _shuffleActionItem(
    String scope,
    int trackCount, {
    String? groupTitle,
  }) {
    return MediaItem(
      id: '$actionShufflePrefix$scope',
      title: 'Lecture aléatoire',
      displaySubtitle:
          'Mélanger $trackCount ${trackCount > 1 ? "titres" : "titre"}',
      artUri: _drawableUri('ic_aa_shuffle_on'),
      playable: true,
      extras: <String, dynamic>{
        contentStyleGroupTitleHintKey: ?groupTitle,
      },
    );
  }

  MediaItem _playlistToMediaItem(Playlist playlist, {String? groupTitle}) {
    String cover = playlist.coverUrl;
    String? localCover;
    for (final track in playlist.tracks) {
      if (localCover == null &&
          track.localCoverPath != null &&
          track.localCoverPath!.isNotEmpty) {
        localCover = track.localCoverPath;
      }
      if (cover.isEmpty && track.coverUrl.isNotEmpty) {
        cover = track.coverUrl;
      }
      if (cover.isNotEmpty && localCover != null) break;
    }
    final count = playlist.tracks.length;
    final encodedId = Uri.encodeComponent(playlist.id);

    return MediaItem(
      id: '$playlistPrefix$encodedId',
      title: playlist.title,
      displaySubtitle: '$count ${count > 1 ? "titres" : "titre"}',
      artUri: LocalArtworkService.instance.resolveArtUri(
        cover,
        localCoverPath: localCover,
      ) ??
          _drawableUri('ic_aa_playlists'),
      playable: false,
      extras: <String, dynamic>{
        'playlistId': playlist.id,
        contentStylePlayableHintKey: contentStyleListItem,
        contentStyleGroupTitleHintKey: ?groupTitle,
      },
    );
  }

  MediaItem _albumToMediaItem(_BrowsableAlbumEntry album, {String? groupTitle}) {
    final count = album.tracks.length;
    final encodedKey = Uri.encodeComponent(album.key);
    String? localCover;
    for (final track in album.tracks) {
      if (track.localCoverPath != null && track.localCoverPath!.isNotEmpty) {
        localCover = track.localCoverPath;
        break;
      }
    }

    return MediaItem(
      id: '$albumPrefix$encodedKey',
      title: album.title,
      artist: album.artist,
      displaySubtitle:
          '${album.artist} • $count ${count > 1 ? "titres" : "titre"}',
      artUri: LocalArtworkService.instance.resolveArtUri(
        album.coverUrl,
        localCoverPath: localCover,
      ) ??
          _drawableUri('ic_aa_albums'),
      playable: false,
      extras: <String, dynamic>{
        'albumKey': album.key,
        contentStylePlayableHintKey: contentStyleListItem,
        contentStyleGroupTitleHintKey: ?groupTitle,
      },
    );
  }

  MediaItem _artistToMediaItem(_BrowsableArtistEntry artist) {
    final count = artist.tracks.length;
    final encodedName = Uri.encodeComponent(artist.name);
    return MediaItem(
      id: '$artistPrefix$encodedName',
      title: artist.name,
      displaySubtitle: '$count ${count > 1 ? "titres" : "titre"}',
      artUri: LocalArtworkService.instance.resolveArtUri(
        artist.coverUrl,
        localCoverPath: artist.localCoverPath,
      ) ??
          _drawableUri('ic_aa_artist'),
      playable: false,
      extras: <String, dynamic>{
        'artistName': artist.name,
        contentStylePlayableHintKey: contentStyleListItem,
      },
    );
  }

  static bool _isSinglePlaceholderAlbum(String albumTitle) {
    final trimmed = albumTitle.trim();
    return trimmed.isEmpty ||
        trimmed == 'Single' ||
        trimmed == 'Streaming Web' ||
        trimmed == 'Hi-Fi Audio';
  }

  Future<List<_BrowsableAlbumEntry>> _loadBrowsableAlbums() async {
    final tracks = await _safeGetAllTracks();
    if (tracks.isEmpty) {
      return const [];
    }
    final storedAlbums = await _safeGetAllAlbums();
    final storedById = <String, Album>{
      for (final album in storedAlbums)
        if (album.id.isNotEmpty) album.id: album,
    };

    final grouped = <String, List<Track>>{};
    final metaByKey = <String, ({String title, String artist, String coverUrl})>{};

    for (final track in tracks) {
      if (_isSinglePlaceholderAlbum(track.album) && track.albumId.isEmpty) {
        continue;
      }
      final key = track.albumId.trim().isNotEmpty
          ? track.albumId.trim()
          : '${track.artist.trim().toLowerCase()}___${track.album.trim().toLowerCase()}';

      grouped.putIfAbsent(key, () => <Track>[]).add(track);
      if (!metaByKey.containsKey(key)) {
        final stored = storedById[track.albumId.trim()];
        metaByKey[key] = (
          title: (stored != null && stored.title.isNotEmpty)
              ? stored.title
              : track.album.trim(),
          artist: (stored != null && stored.artist.isNotEmpty)
              ? stored.artist
              : track.artist.trim(),
          coverUrl: (stored != null && stored.coverUrl.isNotEmpty)
              ? stored.coverUrl
              : track.coverUrl,
        );
      } else if (metaByKey[key]!.coverUrl.isEmpty && track.coverUrl.isNotEmpty) {
        final existing = metaByKey[key]!;
        metaByKey[key] = (
          title: existing.title,
          artist: existing.artist,
          coverUrl: track.coverUrl,
        );
      }
    }

    final entries = <_BrowsableAlbumEntry>[];
    grouped.forEach((key, albumTracks) {
      final meta = metaByKey[key]!;
      entries.add(_BrowsableAlbumEntry(
        key: key,
        title: meta.title.isNotEmpty ? meta.title : 'Album',
        artist: meta.artist.isNotEmpty ? meta.artist : 'Artiste inconnu',
        coverUrl: meta.coverUrl,
        tracks: List<Track>.unmodifiable(albumTracks),
      ));
    });

    entries.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );
    return entries;
  }

  Future<List<_BrowsableArtistEntry>> _loadBrowsableArtists() async {
    final tracks = await _safeGetAllTracks();
    if (tracks.isEmpty) return const [];
    final avatarsByName = await _db.getAllArtistAvatars();

    final grouped = <String, List<Track>>{};
    final displayNameByKey = <String, String>{};
    for (final track in tracks) {
      final name = track.artist.trim();
      if (name.isEmpty) continue;
      final key = name.toLowerCase();
      displayNameByKey.putIfAbsent(key, () => name);
      grouped.putIfAbsent(key, () => <Track>[]).add(track);
    }

    final entries = <_BrowsableArtistEntry>[];
    grouped.forEach((key, artistTracks) {
      final displayName = displayNameByKey[key]!;
      String cover = avatarsByName[key] ??
          avatarsByName[FuzzyMatcher.normalize(displayName)] ??
          '';
      String? localCover;
      for (final track in artistTracks) {
        if (cover.isEmpty && track.artistAvatarUrl.isNotEmpty) {
          cover = track.artistAvatarUrl;
        }
        if (cover.isEmpty && track.coverUrl.isNotEmpty) {
          cover = track.coverUrl;
        }
        if (localCover == null &&
            track.localCoverPath != null &&
            track.localCoverPath!.isNotEmpty) {
          localCover = track.localCoverPath;
        }
        if (cover.isNotEmpty && localCover != null) break;
      }
      entries.add(_BrowsableArtistEntry(
        name: displayName,
        coverUrl: cover,
        localCoverPath: localCover,
        tracks: List<Track>.unmodifiable(artistTracks),
      ));
    });

    entries.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return entries;
  }

  Future<List<Track>> _loadRecentHistoryTracks() async {
    final allTracks = await _safeGetAllTracks();
    if (allTracks.isEmpty) return const [];
    final recentIds = await PlaybackResumptionStore.loadRecentTrackIds();
    if (recentIds.isEmpty) return const [];
    final byId = <String, Track>{
      for (final t in allTracks) t.id: t,
    };
    return <Track>[
      for (final id in recentIds)
        if (byId.containsKey(id)) byId[id]!,
    ];
  }

  List<MediaItem> _buildTrackListWithOptionalShuffle(
    List<Track> tracks, {
    required String contextPrefix,
    required String shuffleScope,
  }) {
    if (tracks.isEmpty) return const [];
    return <MediaItem>[
      if (tracks.length > 1) _shuffleActionItem(shuffleScope, tracks.length),
      ...tracks.map((t) => _trackToMediaItem(t, contextPrefix: contextPrefix)),
    ];
  }

  // ==== ANDROID AUTO MEDIA BROWSER INTERFACE ====

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    if (parentMediaId == AudioService.recentRootId) {
      final active = mediaItem.valueOrNull;
      if (active != null) {
        return [active.copyWith(playable: true)];
      }
      final tracks = await _safeGetAllTracks();
      if (tracks.isNotEmpty) {
        final lastId = await PlaybackResumptionStore.loadLastTrackId();
        final lastTrack = lastId != null
            ? tracks.where((t) => t.id == lastId).firstOrNull
            : null;
        return [
          _trackToMediaItem(
            lastTrack ?? tracks.first,
            contextPrefix: libraryNodeId,
          ),
        ];
      }
      return const [];
    }

    if (parentMediaId == AudioService.browsableRootId) {
      return [
        MediaItem(
          id: libraryNodeId,
          title: 'Ma Bibliothèque',
          artUri: _drawableUri('ic_aa_library'),
          playable: false,
          extras: const <String, dynamic>{
            contentStyleBrowsableHintKey: contentStyleCategoryListItem,
            contentStylePlayableHintKey: contentStyleListItem,
          },
        ),
        MediaItem(
          id: favoritesNodeId,
          title: 'Favoris',
          artUri: _drawableUri('ic_aa_favorites'),
          playable: false,
          extras: const <String, dynamic>{
            contentStylePlayableHintKey: contentStyleListItem,
          },
        ),
        MediaItem(
          id: playlistsNodeId,
          title: 'Mes Playlists',
          artUri: _drawableUri('ic_aa_playlists'),
          playable: false,
          extras: const <String, dynamic>{
            contentStyleBrowsableHintKey: contentStyleListItem,
            contentStylePlayableHintKey: contentStyleListItem,
          },
        ),
        MediaItem(
          id: albumsNodeId,
          title: 'Albums',
          artUri: _drawableUri('ic_aa_albums'),
          playable: false,
          extras: const <String, dynamic>{
            contentStyleBrowsableHintKey: contentStyleGridItem,
            contentStylePlayableHintKey: contentStyleListItem,
          },
        ),
      ];
    }

    if (parentMediaId == libraryNodeId) {
      final tracks = await _safeGetAllTracks();
      final downloadedCount = tracks.where((t) => t.isDownloaded).length;
      final recentTracks = await _loadRecentHistoryTracks();
      final artists = await _loadBrowsableArtists();

      return <MediaItem>[
        if (tracks.length > 1)
          _shuffleActionItem(
            libraryNodeId,
            tracks.length,
            groupTitle: 'Accès rapide',
          ),
        MediaItem(
          id: offlineNodeId,
          title: 'Hors-ligne',
          displaySubtitle:
              '$downloadedCount ${downloadedCount > 1 ? "titres téléchargés" : "titre téléchargé"}',
          artUri: _drawableUri('ic_aa_offline'),
          playable: false,
          extras: const <String, dynamic>{
            contentStylePlayableHintKey: contentStyleListItem,
            contentStyleGroupTitleHintKey: 'Accès rapide',
          },
        ),
        MediaItem(
          id: recentHistoryNodeId,
          title: 'Écoutés récemment',
          displaySubtitle: recentTracks.isNotEmpty
              ? '${recentTracks.length} ${recentTracks.length > 1 ? "titres" : "titre"}'
              : 'Aucun historique',
          artUri: _drawableUri('ic_aa_history'),
          playable: false,
          extras: const <String, dynamic>{
            contentStylePlayableHintKey: contentStyleListItem,
            contentStyleGroupTitleHintKey: 'Accès rapide',
          },
        ),
        MediaItem(
          id: artistsNodeId,
          title: 'Artistes',
          displaySubtitle:
              '${artists.length} ${artists.length > 1 ? "artistes" : "artiste"}',
          artUri: _drawableUri('ic_aa_artist'),
          playable: false,
          extras: const <String, dynamic>{
            contentStyleBrowsableHintKey: contentStyleListItem,
            contentStylePlayableHintKey: contentStyleListItem,
            contentStyleGroupTitleHintKey: 'Accès rapide',
          },
        ),
        ...tracks.map(
          (t) => _trackToMediaItem(
            t,
            contextPrefix: libraryNodeId,
            groupTitle: 'Tous les titres',
          ),
        ),
      ];
    }

    if (parentMediaId == offlineNodeId) {
      final downloaded =
          (await _safeGetAllTracks()).where((t) => t.isDownloaded).toList();
      return _buildTrackListWithOptionalShuffle(
        downloaded,
        contextPrefix: offlineNodeId,
        shuffleScope: offlineNodeId,
      );
    }

    if (parentMediaId == recentHistoryNodeId) {
      final recent = await _loadRecentHistoryTracks();
      return recent
          .map((t) => _trackToMediaItem(t, contextPrefix: recentHistoryNodeId))
          .toList();
    }

    if (parentMediaId == artistsNodeId) {
      final artists = await _loadBrowsableArtists();
      return artists.map(_artistToMediaItem).toList();
    }

    if (parentMediaId.startsWith(artistPrefix)) {
      final encodedName = parentMediaId.substring(artistPrefix.length);
      final artistName = Uri.decodeComponent(encodedName);
      final artists = await _loadBrowsableArtists();
      final artist = artists
          .where((a) => a.name.toLowerCase() == artistName.toLowerCase())
          .firstOrNull;
      if (artist == null) return const [];
      return _buildTrackListWithOptionalShuffle(
        artist.tracks,
        contextPrefix: '$artistPrefix$encodedName',
        shuffleScope: '$artistPrefix$encodedName',
      );
    }

    if (parentMediaId == favoritesNodeId) {
      final favTracks =
          (await _safeGetAllTracks()).where((t) => t.isFavorite).toList();
      return _buildTrackListWithOptionalShuffle(
        favTracks,
        contextPrefix: favoritesNodeId,
        shuffleScope: favoritesNodeId,
      );
    }

    if (parentMediaId == playlistsNodeId) {
      final playlists = await _safeGetAllPlaylists();
      return playlists.map(_playlistToMediaItem).toList();
    }

    if (parentMediaId.startsWith(playlistPrefix)) {
      final encodedId = parentMediaId.substring(playlistPrefix.length);
      final playlistId = Uri.decodeComponent(encodedId);
      final playlists = await _safeGetAllPlaylists();
      final playlist = playlists.where((p) => p.id == playlistId).firstOrNull;
      if (playlist == null) {
        return const [];
      }
      final prefix = '$playlistPrefix$encodedId';
      return _buildTrackListWithOptionalShuffle(
        playlist.tracks,
        contextPrefix: prefix,
        shuffleScope: prefix,
      );
    }

    if (parentMediaId == albumsNodeId) {
      final albums = await _loadBrowsableAlbums();
      return albums.map(_albumToMediaItem).toList();
    }

    if (parentMediaId.startsWith(albumPrefix)) {
      final encodedKey = parentMediaId.substring(albumPrefix.length);
      final albumKey = Uri.decodeComponent(encodedKey);
      final albums = await _loadBrowsableAlbums();
      final album = albums.where((a) => a.key == albumKey).firstOrNull;
      if (album == null) {
        return const [];
      }
      final prefix = '$albumPrefix$encodedKey';
      return _buildTrackListWithOptionalShuffle(
        album.tracks,
        contextPrefix: prefix,
        shuffleScope: prefix,
      );
    }

    return const [];
  }

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async {
    if (mediaId.startsWith(playlistPrefix) && !mediaId.contains('/')) {
      final playlistId =
          Uri.decodeComponent(mediaId.substring(playlistPrefix.length));
      final playlists = await _safeGetAllPlaylists();
      final playlist = playlists.where((p) => p.id == playlistId).firstOrNull;
      return playlist != null ? _playlistToMediaItem(playlist) : null;
    }

    if (mediaId.startsWith(albumPrefix) && !mediaId.contains('/')) {
      final albumKey =
          Uri.decodeComponent(mediaId.substring(albumPrefix.length));
      final albums = await _loadBrowsableAlbums();
      final album = albums.where((a) => a.key == albumKey).firstOrNull;
      return album != null ? _albumToMediaItem(album) : null;
    }

    if (mediaId.startsWith(artistPrefix) && !mediaId.contains('/')) {
      final artistName =
          Uri.decodeComponent(mediaId.substring(artistPrefix.length));
      final artists = await _loadBrowsableArtists();
      final artist = artists
          .where((a) => a.name.toLowerCase() == artistName.toLowerCase())
          .firstOrNull;
      return artist != null ? _artistToMediaItem(artist) : null;
    }

    final selection = await _resolvePlayableSelection(mediaId);
    if (selection == null) {
      return null;
    }
    return _trackToMediaItem(selection.track).copyWith(id: mediaId);
  }

  Future<List<Track>?> _resolveTracksForScope(String scope) async {
    if (scope == libraryNodeId) {
      return await _safeGetAllTracks();
    }
    if (scope == favoritesNodeId) {
      return (await _safeGetAllTracks()).where((t) => t.isFavorite).toList();
    }
    if (scope == offlineNodeId) {
      return (await _safeGetAllTracks()).where((t) => t.isDownloaded).toList();
    }
    if (scope.startsWith(playlistPrefix)) {
      final playlistId =
          Uri.decodeComponent(scope.substring(playlistPrefix.length));
      final playlists = await _safeGetAllPlaylists();
      return playlists.where((p) => p.id == playlistId).firstOrNull?.tracks;
    }
    if (scope.startsWith(albumPrefix)) {
      final albumKey = Uri.decodeComponent(scope.substring(albumPrefix.length));
      final albums = await _loadBrowsableAlbums();
      return albums.where((a) => a.key == albumKey).firstOrNull?.tracks;
    }
    if (scope.startsWith(artistPrefix)) {
      final artistName =
          Uri.decodeComponent(scope.substring(artistPrefix.length));
      final artists = await _loadBrowsableArtists();
      return artists
          .where((a) => a.name.toLowerCase() == artistName.toLowerCase())
          .firstOrNull
          ?.tracks;
    }
    return null;
  }

  Future<({Track track, List<Track> queue})?> _resolvePlayableSelection(
    String mediaId,
  ) async {
    // 0. Action rapide "Lecture aléatoire" d'une portée
    if (mediaId.startsWith(actionShufflePrefix)) {
      final scope = mediaId.substring(actionShufflePrefix.length);
      final scopeTracks = await _resolveTracksForScope(scope);
      if (scopeTracks == null || scopeTracks.isEmpty) return null;
      final shuffled = List<Track>.from(scopeTracks)..shuffle(_random);
      return (track: shuffled.first, queue: shuffled);
    }

    // 1. Piste ou dossier issu d'une playlist : "playlist:<encodedId>/<encodedTrackId>" ou "playlist:<encodedId>"
    if (mediaId.startsWith(playlistPrefix)) {
      final rest = mediaId.substring(playlistPrefix.length);
      final slashIndex = rest.indexOf('/');
      final playlistId = Uri.decodeComponent(
        slashIndex == -1 ? rest : rest.substring(0, slashIndex),
      );
      final trackId = slashIndex == -1
          ? null
          : Uri.decodeComponent(rest.substring(slashIndex + 1));

      final playlists = await _safeGetAllPlaylists();
      final playlist = playlists.where((p) => p.id == playlistId).firstOrNull;
      if (playlist == null || playlist.tracks.isEmpty) {
        return null;
      }
      final selectedTrack = trackId == null
          ? playlist.tracks.first
          : (playlist.tracks.where((t) => t.id == trackId).firstOrNull ??
              playlist.tracks.first);
      return (track: selectedTrack, queue: playlist.tracks);
    }

    // 2. Piste ou dossier issu d'un album : "album:<encodedKey>/<encodedTrackId>" ou "album:<encodedKey>"
    if (mediaId.startsWith(albumPrefix)) {
      final rest = mediaId.substring(albumPrefix.length);
      final slashIndex = rest.indexOf('/');
      final albumKey = Uri.decodeComponent(
        slashIndex == -1 ? rest : rest.substring(0, slashIndex),
      );
      final trackId = slashIndex == -1
          ? null
          : Uri.decodeComponent(rest.substring(slashIndex + 1));

      final albums = await _loadBrowsableAlbums();
      final album = albums.where((a) => a.key == albumKey).firstOrNull;
      if (album == null || album.tracks.isEmpty) {
        return null;
      }
      final selectedTrack = trackId == null
          ? album.tracks.first
          : (album.tracks.where((t) => t.id == trackId).firstOrNull ??
              album.tracks.first);
      return (track: selectedTrack, queue: album.tracks);
    }

    // 3. Piste ou dossier issu d'un artiste : "artist:<encodedName>/<encodedTrackId>"
    if (mediaId.startsWith(artistPrefix)) {
      final rest = mediaId.substring(artistPrefix.length);
      final slashIndex = rest.indexOf('/');
      final artistName = Uri.decodeComponent(
        slashIndex == -1 ? rest : rest.substring(0, slashIndex),
      );
      final trackId = slashIndex == -1
          ? null
          : Uri.decodeComponent(rest.substring(slashIndex + 1));

      final artists = await _loadBrowsableArtists();
      final artist = artists
          .where((a) => a.name.toLowerCase() == artistName.toLowerCase())
          .firstOrNull;
      if (artist == null || artist.tracks.isEmpty) {
        return null;
      }
      final selectedTrack = trackId == null
          ? artist.tracks.first
          : (artist.tracks.where((t) => t.id == trackId).firstOrNull ??
              artist.tracks.first);
      return (track: selectedTrack, queue: artist.tracks);
    }

    // 4. Piste issue des favoris : "favorites/<encodedTrackId>"
    if (mediaId.startsWith('$favoritesNodeId/')) {
      final trackId = Uri.decodeComponent(
        mediaId.substring(favoritesNodeId.length + 1),
      );
      final favTracks =
          (await _safeGetAllTracks()).where((t) => t.isFavorite).toList();
      final selected = favTracks.where((t) => t.id == trackId).firstOrNull;
      if (selected != null) {
        return (track: selected, queue: favTracks);
      }
    }

    // 5. Piste issue du dossier Hors-ligne : "offline/<encodedTrackId>"
    if (mediaId.startsWith('$offlineNodeId/')) {
      final trackId = Uri.decodeComponent(
        mediaId.substring(offlineNodeId.length + 1),
      );
      final downloadedTracks =
          (await _safeGetAllTracks()).where((t) => t.isDownloaded).toList();
      final selected =
          downloadedTracks.where((t) => t.id == trackId).firstOrNull;
      if (selected != null) {
        return (track: selected, queue: downloadedTracks);
      }
    }

    // 6. Piste issue de l'historique récent : "recent_history/<encodedTrackId>"
    if (mediaId.startsWith('$recentHistoryNodeId/')) {
      final trackId = Uri.decodeComponent(
        mediaId.substring(recentHistoryNodeId.length + 1),
      );
      final recentTracks = await _loadRecentHistoryTracks();
      final selected = recentTracks.where((t) => t.id == trackId).firstOrNull;
      if (selected != null) {
        return (track: selected, queue: recentTracks);
      }
    }

    // 7. Piste issue de la bibliothèque, de la recherche ou ID direct
    String rawTrackId = mediaId;
    if (mediaId.startsWith('$libraryNodeId/')) {
      rawTrackId = Uri.decodeComponent(
        mediaId.substring(libraryNodeId.length + 1),
      );
    } else if (mediaId.startsWith(searchTrackPrefix)) {
      rawTrackId = Uri.decodeComponent(
        mediaId.substring(searchTrackPrefix.length),
      );
    }

    final allTracks = await _safeGetAllTracks();
    final dbTrack = allTracks.where((t) => t.id == rawTrackId).firstOrNull;
    if (dbTrack != null) {
      return (track: dbTrack, queue: allTracks);
    }

    final transient = _transientSearchTracks[rawTrackId];
    if (transient != null) {
      return (track: transient, queue: <Track>[transient]);
    }

    return null;
  }

  Future<void> _dispatchTrackPlayback(Track track, List<Track> playQueue) async {
    _isTransitioningTrack = true;
    _errorMessage = null;
    _broadcastState();
    if (onPlayTrackWithQueue != null) {
      await onPlayTrackWithQueue!(track, playQueue);
    } else {
      customEvent.add(<String, dynamic>{
        'action': 'playMediaId',
        'mediaId': track.id,
        'queue': playQueue,
      });
    }
  }

  // ==== RECHERCHE VISUELLE & RECHERCHE VOCALE ANDROID AUTO ====

  static final RegExp _playlistVoiceRegex = RegExp(
    r'^(?:(?:joue|mets|lance|ecoute|lire|play|start)\s+)?(?:(?:ma|la|les|mes|une|my|the)\s+)?playlists?\s+(.+)$',
  );
  static final RegExp _albumVoiceRegex = RegExp(
    r'^(?:(?:joue|mets|lance|ecoute|lire|play|start)\s+)?(?:(?:l|le|mon|cet|the|an?)\s+)?albums?\s+(.+)$',
  );
  static final RegExp _genericVerbVoiceRegex = RegExp(
    r'^(?:joue|mets|lance|ecoute|lire|play|start|listen\s+to)\s+(.+)$',
  );

  static String _stripVoiceCommandVerbs(String raw) {
    final norm = FuzzyMatcher.normalize(raw);
    final match = _genericVerbVoiceRegex.firstMatch(norm);
    return match != null ? match.group(1)!.trim() : raw.trim();
  }

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final cleanQuery = _stripVoiceCommandVerbs(query.trim());
    if (cleanQuery.isEmpty) {
      return const [];
    }

    final results = <MediaItem>[];

    // 1. Playlists locales correspondantes
    final playlists = await _safeGetAllPlaylists();
    final scoredPlaylists = <({Playlist playlist, double score})>[];
    for (final pl in playlists) {
      final score = FuzzyMatcher.calculateScore(
        query: cleanQuery,
        title: pl.title,
        subtitle: pl.description,
      );
      if (score >= _minFuzzyScore) {
        scoredPlaylists.add((playlist: pl, score: score));
      }
    }
    scoredPlaylists.sort((a, b) => b.score.compareTo(a.score));
    for (final entry in scoredPlaylists.take(5)) {
      results.add(
        _playlistToMediaItem(entry.playlist, groupTitle: 'Playlists'),
      );
    }

    // 2. Albums locaux correspondants
    final albums = await _loadBrowsableAlbums();
    final scoredAlbums = <({_BrowsableAlbumEntry album, double score})>[];
    for (final alb in albums) {
      final score = FuzzyMatcher.calculateScore(
        query: cleanQuery,
        title: alb.title,
        subtitle: alb.artist,
      );
      if (score >= _minFuzzyScore) {
        scoredAlbums.add((album: alb, score: score));
      }
    }
    scoredAlbums.sort((a, b) => b.score.compareTo(a.score));
    for (final entry in scoredAlbums.take(5)) {
      results.add(_albumToMediaItem(entry.album, groupTitle: 'Albums'));
    }

    // 3. Pistes locales correspondantes
    final tracks = await _safeGetAllTracks();
    final scoredTracks = <({Track track, double score})>[];
    for (final track in tracks) {
      final score = FuzzyMatcher.calculateScore(
        query: cleanQuery,
        title: track.title,
        subtitle: '${track.artist} ${track.album}',
      );
      if (score >= _minFuzzyScore) {
        scoredTracks.add((track: track, score: score));
      }
    }
    scoredTracks.sort((a, b) => b.score.compareTo(a.score));
    for (final entry in scoredTracks.take(15)) {
      results.add(
        _trackToMediaItem(
          entry.track,
          contextPrefix: libraryNodeId,
          groupTitle: 'Titres',
        ),
      );
    }

    // 4. Fallback catalogue en ligne si peu ou pas de titres locaux trouvés
    if (scoredTracks.length < 3 && onOnlineSearchFallback != null) {
      try {
        final onlineTracks = await onOnlineSearchFallback!(cleanQuery);
        if (onlineTracks.isNotEmpty) {
          _rememberTransientTracks(onlineTracks);
          final localIds = tracks.map((t) => t.id).toSet();
          for (final online in onlineTracks
              .where((t) => !localIds.contains(t.id))
              .take(10)) {
            results.add(
              _trackToMediaItem(
                online,
                contextPrefix: 'search',
                groupTitle: 'Catalogue en ligne',
              ),
            );
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[AudioHandler] Online search fallback error: $e');
        }
      }
    }

    return results;
  }

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final rawQuery = query.trim();
    final focus = (extras?['android.intent.extra.focus'] as String?)?.trim() ?? '';
    final extraPlaylist =
        (extras?['android.intent.extra.playlist'] as String?)?.trim() ?? '';
    final extraAlbum =
        (extras?['android.intent.extra.album'] as String?)?.trim() ?? '';
    final extraArtist =
        (extras?['android.intent.extra.artist'] as String?)?.trim() ?? '';
    final extraTitle =
        (extras?['android.intent.extra.title'] as String?)?.trim() ?? '';

    final hasStructuredExtras = extraPlaylist.isNotEmpty ||
        extraAlbum.isNotEmpty ||
        extraArtist.isNotEmpty ||
        extraTitle.isNotEmpty;

    // 1. Exigence Google Android Auto : requête vide ("Mets de la musique")
    // -> Reprendre la session active ou lancer la bibliothèque en aléatoire.
    if (rawQuery.isEmpty && !hasStructuredExtras) {
      if (onResumeOrShuffleLibrary != null) {
        await onResumeOrShuffleLibrary!();
        return;
      }
      final allTracks = await _safeGetAllTracks();
      if (allTracks.isNotEmpty) {
        final shuffled = List<Track>.from(allTracks)..shuffle(_random);
        await _dispatchTrackPlayback(shuffled.first, shuffled);
      } else if (onPlay != null) {
        await onPlay!();
      }
      return;
    }

    try {
      final normalizedRaw = FuzzyMatcher.normalize(rawQuery);
      final playlistRegexMatch = _playlistVoiceRegex.firstMatch(normalizedRaw);
      final albumRegexMatch = _albumVoiceRegex.firstMatch(normalizedRaw);

      final wantsPlaylist = focus.contains('playlist') ||
          extraPlaylist.isNotEmpty ||
          playlistRegexMatch != null;
      final wantsAlbum = focus.contains('album') ||
          (extraAlbum.isNotEmpty && extraTitle.isEmpty) ||
          albumRegexMatch != null;
      final wantsArtist = focus.contains('artist') ||
          (extraArtist.isNotEmpty && extraTitle.isEmpty && extraAlbum.isEmpty);

      final strippedQuery = _stripVoiceCommandVerbs(rawQuery);

      final playlists = (await _safeGetAllPlaylists())
          .where((p) => p.tracks.isNotEmpty)
          .toList();
      final albums = await _loadBrowsableAlbums();
      final tracks = await _safeGetAllTracks();

      // Score Playlists
      final playlistQuery = extraPlaylist.isNotEmpty
          ? extraPlaylist
          : (playlistRegexMatch?.group(1)?.trim() ?? strippedQuery);
      Playlist? bestPlaylist;
      double bestPlaylistScore = 0.0;
      if (playlistQuery.isNotEmpty) {
        for (final pl in playlists) {
          final score = FuzzyMatcher.calculateScore(
            query: playlistQuery,
            title: pl.title,
            subtitle: pl.description,
          );
          if (score > bestPlaylistScore) {
            bestPlaylistScore = score;
            bestPlaylist = pl;
          }
        }
      }

      if (wantsPlaylist &&
          bestPlaylist != null &&
          bestPlaylistScore >= _minFuzzyScore) {
        await _dispatchTrackPlayback(
          bestPlaylist.tracks.first,
          bestPlaylist.tracks,
        );
        return;
      }

      // Score Albums
      final albumQuery = extraAlbum.isNotEmpty
          ? extraAlbum
          : (albumRegexMatch?.group(1)?.trim() ?? strippedQuery);
      _BrowsableAlbumEntry? bestAlbum;
      double bestAlbumScore = 0.0;
      if (albumQuery.isNotEmpty) {
        for (final alb in albums) {
          double score = FuzzyMatcher.calculateScore(
            query: albumQuery,
            title: alb.title,
            subtitle: alb.artist,
          );
          if (extraArtist.isNotEmpty) {
            score += FuzzyMatcher.similarity(extraArtist, alb.artist) * 40.0;
          }
          if (score > bestAlbumScore) {
            bestAlbumScore = score;
            bestAlbum = alb;
          }
        }
      }

      if (wantsAlbum && bestAlbum != null && bestAlbumScore >= _minFuzzyScore) {
        await _dispatchTrackPlayback(
          bestAlbum.tracks.first,
          bestAlbum.tracks,
        );
        return;
      }

      // Score Artistes
      final artistQuery =
          extraArtist.isNotEmpty ? extraArtist : strippedQuery;
      List<Track> bestArtistTracks = const [];
      double bestArtistScore = 0.0;
      if (artistQuery.isNotEmpty && tracks.isNotEmpty) {
        final byArtist = <String, List<Track>>{};
        for (final track in tracks) {
          final artistName = track.artist.trim();
          if (artistName.isNotEmpty) {
            byArtist.putIfAbsent(artistName, () => <Track>[]).add(track);
          }
        }
        byArtist.forEach((artistName, artistTracks) {
          final score = FuzzyMatcher.calculateScore(
            query: artistQuery,
            title: artistName,
          );
          if (score > bestArtistScore) {
            bestArtistScore = score;
            bestArtistTracks = artistTracks;
          }
        });
      }

      if (wantsArtist &&
          bestArtistTracks.isNotEmpty &&
          bestArtistScore >= _minFuzzyScore) {
        await _dispatchTrackPlayback(
          bestArtistTracks.first,
          bestArtistTracks,
        );
        return;
      }

      // Score Pistes individuelles
      final trackQuery = extraTitle.isNotEmpty ? extraTitle : strippedQuery;
      Track? bestTrack;
      double bestTrackScore = 0.0;
      if (trackQuery.isNotEmpty) {
        for (final track in tracks) {
          double score = FuzzyMatcher.calculateScore(
            query: trackQuery,
            title: track.title,
            subtitle: '${track.artist} ${track.album}',
          );
          if (extraTitle.isNotEmpty && extraArtist.isNotEmpty) {
            score += FuzzyMatcher.similarity(extraArtist, track.artist) * 50.0;
          }
          if (score > bestTrackScore) {
            bestTrackScore = score;
            bestTrack = track;
          }
        }
      }

      // Arbitrage global pour une requête vocale libre (sans focus imposé)
      if (!wantsPlaylist && !wantsAlbum && !wantsArtist) {
        if (bestPlaylist != null &&
            bestPlaylistScore >= 140.0 &&
            bestPlaylistScore >= bestTrackScore) {
          await _dispatchTrackPlayback(
            bestPlaylist.tracks.first,
            bestPlaylist.tracks,
          );
          return;
        }

        if (bestAlbum != null &&
            bestAlbumScore >= 145.0 &&
            bestAlbumScore > bestTrackScore) {
          await _dispatchTrackPlayback(
            bestAlbum.tracks.first,
            bestAlbum.tracks,
          );
          return;
        }

        if (bestArtistTracks.length > 1 &&
            bestArtistScore >= 150.0 &&
            bestArtistScore > bestTrackScore) {
          await _dispatchTrackPlayback(
            bestArtistTracks.first,
            bestArtistTracks,
          );
          return;
        }
      }

      if (bestTrack != null && bestTrackScore >= _minFuzzyScore) {
        // Construit une file d'attente cohérente (morceaux du même artiste ou bibliothèque)
        final sameArtist = tracks
            .where((t) =>
                t.artist.trim().toLowerCase() ==
                bestTrack!.artist.trim().toLowerCase())
            .toList();
        final contextQueue = sameArtist.length > 1 ? sameArtist : tracks;
        await _dispatchTrackPlayback(bestTrack, contextQueue);
        return;
      }

      // Fallback recherche en ligne si rien ne correspond localement
      final fallbackQuery = <String>[
        if (extraTitle.isNotEmpty) extraTitle,
        if (extraArtist.isNotEmpty) extraArtist,
        if (extraAlbum.isNotEmpty) extraAlbum,
        if (extraPlaylist.isNotEmpty) extraPlaylist,
      ].join(' ').trim();
      final effectiveOnlineQuery =
          fallbackQuery.isNotEmpty ? fallbackQuery : strippedQuery;

      if (onOnlineSearchFallback != null && effectiveOnlineQuery.isNotEmpty) {
        final onlineTracks = await onOnlineSearchFallback!(effectiveOnlineQuery);
        if (onlineTracks.isNotEmpty) {
          _rememberTransientTracks(onlineTracks);
          await _dispatchTrackPlayback(onlineTracks.first, onlineTracks);
          return;
        }
      }

      reportError('Aucun titre trouvé pour « $rawQuery ».');
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AudioHandler] playFromSearch error: $e');
      }
      reportError('Impossible de lancer la recherche vocale.');
    }
  }

  // ==== PLAYBACK & PREPARE COMMANDS FROM CAR/LOCK SCREEN ====

  @override
  Future<void> prepare() async {
    final active = mediaItem.valueOrNull;
    if (active != null) {
      _hasActiveSession = true;
      _broadcastState();
    }
  }

  @override
  Future<void> prepareFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    final item = await getMediaItem(mediaId);
    if (item != null) {
      _hasActiveSession = true;
      mediaItem.add(item);
      _broadcastState();
    }
  }

  @override
  Future<void> prepareFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    await playFromSearch(query, extras);
  }

  @override
  Future<void> play() async {
    _errorMessage = null;
    if (onPlay != null) {
      await onPlay!();
    } else {
      await _player.play();
    }
    _broadcastState();
  }

  @override
  Future<void> pause() async {
    if (onPause != null) {
      await onPause!();
    } else {
      await _player.pause();
    }
    _broadcastState();
  }

  @override
  Future<void> seek(Duration position) async {
    if (onSeek != null) {
      await onSeek!(position);
      return;
    }
    await _player.seek(position);
    _broadcastState();
  }

  @override
  Future<void> stop() async {
    _isTransitioningTrack = false;
    _hasActiveSession = false;
    _errorMessage = null;
    if (onStop != null) {
      await onStop!();
    } else {
      await _player.stop();
    }
    playbackState.add(playbackState.value.copyWith(
      processingState: AudioProcessingState.idle,
      playing: false,
    ));
  }

  @override
  Future<void> skipToNext() async {
    _isTransitioningTrack = true;
    _errorMessage = null;
    _broadcastState();
    if (onSkipToNext != null) {
      await onSkipToNext!();
    } else {
      customEvent.add(const <String, dynamic>{'action': 'skipToNext'});
    }
  }

  @override
  Future<void> skipToPrevious() async {
    _isTransitioningTrack = true;
    _errorMessage = null;
    _broadcastState();
    if (onSkipToPrevious != null) {
      await onSkipToPrevious!();
    } else {
      customEvent.add(const <String, dynamic>{'action': 'skipToPrevious'});
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    final currentQueue = queue.valueOrNull ?? const <MediaItem>[];
    if (index < 0 || (currentQueue.isNotEmpty && index >= currentQueue.length)) {
      return;
    }
    _isTransitioningTrack = true;
    _errorMessage = null;
    _currentQueueIndex = index;
    _broadcastState();
    if (onSkipToQueueItem != null) {
      await onSkipToQueueItem!(index);
    } else {
      customEvent.add(<String, dynamic>{
        'action': 'skipToQueueItem',
        'index': index,
      });
    }
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    final selection = await _resolvePlayableSelection(mediaId);
    if (selection != null) {
      await _dispatchTrackPlayback(selection.track, selection.queue);
      return;
    }

    // Fallback rétrocompatible si l'ID n'est pas encore en base mais connu du provider
    customEvent.add(<String, dynamic>{
      'action': 'playMediaId',
      'mediaId': mediaId,
      'extras': ?extras,
    });
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enabled = shuffleMode != AudioServiceShuffleMode.none;
    _isShuffle = enabled;
    _broadcastState();
    if (onSetShuffleMode != null) {
      await onSetShuffleMode!(enabled);
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    final mapped = switch (repeatMode) {
      AudioServiceRepeatMode.one => 'one',
      AudioServiceRepeatMode.all || AudioServiceRepeatMode.group => 'all',
      AudioServiceRepeatMode.none => 'off',
    };
    _repeatMode = mapped;
    _broadcastState();
    if (onSetRepeatMode != null) {
      await onSetRepeatMode!(mapped);
    }
  }

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    switch (name) {
      case customActionToggleFavorite:
        if (onToggleFavorite != null) {
          await onToggleFavorite!();
        }
        return _isFavorite;
      case customActionToggleShuffle:
        await setShuffleMode(
          _isShuffle
              ? AudioServiceShuffleMode.none
              : AudioServiceShuffleMode.all,
        );
        return _isShuffle;
      case customActionCycleRepeat:
        final next = switch (_repeatMode) {
          'off' => AudioServiceRepeatMode.all,
          'all' => AudioServiceRepeatMode.one,
          _ => AudioServiceRepeatMode.none,
        };
        await setRepeatMode(next);
        return _repeatMode;
      default:
        return super.customAction(name, extras);
    }
  }

  // ==== SYNC STATE WITH AUDIO SERVICE ====

  AudioServiceRepeatMode get _audioServiceRepeatMode => switch (_repeatMode) {
        'all' => AudioServiceRepeatMode.all,
        'one' => AudioServiceRepeatMode.one,
        _ => AudioServiceRepeatMode.none,
      };

  void _broadcastState([PlaybackEvent? event]) {
    final playing = _player.playing || _isTransitioningTrack;
    final rawProcessingState = _player.processingState;

    // IMPORTANT : Tant qu'une session média est active (_hasActiveSession),
    // on ne diffuse JAMAIS `AudioProcessingState.idle` lors d'un stop() interne
    // entre deux morceaux, sinon `audio_service` appelle `stopService()` qui
    // détruit la MediaSession Android (`stopSelf()`) et vide `MPNowPlayingInfoCenter` sur iOS.
    final AudioProcessingState mappedState;
    if (_errorMessage != null && _errorMessage!.isNotEmpty) {
      mappedState = AudioProcessingState.error;
    } else if (_isTransitioningTrack) {
      mappedState = AudioProcessingState.loading;
    } else if (rawProcessingState == ProcessingState.idle && _hasActiveSession) {
      mappedState = AudioProcessingState.ready;
    } else {
      mappedState = const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[rawProcessingState]!;
    }

    final repeatControl = switch (_repeatMode) {
      'all' => MediaControl.custom(
          androidIcon: 'drawable/ic_aa_repeat_all',
          label: 'Répéter la file',
          name: customActionCycleRepeat,
        ),
      'one' => MediaControl.custom(
          androidIcon: 'drawable/ic_aa_repeat_one',
          label: 'Répéter le titre',
          name: customActionCycleRepeat,
        ),
      _ => MediaControl.custom(
          androidIcon: 'drawable/ic_aa_repeat_off',
          label: 'Répétition désactivée',
          name: customActionCycleRepeat,
        ),
    };

    playbackState.add(playbackState.value.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.custom(
          androidIcon: _isFavorite
              ? 'drawable/ic_aa_favorite_filled'
              : 'drawable/ic_aa_favorite_border',
          label: _isFavorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
          name: customActionToggleFavorite,
        ),
        MediaControl.custom(
          androidIcon: _isShuffle
              ? 'drawable/ic_aa_shuffle_on'
              : 'drawable/ic_aa_shuffle',
          label: _isShuffle ? 'Aléatoire activé' : 'Aléatoire désactivé',
          name: customActionToggleShuffle,
        ),
        repeatControl,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
        MediaAction.skipToQueueItem,
        MediaAction.play,
        MediaAction.pause,
        MediaAction.playPause,
        MediaAction.stop,
        MediaAction.playFromMediaId,
        MediaAction.playFromSearch,
        MediaAction.prepare,
        MediaAction.prepareFromMediaId,
        MediaAction.prepareFromSearch,
        MediaAction.setRepeatMode,
        MediaAction.setShuffleMode,
        MediaAction.custom,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: mappedState,
      playing: playing,
      errorCode: mappedState == AudioProcessingState.error ? 1 : null,
      errorMessage: mappedState == AudioProcessingState.error ? _errorMessage : null,
      repeatMode: _audioServiceRepeatMode,
      shuffleMode: _isShuffle
          ? AudioServiceShuffleMode.all
          : AudioServiceShuffleMode.none,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: _currentQueueIndex ??
          event?.currentIndex ??
          playbackState.value.queueIndex,
    ));
  }
}
