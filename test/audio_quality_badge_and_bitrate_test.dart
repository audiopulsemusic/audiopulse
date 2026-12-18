import 'dart:io';

import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/services/database_service.dart';
import 'package:audiopulse_flutter/services/fetch/innertube/yt_innertube.dart';
import 'package:audiopulse_flutter/services/fetch/yt_stream_resolver.dart';
import 'package:audiopulse_flutter/widgets/track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

YtStreamInfo _audioStream({
  required int tag,
  required YtStreamContainer container,
  required int kbps,
}) {
  return YtStreamInfo(
    tag: tag,
    url: Uri.parse('https://rr1---sn.googlevideo.com/videoplayback?itag=$tag'),
    container: container,
    totalBytes: 3500000,
    bitrateBps: kbps * 1000,
    isAudioOnly: true,
  );
}

YtStreamInfo _muxedStream({
  required int tag,
  required YtStreamContainer container,
  required int combinedVideoAndAudioKbps,
}) {
  return YtStreamInfo(
    tag: tag,
    url: Uri.parse(
      'https://rr1---sn.googlevideo.com/videoplayback?itag=$tag&ratebypass=yes',
    ),
    container: container,
    totalBytes: 12000000,
    bitrateBps: combinedVideoAndAudioKbps * 1000,
    isAudioOnly: false,
  );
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
        if (call.method == 'init') return <String, dynamic>{'id': 'quality_test'};
        return <String, dynamic>{};
      },
    );
  });

  group('True audio bitrate extraction & Studio pure-audio selection', () {
    test('extractTrueAudioBitrateKbps strips 360p video kbps from muxed itag 18 streams', () {
      final muxed18 = _muxedStream(
        tag: 18,
        container: YtStreamContainer.mp4,
        combinedVideoAndAudioKbps: 640, // 360p H.264 (~544k) + AAC (~96k)
      );
      final muxed22 = _muxedStream(
        tag: 22,
        container: YtStreamContainer.mp4,
        combinedVideoAndAudioKbps: 1850,
      );
      final pureM4a140 = _audioStream(
        tag: 140,
        container: YtStreamContainer.mp4,
        kbps: 130,
      );
      final pureOpus251 = _audioStream(
        tag: 251,
        container: YtStreamContainer.webm,
        kbps: 160,
      );
      final lowAac139 = _audioStream(
        tag: 139,
        container: YtStreamContainer.mp4,
        kbps: 48,
      );

      expect(YtStreamResolver.extractTrueAudioBitrateKbps(muxed18), 96);
      expect(YtStreamResolver.extractTrueAudioBitrateKbps(muxed22), 192);
      expect(YtStreamResolver.extractTrueAudioBitrateKbps(pureM4a140), 130);
      expect(YtStreamResolver.extractTrueAudioBitrateKbps(pureOpus251), 160);
      expect(YtStreamResolver.extractTrueAudioBitrateKbps(lowAac139), 48);
    });

    test('selectStudioAudioStreamForPlatform prefers pure audio over muxed video+audio', () {
      final muxed18 = _muxedStream(
        tag: 18,
        container: YtStreamContainer.mp4,
        combinedVideoAndAudioKbps: 620,
      );
      final pureM4a140 = _audioStream(
        tag: 140,
        container: YtStreamContainer.mp4,
        kbps: 130,
      );
      final pureOpus251 = _audioStream(
        tag: 251,
        container: YtStreamContainer.webm,
        kbps: 160,
      );

      final manifest = YtStreamManifest([muxed18, pureM4a140, pureOpus251]);

      // Android / Desktop picks highest pure audio (Itag 251 Opus 160 kbps)
      final androidChoice = YtStreamResolver.selectStudioAudioStreamForPlatform(
        manifest,
        isApple: false,
      );
      expect(androidChoice, same(pureOpus251));
      expect(YtStreamResolver.extractTrueAudioBitrateKbps(androidChoice!), 160);

      // Apple (iOS / macOS) picks pure MP4/M4A audio (Itag 140 AAC 130 kbps)
      final appleChoice = YtStreamResolver.selectStudioAudioStreamForPlatform(
        manifest,
        isApple: true,
      );
      expect(appleChoice, same(pureM4a140));
      expect(YtStreamResolver.extractTrueAudioBitrateKbps(appleChoice!), 130);

      // Fallback to muxed itag 18 only when no compatible pure audio stream exists
      final muxedOnlyManifest = YtStreamManifest([muxed18]);
      expect(
        YtStreamResolver.selectStudioAudioStreamForPlatform(muxedOnlyManifest, isApple: true),
        same(muxed18),
      );
    });
  });

  group('AudioQualityTier & TrackTile badge rendering (ECO / HQ / HI-FI)', () {
    test('classifies measured bitrates into unmeasured, ECO, HQ, and HI-FI', () {
      expect(AudioQualityTier.fromBitrate(0), AudioQualityTier.unmeasured);
      expect(AudioQualityTier.fromBitrate(48).badgeLabel, 'ECO');
      expect(AudioQualityTier.fromBitrate(70).badgeLabel, 'ECO');
      expect(AudioQualityTier.fromBitrate(96).badgeLabel, 'HQ');
      expect(AudioQualityTier.fromBitrate(120).badgeLabel, 'HQ');
      expect(AudioQualityTier.fromBitrate(130).badgeLabel, 'HI-FI');
      expect(AudioQualityTier.fromBitrate(160).badgeLabel, 'HI-FI');
    });

    testWidgets('TrackTile renders ECO, HQ, HI-FI badges and hides badge when unmeasured',
        (WidgetTester tester) async {
      final provider = AudioProvider();
      addTearDown(provider.dispose);

      Track buildTrack(String id, int bitrate) => Track(
            id: id,
            title: 'Title $id',
            artist: 'Artist $id',
            coverUrl: '',
            duration: 180,
            bitrate: bitrate,
          );

      await tester.pumpWidget(
        ChangeNotifierProvider<AudioProvider>.value(
          value: provider,
          child: MaterialApp(
            home: Scaffold(
              body: ListView(
                children: [
                  TrackTile(track: buildTrack('unmeasured', 0)),
                  TrackTile(track: buildTrack('eco', 64)),
                  TrackTile(track: buildTrack('hq', 96)),
                  TrackTile(track: buildTrack('hifi', 160)),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ECO'), findsOneWidget);
      expect(find.text('HQ'), findsOneWidget);
      expect(find.text('HI-FI'), findsOneWidget);
      expect(find.textContaining('kbps'), findsNothing);
    });
  });

  group('SQLite migration v10 -> v11 bitrate sanitization', () {
    test('resets unmeasured default 128 and video-inflated (>320) bitrates while keeping true downloads', () async {
      final dir = await Directory.systemTemp.createTemp('audiopulse_mig_v11_');
      addTearDown(() => dir.delete(recursive: true));
      final dbPath = p.join(dir.path, 'mig11.db');

      final db10 = await DatabaseService.instance.openForTesting(path: dbPath, version: 10);
      await db10.insert('tracks', {
        'id': 'unmeasured_128',
        'title': 'Legacy Default',
        'artist': 'A',
        'duration': 180,
        'coverUrl': '',
        'audioUrl': 'yt://1',
        'isDownloaded': 0,
        'bitrate': 128,
      });
      await db10.insert('tracks', {
        'id': 'inflated_stream',
        'title': 'Muxed Video Clip',
        'artist': 'B',
        'duration': 200,
        'coverUrl': '',
        'audioUrl': 'yt://2',
        'isDownloaded': 0,
        'bitrate': 580,
      });
      await db10.insert('tracks', {
        'id': 'inflated_download',
        'title': 'Downloaded Itag 18',
        'artist': 'C',
        'duration': 210,
        'coverUrl': '',
        'audioUrl': 'yt://3',
        'isDownloaded': 1,
        'bitrate': 540,
      });
      await db10.insert('tracks', {
        'id': 'studio_opus',
        'title': 'Pure Opus',
        'artist': 'D',
        'duration': 195,
        'coverUrl': '',
        'audioUrl': 'yt://4',
        'isDownloaded': 1,
        'bitrate': 160,
      });
      await db10.close();

      final db11 = await DatabaseService.instance.openForTesting(path: dbPath, version: 11);
      final rows = {
        for (final row in await db11.query('tracks'))
          row['id'] as String: row['bitrate'] as int,
      };
      await db11.close();

      expect(rows['unmeasured_128'], 0);
      expect(rows['inflated_stream'], 0);
      expect(rows['inflated_download'], 96);
      expect(rows['studio_opus'], 160);
    });
  });
}
