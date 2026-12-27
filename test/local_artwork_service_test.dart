import 'dart:io';

import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/download_controller.dart';
import 'package:audiopulse_flutter/providers/library_controller.dart';
import 'package:audiopulse_flutter/services/audio_handler.dart';
import 'package:audiopulse_flutter/services/database_service.dart';
import 'package:audiopulse_flutter/services/local_artwork_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const jpegBytes = <int>[
    0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
    0xFF, 0xD9,
  ];
  const pngBytes = <int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  ];
  const webpBytes = <int>[
    0x52, 0x49, 0x46, 0x46, 0x24, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50,
  ];

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (MethodCall call) async {
        if (call.method == 'init') return <String, dynamic>{'id': 'art_test'};
        return <String, dynamic>{};
      },
    );
  });

  group('LocalArtworkService — validation & normalization', () {
    test('detects valid image magic bytes and rejects HTML/JSON payloads', () {
      expect(LocalArtworkService.detectImageExtension(jpegBytes), 'jpg');
      expect(LocalArtworkService.detectImageExtension(pngBytes), 'png');
      expect(LocalArtworkService.detectImageExtension(webpBytes), 'webp');
      expect(
        LocalArtworkService.detectImageExtension('<html>404</html>'.codeUnits),
        isNull,
      );
      expect(
        LocalArtworkService.detectImageExtension('{"error":true}'.codeUnits),
        isNull,
      );
    });

    test('normalizes GoogleUserContent and YouTube maxres URLs and preserves 4:3 detection', () {
      expect(
        LocalArtworkService.normalizeArtworkUrl(
          'https://lh3.googleusercontent.com/abc123=w120-h120-l90-rj',
        ),
        'https://lh3.googleusercontent.com/abc123=w544-h544-l90-rj',
      );
      final ytUrl = LocalArtworkService.normalizeArtworkUrl(
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg',
      );
      expect(ytUrl, 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg');
      expect(LocalArtworkService.isYoutubeLetterboxed(ytUrl), isTrue);
      expect(
        LocalArtworkService.isYoutubeLetterboxed('/covers/art_yt43_0123456789abcdef.jpg'),
        isTrue,
      );
    });
  });

  group('LocalArtworkService — atomic download, lookup & reference cleanup', () {
    late Directory tempCoversDir;

    setUp(() async {
      tempCoversDir = await Directory.systemTemp.createTemp('audiopulse_covers_');
    });

    tearDown(() async {
      if (await tempCoversDir.exists()) {
        await tempCoversDir.delete(recursive: true);
      }
    });

    test('downloads once for concurrent requests, resolves synchronously, and builds file:// artUri', () async {
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        await Future<void>.delayed(const Duration(milliseconds: 15));
        return http.Response.bytes(
          jpegBytes,
          200,
          headers: {'content-type': 'image/jpeg'},
        );
      });

      final service = LocalArtworkService(
        httpClient: client,
        coversDir: tempCoversDir,
        destinationValidator: (_) async {},
      );

      const url = 'https://lh3.googleusercontent.com/discovery_cover=w120-h120';
      final results = await Future.wait([
        service.downloadArtwork(url),
        service.downloadArtwork(url),
      ]);

      expect(httpCalls, 1);
      expect(results[0], isNotNull);
      expect(results[0], equals(results[1]));
      expect(File(results[0]!).existsSync(), isTrue);

      // Synchronous lookup works even when passing the un-normalized remote URL
      final resolved = service.resolveLocalFileSync(url);
      expect(resolved?.path, results[0]);

      final artUri = service.resolveArtUri(url);
      expect(artUri?.scheme, 'file');
      expect(artUri?.toFilePath(), results[0]);

      final androidArtUri = service.resolveArtUri(url, useAndroidContentUri: true);
      expect(androidArtUri?.scheme, 'content');
      expect(androidArtUri?.authority, LocalArtworkService.androidArtworkAuthority);
      expect(androidArtUri?.pathSegments.single, startsWith('art_'));
    });

    test('rejects non-image payloads without writing corrupt files to disk', () async {
      final client = MockClient((_) async {
        return http.Response(
          '<!DOCTYPE html><html>Error</html>',
          200,
          headers: {'content-type': 'text/html'},
        );
      });

      final service = LocalArtworkService(
        httpClient: client,
        coversDir: tempCoversDir,
        destinationValidator: (_) async {},
      );

      final saved = await service.downloadArtwork('https://example.com/bad.jpg');
      expect(saved, isNull);
      expect(tempCoversDir.listSync(), isEmpty);
    });

    test('keeps shared album cover while another downloaded track uses it, deletes when unreferenced', () async {
      final client = MockClient((_) async {
        return http.Response.bytes(
          pngBytes,
          200,
          headers: {'content-type': 'image/png'},
        );
      });

      final service = LocalArtworkService(
        httpClient: client,
        coversDir: tempCoversDir,
        destinationValidator: (_) async {},
      );

      const sharedCoverUrl = 'https://example.com/album_discovery.png';
      final coverPath = await service.downloadArtwork(sharedCoverUrl);
      expect(coverPath, isNotNull);

      final track2 = Track(
        id: 'dp_2',
        title: 'Aerodynamic',
        artist: 'Daft Punk',
        album: 'Discovery',
        coverUrl: sharedCoverUrl,
        localCoverPath: coverPath,
        localFilePath: '/tmp/dp_2.m4a',
        isDownloaded: true,
        duration: 212,
      );

      // Deleting track 1 must NOT delete the shared cover because track 2 is still downloaded
      await service.deleteIfUnreferenced(
        localCoverPath: coverPath,
        coverUrl: sharedCoverUrl,
        remainingDownloadedTracks: [track2],
      );
      expect(File(coverPath!).existsSync(), isTrue);

      // Once no downloaded track references it, the cover file is removed
      await service.deleteIfUnreferenced(
        localCoverPath: coverPath,
        coverUrl: sharedCoverUrl,
        remainingDownloadedTracks: const [],
      );
      expect(File(coverPath).existsSync(), isFalse);
    });
  });

  group('End-to-end DownloadController + SQLite v10 + Android Auto file:// artUri', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('audiopulse_e2e_art_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('persists localCoverPath on download, exposes file:// artUri, and self-heals missing cover files', () async {
      final db = DatabaseService.instance;
      await db.clearAllData();

      final audioFile = File('${tempDir.path}/track_1.m4a')
        ..writeAsBytesSync(<int>[0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70]);
      final coverFile = File('${tempDir.path}/art_0123456789abcdef.jpg')
        ..writeAsBytesSync(jpegBytes);

      final library = LibraryController(database: db);
      final downloader = DownloadController(
        library: library,
        fetchStream: (track, onProgress, onBitrate) async {
          onProgress?.call(1.0);
          onBitrate?.call(256);
          return audioFile.path;
        },
        fetchArtwork: (track) async => coverFile.path,
      );

      final track = Track(
        id: 'offline_art_1',
        title: 'Digital Love',
        artist: 'Daft Punk',
        album: 'Discovery',
        albumId: 'alb_disc',
        coverUrl: 'https://example.com/digital_love.jpg',
        audioUrl: 'yt://offline_art_1',
        duration: 301,
      );

      final downloaded = await downloader.download(track);
      expect(downloaded, isNotNull);
      expect(downloaded!.isDownloaded, isTrue);
      expect(downloaded.localFilePath, audioFile.path);
      expect(downloaded.localCoverPath, coverFile.path);
      expect(downloaded.effectiveCoverUrl, coverFile.path);

      // Verify SQLite round-trip
      final persisted = await db.getAllTracks();
      final fromDb = persisted.firstWhere((t) => t.id == 'offline_art_1');
      expect(fromDb.localCoverPath, coverFile.path);
      expect(fromDb.effectiveCoverUrl, coverFile.path);

      // Verify AudioPulseHandler serves file:// artUri for both track and album offline
      final player = AudioPlayer();
      addTearDown(player.dispose);
      final handler = AudioPulseHandler(player, database: db);

      final libItems = await handler.getChildren(AudioPulseHandler.libraryNodeId);
      final mediaItem = libItems.firstWhere(
        (item) => item.extras?['trackId'] == 'offline_art_1',
      );
      expect(mediaItem.artUri?.scheme, 'file');
      expect(mediaItem.artUri?.toFilePath(), coverFile.path);

      final albumItems = await handler.getChildren(AudioPulseHandler.albumsNodeId);
      final discAlbum = albumItems.firstWhere((a) => a.title == 'Discovery');
      expect(discAlbum.artUri?.scheme, 'file');
      expect(discAlbum.artUri?.toFilePath(), coverFile.path);

      // If only the cover file is deleted from disk, getAllTracks self-heals localCoverPath
      // while preserving the downloaded audio track!
      await coverFile.delete();
      final healedList = await db.getAllTracks();
      final healed = healedList.firstWhere((t) => t.id == 'offline_art_1');
      expect(healed.isDownloaded, isTrue);
      expect(healed.localFilePath, audioFile.path);
      expect(healed.localCoverPath, isNull);
      expect(healed.effectiveCoverUrl, 'https://example.com/digital_love.jpg');
    });
  });
}
