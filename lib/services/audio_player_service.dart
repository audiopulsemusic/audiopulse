import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import '../models/track.dart';
import '../utils/io_shim.dart';
import '../utils/platform_env.dart';
import 'local_artwork_service.dart';

/// Clean, standard just_audio player service with granular telemetry logs
class AudioPlayerService {
  static bool enableAudioLogs = kDebugMode;

  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<PlayerState>? _logSubscription;
  Future<void> _commandTail = Future<void>.value();
  bool _isDisposed = false;
  bool _hasWebActivePlaylist = false;

  AudioPlayerService() {
    if (enableAudioLogs) {
      // Kept separate from the provider subscription and cancelled on dispose.
      _logSubscription = _player.playerStateStream.listen((state) {
        if (kDebugMode && enableAudioLogs) {
          debugPrint('[PlayerState] 🔄 État: ${state.processingState} | En lecture: ${state.playing}');
        }
      });
    }
  }

  AudioPlayer get player => _player;

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<PlayerState> get playerStateStream => _player.playerStateStream;
  Stream<double> get volumeStream => _player.volumeStream;

  Duration get currentPosition => _player.position;
  Duration? get duration => _player.duration;
  bool get isPlaying => _player.playing;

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
    try {
      await _player.setAudioSource(source);
    } finally {
      if (kIsWeb && _player.audioSources.isNotEmpty) {
        _hasWebActivePlaylist = true;
      }
    }
  }

  Future<void> _setAudioSource(AudioSource source, {Track? track}) async {
    try {
      await _loadSourceOnPlayer(source);
    } catch (e) {
      if (kDebugMode && enableAudioLogs) {
        debugPrint('[AudioPlayer] ⚠️ setAudioSource standard failed: $e');
      }
      if (source is UriAudioSource && source.tag != null) {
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
      if (_player.processingState == ProcessingState.idle) return;
      await _player.pause();
    });
  }

  Future<void> seek(Duration position) async {
    await _enqueue(() async {
      if (_player.processingState == ProcessingState.idle || _player.duration == null || _player.duration == Duration.zero) {
        return;
      }
      await _player.seek(position);
    });
  }

  Future<void> setVolume(double volume) async {
    await _enqueue(() => _player.setVolume(volume.clamp(0.0, 1.0)));
  }

  Future<void> stop() async {
    await _enqueue(() async {
      _hasWebActivePlaylist = false;
      await _player.stop();
    });
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _logSubscription?.cancel();
    unawaited(_player.dispose());
  }
}
