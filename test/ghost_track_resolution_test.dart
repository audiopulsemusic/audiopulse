import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/services/database_service.dart';
import 'package:audiopulse_flutter/services/fetch/yt_stream_resolver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await DatabaseService.instance.database;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (MethodCall methodCall) async {
        if (methodCall.method == 'init') {
          return {'id': 'test_player_ghost_resolution'};
        }
        return <String, dynamic>{};
      },
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
  });

  final ghost = Track(
    id: 'local_trk_veridis_quo',
    title: 'Veridis Quo',
    artist: 'Daft Punk',
    album: 'Discovery',
    coverUrl: '',
    audioUrl: '',
    duration: 345,
    source: 'apple_import',
  );

  test('buildGhostSearchQuery formate la requête sur artiste et titre', () {
    expect(
      AudioProvider.buildGhostSearchQuery(ghost),
      'Daft Punk Veridis Quo',
    );
    final singleGhost = ghost.copyWith(
      artist: 'The Game',
      title: '100 (feat. Drake)',
      album: 'Single',
    );
    expect(
      AudioProvider.buildGhostSearchQuery(singleGhost),
      'The Game 100 (feat. Drake)',
    );
  });

  test('matchesGhostTriplet valide le doublet {artist} - {title} et rejette tout écart', () {
    final exactCaseAndAccents = Track(
      id: 'abcdefghijk',
      title: 'véridis quô',
      artist: 'DAFT PUNK',
      album: 'discovery',
      coverUrl: 'https://example.com/c.jpg',
      audioUrl: 'yt://abcdefghijk',
      duration: 345,
      source: 'music',
    );
    expect(AudioProvider.matchesGhostTriplet(ghost, exactCaseAndAccents), isTrue);

    final differentAlbum = exactCaseAndAccents.copyWith(album: 'Alive 2007');
    final wrongTitle = exactCaseAndAccents.copyWith(title: 'Veridis Quo (Live)');
    final wrongArtist = exactCaseAndAccents.copyWith(artist: 'Justice');

    expect(AudioProvider.matchesGhostTriplet(ghost, differentAlbum), isTrue);
    expect(AudioProvider.matchesGhostTriplet(ghost, wrongTitle), isFalse);
    expect(AudioProvider.matchesGhostTriplet(ghost, wrongArtist), isFalse);

    // Cas Single : accepte l'album officiel si artiste + titre matchent
    final singleGhost = ghost.copyWith(
      artist: 'The Game',
      title: '100 (feat. Drake)',
      album: 'Single',
    );
    final officialGame = exactCaseAndAccents.copyWith(
      artist: 'The Game',
      title: '100 (feat. Drake)',
      album: 'The Documentary 2',
    );
    final karaokeGame = officialGame.copyWith(
      artist: 'Remix Radio DJ',
      title: '100 (Originally Performed by The Game feat. Drake)',
      album: 'Single (Instrumental Version)',
    );
    expect(AudioProvider.matchesGhostTriplet(singleGhost, officialGame), isTrue);
    expect(AudioProvider.matchesGhostTriplet(singleGhost, karaokeGame), isFalse);

    // Cas réel de ponctuation différente
    final tankGhost = ghost.copyWith(
      artist: 'Tank',
      title: '#BDAY (feat. Chris Brown, Siya & Sage the Gemini)',
      album: 'Sex Love & Pain II',
    );
    final tankYtm = exactCaseAndAccents.copyWith(
      artist: 'Tank',
      title: '#BDAY (feat. Chris Brown, Siya & Sage The Gemini)',
      album: 'Sex, Love & Pain II',
    );
    expect(AudioProvider.matchesGhostTriplet(tankGhost, tankYtm), isTrue);

    // Cas réel de ligature / sigle ("æ" vs "A.E.")
    final tygaGhost = ghost.copyWith(
      artist: 'Tyga',
      title: "100's (feat. Chief Keef & æ)",
      album: "Bitch I'm the Shit 2",
    );
    final tygaYtm = exactCaseAndAccents.copyWith(
      artist: 'Tyga',
      title: "100's (feat. Chief Keef & A.E.)",
      album: "Bitch I'm the Shit 2",
    );
    expect(AudioProvider.matchesGhostTriplet(tygaGhost, tygaYtm), isTrue);

    // Cas réel Apple Music ("Talk That - Single" vs "Talk That") : validé par le doublet artiste + titre
    final trapMannyGhost = ghost.copyWith(
      artist: 'Trap Manny',
      title: 'Talk That',
      album: 'Talk That - Single',
    );
    final trapMannyYtm = exactCaseAndAccents.copyWith(
      artist: 'Trap Manny',
      title: 'Talk That',
      album: 'Talk That',
    );
    expect(AudioProvider.matchesGhostTriplet(trapMannyGhost, trapMannyYtm), isTrue);
  });

  test('YtStreamResolver.resolveVideoId refuse tout repli pour un ghost apple_import', () async {
    final resolver = YtStreamResolver();
    final resolved = await resolver.resolveVideoId(ghost);
    expect(resolved, isNull);
  });

  testWidgets(
    'AudioProvider.playTrack ne sélectionne pas le morceau ghost si aucun résultat ne matche',
    (WidgetTester tester) async {
      final previous = Track(
        id: 'existing_track_1',
        title: 'Morceau Précédent',
        artist: 'Artiste Test',
        album: 'Album Test',
        coverUrl: 'https://example.com/prev.jpg',
        audioUrl: 'yt://existing1234',
        duration: 180,
        source: 'music',
      );

      final provider = AudioProvider();
      addTearDown(provider.dispose);

      // Laisse l'initialisation DB se terminer avant l'appel
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      provider.addToQueue(previous);
      provider.clearQueue();

      expect(provider.currentTrack, isNull);

      await tester.runAsync(() => provider.playTrack(ghost));
      await tester.pump();

      expect(provider.currentTrack, isNull);
      expect(provider.isLoadingStream, isFalse);
      expect(provider.loadingTrackId, isNull);
    },
  );
}
