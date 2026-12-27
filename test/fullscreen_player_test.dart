import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/widgets/fullscreen_player.dart';

class TestAudioProvider extends AudioProvider {
  bool fakePlaying = false;
  Track? fakeTrack;
  Duration? lastSeekPosition;

  @override
  bool get isPlaying => fakePlaying;

  @override
  Track? get currentTrack => fakeTrack ?? super.currentTrack;

  @override
  Future<void> togglePlayPause() async {
    fakePlaying = !fakePlaying;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration position) async {
    lastSeekPosition = position;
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
      (MethodCall methodCall) async {
        if (methodCall.method == 'init') {
          return {'id': 'test_player_fullscreen'};
        }
        if (methodCall.method == 'load') {
          return {'duration': 218000000};
        }
        return <String, dynamic>{};
      },
    );
  });

  final testTrack = Track(
    id: 'test_fullscreen_track_1',
    title: 'Pulse Symphony',
    artist: 'AudioPulse Artist',
    album: 'Greatest Hits',
    coverUrl: '',
    duration: 200,
    bitrate: 160,
    source: 'music',
  );

  testWidgets('FullScreenPlayer album circle tap toggles play/pause and outer ring seeks',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final provider = TestAudioProvider();
    provider.fakeTrack = testTrack;
    provider.setIsFullPlayerOpen(true);

    await tester.pumpWidget(
      ChangeNotifierProvider<AudioProvider>.value(
        value: provider,
        child: const MaterialApp(
          home: FullScreenPlayer(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    // Verify player is open and displays track
    expect(find.byType(FullScreenPlayer), findsOneWidget);
    expect(find.byTooltip('Consommation RAM actuelle'), findsNothing);

    final initialPlayState = provider.isPlaying;

    // Find the single shared artwork inside the circular stage
    final centerFinder = find.byKey(const ValueKey('shared_player_artwork'));
    expect(centerFinder, findsOneWidget);

    // Tap directly on the center of the album circle (now hits the floating Play/Pause pill)
    await tester.tap(centerFinder, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 50));

    // Play/pause should have been toggled
    expect(provider.isPlaying, !initialPlayState);
    expect(provider.lastSeekPosition, isNull);

    // Tap again to toggle back
    await tester.tap(centerFinder, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 50));
    expect(provider.isPlaying, initialPlayState);
    expect(provider.lastSeekPosition, isNull);

    // Now tap on the outer scrubber ring (top edge above center)
    final centerOffset = tester.getCenter(centerFinder);
    final artworkRadius = tester.getSize(centerFinder).width / 2;
    // Tap at top of outer ring (outside artworkRadius)
    final ringOffset = Offset(centerOffset.dx, centerOffset.dy - artworkRadius - 8);
    await tester.tapAt(ringOffset);
    await tester.pump(const Duration(milliseconds: 50));

    // Scrubber tap should have triggered seek
    expect(provider.lastSeekPosition, isNotNull);

    provider.dispose();
  });

  testWidgets('FullScreenPlayer pan drag on scrubber ring seeks on release without lagging',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final provider = TestAudioProvider();
    provider.fakeTrack = testTrack;
    provider.setIsFullPlayerOpen(true);

    await tester.pumpWidget(
      ChangeNotifierProvider<AudioProvider>.value(
        value: provider,
        child: const MaterialApp(
          home: FullScreenPlayer(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final centerFinder = find.byKey(const ValueKey('shared_player_artwork'));
    final centerOffset = tester.getCenter(centerFinder);
    final artworkRadius = tester.getSize(centerFinder).width / 2;

    // Start gesture on outer ring (scrubber)
    final ringStart = Offset(centerOffset.dx, centerOffset.dy - artworkRadius - 8);
    final gesture = await tester.startGesture(ringStart);
    await tester.pump();

    // No seek on pan down
    expect(provider.lastSeekPosition, isNull);

    // Drag along the circular arc
    await gesture.moveTo(Offset(centerOffset.dx + artworkRadius + 8, centerOffset.dy));
    await tester.pump();

    // While dragging, no immediate audio.seek() to prevent playback stutter
    expect(provider.lastSeekPosition, isNull);

    // Release drag
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));

    // Seek is committed exactly once upon release
    expect(provider.lastSeekPosition, isNotNull);

    provider.dispose();
  });

  testWidgets('FullScreenPlayer has no chevron close button and closes on swipe down',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final provider = TestAudioProvider();
    provider.fakeTrack = testTrack;
    provider.setIsFullPlayerOpen(true);

    await tester.pumpWidget(
      ChangeNotifierProvider<AudioProvider>.value(
        value: provider,
        child: const MaterialApp(
          home: FullScreenPlayer(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    // Arrow button and top album title removed
    expect(find.byTooltip('Réduire le lecteur'), findsNothing);
    expect(find.text('Greatest Hits'), findsNothing);

    final handleFinder = find.byTooltip(
      'Glisser vers le bas, cliquer ou Échap pour réduire',
    );

    // Swipe down on the top handle closes the player
    await tester.drag(handleFinder, const Offset(0, 220));
    await tester.pumpAndSettle();

    expect(provider.isFullPlayerOpen, isFalse);

    // Reopen and verify Escape key closes (macOS/Desktop)
    provider.setIsFullPlayerOpen(true);
    await tester.pumpAndSettle();
    expect(provider.isFullPlayerOpen, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(provider.isFullPlayerOpen, isFalse);

    // Reopen and verify clicking the top handle bar closes (macOS/Desktop)
    provider.setIsFullPlayerOpen(true);
    await tester.pumpAndSettle();
    await tester.tap(handleFinder);
    await tester.pumpAndSettle();
    expect(provider.isFullPlayerOpen, isFalse);

    // Regression: mid-close AudioProvider notifications (e.g. playback/duration
    // updates) must NOT bounce FullScreenPlayer back open.
    provider.setIsFullPlayerOpen(true);
    await tester.pumpAndSettle();
    await tester.tap(handleFinder);
    expect(provider.isFullPlayerOpen, isFalse);
    await tester.pump(const Duration(milliseconds: 120));
    provider.notifyListeners();
    await tester.pump(const Duration(milliseconds: 120));
    provider.notifyListeners();
    await tester.pumpAndSettle();
    expect(provider.isFullPlayerOpen, isFalse);
    expect(find.byKey(const ValueKey('shared_player_artwork')), findsNothing);

    provider.dispose();
  });

  testWidgets('FullScreenPlayer switches to Album and Queue cleanly and keeps artwork intact on return',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final provider = TestAudioProvider();
    provider.fakeTrack = testTrack;
    provider.setIsFullPlayerOpen(true);

    await tester.pumpWidget(
      ChangeNotifierProvider<AudioProvider>.value(
        value: provider,
        child: const MaterialApp(
          home: FullScreenPlayer(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final artFinder = find.byKey(const ValueKey('shared_player_artwork'));
    expect(artFinder, findsOneWidget);

    // Click "File d'attente" -> smoothly scrolls to page 1 on pure black background
    await tester.tap(find.text("File d'attente"));
    await tester.pumpAndSettle();
    expect(find.text('Glisser vers le bas pour revenir au lecteur'), findsOneWidget);

    // Return to player (page 0) -> artwork, dial, and track are 100% intact
    await tester.tap(find.text('Glisser vers le bas pour revenir au lecteur'));
    await tester.pumpAndSettle();
    expect(artFinder, findsOneWidget);
    expect(find.text('Pulse Symphony'), findsOneWidget);

    // Click "Album" -> opens Album stage on pure black background
    await tester.tap(find.text('Album'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Glisser vers le bas pour revenir au lecteur'), findsOneWidget);

    provider.dispose();
  });
}
