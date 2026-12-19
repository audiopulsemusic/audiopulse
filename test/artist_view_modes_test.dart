import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:audiopulse_flutter/models/app_view.dart';
import 'package:audiopulse_flutter/models/artist.dart';
import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/services/database_service.dart';
import 'package:audiopulse_flutter/views/artist_view.dart';
import 'package:audiopulse_flutter/views/home_view.dart';
import 'package:audiopulse_flutter/views/search/artist_group_widgets.dart';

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
          return {'id': 'test_player_artist_modes'};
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

  List<Track> sampleArtistTracks() => List.generate(
        4,
        (i) => Track(
          id: 'lib_artist_track_$i',
          title: 'Morceau Libre ${i + 1}',
          artist: 'Daft Punk',
          artistId: 'artist_dp',
          artistAvatarUrl: 'https://example.com/daft_punk.jpg',
          album: 'Discovery',
          coverUrl: '',
          duration: 200 + i * 10,
          source: 'music',
        ),
      );

  testWidgets(
    'Onglet Artistes dans HomeView ouvre directement ArtistView sans accordéon inline',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final tracks = sampleArtistTracks();
      await tester.runAsync(() async {
        for (final t in tracks) {
          await DatabaseService.instance.insertOrUpdateTrack(t);
        }
      });

      final provider = AudioProvider();
      addTearDown(provider.dispose);
      await tester.runAsync(() => provider.libraryController.refresh());

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: provider,
          child: const MaterialApp(
            home: Scaffold(body: HomeView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Basculer sur le bouton Artistes (entre Morceaux et Albums)
      await tester.tap(find.textContaining('Artistes ('));
      await tester.pumpAndSettle();

      expect(find.text('Daft Punk'), findsOneWidget);
      expect(find.byTooltip('Ouvrir la page artiste'), findsNothing);

      // Tap sur l'artiste : navigue directement vers ArtistView en mode Bibliothèque
      await tester.tap(find.text('Daft Punk'));
      await tester.pump();

      expect(provider.activeAppView, AppView.artist);
      expect(provider.isArtistLibraryOnly, isTrue);
      expect(provider.artistReturnView, AppView.home);
      expect(provider.selectedArtist?.name, 'Daft Punk');
      expect(provider.selectedArtist?.tracks.length, greaterThanOrEqualTo(4));

      await tester.runAsync(() async {
        for (final t in tracks) {
          await DatabaseService.instance.deleteTrack(t.id);
        }
      });
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets(
    'ArtistView en mode Bibliothèque affiche les morceaux en premier sans données en ligne et retourne à la bibliothèque',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final tracks = sampleArtistTracks();
      final provider = AudioProvider();
      addTearDown(provider.dispose);

      provider.selectArtistAndNavigate(
        Artist(
          id: 'lib_artist_daft punk',
          name: 'Daft Punk',
          avatarUrl: '',
          bannerUrl: '',
          bio: '',
          tracks: tracks,
        ),
        libraryOnly: true,
        returnView: AppView.home,
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: provider,
          child: const MaterialApp(
            home: Scaffold(body: ArtistView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Retour à la bibliothèque'), findsOneWidget);
      expect(find.text('Retour à la recherche'), findsNothing);
      expect(find.text('MORCEAUX (4)'), findsOneWidget);
      // Tous les morceaux locaux sont visibles sans troncature à 3
      expect(find.text('Morceau Libre 1'), findsOneWidget);
      expect(find.text('Morceau Libre 4'), findsOneWidget);
      // Aucune section issue de la recherche en ligne
      expect(find.textContaining('SORTIES & ALBUMS OFFICIELS'), findsNothing);
      expect(find.textContaining('SINGLES'), findsNothing);
      expect(find.textContaining('PLAYLISTS OFFICIELLES'), findsNothing);
      expect(find.text('Voir tout'), findsNothing);

      // Le bouton Retour ramène bien vers la Bibliothèque
      await tester.tap(find.text('Retour à la bibliothèque'));
      await tester.pump();
      expect(provider.activeAppView, AppView.home);
    },
  );

  testWidgets(
    'ArtistGroupBlock transmet les morceaux à ArtistView en mode Recherche',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final tracks = sampleArtistTracks();
      final provider = AudioProvider();
      addTearDown(provider.dispose);
      provider.setActiveView(AppView.search);

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: provider,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ArtistGroupBlock(
                  artistName: 'Daft Punk',
                  artistId: 'artist_dp',
                  tracks: tracks,
                  onAlbumTap: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(
        find.descendant(
          of: find.byType(ArtistGroupHeader),
          matching: find.text('Daft Punk'),
        ),
      );
      await tester.pump();

      expect(provider.activeAppView, AppView.artist);
      expect(provider.isArtistLibraryOnly, isFalse);
      expect(provider.artistReturnView, AppView.search);
      expect(provider.selectedArtist?.tracks.length, 4);

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: provider,
          child: const MaterialApp(
            home: Scaffold(body: ArtistView()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Retour à la recherche'), findsOneWidget);
      expect(find.text('MORCEAUX POPULAIRES (4)'), findsOneWidget);
      expect(find.text('Voir tout'), findsOneWidget);

      // Laisse les timers simulés (retry/timeout 4s) de youtube_explode se terminer
      await tester.pump(const Duration(seconds: 5));
    },
  );
}
