import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/theme/app_theme.dart';
import 'package:audiopulse_flutter/widgets/album_playlist_stage.dart';
import 'package:audiopulse_flutter/widgets/bottom_nav.dart';
import 'package:audiopulse_flutter/widgets/fullscreen_player.dart';
import 'package:audiopulse_flutter/widgets/track_actions_modal.dart';
import 'package:audiopulse_flutter/widgets/track_metadata_badges.dart';
import 'package:audiopulse_flutter/widgets/track_tile.dart';
import 'package:audiopulse_flutter/widgets/view_hero_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeUiAudioProvider extends AudioProvider {
  Track? fakeTrack;
  bool fakeLoadingStream = false;
  String fakeStreamStatus = '';
  Track? lastPlayedTrack;
  List<Track>? lastPlayedContext;

  @override
  Track? get currentTrack => fakeTrack ?? super.currentTrack;

  @override
  bool get isLoadingStream => fakeLoadingStream;

  @override
  String get streamStatusMessage => fakeStreamStatus;

  @override
  Future<void> playTrack(
    Track track, [
    List<Track>? playlistContext,
    bool autoOpen = true,
  ]) async {
    lastPlayedTrack = track;
    lastPlayedContext = playlistContext;
    fakeTrack = track;
    notifyListeners();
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
          return <String, dynamic>{'id': 'ui_consistency_player'};
        }
        if (call.method == 'load') {
          return <String, dynamic>{'duration': 180000000};
        }
        return <String, dynamic>{};
      },
    );
  });

  final explicitYtTrack = Track(
    id: 'ui_track_1',
    title: 'Neon Drift',
    artist: 'Synth Artist',
    album: 'Night Drive',
    coverUrl: '',
    duration: 215,
    bitrate: 160,
    source: 'youtube',
    isExplicit: true,
  );

  final secondTrack = Track(
    id: 'ui_track_2',
    title: 'Midnight Pulse',
    artist: 'Synth Artist',
    album: 'Night Drive',
    coverUrl: '',
    duration: 190,
    bitrate: 96,
    source: 'music',
    isExplicit: false,
  );

  testWidgets('TrackBadgesRow renders unified M/Y, neutral E, and measured quality badges across TrackTile, TrackActionsModal, and FullScreenPlayer',
      (WidgetTester tester) async {
    final provider = _FakeUiAudioProvider()
      ..fakeTrack = explicitYtTrack
      ..setIsFullPlayerOpen(true);
    addTearDown(provider.dispose);

    // 1. TrackTile
    await tester.pumpWidget(
      ChangeNotifierProvider<AudioProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(body: TrackTile(track: explicitYtTrack)),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(TrackBadgesRow), findsOneWidget);
    expect(find.text('Y'), findsOneWidget);
    expect(find.text('E'), findsOneWidget);
    expect(find.text('HI-FI'), findsOneWidget);

    // 2. TrackActionsModal (mobile bottom sheet)
    await tester.pumpWidget(
      ChangeNotifierProvider<AudioProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => TrackActionsModal.show(context, explicitYtTrack),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Y'), findsOneWidget);
    expect(find.text('E'), findsOneWidget);
    expect(find.text('HI-FI'), findsOneWidget);

    // Dismiss the bottom sheet before mounting FullScreenPlayer in the same test
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // 3. FullScreenPlayer displays TrackBadgesRow with neutral E badge and HI-FI badge
    await tester.pumpWidget(
      ChangeNotifierProvider<AudioProvider>.value(
        value: provider,
        child: MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.darkTheme,
          home: const FullScreenPlayer(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(TrackBadgesRow), findsOneWidget);
    expect(find.text('Y'), findsOneWidget);
    expect(find.text('E'), findsOneWidget);
    expect(find.text('HI-FI'), findsOneWidget);
  });

  testWidgets('AlbumPlaylistStage renders localTracks with Tout lire button and contextual close label',
      (WidgetTester tester) async {
    final provider = _FakeUiAudioProvider();
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AudioProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => AlbumPlaylistStage.showAsBottomSheet(
                  context,
                  localTracks: [explicitYtTrack, secondTrack],
                  title: 'Night Drive',
                  artist: 'Synth Artist',
                  genre: 'Album',
                ),
                child: const Text('Open Album'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Album'));
    await tester.pumpAndSettle();

    expect(find.text('Glisser vers le bas pour fermer'), findsOneWidget);
    expect(find.text('2 titres'), findsOneWidget);
    expect(find.text('Tout lire'), findsOneWidget);
    expect(find.text('Neon Drift'), findsOneWidget);
    expect(find.text('Midnight Pulse'), findsOneWidget);

    await tester.tap(find.text('Tout lire'));
    await tester.pumpAndSettle();
    expect(provider.lastPlayedTrack?.id, explicitYtTrack.id);
    expect(provider.lastPlayedContext?.length, 2);
  });

  testWidgets('BottomNavBar embeds MiniPlayer without status text and shows spinner in Play button while loading',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final provider = _FakeUiAudioProvider()
      ..fakeTrack = explicitYtTrack
      ..fakeLoadingStream = true
      ..fakeStreamStatus = 'Connexion au flux...';
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AudioProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(bottomNavigationBar: BottomNavBar()),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Neon Drift'), findsOneWidget);
    expect(find.text('Connexion au flux...'), findsNothing);
    expect(find.byTooltip('Consommation RAM actuelle'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('ViewHeroBanner renders without RenderFlex overflow at 360px width',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(14),
            child: ViewHeroBanner(
              tagIcon: LucideIcons.search,
              tagLabel: 'MOTEUR DE RECHERCHE UNIFIÉ TRÈS LONG',
              title: 'Recherche Musicale',
              subtitle: 'Explorez des millions de morceaux et discographies.',
              accentColor: AppTheme.accentCyan,
              secondaryColor: AppTheme.accentBlue,
              trailing: Text('En ligne & Stream'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Recherche Musicale'), findsOneWidget);
  });
}
