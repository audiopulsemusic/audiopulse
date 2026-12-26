import 'dart:io';

import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/services/database_service.dart';
import 'package:audiopulse_flutter/services/fetch/innertube/yt_innertube.dart';
import 'package:audiopulse_flutter/services/fetch/yt_stream_resolver.dart';
import 'package:audiopulse_flutter/services/local_artwork_service.dart';
import 'package:audiopulse_flutter/services/network/cancel_token.dart';
import 'package:audiopulse_flutter/theme/app_theme.dart';
import 'package:audiopulse_flutter/widgets/mini_player.dart';
import 'package:audiopulse_flutter/widgets/track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _CountingYtClient extends YtInnertubeClient {
  int manifestCalls = 0;

  _CountingYtClient() : super(httpClient: MockClient((_) async => http.Response('{}', 200)));

  @override
  Future<YtStreamManifest> getStreamManifest(
    String videoId, {
    List<YtClientProfile>? profiles,
    bool verifyStreamReachability = true,
    Duration timeout = const Duration(seconds: 10),
    CancelToken? cancelToken,
  }) async {
    manifestCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 25));
    return YtStreamManifest([
      YtStreamInfo(
        tag: 140,
        url: Uri.parse('https://rr1---sn.googlevideo.com/videoplayback?itag=140'),
        container: YtStreamContainer.mp4,
        totalBytes: 2500000,
        bitrateBps: 130000,
        isAudioOnly: true,
        clientId: 'VISIONOS',
      ),
    ]);
  }
}

class _CountingTrackTile extends StatelessWidget {
  final Track track;
  final VoidCallback onBuild;

  const _CountingTrackTile({required this.track, required this.onBuild});

  @override
  Widget build(BuildContext context) {
    onBuild();
    return TrackTile(track: track);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (MethodCall call) async {
        if (call.method == 'init') {
          return <String, dynamic>{'id': 'perf_test_player'};
        }
        return <String, dynamic>{};
      },
    );
  });

  group('Performance fast paths', () {
    test('YtStreamResolver caches YtStreamInfo and deduplicates concurrent requests', () async {
      final fakeClient = _CountingYtClient();
      final resolver = YtStreamResolver(ytClient: fakeClient);

      final concurrent = await Future.wait([
        resolver.getAudioStreamInfo('dQw4w9WgXcQ'),
        resolver.getAudioStreamInfo('dQw4w9WgXcQ'),
      ]);
      expect(concurrent[0], isNotNull);
      expect(concurrent[1], isNotNull);
      expect(fakeClient.manifestCalls, 1);

      final cachedAgain = await resolver.getAudioStreamInfo('dQw4w9WgXcQ');
      expect(cachedAgain?.url, concurrent[0]?.url);
      expect(fakeClient.manifestCalls, 1);

      resolver.clearCache();
      await resolver.getAudioStreamInfo('dQw4w9WgXcQ');
      expect(fakeClient.manifestCalls, 2);
    });

    test('LocalArtworkService indexes disk once and skips missing remote lookups in O(1)', () async {
      final tempDir = await Directory.systemTemp.createTemp('audiopulse_art_perf_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final service = LocalArtworkService(
        coversDir: tempDir,
        destinationValidator: (_) async {},
      );
      await service.initialize();
      expect(service.isIndexLoaded, isTrue);

      final missing = service.resolveLocalFileSync('https://example.com/not_cached.jpg');
      expect(missing, isNull);
    });

    test('DatabaseService.searchLocalTracks queries SQLite directly and sorts by priority', () async {
      final db = DatabaseService.instance;
      await db.clearAllData();

      await db.insertOrUpdateTrack(Track(
        id: 'sql_plain',
        title: 'Pulse Echo',
        artist: 'Zeta',
        album: 'Test',
        duration: 180,
        coverUrl: '',
        audioUrl: 'yt://sql_plain',
      ));
      await db.insertOrUpdateTrack(Track(
        id: 'sql_fav',
        title: 'Alpha Pulse',
        artist: 'Beta',
        album: 'Test',
        duration: 180,
        coverUrl: '',
        audioUrl: 'yt://sql_fav',
        isFavorite: true,
      ));
      await db.insertOrUpdateTrack(Track(
        id: 'sql_dl',
        title: 'Zeta Pulse',
        artist: 'Gamma',
        album: 'Test',
        duration: 180,
        coverUrl: '',
        audioUrl: 'yt://sql_dl',
        isDownloaded: true,
        localFilePath: '/non_existent_path_skipped_by_direct_sql.m4a',
      ));

      final results = await db.searchLocalTracks('pulse', limit: 10);
      expect(results.map((t) => t.id).toList(), ['sql_dl', 'sql_fav', 'sql_plain']);
    });

    testWidgets('positionNotifier updates MiniPlayer progress without rebuilding TrackTile',
        (WidgetTester tester) async {
      final provider = AudioProvider();
      addTearDown(provider.dispose);

      final track = Track(
        id: 'pos_iso_1',
        title: 'Isolation Track',
        artist: 'Perf Artist',
        coverUrl: '',
        duration: 100,
      );

      var tileBuilds = 0;

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: Column(
                children: [
                  _CountingTrackTile(
                    track: track,
                    onBuild: () => tileBuilds++,
                  ),
                  const MiniPlayer(),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final initialBuilds = tileBuilds;

      // Simulate 10 ticks of playback position updates via positionNotifier
      for (var sec = 1; sec <= 10; sec++) {
        provider.positionNotifier.value = Duration(seconds: sec);
        await tester.pump();
      }

      // Zero extra TrackTile rebuilds during position ticks
      expect(tileBuilds, initialBuilds);
    });
  });
}
