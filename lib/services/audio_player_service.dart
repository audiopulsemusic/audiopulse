import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import '../models/track.dart';
import '../utils/io_shim.dart';
import '../utils/platform_env.dart';
import 'local_artwork_service.dart';
import 'web/web_yt_iframe_engine.dart';

/// Clean, standard just_audio player service with granular telemetry logs.
/// On Web PWA (`kIsWeb`), routes `yt-iframe:<videoId>` URIs transparently
/// through the invisible YouTube IFrame Player engine (`WebYtIframeEngine`).
class AudioPlayerService {
  static bool enableAudioLogs = kDebugMode;
  static final RegExp _videoIdRegex = RegExp(r'^[a-zA-Z0-9_-]{11}$');

  final AudioPlayer _player = AudioPlayer();
  final WebYtIframeEngine _ytEngine = WebYtIframeEngine();

  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _playerStateController = StreamController<PlayerState>.broadcast();
  final _volumeController = StreamController<double>.broadcast();

  final List<StreamSubscription<dynamic>> _subscriptions = [];
  StreamSubscription<PlayerState>? _logSubscription;
  Future<void> _commandTail = Future<void>.value();
  bool _isDisposed = false;
  bool _hasWebActivePlaylist = false;
  bool _usingWebIframe = false;
  bool _hasWebIframeSource = false;

  AudioPlayerService() {
    _subscriptions.add(_player.positionStream.listen((pos) {
      if (!_usingWebIframe && !_isDisposed) _positionController.add(pos);
    }));
    _subscriptions.add(_player.durationStream.listen((dur) {
      if (!_usingWebIframe && !_isDisposed) _durationController.add(dur);
    }));
    _subscriptions.add(_player.playerStateStream.listen((state) {
      if (!_usingWebIframe && !_isDisposed) _playerStateController.add(state);
    }));
    _subscriptions.add(_player.volumeStream.listen((vol) {
      if (!_usingWebIframe && !_isDisposed) _volumeController.add(vol);
    }));

    if (kIsWeb) {
      _subscriptions.add(_ytEngine.positionStream.listen((pos) {
        if (_usingWebIframe && !_isDisposed) _positionController.add(pos);
      }));
      _subscriptions.add(_ytEngine.durationStream.listen((dur) {
        if (_usingWebIframe && !_isDisposed) _durationController.add(dur);
      }));
      _subscriptions.add(_ytEngine.playerStateStream.listen((state) {
        if (_usingWebIframe && !_isDisposed) _playerStateController.add(state);
      }));
      _subscriptions.add(_ytEngine.volumeStream.listen((vol) {
        if (_usingWebIframe && !_isDisposed) _volumeController.add(vol);
      }));
    }

    if (enableAudioLogs) {
      // Kept separate from the provider subscription and cancelled on dispose.
      _logSubscription = _playerStateController.stream.listen((state) {
        if (kDebugMode && enableAudioLogs) {
          debugPrint('[PlayerState] 🔄 État: ${state.processingState} | En lecture: ${state.playing}');
        }
      });
    }
  }

  AudioPlayer get player => _player;
  bool get isUsingWebIframe => _usingWebIframe;
  bool get hasActiveSource =>
      _usingWebIframe ? _hasWebIframeSource : _player.audioSource != null;
  ProcessingState get processingState =>
      _usingWebIframe ? _ytEngine.processingState : _player.processingState;

  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration?> get durationStream => _durationController.stream;
  Stream<PlayerState> get playerStateStream => _playerStateController.stream;
  Stream<double> get volumeStream => _volumeController.stream;

  Duration get currentPosition =>
      _usingWebIframe ? _ytEngine.currentPosition : _player.position;
  Duration? get duration =>
      _usingWebIframe ? _ytEngine.duration : _player.duration;
  bool get isPlaying => _usingWebIframe ? _ytEngine.isPlaying : _player.playing;

  static String? extractYtIframeVideoId(Uri uri) {
    if (uri.scheme != 'yt-iframe') return null;
    final raw = uri.path.isNotEmpty
        ? uri.path.replaceAll(RegExp(r'^/+'), '')
        : uri.host;
    return _videoIdRegex.hasMatch(raw) ? raw : null;
  }

  /// Serializes all mutations of the native player. A failed command does not
  /// poison the queue: later commands still run, while the original caller
  /// receives the original error.
  Future<T> _enqueue<T>(Future<T> Function() operation) {
    if (_isDisposed) {
      return Future<T>.error(StateError('AudioPlayerService is disposed'));
    }

    final completer = Completer<T>();
    final previous = _commandTail;
    _commandTail = previous.then<void>((_) async {
      if (_isDisposed) {
        completer.completeError(StateError('AudioPlayerService is disposed'));
        return;
      }
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  /// Loads [source] on [_player].
  ///
  /// Workaround for `just_audio` 0.10.x + `just_audio_web` 0.4.x:
  /// `AudioPlayer.setAudioSource` reuses an internal `ConcatenatingAudioSource`
  /// with a constant ID, while `Html5AudioPlayer.getAudioSource` caches players
  /// by ID without updating children. When `stop()` is skipped on Web (to keep
  /// Safari iOS's unlocked `<audio>` element alive across track transitions),
  /// subsequent `setAudioSource` calls replay the very first track's URI.
  /// Appending the new source and removing the previous entries updates the
  /// cached `ConcatenatingAudioSourcePlayer` in-place on the same `<audio>`
  /// element.
  Future<void> _loadSourceOnPlayer(AudioSource source) async {
    if (kIsWeb && _hasWebActivePlaylist && _player.audioSources.isNotEmpty) {
      final previousCount = _player.audioSources.length;
      await _player.addAudioSource(source);
      await _player.removeAudioSourceRange(0, previousCount);
      return;
    }
    await _player.setAudioSource(source);
    if (kIsWeb && _player.audioSources.isNotEmpty) {
      _hasWebActivePlaylist = true;
    }
  }

  Future<void> _setAudioSource(AudioSource source, {Track? track}) async {
    if (kIsWeb && source is UriAudioSource) {
      final videoId = extractYtIframeVideoId(source.uri);
      if (videoId != null) {
        if (!_usingWebIframe) {
          _usingWebIframe = true;
          try {
            await _player.stop();
          } catch (_) {}
          _hasWebActivePlaylist = false;
        }
        _hasWebIframeSource = false;
        await _ytEngine.loadVideo(videoId);
        _hasWebIframeSource = true;
        if (kDebugMode && enableAudioLogs && track != null) {
          final displayDur = track.duration > 0
              ? Duration(seconds: track.duration)
              : (_ytEngine.duration ?? Duration.zero);
          debugPrint('[AudioPlayer] 🎵 [4/4] IFrame prêt | Durée officielle: $displayDur (${track.duration}s)');
        }
        return;
      }
    }

    if (_usingWebIframe) {
      _usingWebIframe = false;
      _hasWebIframeSource = false;
      await _ytEngine.stop();
    }

    try {
      await _loadSourceOnPlayer(source);
    } catch (e) {
      if (kDebugMode && enableAudioLogs) {
        debugPrint('[AudioPlayer] ⚠️ setAudioSource standard failed: $e');
      }
      if (!kIsWeb && source is UriAudioSource && source.tag != null) {
        if (kDebugMode && enableAudioLogs) {
          debugPrint('[AudioPlayer] 🔄 Retry setAudioSource direct sans tag MediaItem...');
        }
        await _loadSourceOnPlayer(AudioSource.uri(source.uri));
      } else {
        rethrow;
      }
    }
    if (kDebugMode && enableAudioLogs && track != null) {
      final displayDur = track.duration > 0 ? Duration(seconds: track.duration) : (_player.duration ?? Duration.zero);
      debugPrint('[AudioPlayer] 🎵 [4/4] Moteur prêt | Durée officielle: $displayDur (${track.duration}s)');
    }
  }

  Future<void> setAudioSource(AudioSource source, {Track? track}) async {
    await _enqueue(() => _setAudioSource(source, track: track));
  }

  Future<void> _setAudioTrack(Track track, {String? url}) async {
    if (_usingWebIframe) {
      _usingWebIframe = false;
      _hasWebIframeSource = false;
      await _ytEngine.stop();
    }
    await _player.stop();
    _hasWebActivePlaylist = false;

    final mediaItem = MediaItem(
      id: track.id,
      album: track.album.isNotEmpty ? track.album : 'Single',
      title: track.title,
      artist: track.artist,
      artUri: LocalArtworkService.instance.resolveArtUri(
        track.coverUrl,
        localCoverPath: track.localCoverPath,
      ),
      duration: track.duration > 0 ? Duration(seconds: track.duration) : null,
    );

    final audioSourceUrl = url ?? (track.audioUrl.startsWith('http') || track.audioUrl.startsWith('/') ? track.audioUrl : null);
    if (audioSourceUrl == null || audioSourceUrl.isEmpty) {
      throw StateError('Aucune URL audio valide pour "${track.title}"');
    }
    if (audioSourceUrl.startsWith('yt://')) {
      throw FormatException('URL de flux audio non résolue ou invalide: $audioSourceUrl');
    }

    final isMobile = PlatformEnv.isMobileNative;
    if (!isMobile && (audioSourceUrl.startsWith('http://') || audioSourceUrl.startsWith('https://'))) {
      await _player.setUrl(audioSourceUrl);
    } else {
      final dynamic sourceTag = isMobile ? mediaItem : null;
      final AudioSource source;
      if (audioSourceUrl.startsWith('http://') || audioSourceUrl.startsWith('https://')) {
        source = AudioSource.uri(Uri.parse(audioSourceUrl), tag: sourceTag);
      } else {
        final cleanPath = audioSourceUrl.startsWith('file://')
            ? audioSourceUrl.replaceFirst('file://', '')
            : audioSourceUrl;
        if (!ioFileExistsSync(cleanPath)) {
          throw ioCreateFileSystemException('Fichier audio local introuvable ou vide', cleanPath);
        }
        source = AudioSource.file(cleanPath, tag: sourceTag);
      }
      await _player.setAudioSource(source);
    }

    if (kDebugMode && enableAudioLogs) {
      final displayDur = track.duration > 0 ? Duration(seconds: track.duration) : (_player.duration ?? Duration.zero);
      debugPrint('[AudioPlayer] 🎵 [4/4] Moteur prêt | Durée officielle: $displayDur (${track.duration}s)');
    }
  }

  Future<void> setAudioTrack(Track track, {String? url}) async {
    await _enqueue(() => _setAudioTrack(track, url: url));
  }

  Future<void> play() async {
    await _enqueue(() async {
      if (_usingWebIframe) {
        if (kDebugMode && enableAudioLogs) {
          debugPrint('[AudioPlayer] ▶️ IFrame play() (état actuel: ${_ytEngine.processingState})');
        }
        await _ytEngine.play();
        return;
      }
      if (kDebugMode && enableAudioLogs) {
        debugPrint('[AudioPlayer] ▶️ Commande play() envoyée (état actuel: ${_player.processingState})...');
      }
      // just_audio's play() future completes when playback stops or finishes,
      // not when the command has been dispatched. Waiting for it here would
      // block pause/seek/source changes behind the first track forever.
      unawaited(_player.play().catchError((error, stackTrace) {
        if (kDebugMode) debugPrint('[AudioPlayer] ❌ play() ERROR: $error');
      }));
      if (kDebugMode && enableAudioLogs) {
        debugPrint('[AudioPlayer] 🔊 Son actif !');
      }
    });
  }

  Future<void> pause() async {
    await _enqueue(() async {
      if (_usingWebIframe) {
        await _ytEngine.pause();
        return;
      }
      if (_player.processingState == ProcessingState.idle) return;
      await _player.pause();
    });
  }

  Future<void> seek(Duration position) async {
    await _enqueue(() async {
      if (_usingWebIframe) {
        if (!_hasWebIframeSource) return;
        await _ytEngine.seek(position);
        return;
      }
      if (_player.processingState == ProcessingState.idle || _player.duration == null || _player.duration == Duration.zero) {
        return;
      }
      await _player.seek(position);
    });
  }

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    await _enqueue(() async {
      if (kIsWeb) {
        await _ytEngine.setVolume(clamped);
      }
      await _player.setVolume(clamped);
    });
  }

  Future<void> stop() async {
    await _enqueue(() async {
      if (_usingWebIframe) {
        _hasWebIframeSource = false;
        await _ytEngine.stop();
        return;
      }
      _hasWebActivePlaylist = false;
      await _player.stop();
    });
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _logSubscription?.cancel();
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
    if (kIsWeb) {
      _ytEngine.dispose();
    }
    unawaited(_player.dispose());
    unawaited(_positionController.close());
    unawaited(_durationController.close());
    unawaited(_playerStateController.close());
    unawaited(_volumeController.close());
  }
}
