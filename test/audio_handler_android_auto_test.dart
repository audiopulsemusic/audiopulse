import 'package:audio_service/audio_service.dart';
import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/services/audio_handler.dart';
import 'package:audiopulse_flutter/services/audio_player_service.dart';
import 'package:audiopulse_flutter/services/database_service.dart';
import 'package:audiopulse_flutter/services/playback_resumption_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (MethodCall call) async {
        switch (call.method) {
          case 'init':
            return <String, dynamic>{'id': 'aa_test_player'};
          case 'load':
            return <String, dynamic>{'duration': 210000000};
          default:
            return <String, dynamic>{};
        }
      },
    );
  });

  group('AudioPulseHandler — Android Auto Playlists & Voice Search', () {
    late DatabaseService db;
    late AudioPlayer player;
    late AudioPulseHandler handler;

    final trackDaft1 = Track(
      id: 'trk_dp_1',
      title: 'One More Time',
      artist: 'Daft Punk',
      album: 'Discovery',
      albumId: 'alb_discovery',
      duration: 320,
      coverUrl: 'https://example.com/discovery.jpg',
      audioUrl: 'https://example.com/dp1.mp3',
      genre: 'Electronic',
      isFavorite: true,
    );

    final trackDaft2 = Track(
      id: 'trk_dp_2',
      title: 'Veridis Quo',
      artist: 'Daft Punk',
      album: 'Discovery',
      albumId: 'alb_discovery',
      duration: 345,
      coverUrl: 'https://example.com/discovery.jpg',
      audioUrl: 'https://example.com/dp2.mp3',
      genre: 'Electronic',
    );

    final trackAcdc = Track(
      id: 'trk_acdc_1',
      title: 'Thunderstruck',
      artist: 'AC/DC',
      album: 'The Razors Edge / Live',
      duration: 292,
      coverUrl: 'https://example.com/acdc.jpg',
      audioUrl: 'https://example.com/acdc.mp3',
      genre: 'Rock',
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      db = DatabaseService.instance;
      await db.clearAllData();
      await db.insertOrUpdateTrack(trackDaft1);
      await db.insertOrUpdateTrack(trackDaft2);
      await db.insertOrUpdateTrack(trackAcdc);

      final sportPlaylist = await db.createPlaylist('Sport Intense', 'Cardio');
      await db.addTrackToPlaylist(sportPlaylist.id, trackAcdc);
      await db.addTrackToPlaylist(sportPlaylist.id, trackDaft1);

      player = AudioPlayer();
      handler = AudioPulseHandler(player, database: db);
    });

    tearDown(() async {
      await player.dispose();
    });

    test('advertises playFromSearch, playFromMediaId, and skipToQueueItem actions', () {
      final actions = handler.playbackState.value.systemActions;
      expect(
        actions,
        containsAll(<MediaAction>[
          MediaAction.playFromSearch,
          MediaAction.playFromMediaId,
          MediaAction.skipToQueueItem,
          MediaAction.stop,
        ]),
      );
    });

    test('exposes complete root tree and recent media resumption item', () async {
      final rootItems = await handler.getChildren(AudioService.browsableRootId);
      expect(
        rootItems.map((i) => i.id).toList(),
        equals(<String>[
          AudioPulseHandler.libraryNodeId,
          AudioPulseHandler.favoritesNodeId,
          AudioPulseHandler.playlistsNodeId,
          AudioPulseHandler.albumsNodeId,
        ]),
      );

      final recentItems = await handler.getChildren(AudioService.recentRootId);
      expect(recentItems, hasLength(1));
      expect(recentItems.first.playable, isTrue);
    });

    test('browses playlists and starts full playlist queue from selected track', () async {
      final playlists = await handler.getChildren(AudioPulseHandler.playlistsNodeId);
      expect(playlists, hasLength(1));
      final plItem = playlists.first;
      expect(plItem.title, 'Sport Intense');
      expect(plItem.playable, isFalse);
      // Cover fallback from first track in playlist
      expect(plItem.artUri.toString(), 'https://example.com/acdc.jpg');

      final plTracks = await handler.getChildren(plItem.id);
      expect(plTracks, hasLength(3));
      expect(plTracks[0].id, '${AudioPulseHandler.actionShufflePrefix}${plItem.id}');
      expect(plTracks[1].title, 'Thunderstruck');
      expect(plTracks[2].title, 'One More Time');

      Track? playedTrack;
      List<Track>? playedQueue;
      handler.onPlayTrackWithQueue = (track, queue) async {
        playedTrack = track;
        playedQueue = queue;
      };

      // Tap the second track inside the playlist in Android Auto
      await handler.playFromMediaId(plTracks[2].id);
      expect(playedTrack?.id, 'trk_dp_1');
      expect(playedQueue?.map((t) => t.id).toList(), <String>['trk_acdc_1', 'trk_dp_1']);
    });

    test('browses albums safely even when artist/album contains slashes (AC/DC)', () async {
      final albums = await handler.getChildren(AudioPulseHandler.albumsNodeId);
      expect(albums, hasLength(2));

      final acdcAlbum = albums.firstWhere((a) => a.artist == 'AC/DC');
      final albumTracks = await handler.getChildren(acdcAlbum.id);
      expect(albumTracks, hasLength(1));
      expect(albumTracks.first.title, 'Thunderstruck');

      Track? playedTrack;
      List<Track>? playedQueue;
      handler.onPlayTrackWithQueue = (track, queue) async {
        playedTrack = track;
        playedQueue = queue;
      };

      await handler.playFromMediaId(albumTracks.first.id);
      expect(playedTrack?.id, 'trk_acdc_1');
      expect(playedQueue?.map((t) => t.id).toList(), <String>['trk_acdc_1']);
    });

    test('syncQueue populates Android Auto queue and skipToQueueItem dispatches index', () async {
      handler.syncQueue(<Track>[trackDaft1, trackDaft2, trackAcdc], currentIndex: 0);
      expect(handler.queue.value, hasLength(3));
      expect(handler.playbackState.value.queueIndex, 0);

      int? skippedIndex;
      handler.onSkipToQueueItem = (idx) async {
        skippedIndex = idx;
      };

      await handler.skipToQueueItem(2);
      expect(skippedIndex, 2);
      expect(handler.playbackState.value.queueIndex, 2);
    });

    test('playFromSearch with empty query triggers resume or library shuffle', () async {
      var resumed = false;
      handler.onResumeOrShuffleLibrary = () async {
        resumed = true;
      };

      await handler.playFromSearch('');
      expect(resumed, isTrue);
    });

    test('playFromSearch plays matching playlist from French voice command or extras', () async {
      Track? playedTrack;
      List<Track>? playedQueue;
      handler.onPlayTrackWithQueue = (track, queue) async {
        playedTrack = track;
        playedQueue = queue;
      };

      await handler.playFromSearch('mets ma playlist sport intense');
      expect(playedTrack?.id, 'trk_acdc_1');
      expect(playedQueue?.map((t) => t.id).toList(), <String>['trk_acdc_1', 'trk_dp_1']);

      playedTrack = null;
      playedQueue = null;
      await handler.playFromSearch(
        'Sport',
        const <String, dynamic>{
          'android.intent.extra.focus': 'vnd.android.cursor.item/playlist',
          'android.intent.extra.playlist': 'Sport Intense',
        },
      );
      expect(playedTrack?.id, 'trk_acdc_1');
      expect(playedQueue, hasLength(2));
    });

    test('playFromSearch resolves fuzzy track, artist, and album queries', () async {
      Track? playedTrack;
      List<Track>? playedQueue;
      handler.onPlayTrackWithQueue = (track, queue) async {
        playedTrack = track;
        playedQueue = queue;
      };

      // Fuzzy track with typo ("veridis quoo")
      await handler.playFromSearch('joue veridis quoo');
      expect(playedTrack?.id, 'trk_dp_2');
      expect(playedQueue?.map((t) => t.id).toSet(), containsAll(<String>['trk_dp_1', 'trk_dp_2']));

      // Artist focus queues all Daft Punk tracks
      await handler.playFromSearch(
        'Daft Punk',
        const <String, dynamic>{
          'android.intent.extra.focus': 'vnd.android.cursor.item/artist',
          'android.intent.extra.artist': 'Daft Punk',
        },
      );
      expect(playedQueue, hasLength(2));
      expect(playedQueue!.every((t) => t.artist == 'Daft Punk'), isTrue);

      // Album command
      await handler.playFromSearch("lance l'album Discovery");
      expect(playedQueue, hasLength(2));
    });

    test('playFromSearch falls back to online search and clears loading state if empty', () async {
      final onlineTrack = Track(
        id: 'online_999',
        title: 'Midnight City',
        artist: 'M83',
        album: 'Hurry Up, We Are Dreaming',
        duration: 243,
        coverUrl: 'https://example.com/m83.jpg',
        audioUrl: 'https://example.com/m83.mp3',
        genre: 'Synthpop',
      );

      Track? playedTrack;
      handler.onPlayTrackWithQueue = (track, queue) async {
        playedTrack = track;
      };
      handler.onOnlineSearchFallback = (q) async {
        if (q.toLowerCase().contains('midnight')) {
          return <Track>[onlineTrack];
        }
        return const <Track>[];
      };

      await handler.playFromSearch('Midnight City M83');
      expect(playedTrack?.id, 'online_999');

      // Unknown query with empty online fallback must not leave state stuck in loading
      playedTrack = null;
      handler.clearTransitionState();
      await handler.playFromSearch('zzzzzz_non_existent_xyz');
      expect(playedTrack, isNull);
      expect(
        handler.playbackState.value.processingState,
        isNot(AudioProcessingState.loading),
      );
    });

    test('search() returns grouped Playlists, Albums, Titres, and online fallback playable via playFromMediaId', () async {
      final onlineTrack = Track(
        id: 'online_search_1',
        title: 'Aerodynamic',
        artist: 'Daft Punk',
        album: 'Discovery',
        duration: 212,
        coverUrl: 'https://example.com/discovery.jpg',
        audioUrl: 'https://example.com/aero.mp3',
        genre: 'Electronic',
      );
      handler.onOnlineSearchFallback = (_) async => <Track>[onlineTrack];

      final results = await handler.search('Discovery');
      final groups = results
          .map((i) => i.extras?[AudioPulseHandler.contentStyleGroupTitleHintKey])
          .toSet();
      expect(groups, containsAll(<String>['Albums', 'Titres', 'Catalogue en ligne']));

      // Tapping the transient online search result in Android Auto plays it immediately
      final onlineItem = results.firstWhere(
        (i) => i.extras?['trackId'] == 'online_search_1',
      );
      Track? playedTrack;
      handler.onPlayTrackWithQueue = (t, _) async => playedTrack = t;
      await handler.playFromMediaId(onlineItem.id);
      expect(playedTrack?.id, 'online_search_1');
    });

    test('AudioProvider.attachAudioHandler wires playlist playback and skipToQueueItem end-to-end', () async {
      final playerService = AudioPlayerService();
      final provider = AudioProvider(playerService);
      addTearDown(provider.dispose);

      await provider.refreshTracksFromDatabase();
      provider.attachAudioHandler(handler);

      // Voice command on handler drives AudioProvider queue + currentTrack
      await handler.playFromSearch('mets ma playlist sport intense');
      expect(provider.currentTrack?.id, 'trk_acdc_1');
      expect(provider.queue.map((t) => t.id).toList(), <String>['trk_acdc_1', 'trk_dp_1']);
      expect(handler.queue.value.map((i) => i.id).toList(), <String>['trk_acdc_1', 'trk_dp_1']);

      // Car head unit queue jump updates AudioProvider active track and index
      await handler.skipToQueueItem(1);
      expect(provider.queueIndex, 1);
      expect(provider.currentTrack?.id, 'trk_dp_1');
    });

    test('root tabs expose vector icons and library exposes offline, recent, artists & shuffle actions', () async {
      final rootItems = await handler.getChildren(AudioService.browsableRootId);
      for (final tab in rootItems) {
        expect(tab.artUri?.scheme, 'android.resource');
      }

      await PlaybackResumptionStore.recordRecentTrack('trk_dp_2');
      final recentRoot = await handler.getChildren(AudioService.recentRootId);
      expect(recentRoot.single.extras?['trackId'], 'trk_dp_2');

      final libraryChildren = await handler.getChildren(AudioPulseHandler.libraryNodeId);
      expect(
        libraryChildren.map((i) => i.id),
        containsAll(<String>[
          '${AudioPulseHandler.actionShufflePrefix}${AudioPulseHandler.libraryNodeId}',
          AudioPulseHandler.offlineNodeId,
          AudioPulseHandler.recentHistoryNodeId,
          AudioPulseHandler.artistsNodeId,
        ]),
      );

      final trackItem = libraryChildren.firstWhere(
        (i) => i.extras?['trackId'] == 'trk_dp_1',
      );
      expect(
        trackItem.extras?[AudioPulseHandler.downloadStatusKey],
        AudioPulseHandler.downloadStatusNotDownloaded,
      );

      final artists = await handler.getChildren(AudioPulseHandler.artistsNodeId);
      expect(artists.map((a) => a.title), containsAll(<String>['AC/DC', 'Daft Punk']));

      final daftArtist = artists.firstWhere((a) => a.title == 'Daft Punk');
      final daftItems = await handler.getChildren(daftArtist.id);
      expect(
        daftItems.first.id,
        '${AudioPulseHandler.actionShufflePrefix}${daftArtist.id}',
      );

      Track? shuffledFirst;
      List<Track>? shuffledQueue;
      handler.onPlayTrackWithQueue = (track, queue) async {
        shuffledFirst = track;
        shuffledQueue = queue;
      };
      await handler.playFromMediaId(daftItems.first.id);
      expect(shuffledFirst, isNotNull);
      expect(shuffledQueue, hasLength(2));
      expect(shuffledQueue!.every((t) => t.artist == 'Daft Punk'), isTrue);
    });

    test('customAction controls favorite, shuffle, repeat, and reportError exposes error state', () async {
      final playerService = AudioPlayerService();
      final provider = AudioProvider(playerService);
      addTearDown(provider.dispose);

      await provider.refreshTracksFromDatabase();
      provider.attachAudioHandler(handler);

      // Select trackDaft1 (already favorite: true)
      await handler.playFromSearch('One More Time');
      expect(provider.currentTrack?.id, 'trk_dp_1');

      await handler.customAction(AudioPulseHandler.customActionToggleFavorite);
      expect(provider.currentTrack?.isFavorite, isFalse);

      await handler.customAction(AudioPulseHandler.customActionToggleShuffle);
      expect(provider.isShuffle, isTrue);
      expect(handler.playbackState.value.shuffleMode, AudioServiceShuffleMode.all);

      await handler.customAction(AudioPulseHandler.customActionCycleRepeat);
      expect(provider.repeatMode, 'all');
      expect(handler.playbackState.value.repeatMode, AudioServiceRepeatMode.all);

      await handler.customAction(AudioPulseHandler.customActionCycleRepeat);
      expect(provider.repeatMode, 'one');
      expect(handler.playbackState.value.repeatMode, AudioServiceRepeatMode.one);

      handler.reportError('Connexion requise');
      expect(handler.playbackState.value.processingState, AudioProcessingState.error);
      expect(handler.playbackState.value.errorMessage, 'Connexion requise');
    });

    test('PlaybackResumptionStore restores last track, position, shuffle & repeat on cold start', () async {
      await PlaybackResumptionStore.saveSession(
        trackId: 'trk_dp_2',
        queueIds: <String>['trk_dp_1', 'trk_dp_2'],
        positionSeconds: 75,
        isShuffle: true,
        repeatMode: 'all',
      );

      final playerService = AudioPlayerService();
      final provider = AudioProvider(playerService);
      addTearDown(provider.dispose);

      // Wait for async _loadTracksFromDatabase to complete
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(provider.currentTrack?.id, 'trk_dp_2');
      expect(provider.queue.map((t) => t.id).toList(), <String>['trk_dp_1', 'trk_dp_2']);
      expect(provider.queueIndex, 1);
      expect(provider.currentPosition.inSeconds, 75);
      expect(provider.isShuffle, isTrue);
      expect(provider.repeatMode, 'all');
    });

    test('headless playTrack auto-resolves ghost track and handleIosShortcutAction plays favorites', () async {
      final playerService = AudioPlayerService();
      final provider = AudioProvider(playerService);
      addTearDown(provider.dispose);
      provider.isGhostPickerAttached = false;
      provider.debugGhostCandidateOverride = (_) async => <Track>[
            Track(
              id: 'yt_resolved_1',
              title: 'Instant Crush (Live)',
              artist: 'Daft Punk',
              album: 'RAM',
              duration: 337,
              coverUrl: 'https://example.com/ram.jpg',
              audioUrl: 'yt://yt_resolved_1',
            ),
          ];

      final ghost = Track(
        id: 'apple_ghost_1',
        title: 'Instant Crush',
        artist: 'Daft Punk',
        album: 'Random Access Memories',
        duration: 337,
        coverUrl: '',
        audioUrl: '',
        source: 'apple_import',
      );

      await provider.playTrack(ghost);
      expect(provider.currentTrack?.audioUrl, 'yt://yt_resolved_1');

      await provider.handleIosShortcutAction('play_favorites');
      expect(provider.currentTrack?.id, 'trk_dp_1');
    });
  });
}
