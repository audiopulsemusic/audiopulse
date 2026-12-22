import 'dart:io';

import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/services/database_service.dart';
import 'package:audiopulse_flutter/services/library_csv_service.dart';
import 'package:audiopulse_flutter/services/library_sync_service.dart';
import 'package:audiopulse_flutter/theme/app_theme.dart';
import 'package:audiopulse_flutter/views/queue_import_view.dart';
import 'package:audiopulse_flutter/widgets/album_playlist_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RecordingAudioProvider extends AudioProvider {
  List<Track> batchDownloadedTracks = [];
  Track? fakeTrack;

  @override
  Track? get currentTrack => fakeTrack ?? super.currentTrack;

  @override
  Future<int> downloadTracksBatch(
    List<Track> tracks, {
    String? albumTitle,
    String? coverUrl,
  }) async {
    batchDownloadedTracks = List.from(tracks);
    for (final track in tracks) {
      await libraryController.upsertTrack(
        track.copyWith(
          isDownloaded: true,
          localFilePath: '/tmp/fake_${track.id}.m4a',
        ),
      );
    }
    notifyListeners();
    return tracks.length;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await DatabaseService.instance.database;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (MethodCall call) async {
        if (call.method == 'init') {
          return <String, dynamic>{'id': 'csv_album_test_player'};
        }
        return <String, dynamic>{};
      },
    );
  });

  group('LibraryCsvService — ultra-light CSV export & OWASP-hardened import', () {
    test('round-trips RFC 4180 escaping, protects against CSV formula injection, and restores both YouTube ID and Apple Music fallback tracks', () async {
      await DatabaseService.instance.clearAllData();

      final ytTrack = Track(
        id: 'dX3k_QDnzHE',
        title: 'Midnight, "City"',
        artist: 'M83',
        album: "Hurry Up, We're Dreaming",
        duration: 243,
        coverUrl: 'https://i.ytimg.com/vi/dX3k_QDnzHE/hqdefault.jpg',
        audioUrl: 'yt://dX3k_QDnzHE',
        source: 'music',
      );
      final formulaTrack = Track(
        id: 'local_trk_formula',
        title: '=CMD("evil")',
        artist: 'Artist;One',
        album: 'Single',
        duration: 195,
        coverUrl: '',
        audioUrl: '',
        source: 'apple_import',
      );

      final csv = LibraryCsvService.encodeTracksToCsv([ytTrack, formulaTrack]);

      // Ultra-light payload & formula injection neutralized with leading quote
      expect(csv.length, lessThan(220));
      expect(csv.contains("'=CMD"), isTrue);

      final releases = LibraryCsvService.parseCsvToSyncReleases(csv);
      expect(releases.length, 2);

      await LibrarySyncService.instance.syncReleases(
        releases,
        onProgress: (_, _, _) {},
      );

      final restored = await DatabaseService.instance.getAllTracks();
      final restoredYt = restored.firstWhere((t) => t.id == 'dX3k_QDnzHE');
      expect(restoredYt.title, 'Midnight, "City"');
      expect(restoredYt.source, 'music');
      expect(restoredYt.audioUrl, 'yt://dX3k_QDnzHE');

      final restoredFormula =
          restored.firstWhere((t) => t.title == '=CMD("evil")');
      expect(restoredFormula.artist, 'Artist;One');
      expect(restoredFormula.source, 'apple_import');
    });

    test('parses European semicolon CSV with BOM and rejects oversized payloads (>2 Mo)', () {
      const euroCsv =
          '\uFEFFTitre;Artiste;Album;Durée\nOne More Time;Daft Punk;Discovery;320\n';
      final releases = LibraryCsvService.parseCsvToSyncReleases(euroCsv);
      expect(releases, ['One More Time|||Daft Punk|||Discovery|||320||||||apple_import']);

      final oversized = 'a,b\n' * (LibraryCsvService.maxCsvBytes ~/ 3);
      expect(
        () => LibraryCsvService.parseCsvToSyncReleases(oversized),
        throwsFormatException,
      );
    });

    test('cleans collaborative artist names with X / x without altering trailing X', () async {
      await LibrarySyncService.instance.syncReleases(
        const [
          'Track One|||Ninho X Niska|||Album A|||200||||||apple_import',
          'Track Two|||Lil Uzi Vert x Future|||Album B|||210||||||apple_import',
          'Old Town Road|||Lil Nas X|||7 EP|||157||||||apple_import',
        ],
        onProgress: (_, _, _) {},
      );

      final all = await DatabaseService.instance.getAllTracks();
      expect(all.firstWhere((t) => t.title == 'Track One').artist, 'Ninho');
      expect(all.firstWhere((t) => t.title == 'Track Two').artist, 'Lil Uzi Vert');
      expect(all.firstWhere((t) => t.title == 'Old Town Road').artist, 'Lil Nas X');
    });
  });

  group('AlbumPlaylistStage Tout télécharger & AppTheme.bottomDockClearance', () {
    testWidgets('renders Tout lire and Tout télécharger side by side cleanly at 360px and updates to Téléchargé',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final provider = _RecordingAudioProvider();
      addTearDown(provider.dispose);

      final albumTracks = [
        Track(
          id: 'alb_dl_1',
          title: 'Track One',
          artist: 'Artist',
          album: 'LP',
          coverUrl: '',
          duration: 180,
        ),
        Track(
          id: 'alb_dl_2',
          title: 'Track Two',
          artist: 'Artist',
          album: 'LP',
          coverUrl: '',
          duration: 210,
        ),
      ];

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: AlbumPlaylistStage(
                title: 'LP',
                artist: 'Artist',
                coverUrl: '',
                localTracks: albumTracks,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Tout lire'), findsOneWidget);
      expect(find.text('Tout télécharger'), findsOneWidget);

      await tester.tap(find.text('Tout télécharger'));
      await tester.pump();
      expect(provider.batchDownloadedTracks.length, 2);

      // Simulate completion of the real SQLite FFI upsert in runAsync so fakeAsync doesn't stall SQLite isolate callbacks.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      await tester.runAsync(() async {
        for (final t in albumTracks) {
          await provider.libraryController.upsertTrack(
            t.copyWith(isDownloaded: true, localFilePath: '/tmp/fake_${t.id}.m4a'),
          );
        }
        provider.notifyListeners();
      });
      await tester.pumpAndSettle();

      expect(find.text('Téléchargé'), findsOneWidget);
    });

    testWidgets('QueueImportView shows CSV actions without RenderFlex overflow and uses larger bottomDockClearance when a track is active',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final provider = _RecordingAudioProvider();
      addTearDown(provider.dispose);

      double clearanceWithoutTrack = 0;
      double clearanceWithTrack = 0;

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Builder(
              builder: (context) {
                clearanceWithoutTrack =
                    AppTheme.bottomDockClearance(context, hasTrack: false);
                clearanceWithTrack =
                    AppTheme.bottomDockClearance(context, hasTrack: true);
                return const QueueImportView();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Importer un fichier CSV'), findsOneWidget);
      expect(find.text('Exporter ma bibliothèque (CSV)'), findsOneWidget);
      expect(find.text('Bibliothèque en fichier CSV'), findsOneWidget);
      if (Platform.isIOS || Platform.isMacOS) {
        expect(find.text('Importer depuis Apple Music'), findsOneWidget);
      } else {
        expect(find.text('Importer depuis Apple Music'), findsNothing);
      }
      expect(clearanceWithTrack, greaterThan(clearanceWithoutTrack));
    });
  });
}
