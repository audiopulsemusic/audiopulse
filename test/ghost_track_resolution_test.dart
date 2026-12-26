import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:audiopulse_flutter/main.dart';
import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/services/database_service.dart';
import 'package:audiopulse_flutter/services/fetch/yt_stream_resolver.dart';
import 'package:audiopulse_flutter/widgets/ghost_candidate_picker_sheet.dart';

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

  test('selectTopGhostCompetitors déduplique et retourne les 3 meilleurs concurrents', () {
    final candidates = <Track>[
      Track(
        id: 'vid_other_01',
        title: 'Completely Unrelated Song',
        artist: 'Someone Else',
        album: 'Other',
        duration: 180,
        coverUrl: '',
        audioUrl: 'yt://vid_other_01',
        source: 'youtube',
      ),
      Track(
        id: 'vid_daft_01',
        title: 'Veridis Quo (Live Alive 2007)',
        artist: 'Daft Punk',
        album: 'Alive 2007',
        duration: 350,
        coverUrl: '',
        audioUrl: 'yt://vid_daft_01',
        source: 'youtube',
      ),
      // Doublon même vidéo en source 'music' -> doit remplacer la version 'youtube'
      Track(
        id: 'vid_daft_01',
        title: 'Veridis Quo (Live Alive 2007)',
        artist: 'Daft Punk',
        album: 'Alive 2007',
        duration: 350,
        coverUrl: '',
        audioUrl: 'yt://vid_daft_01',
        source: 'music',
      ),
      Track(
        id: 'vid_daft_02',
        title: 'Veridis Quo (Orchestral Cover)',
        artist: 'Daft Punk Tribute',
        album: 'Covers',
        duration: 340,
        coverUrl: '',
        audioUrl: 'yt://vid_daft_02',
        source: 'music',
      ),
      Track(
        id: 'vid_daft_03',
        title: 'Veridis Quo (Slowed + Reverb)',
        artist: 'Daft Punk',
        album: 'Remix',
        duration: 380,
        coverUrl: '',
        audioUrl: 'yt://vid_daft_03',
        source: 'youtube',
      ),
    ];

    final top3 = AudioProvider.selectTopGhostCompetitors(ghost, candidates);
    expect(top3.length, 3);
    expect(top3.map((t) => t.id).toSet().length, 3);
    // Le titre non pertinent est écarté hors du top 3
    expect(top3.any((t) => t.id == 'vid_other_01'), isFalse);
    // La version 'music' a bien été privilégiée sur le doublon vid_daft_01
    final liveEntry = top3.firstWhere((t) => t.id == 'vid_daft_01');
    expect(liveEntry.source, 'music');
  });

  testWidgets(
    'Sous-liste des 3 concurrents : affiche 3 choix quand aucun match auto exact et applique le choix utilisateur',
    (WidgetTester tester) async {
      final provider = AudioProvider();
      addTearDown(provider.dispose);

      provider.debugGhostCandidateOverride = (_) async => [
            Track(
              id: 'candVideo01',
              title: 'Veridis Quo (Live 2007)',
              artist: 'Daft Punk',
              album: 'Alive 2007',
              duration: 355,
              coverUrl: '',
              audioUrl: 'yt://candVideo01',
              source: 'music',
            ),
            Track(
              id: 'candVideo02',
              title: 'Veridis Quo (Remastered Edition)',
              artist: 'Daft Punk',
              album: 'Discovery Deluxe',
              duration: 346,
              coverUrl: '',
              audioUrl: 'yt://candVideo02',
              source: 'music',
            ),
            Track(
              id: 'candVideo03',
              title: 'Veridis Quo (Synthwave Version)',
              artist: 'Daft Punk',
              album: 'Single',
              duration: 330,
              coverUrl: '',
              audioUrl: 'yt://candVideo03',
              source: 'youtube',
            ),
            Track(
              id: 'candVideo04',
              title: 'Aerodynamic',
              artist: 'Daft Punk',
              album: 'Discovery',
              duration: 212,
              coverUrl: '',
              audioUrl: 'yt://candVideo04',
              source: 'music',
            ),
          ];

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: provider,
          child: const MaterialApp(
            home: MainLayout(initialHasSeenOnboarding: true),
          ),
        ),
      );
      await tester.pump();

      // Déclenche la lecture du ghost (aucun candidat ne matche exactement "Veridis Quo")
      late Future<void> playFuture;
      await tester.runAsync(() async {
        playFuture = provider.playTrack(ghost);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(); // Exécute addPostFrameCallback -> push de la route modale
      await tester.pump(); // Démarre l'animation d'ouverture de la bottom sheet
      await tester.pump(const Duration(milliseconds: 500)); // Termine l'animation

      // La feuille GhostCandidatePickerSheet doit s'afficher avec exactement 3 concurrents
      expect(find.byType(GhostCandidatePickerSheet), findsOneWidget);
      expect(find.text('3 CONCURRENTS PROPOSÉS'), findsOneWidget);
      expect(find.byKey(const ValueKey('ghost_competitor_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('ghost_competitor_2')), findsOneWidget);
      expect(find.byKey(const ValueKey('ghost_competitor_3')), findsOneWidget);
      expect(find.byKey(const ValueKey('ghost_competitor_4')), findsNothing);

      // L'utilisateur choisit explicitement "Veridis Quo (Remastered Edition)"
      final targetFinder = find.text('Veridis Quo (Remastered Edition)');
      await tester.ensureVisible(targetFinder);
      await tester.pump();
      await tester.tap(targetFinder);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() => playFuture);

      // Le morceau ghost a été orienté vers le choix de l'utilisateur tout en gardant son ID bibliothèque
      expect(provider.currentTrack, isNotNull);
      expect(provider.currentTrack!.id, ghost.id);
      expect(provider.currentTrack!.title, 'Veridis Quo (Remastered Edition)');
      expect(provider.currentTrack!.audioUrl, 'yt://candVideo02');
      expect(provider.currentTrack!.source, 'music');
    },
  );
}
