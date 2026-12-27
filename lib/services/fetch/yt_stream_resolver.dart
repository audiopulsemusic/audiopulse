// just_audio exposes the custom stream source API as experimental; this
// resolver intentionally uses it for controlled HTTP streaming.
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../models/track.dart';
import '../../utils/io_compat.dart';
import '../../utils/platform_env.dart';
import '../database_service.dart';
import '../network/cancel_token.dart';
import '../network/network_exception.dart';
import '../network/network_guard.dart';
import '../network/url_security_policy.dart';
import '../network/web_proxy_config.dart';
import '../web/web_offline_media_store.dart';
import 'innertube/yt_innertube.dart';
import 'yt_utils.dart';

/// Source audio personnalisée servant les flux YouTube via le moteur InnerTube autonome
/// Évite tout problème d'incompatibilité de headers, cookies ou format AVPlayer natif
class YouTubeAudioSource extends StreamAudioSource {
  final YtStreamInfo streamInfo;
  final http.Client httpClient;
  final Duration retryInterval;
  static const int maxRangeChunkBytes = 256 * 1024;
  static const int maxChunkRetries = NetworkGuard.defaultMaxAttempts;

  @visibleForTesting
  static ({int start, int endExclusive}) calculateRange(
    int start,
    int requestedEndExclusive,
    int totalSize,
  ) {
    if (totalSize <= 0 ||
        start < 0 ||
        requestedEndExclusive < start ||
        requestedEndExclusive > totalSize) {
      throw RangeError('Audio range [$start, $requestedEndExclusive) hors limites ($totalSize).');
    }
    return (
      start: start,
      endExclusive: math.min(requestedEndExclusive, start + maxRangeChunkBytes),
    );
  }

  Stream<List<int>> _createChunkedStream(int start, int endExclusive) async* {
    final totalSize = streamInfo.totalBytes;
    var cursor = start;
    var chunkRetries = 0;

    while (cursor < endExclusive) {
      final subRange = calculateRange(cursor, endExclusive, totalSize);
      final request = http.Request('GET', streamInfo.url)
        ..followRedirects = true
        ..headers['Range'] = 'bytes=${subRange.start}-${subRange.endExclusive - 1}'
        ..headers['User-Agent'] = BrowserHttpClient.userAgentFor(streamInfo.url)
        ..headers['Accept'] = '*/*';

      try {
        final http.StreamedResponse response;
        try {
          response = await httpClient.send(request).timeout(const Duration(seconds: 20));
        } on TimeoutException {
          throw const NetworkTimeoutException();
        } on SocketException catch (e) {
          throw NetworkUnavailableException(e.message);
        } on http.ClientException catch (e) {
          throw NetworkUnavailableException(e.message);
        }

        if (kDebugMode && cursor == start && chunkRetries == 0) {
          debugPrint('━━━━━━━━━━━━━━━━ [YOUTUBE HTTP RESPONSE] ━━━━━━━━━━━━━━━━');
          debugPrint('Request Range: bytes=${subRange.start}-${subRange.endExclusive - 1}');
          debugPrint('Status: ${response.statusCode}');
          response.headers.forEach((key, value) {
            debugPrint('  $key: $value');
          });
          debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
        }

        if (response.statusCode != 206 && response.statusCode != 200) {
          await response.stream.drain<void>().catchError((_) {});
          throw HttpException(
            'Erreur HTTP ${response.statusCode} lors de la lecture du flux YouTube',
            uri: streamInfo.url,
          );
        }

        var receivedInSubRange = 0;
        try {
          await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
            receivedInSubRange += chunk.length;
            cursor += chunk.length;
            yield chunk;
          }
        } on TimeoutException {
          throw const NetworkTimeoutException();
        } on SocketException catch (e) {
          throw NetworkUnavailableException(e.message);
        } on http.ClientException catch (e) {
          throw NetworkUnavailableException(e.message);
        }

        if (receivedInSubRange <= 0) {
          throw HttpException(
            'Flux audio YouTube interrompu prématurément à l\'octet $cursor',
            uri: streamInfo.url,
          );
        }
        chunkRetries = 0;
      } catch (e) {
        if (NetworkGuard.isTransient(e) && chunkRetries < maxChunkRetries) {
          chunkRetries++;
          if (kDebugMode) {
            debugPrint(
              '[YouTubeAudioSource] 🔄 Retry bloc ($chunkRetries/$maxChunkRetries) dans ${retryInterval.inMilliseconds}ms à l\'octet $cursor ($e)',
            );
          }
          await Future<void>.delayed(retryInterval);
          continue;
        }
        if (e is HttpException) rethrow;
        throw HttpException(
          'Impossible de récupérer le flux audio YouTube: $e',
          uri: streamInfo.url,
        );
      }
    }
  }

  YouTubeAudioSource({
    required this.streamInfo,
    required this.httpClient,
    this.retryInterval = NetworkGuard.defaultRetryInterval,
    super.tag,
  });

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final totalSize = streamInfo.totalBytes;
    final rangeStart = start ?? 0;
    final requestedEndExclusive = end ?? totalSize;

    if (kDebugMode) {
      debugPrint('[YouTubeAudioSource] 🎧 AVPlayer demande les octets: $rangeStart - $requestedEndExclusive (Total: $totalSize)');
    }

    if (totalSize <= 0 ||
        rangeStart < 0 ||
        requestedEndExclusive < rangeStart ||
        requestedEndExclusive > totalSize) {
      if (kDebugMode) debugPrint('[YouTubeAudioSource] ❌ AVPlayer a demandé une plage invalide !');
      throw RangeError('Audio range [$rangeStart, $requestedEndExclusive) hors limites ($totalSize).');
    }

    // Important pour AVPlayer (macOS/iOS) et ExoPlayer : contentLength DOIT
    // correspondre exactement à la plage demandée par le lecteur natif, tandis
    // que _createChunkedStream découpe en sous-requêtes HTTP de 256 Kio côté CDN.
    final rangeLength = requestedEndExclusive - rangeStart;

    return StreamAudioResponse(
      rangeRequestsSupported: true,
      sourceLength: totalSize,
      contentLength: rangeLength,
      offset: rangeStart,
      stream: _createChunkedStream(rangeStart, requestedEndExclusive),
      contentType: streamInfo.container == YtStreamContainer.mp4 ? 'audio/mp4' : 'audio/webm',
    );
  }
}

/// Specialized service for audio stream URL resolution and downloading
class YtStreamResolver {
  final YtInnertubeClient _ytClient;
  final BrowserHttpClient _browserClient;

  // Stream URL & StreamInfo cache (with expiration to avoid serving expired signed URLs)
  final Map<String, String> _resolvedStreamUrls = {};
  final Map<String, DateTime> _resolvedStreamTimes = {};
  final Map<String, Future<String?>> _resolvedInFlight = {};
  final Map<String, ({YtStreamInfo info, DateTime cachedAt})> _streamInfoCache = {};
  final Map<String, Future<YtStreamInfo?>> _streamInfoInFlight = {};
  Future<Directory?>? _downloadsDirFuture;
  static const Duration _streamUrlTtl = Duration(minutes: 30);
  static const int _streamUrlCacheMax = 200;

  // Download safeguards: global concurrency limit, size ceiling, and name bound.
  static const int _maxConcurrentDownloads = 3;
  static const int _maxDownloadBytes = 200 * 1024 * 1024; // 200 MB
  static const int _maxNamePartLength = 40;
  final Set<String> _activeTrackDownloads = {};
  int _activeDownloads = 0;
  final Queue<Completer<void>> _downloadWaiters = Queue();

  bool get _isApple => !kIsWeb && (Platform.isMacOS || Platform.isIOS);

  /// Selects a lightweight pure audio stream first so weak connections do not
  /// waste 3x-5x bandwidth downloading invisible 360p H.264 video (`itag 18`).
  /// Falls back to muxed MP4 (`ratebypass=yes`) only when pure audio is absent
  /// or when [safeMode] is explicitly requested.
  YtStreamInfo? _selectPlatformAudioStream(YtStreamManifest manifest, {bool safeMode = false}) {
    if (safeMode) {
      final ratebypassStreams = manifest.muxed.where(
        (stream) =>
            (stream.tag == 18 || stream.url.toString().contains('ratebypass=yes')) &&
            stream.container == YtStreamContainer.mp4,
      );
      if (ratebypassStreams.isNotEmpty) {
        return ratebypassStreams.first;
      }
      if (manifest.muxed.isNotEmpty) return manifest.muxed.withHighestBitrate();
    }

    if (_isApple) {
      // 1. Priorité : Audio pur MP4 / AAC (~128 kbps, 3x-5x plus léger que tag 18)
      final mp4AudioOnly = manifest.audioOnly.where(
        (stream) => stream.container == YtStreamContainer.mp4,
      );
      if (mp4AudioOnly.isNotEmpty) {
        return mp4AudioOnly.withHighestBitrate();
      }

      // 2. Si aucun MP4 audio pur, meilleur flux audio pur (ex: Opus/WebM)
      final anyAudio = manifest.audioOnly;
      if (anyAudio.isNotEmpty) {
        return anyAudio.withHighestBitrate();
      }

      // 3. Fallback : Flux muxé (vidéo + audio)
      final ratebypassStreams = manifest.muxed.where(
        (stream) =>
            (stream.tag == 18 || stream.url.toString().contains('ratebypass=yes')) &&
            stream.container == YtStreamContainer.mp4,
      );
      if (ratebypassStreams.isNotEmpty) {
        return ratebypassStreams.first;
      }
      if (manifest.muxed.isNotEmpty) {
        return manifest.muxed.withHighestBitrate();
      }

      return null;
    }

    // Android, Web, Desktop non-Apple : Audio pur avec le plus haut bitrate
    final audioStreams = manifest.audioOnly;
    if (audioStreams.isNotEmpty) {
      return audioStreams.withHighestBitrate();
    }

    final ratebypassStreams = manifest.muxed.where(
      (stream) =>
          (stream.tag == 18 || stream.url.toString().contains('ratebypass=yes')) &&
          stream.container == YtStreamContainer.mp4,
    );
    if (ratebypassStreams.isNotEmpty) {
      return ratebypassStreams.first;
    }
    if (manifest.muxed.isNotEmpty) {
      return manifest.muxed.withHighestBitrate();
    }

    return null;
  }

  /// Extracts the true audio-only bitrate (in kbps) of a YouTube [YtStreamInfo].
  ///
  /// For muxed containers (video + audio like `itag 18`),
  /// `streamInfo.bitrateKbps` reports the combined H.264 video + AAC audio bitrate
  /// (often 350–700 kbps). This helper strips the video component and returns
  /// the genuine audio track bitrate.
  static int extractTrueAudioBitrateKbps(YtStreamInfo streamInfo) =>
      streamInfo.trueAudioBitrateKbps;

  /// Selects the highest-quality pure audio stream for offline Studio downloads,
  /// avoiding unnecessary 360p video tracks on disk. Falls back to muxed MP4
  /// only when no compatible pure audio stream is present in the manifest.
  @visibleForTesting
  static YtStreamInfo? selectStudioAudioStreamForPlatform(
    YtStreamManifest manifest, {
    required bool isApple,
  }) {
    if (isApple) {
      // 1. Pure MP4/M4A audio (Itag 140 ~130 kbps / Itag 141 ~256 kbps AAC-LC)
      final mp4AudioOnly = manifest.audioOnly.where(
        (stream) => stream.container == YtStreamContainer.mp4,
      );
      if (mp4AudioOnly.isNotEmpty) {
        return mp4AudioOnly.withHighestBitrate();
      }
      // 2. Fallback muxed MP4 only if pure M4A is unavailable
      return _selectMuxedFallbackStream(manifest);
    }

    // Android, Linux, Windows, Web: Pure audio with highest bitrate (Itag 251 Opus ~160 kbps)
    final audioStreams = manifest.audioOnly;
    if (audioStreams.isNotEmpty) {
      return audioStreams.withHighestBitrate();
    }

    return _selectMuxedFallbackStream(manifest);
  }

  static YtStreamInfo? _selectMuxedFallbackStream(YtStreamManifest manifest) {
    final ratebypass = manifest.muxed.where(
      (stream) =>
          (stream.tag == 18 || stream.url.toString().contains('ratebypass=yes')) &&
          stream.container == YtStreamContainer.mp4,
    );
    if (ratebypass.isNotEmpty) {
      return ratebypass.first;
    }
    final muxedMp4 = manifest.muxed.where(
      (stream) => stream.container == YtStreamContainer.mp4,
    );
    if (muxedMp4.isNotEmpty) {
      return muxedMp4.withHighestBitrate();
    }
    if (manifest.muxed.isNotEmpty) {
      return manifest.muxed.withHighestBitrate();
    }
    return null;
  }

  YtStreamInfo? _selectStudioAudioStream(YtStreamManifest manifest) =>
      selectStudioAudioStreamForPlatform(manifest, isApple: _isApple);

  YtStreamResolver({
    YtInnertubeClient? ytClient,
    BrowserHttpClient? browserClient,
    http.Client? mediaHttpClient,
  })  : _browserClient = browserClient ?? (mediaHttpClient is BrowserHttpClient ? mediaHttpClient : BrowserHttpClient()),
        _ytClient = ytClient ?? YtInnertubeClient();

  Future<void> _acquireDownloadSlot() async {
    if (_activeDownloads < _maxConcurrentDownloads) {
      _activeDownloads++;
      return;
    }
    final completer = Completer<void>();
    _downloadWaiters.add(completer);
    await completer.future;
  }

  void _releaseDownloadSlot() {
    if (_downloadWaiters.isNotEmpty) {
      final next = _downloadWaiters.removeFirst();
      next.complete();
    } else {
      _activeDownloads--;
    }
  }

  void clearCache() {
    _resolvedStreamUrls.clear();
    _resolvedStreamTimes.clear();
    _resolvedInFlight.clear();
    _streamInfoCache.clear();
    _streamInfoInFlight.clear();
  }

  void evictCachedStream(String videoId) {
    _resolvedStreamUrls.remove(videoId);
    _resolvedStreamTimes.remove(videoId);
    _streamInfoCache.remove(videoId);
  }

  /// Returns true only for HTTPS URLs whose host is not a local/private/internal
  /// address, to mitigate SSRF and traffic-in-cleartext risks.
  static bool isSafeStreamUrl(String url) {
    return UrlSecurityPolicy.isSafePublicHttps(url);
  }

  /// Résout l'identifiant YouTube d'un morceau
  Future<String?> resolveVideoId(Track track, {CancelToken? cancelToken}) async {
    cancelToken?.throwIfCancelled();
    // Les morceaux ghost doivent être résolus strictement sur
    // "artiste" "morceau" "album", jamais par repli vidéo sans album.
    if (track.source == 'apple_import') {
      return null;
    }

    final rawUrl = track.audioUrl.trim();

    if (rawUrl.startsWith('yt://')) {
      final queryOrId = rawUrl.substring(5).trim();
      if (RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(queryOrId)) {
        return queryOrId;
      }
    }

    if (RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(track.id)) {
      return track.id;
    }

    final query = '${track.artist} ${track.title}'.trim();
    try {
      final results = await _ytClient
          .searchVideos(query, limit: 15, cancelToken: cancelToken)
          .timeout(const Duration(seconds: 15));
      if (results.isNotEmpty) {
        final targetTitle = track.title.toLowerCase().trim();

        bool isPureAudio(YtVideoItem v) {
          final titleLower = v.title.toLowerCase();
          final isVideoClip = titleLower.contains('official music video') ||
              titleLower.contains('official video') ||
              titleLower.contains('music video') ||
              titleLower.contains('clip officiel') ||
              titleLower.contains('short film');
          final isTopic = v.author.toLowerCase().endsWith('- topic') || v.author.toLowerCase().contains('topic');
          final isAudioTagged = titleLower.contains('official audio') || titleLower.contains('(audio)') || titleLower.contains('[audio]');
          return (isTopic || isAudioTagged || !isVideoClip);
        }

        // 1. Strict priority: Title match + Duration +-3s + Explicit match + Pure Audio / Topic (No Clip)
        for (final v in results) {
          final vTitle = v.title.toLowerCase();
          final vDur = v.durationSeconds;
          final isTitleMatch = vTitle.contains(targetTitle);
          final isDurationMatch = track.duration > 0 && vDur > 0 && (vDur - track.duration).abs() <= 3;
          final isExplicitMatch = YtUtils.matchesExplicitRequirement(v.title, track.isExplicit);

          if (isTitleMatch && isDurationMatch && isExplicitMatch && isPureAudio(v)) {
            return v.id;
          }
        }

        // 2. Secondary: Title match + Duration +-3s + Explicit match
        for (final v in results) {
          final vTitle = v.title.toLowerCase();
          final vDur = v.durationSeconds;
          final isTitleMatch = vTitle.contains(targetTitle);
          final isDurationMatch = track.duration > 0 && vDur > 0 && (vDur - track.duration).abs() <= 3;
          final isExplicitMatch = YtUtils.matchesExplicitRequirement(v.title, track.isExplicit);

          if (isTitleMatch && isDurationMatch && isExplicitMatch) {
            return v.id;
          }
        }

        // 3. Tertiary: Title match + Pure Audio / Topic
        for (final v in results) {
          final vTitle = v.title.toLowerCase();
          if (vTitle.contains(targetTitle) && YtUtils.matchesExplicitRequirement(v.title, track.isExplicit) && isPureAudio(v)) {
            return v.id;
          }
        }

        // 4. Quaternary: Title match
        for (final v in results) {
          final vTitle = v.title.toLowerCase();
          if (vTitle.contains(targetTitle)) {
            return v.id;
          }
        }

        return results.first.id;
      }
    } on RequestCancelledException {
      return null;
    } on TimeoutException {
      throw const NetworkTimeoutException();
    } on SocketException catch (e) {
      throw NetworkUnavailableException(e.message);
    } on http.ClientException catch (e) {
      throw NetworkUnavailableException(e.message);
    } catch (e) {
      if (kDebugMode) debugPrint('[StreamResolver] resolveVideoId search error: $e');
      if (e is NetworkException) rethrow;
    }

    return null;
  }

  /// Récupère le meilleur flux audio YouTube compatible AVPlayer Apple & Android (M4A/MP4/AAC en priorité)
  /// avec cache mémoire TTL et déduplication des requêtes en vol.
  Future<YtStreamInfo?> getAudioStreamInfo(String videoId, {CancelToken? cancelToken}) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(videoId)) {
      if (kDebugMode) debugPrint('[StreamResolver] Identifiant vidéo invalide: "$videoId"');
      return null;
    }
    if (cancelToken?.isCancelled == true) return null;

    final cached = _streamInfoCache[videoId];
    if (cached != null && DateTime.now().difference(cached.cachedAt) < _streamUrlTtl) {
      return cached.info;
    }

    // Ne partage pas le même Future annulable entre plusieurs appelants :
    // seul un appel sans cancelToken utilise la déduplication partagée.
    if (cancelToken == null) {
      final inFlight = _streamInfoInFlight[videoId];
      if (inFlight != null) {
        try {
          return await inFlight;
        } catch (_) {
          return null;
        }
      }
    }

    final future = _fetchAudioStreamInfoUncached(videoId, cancelToken: cancelToken);
    if (cancelToken == null) {
      _streamInfoInFlight[videoId] = future;
    }
    try {
      return await future;
    } finally {
      if (cancelToken == null) {
        _streamInfoInFlight.remove(videoId);
      }
    }
  }

  Future<YtStreamInfo?> _fetchAudioStreamInfoUncached(String videoId, {CancelToken? cancelToken}) async {
    try {
      final manifest = await _ytClient
          .getStreamManifest(videoId, cancelToken: cancelToken)
          .timeout(const Duration(seconds: 20));

      final selected = _selectPlatformAudioStream(manifest, safeMode: false) ??
          _selectPlatformAudioStream(manifest, safeMode: true);
      if (selected != null) {
        if (_streamInfoCache.length >= _streamUrlCacheMax) {
          _streamInfoCache.remove(_streamInfoCache.keys.first);
        }
        _streamInfoCache[videoId] = (info: selected, cachedAt: DateTime.now());
        if (kDebugMode) {
          debugPrint('[StreamResolver] 🎵 Flux sélectionné (${selected.clientId}): ${extractTrueAudioBitrateKbps(selected)} kbps audio | Tag: ${selected.tag}');
        }
        return selected;
      }
    } on RequestCancelledException {
      return null;
    } catch (e) {
      if (kDebugMode) debugPrint('[StreamResolver] ❌ Échec résolution flux autonome pour $videoId: $e');
    }

    return null;
  }

  /// Récupère l'URL brute du flux audio
  Future<String?> getAudioStreamUrl(String videoId) async {
    final cached = _resolvedStreamUrls[videoId];
    final cachedAt = _resolvedStreamTimes[videoId];
    if (cached != null && cachedAt != null && DateTime.now().difference(cachedAt) < _streamUrlTtl) {
      return cached;
    }

    final inFlight = _resolvedInFlight[videoId];
    if (inFlight != null) {
      try {
        return await inFlight;
      } catch (_) {
        return null;
      }
    }

    final future = _resolveAudioStreamUrl(videoId);
    _resolvedInFlight[videoId] = future;
    try {
      return await future;
    } finally {
      _resolvedInFlight.remove(videoId);
    }
  }

  Future<String?> _resolveAudioStreamUrl(String videoId) async {
    final streamInfo = await getAudioStreamInfo(videoId);
    if (streamInfo != null) {
      final url = streamInfo.url.toString();
      if (isSafeStreamUrl(url)) {
        _cacheStreamUrl(videoId, url);
        return url;
      }
    }

    return null;
  }

  void _cacheStreamUrl(String videoId, String url) {
    if (_resolvedStreamUrls.length >= _streamUrlCacheMax) {
      final oldestKey = _resolvedStreamUrls.keys.first;
      _resolvedStreamUrls.remove(oldestKey);
      _resolvedStreamTimes.remove(oldestKey);
    }
    final now = DateTime.now();
    _resolvedStreamUrls[videoId] = url;
    _resolvedStreamTimes[videoId] = now;
  }

  Future<Directory?> _getDownloadsDirectory() {
    return _downloadsDirFuture ??= () async {
      try {
        final supportDir = await getApplicationSupportDirectory();
        return Directory(p.join(supportDir.path, 'downloads'));
      } catch (_) {
        _downloadsDirFuture = null;
        return null;
      }
    }();
  }

  /// Checks if an audio file for this track already exists on disk in the downloads directory
  Future<String?> findExistingDownloadedFile(Track track, {String? videoId}) async {
    try {
      final targetDir = await _getDownloadsDirectory();
      if (targetDir == null || !await targetDir.exists()) return null;

      final safeArtist = boundedNamePart(track.artist);
      final safeTitle = boundedNamePart(track.title);
      final rawIdTag = (videoId != null && videoId.isNotEmpty)
          ? videoId
          : (track.id.isNotEmpty ? track.id : 'unknown');
      final idTag = boundedNamePart(rawIdTag);

      for (final candidateExt in ['m4a', 'mp3', 'opus', 'webm', 'aac', 'mp4']) {
        final candidatePath = p.join(targetDir.path, '${safeArtist}_${safeTitle}_$idTag.$candidateExt');
        if (!p.isWithin(targetDir.path, candidatePath)) continue;
        final candidate = File(candidatePath);
        if (await candidate.exists() && await candidate.length() > 0) {
          return candidate.path;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Résout une source audio directement compatible et sécurisée pour just_audio
  Future<AudioSource?> resolveAudioSource(
    Track track, {
    dynamic tag,
    void Function(int bitrate)? onBitrateResolved,
    CancelToken? cancelToken,
  }) async {
    if (kIsWeb) {
      // 1. Priorité absolue au cache hors-ligne PWA (`/offline-media/tracks/<id>.m4a` servi en HTTP 206)
      if ((track.isDownloaded &&
              track.localFilePath != null &&
              track.localFilePath!.startsWith('/offline-media/')) ||
          await WebOfflineMediaStore.instance.hasOfflineTrack(track.id)) {
        if (track.bitrate > 0) onBitrateResolved?.call(track.bitrate);
        return AudioSource.uri(
          WebProxyConfig.resolveRelative(WebProxyConfig.offlineTrackPath(track.id)),
          tag: tag,
        );
      }

      // 2. Flux HTTP direct non-YouTube
      final rawUrl = track.audioUrl.trim();
      if ((rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) &&
          !rawUrl.contains('googlevideo.com') &&
          isSafeStreamUrl(rawUrl)) {
        if (track.bitrate > 0) onBitrateResolved?.call(track.bitrate);
        return AudioSource.uri(Uri.parse(rawUrl), tag: tag);
      }

      // 3. Flux progressif Same-Origin via Edge Relay (`/api/stream?v=...`, Range 206 natif Safari)
      if (cancelToken?.isCancelled == true) return null;
      final videoId = await resolveVideoId(track, cancelToken: cancelToken);
      if (cancelToken?.isCancelled == true || videoId == null || videoId.isEmpty) {
        return null;
      }
      final streamUri = WebProxyConfig.streamUri(
        videoId,
        preferMp4: PlatformEnv.prefersAppleAudio,
      );
      if (streamUri == null) return null;
      onBitrateResolved?.call(128);
      return AudioSource.uri(streamUri, tag: tag);
    }

    // 1. Priorité absolue au fichier local téléchargé (0ms, 100% hors-ligne)
    if (track.isDownloaded && track.localFilePath != null) {
      final cleanPath = track.localFilePath!.startsWith('file://')
          ? track.localFilePath!.replaceFirst('file://', '')
          : track.localFilePath!;
      final file = File(cleanPath);
      if (file.existsSync() && file.lengthSync() > 0) {
        if (kDebugMode) debugPrint('[StreamResolver] ⚡ Fichier local DIRECT (0ms): $cleanPath');
        if (track.bitrate > 0) onBitrateResolved?.call(track.bitrate);
        return AudioSource.file(cleanPath, tag: tag);
      } else {
        if (kDebugMode) debugPrint('[StreamResolver] ⚠️ Fichier local introuvable au chemin direct: $cleanPath');
      }
    }

    final localDiskFile = await findExistingDownloadedFile(track);
    if (localDiskFile != null) {
      if (kDebugMode) debugPrint('[StreamResolver] ⚡ Fichier local trouvé sur disque: $localDiskFile');
      if (track.bitrate > 0) onBitrateResolved?.call(track.bitrate);
      return AudioSource.file(localDiskFile, tag: tag);
    }

    final rawUrl = track.audioUrl.trim();
    if (rawUrl.startsWith('/') || rawUrl.startsWith('file://')) {
      final cleanPath = rawUrl.startsWith('file://') ? rawUrl.replaceFirst('file://', '') : rawUrl;
      final file = File(cleanPath);
      if (file.existsSync() && file.lengthSync() > 0) {
        if (track.bitrate > 0) onBitrateResolved?.call(track.bitrate);
        return AudioSource.file(cleanPath, tag: tag);
      }
    }

    // 2. Flux HTTP direct standard (ex: podcast, mp3 classique non-YouTube)
    if ((rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) && !rawUrl.contains('googlevideo.com')) {
      if (isSafeStreamUrl(rawUrl)) {
        if (track.bitrate > 0) onBitrateResolved?.call(track.bitrate);
        return AudioSource.uri(Uri.parse(rawUrl), tag: tag);
      }
    }

    // 3. Résolution YouTube
    if (cancelToken?.isCancelled == true) return null;
    final videoId = await resolveVideoId(track, cancelToken: cancelToken);
    if (cancelToken?.isCancelled == true) return null;
    if (videoId != null && videoId.isNotEmpty) {
      if (videoId != track.id) {
        final localWithId = await findExistingDownloadedFile(track, videoId: videoId);
        if (cancelToken?.isCancelled == true) return null;
        if (localWithId != null) {
          if (kDebugMode) debugPrint('[StreamResolver] ⚡ Fichier local trouvé avec videoId: $localWithId');
          if (track.bitrate > 0) onBitrateResolved?.call(track.bitrate);
          return AudioSource.file(localWithId, tag: tag);
        }
      }

      final source = await _resolveStreamForVideoId(
        videoId,
        tag: tag,
        onBitrateResolved: onBitrateResolved,
        cancelToken: cancelToken,
      );
      if (source != null) return source;

      if (kDebugMode) {
        debugPrint('[StreamResolver] ❌ Impossible de résoudre le flux natif pour "${track.title}" par "${track.artist}" (vidéo $videoId inaccessibles).');
      }
    }

    return null;
  }

  /// Résout une URL directement lisible par le lecteur audio
  Future<String> resolvePlayableAudioUrl(Track track) async {
    // 1. Priorité absolue au fichier téléchargé local (zéro latence réseau, 100% hors-ligne)
    if (track.isDownloaded && track.localFilePath != null) {
      final file = File(track.localFilePath!);
      if (file.existsSync()) {
        return file.path;
      }
    }

    final rawUrl = track.audioUrl.trim();

    if (rawUrl.startsWith('/') || rawUrl.startsWith('file://')) {
      return rawUrl;
    }

    if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
      return isSafeStreamUrl(rawUrl) ? rawUrl : '';
    }

    final videoId = await resolveVideoId(track);
    if (videoId != null && videoId.isNotEmpty) {
      final streamUrl = await getAudioStreamUrl(videoId);
      if (streamUrl != null && streamUrl.isNotEmpty) {
        return streamUrl;
      }
    }

    // Si la résolution a échoué (ex: hors-ligne, rate-limit ou piste mock), renvoyer vide
    // pour éviter d'envoyer un schéma invalide type "yt://..." au lecteur natif AVPlayer
    return '';
  }

  /// Résout le flux audio d'un identifiant vidéo spécifique avec vérification de lecture et fallback Piped
  Future<AudioSource?> _resolveStreamForVideoId(
    String videoId, {
    dynamic tag,
    void Function(int bitrate)? onBitrateResolved,
    CancelToken? cancelToken,
  }) async {
    final streamInfo = await getAudioStreamInfo(videoId, cancelToken: cancelToken);
    if (streamInfo != null) {
      final urlStr = streamInfo.url.toString();
      final isDirectFastStream = urlStr.contains('ratebypass=yes') || urlStr.contains('.m3u8');

      // Les flux progressifs (ratebypass=yes) ou HLS (.m3u8) sont directement
      // consommables par ExoPlayer/AVPlayer sans sonde HTTP bloquante préalable.
      if (isDirectFastStream) {
        final bitrateKbps = extractTrueAudioBitrateKbps(streamInfo);
        if (bitrateKbps > 0) {
          onBitrateResolved?.call(bitrateKbps);
        }
        return AudioSource.uri(
          Uri.parse(urlStr),
          tag: tag,
        );
      }

      // La sonde 1 Mio effectuée dans YtInnertubeClient.getStreamManifest valide déjà
      // l'accessibilité CDN du flux : inutile d'enchaîner une seconde sonde bloquante ici.
      final bitrateKbps = extractTrueAudioBitrateKbps(streamInfo);
      if (bitrateKbps > 0) {
        onBitrateResolved?.call(bitrateKbps);
      }
      return YouTubeAudioSource(
        streamInfo: streamInfo,
        httpClient: _browserClient,
        tag: tag,
      );
    }

    return null;
  }


  /// Télécharge un flux audio pour un morceau vers le stockage local.
  /// Écrit de façon atomique (fichier temporaire + renommage), vérifie le type
  /// de contenu et la taille réelle, ferme toujours le sink, supprime le
  /// temporaire en cas d'échec, borne la longueur des noms, déduplique les
  /// téléchargements du même morceau et limite la concurrence globale.
  Future<String?> downloadAudioStream(
    Track track, {
    String? directStreamUrl,
    void Function(double progress)? onProgress,
    void Function(int bitrate)? onBitrateResolved,
    @visibleForTesting Directory? downloadsDir,
  }) async {
    if (kIsWeb) {
      final videoId = await resolveVideoId(track);
      if (videoId == null || videoId.isEmpty) return null;
      final streamUri = WebProxyConfig.streamUri(videoId, preferMp4: true);
      if (streamUri == null) return null;
      onBitrateResolved?.call(128);
      return WebOfflineMediaStore.instance.downloadTrackAudio(
        track.id,
        streamUri,
        onProgress: onProgress,
      );
    }

    if (!_activeTrackDownloads.add(track.id)) {
      if (kDebugMode) debugPrint('[StreamResolver] Téléchargement déjà en cours pour "${track.title}" — ignoré.');
      return null;
    }
    try {
      await _acquireDownloadSlot();
      try {
        return await _downloadAudioStream(
          track,
          directStreamUrl: directStreamUrl,
          onProgress: onProgress,
          onBitrateResolved: onBitrateResolved,
          downloadsDir: downloadsDir,
        );
      } catch (e) {
        if (kDebugMode) debugPrint('[StreamResolver] Download error: $e');
        return null;
      } finally {
        _releaseDownloadSlot();
      }
    } finally {
      _activeTrackDownloads.remove(track.id);
    }
  }

  Future<String?> _downloadAudioStream(
    Track track, {
    String? directStreamUrl,
    void Function(double progress)? onProgress,
    void Function(int bitrate)? onBitrateResolved,
    Directory? downloadsDir,
  }) async {
    const maxBytes = _maxDownloadBytes;
    File? tmpFile;
    IOSink? sink;
    try {
      final Directory targetDir;
      if (downloadsDir != null) {
        targetDir = downloadsDir;
      } else {
        final supportDir = await getApplicationSupportDirectory();
        targetDir = Directory(p.join(supportDir.path, 'downloads'));
      }
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }
      await _pruneStaleTempFiles(targetDir);

      final safeArtist = boundedNamePart(track.artist);
      final safeTitle = boundedNamePart(track.title);
      final videoId = await resolveVideoId(track);
      final rawIdTag = (videoId != null && videoId.isNotEmpty)
          ? videoId
          : (track.id.isNotEmpty ? track.id : 'unknown');
      final idTag = boundedNamePart(rawIdTag);

      // Si le fichier audio existe déjà sur le disque, on retourne immédiatement son chemin
      for (final candidateExt in ['m4a', 'mp3', 'opus', 'webm', 'aac', 'mp4']) {
        final candidatePath = p.join(targetDir.path, '${safeArtist}_${safeTitle}_$idTag.$candidateExt');
        if (!p.isWithin(targetDir.path, candidatePath)) continue;
        final existingCandidate = File(candidatePath);
        if (await existingCandidate.exists()) {
          final existingLen = await existingCandidate.length();
          if (existingLen > 0) {
            if (kDebugMode) debugPrint('[StreamResolver] Fichier final déjà présent: ${existingCandidate.path}');
            final estimatedKbps = track.bitrate > 0
                ? track.bitrate
                : await _estimatePureAudioFileBitrateKbps(existingCandidate, track.duration);
            if (estimatedKbps > 0) {
              onBitrateResolved?.call(estimatedKbps);
            }
            onProgress?.call(1.0);
            return existingCandidate.path;
          }
        }
      }

      // Fichier temporaire unique (Atomicité) — jamais écrit directement dans
      // le fichier final pour éviter les fichiers partiels "téléchargés".
      tmpFile = File(p.join(
        targetDir.path,
        '._tmp_${safeArtist}_${safeTitle}_$idTag.${DateTime.now().microsecondsSinceEpoch}.partial',
      ));
      sink = tmpFile.openWrite();
      int receivedBytes = 0;
      int declaredBytes = 0;

      int? resolvedDownloadKbps;

      if (directStreamUrl != null && isSafeStreamUrl(directStreamUrl)) {
        final directUri = Uri.parse(directStreamUrl);
        final res = await NetworkGuard.getWithRedirects(
          client: _browserClient,
          uri: directUri,
          headers: {
            'Range': 'bytes=0-',
            'User-Agent': BrowserHttpClient.userAgentFor(directUri),
          },
          validate: UrlSecurityPolicy.validatePublicDestination,
          timeout: const Duration(seconds: 10),
        );
        if (res.statusCode != 200 && res.statusCode != 206) return null;
        final contentType = res.headers['content-type'] ?? '';
        if (contentType.isNotEmpty && !isAllowedAudioContentType(contentType)) return null;
        declaredBytes = res.contentLength ?? 0;
        if (declaredBytes > maxBytes) return null;
        receivedBytes = await _writeStreamToSink(
          res.stream.timeout(const Duration(seconds: 30)),
          sink,
          maxBytes: maxBytes,
          declaredBytes: declaredBytes,
          onProgress: onProgress,
        );
      } else {
        if (videoId == null) return null;
        YtStreamManifest? manifest;
        try {
          manifest = await _ytClient
              .getStreamManifest(videoId)
              .timeout(const Duration(seconds: 20));
        } catch (e, st) {
          if (kDebugMode) {
            debugPrint('[StreamResolver] ❌ Erreur getStreamManifest téléchargement pour $videoId: $e\n$st');
          }
        }

        bool downloadedFromManifest = false;
        if (manifest != null) {
          final studioAudio = _selectStudioAudioStream(manifest);
          final mp4AudioOnly = manifest.audioOnly.where(
            (stream) => stream.container == YtStreamContainer.mp4,
          );
          final mp4AudioFallback = mp4AudioOnly.isNotEmpty
              ? mp4AudioOnly.withHighestBitrate()
              : null;
          final muxedFallback = _selectMuxedFallbackStream(manifest);
          final candidates = <YtStreamInfo>[
            ?studioAudio,
            if (mp4AudioFallback != null && mp4AudioFallback != studioAudio)
              mp4AudioFallback,
            if (muxedFallback != null &&
                muxedFallback != studioAudio &&
                muxedFallback != mp4AudioFallback)
              muxedFallback,
          ];

          for (final candidate in candidates) {
            if (candidate.totalBytes > maxBytes) continue;
            try {
              if (receivedBytes > 0) {
                await sink?.close();
                if (await tmpFile.exists()) await tmpFile.delete();
                sink = tmpFile.openWrite();
                receivedBytes = 0;
              }
              declaredBytes = candidate.totalBytes;
              final kbps = extractTrueAudioBitrateKbps(candidate);
              if (kDebugMode) {
                debugPrint('[StreamResolver] 📥 Téléchargement flux (${candidate.clientId}): ${candidate.container.name} | Audio: $kbps kbps | Tag: ${candidate.tag}');
              }
              receivedBytes = await _writeStreamToSink(
                _ytClient
                    .openByteStream(candidate, maxChunkBytes: 512 * 1024)
                    .timeout(const Duration(seconds: 45)),
                sink!,
                maxBytes: maxBytes,
                declaredBytes: declaredBytes,
                onProgress: onProgress,
              );
              if (receivedBytes > 0 && (declaredBytes == 0 || receivedBytes == declaredBytes)) {
                resolvedDownloadKbps = kbps;
                downloadedFromManifest = true;
                break;
              }
            } catch (e) {
              if (e is DownloadException) rethrow;
              if (kDebugMode) {
                debugPrint('[StreamResolver] ⚠️ Échec flux tag ${candidate.tag} pour $videoId, tentative fallback: $e');
              }
              if (e is InvalidResponseException && e.statusCode == 403) {
                if (candidate.clientId.isNotEmpty) {
                  _ytClient.healthTracker.recordFailure(candidate.clientId);
                }
                evictCachedStream(videoId);
                break;
              }
            }
          }
        }

        if (!downloadedFromManifest) {
          if (receivedBytes > 0) {
            await sink?.close();
            if (await tmpFile.exists()) await tmpFile.delete();
            sink = tmpFile.openWrite();
            receivedBytes = 0;
          }
          final fallbackInfo = await getAudioStreamInfo(videoId);
          if (fallbackInfo == null || fallbackInfo.totalBytes > maxBytes) {
            return null;
          }
          declaredBytes = fallbackInfo.totalBytes;
          resolvedDownloadKbps = extractTrueAudioBitrateKbps(fallbackInfo);
          receivedBytes = await _writeStreamToSink(
            _ytClient
                .openByteStream(fallbackInfo, maxChunkBytes: 512 * 1024)
                .timeout(const Duration(seconds: 45)),
            sink!,
            maxBytes: maxBytes,
            declaredBytes: declaredBytes,
            onProgress: onProgress,
          );
        }
      }

      await sink?.flush();
      await sink?.close();
      sink = null;

      if (receivedBytes == 0) return null;
      if (declaredBytes > 0 && receivedBytes != declaredBytes) {
        throw const DownloadException('Téléchargement incomplet (taille réelle ≠ taille annoncée).');
      }

      // Vérifier le conteneur réel (magic bytes) avant de choisir l'extension.
      final header = await _readHeaderBytes(tmpFile);
      final detectedExt = detectExtensionFromHeader(header);
      if (detectedExt == null) {
        throw const DownloadException('Conteneur audio non reconnu.');
      }
      final ext = detectedExt;

      final targetPath = p.join(targetDir.path, '${safeArtist}_${safeTitle}_$idTag.$ext');
      if (!p.isWithin(targetDir.path, targetPath)) {
        throw const DownloadException('Chemin de destination invalide.');
      }
      final targetFile = File(targetPath);
      if (await targetFile.exists() && await targetFile.length() > 0) {
        if (kDebugMode) debugPrint('[StreamResolver] Fichier final déjà présent: ${targetFile.path}');
        onProgress?.call(1.0);
        return targetFile.path;
      }
      await tmpFile.rename(targetFile.path);
      tmpFile = null;

      resolvedDownloadKbps ??=
          await _estimatePureAudioFileBitrateKbps(targetFile, track.duration);
      if (resolvedDownloadKbps > 0) {
        onBitrateResolved?.call(resolvedDownloadKbps);
        unawaited(DatabaseService.instance.updateTrackBitrate(track.id, resolvedDownloadKbps));
      }

      onProgress?.call(1.0);
      return targetFile.path;
    } finally {
      // Fermeture garantie du sink + suppression du temporaire en cas d'échec.
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      if (tmpFile != null) {
        try {
          if (await tmpFile.exists()) await tmpFile.delete();
        } catch (_) {}
      }
    }
  }

  /// Écrit un flux d'octets dans [sink] en bornant la taille maximale et en publiant la progression.
  static Future<int> _writeStreamToSink(
    Stream<List<int>> byteStream,
    IOSink sink, {
    required int maxBytes,
    required int declaredBytes,
    void Function(double progress)? onProgress,
  }) async {
    var receivedBytes = 0;
    await for (final chunk in byteStream) {
      receivedBytes += chunk.length;
      if (receivedBytes > maxBytes) {
        throw const DownloadException('Téléchargement interrompu : taille maximale dépassée.');
      }
      sink.add(chunk);
      if (declaredBytes > 0 && onProgress != null) {
        onProgress((receivedBytes / declaredBytes).clamp(0.0, 1.0));
      }
    }
    return receivedBytes;
  }

  /// Lit les premiers octets d'un fichier pour en détecter le format.
  static Future<List<int>> _readHeaderBytes(File file) async {
    try {
      final raf = await file.open();
      try {
        return await raf.read(16);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return const [];
    }
  }

  /// Devine l'extension depuis les magic bytes audio (MP4/M4A, WebM/Matroska,
  /// Ogg, MP3).
  @visibleForTesting
  static String? detectExtensionFromHeader(List<int> header) {
    if (header.length >= 4) {
      // MP4 / M4A : octets 4-7 == "ftyp".
      if (header.length >= 8 &&
          header[4] == 0x66 && header[5] == 0x74 &&
          header[6] == 0x79 && header[7] == 0x70) {
        return 'm4a';
      }
      // WebM / Matroska : 1A 45 DF A3.
      if (header[0] == 0x1A && header[1] == 0x45 &&
          header[2] == 0xDF && header[3] == 0xA3) {
        return 'webm';
      }
      // Ogg : "OggS".
      if (header[0] == 0x4F && header[1] == 0x67 &&
          header[2] == 0x67 && header[3] == 0x53) {
        return 'ogg';
      }
      // MP3 : 0xFF 0xFB.
      if (header[0] == 0xFF && header[1] == 0xFB) {
        return 'mp3';
      }
    }
    return null;
  }

  /// Estimates true audio bitrate from a local file's byte size and track duration,
  /// ignoring muxed MP4 containers (`mp42` / `isom`) whose size includes 360p video.
  static Future<int> _estimatePureAudioFileBitrateKbps(File file, int durationSeconds) async {
    if (durationSeconds <= 0) return 0;
    try {
      final header = await _readHeaderBytes(file);
      final ext = detectExtensionFromHeader(header);
      if (ext == null) return 0;
      if (ext == 'm4a' && header.length >= 12) {
        final brand = String.fromCharCodes(header.sublist(8, 12));
        // Muxed video+audio MP4 files carry 'mp42' or 'isom'; their byte size
        // includes H.264 video, so report the standard itag 18 AAC audio rate (96 kbps).
        if (brand == 'mp42' || brand == 'isom') {
          return 96;
        }
      }
      final bytes = await file.length();
      if (bytes <= 0) return 0;
      final kbps = ((bytes * 8) / durationSeconds / 1000).round();
      return (kbps >= 24 && kbps <= 384) ? kbps : 0;
    } catch (_) {
      return 0;
    }
  }

  /// Nettoie et borne une portion de nom de fichier (bloque aussi les séquences `..` et caractères de contrôle).
  @visibleForTesting
  static String boundedNamePart(String value) {
    var clean = value
        .replaceAll(RegExp(r'[\x00-\x1F\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '_')
        .trim();
    clean = clean.replaceAll(RegExp(r'^\.+|\.+$'), '').trim();
    if (clean.isEmpty) clean = 'track';
    if (clean.length > _maxNamePartLength) {
      clean = clean.substring(0, _maxNamePartLength);
    }
    return clean;
  }

  /// Supprime les fichiers temporaires `.partial` obsolètes (non critiques).
  static Future<void> _pruneStaleTempFiles(Directory dir) async {
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && p.basename(entity.path).startsWith('._tmp_')) {
          final stat = await entity.stat();
          if (DateTime.now().difference(stat.modified) > const Duration(days: 1)) {
            await entity.delete();
          }
        }
      }
    } catch (_) {}
  }

  @visibleForTesting
  static bool isAllowedAudioContentType(String contentType) {
    final t = contentType.toLowerCase().split(';').first.trim();
    return t.startsWith('audio/') ||
        t.startsWith('video/') ||
        t == 'application/octet-stream' ||
        t == 'application/ogg' ||
        t == 'application/x-ogg';
  }
}
