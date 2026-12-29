import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

@JS('__apYtEngine')
external _ApYtEngineJs? get _apYtEngine;

extension type _ApYtEngineJs._(JSObject _) implements JSObject {
  external void setCallbacks(
    JSFunction onState,
    JSFunction onPosition,
    JSFunction onError,
  );
  external JSPromise<JSAny?> load(String videoId, double startSeconds);
  external void play();
  external void pause();
  external void seek(double seconds);
  external void setVolume(double volumePercent);
  external void stop();
  external void dispose();
}

/// Dart `js_interop` bridge wrapping `window.__apYtEngine` (`web/yt_iframe_engine.js`).
class WebYtIframeEngine {
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _playerStateController = StreamController<PlayerState>.broadcast();
  final _volumeController = StreamController<double>.broadcast();

  Duration _currentPosition = Duration.zero;
  Duration? _duration;
  bool _isPlaying = false;
  ProcessingState _processingState = ProcessingState.idle;
  double _volume = 1.0;
  bool _callbacksWired = false;
  bool _isDisposed = false;

  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration?> get durationStream => _durationController.stream;
  Stream<PlayerState> get playerStateStream => _playerStateController.stream;
  Stream<double> get volumeStream => _volumeController.stream;

  Duration get currentPosition => _currentPosition;
  Duration? get duration => _duration;
  bool get isPlaying => _isPlaying;
  ProcessingState get processingState => _processingState;
  double get volume => _volume;

  void _ensureCallbacks() {
    if (_callbacksWired || _isDisposed) return;
    final engine = _apYtEngine;
    if (engine == null) return;
    _callbacksWired = true;

    engine.setCallbacks(
      ((bool playing, int stateIndex, int durationMs) {
        if (_isDisposed) return;
        final mappedState = switch (stateIndex) {
          1 => ProcessingState.loading,
          2 => ProcessingState.buffering,
          3 => ProcessingState.ready,
          4 => ProcessingState.completed,
          _ => ProcessingState.idle,
        };
        final nextDuration =
            durationMs > 0 ? Duration(milliseconds: durationMs) : null;
        if (nextDuration != null && nextDuration != _duration) {
          _duration = nextDuration;
          _durationController.add(nextDuration);
        }
        _isPlaying = playing;
        _processingState = mappedState;
        _playerStateController.add(PlayerState(playing, mappedState));
      }).toJS,
      ((int positionMs) {
        if (_isDisposed) return;
        final nextPos = Duration(milliseconds: positionMs < 0 ? 0 : positionMs);
        _currentPosition = nextPos;
        _positionController.add(nextPos);
      }).toJS,
      ((int code, String message) {
        if (_isDisposed) return;
        if (kDebugMode) {
          debugPrint('[WebYtIframeEngine] ❌ YouTube error $code: $message');
        }
      }).toJS,
    );
  }

  Future<void> loadVideo(String videoId, {Duration? initialPosition}) async {
    if (_isDisposed) {
      throw StateError('WebYtIframeEngine is disposed');
    }
    final engine = _apYtEngine;
    if (engine == null) {
      throw StateError('window.__apYtEngine n\'est pas chargé.');
    }
    _ensureCallbacks();
    _currentPosition = initialPosition ?? Duration.zero;
    _duration = null;
    _positionController.add(_currentPosition);
    final startSeconds = (initialPosition?.inMilliseconds ?? 0) / 1000.0;
    await engine.load(videoId, startSeconds).toDart;
  }

  Future<void> play() async {
    if (_isDisposed) return;
    _ensureCallbacks();
    _apYtEngine?.play();
  }

  Future<void> pause() async {
    if (_isDisposed) return;
    _apYtEngine?.pause();
  }

  Future<void> seek(Duration position) async {
    if (_isDisposed) return;
    final clampedMs = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
    _currentPosition = Duration(milliseconds: clampedMs);
    _positionController.add(_currentPosition);
    _apYtEngine?.seek(clampedMs / 1000.0);
  }

  Future<void> setVolume(double volume) async {
    if (_isDisposed) return;
    _volume = volume.clamp(0.0, 1.0);
    _volumeController.add(_volume);
    _apYtEngine?.setVolume(_volume * 100.0);
  }

  Future<void> stop() async {
    if (_isDisposed) return;
    _isPlaying = false;
    _processingState = ProcessingState.idle;
    _currentPosition = Duration.zero;
    _apYtEngine?.stop();
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _apYtEngine?.dispose();
    unawaited(_positionController.close());
    unawaited(_durationController.close());
    unawaited(_playerStateController.close());
    unawaited(_volumeController.close());
  }
}
