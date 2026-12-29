import 'dart:async';

import 'package:just_audio/just_audio.dart';

/// No-op native stub for the Web invisible YouTube IFrame audio engine.
class WebYtIframeEngine {
  Stream<Duration> get positionStream => const Stream<Duration>.empty();
  Stream<Duration?> get durationStream => const Stream<Duration?>.empty();
  Stream<PlayerState> get playerStateStream => const Stream<PlayerState>.empty();
  Stream<double> get volumeStream => const Stream<double>.empty();

  Duration get currentPosition => Duration.zero;
  Duration? get duration => null;
  bool get isPlaying => false;
  ProcessingState get processingState => ProcessingState.idle;
  double get volume => 1.0;

  Future<void> loadVideo(String videoId, {Duration? initialPosition}) async {
    throw UnsupportedError('WebYtIframeEngine is only available on Web.');
  }

  Future<void> play() async {}
  Future<void> pause() async {}
  Future<void> seek(Duration position) async {}
  Future<void> setVolume(double volume) async {}
  Future<void> stop() async {}
  void dispose() {}
}
