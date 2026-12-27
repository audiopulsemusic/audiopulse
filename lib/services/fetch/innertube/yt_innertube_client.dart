import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../utils/io_compat.dart';
import '../../network/cancel_token.dart';
import '../../network/network_exception.dart';
import '../../network/network_guard.dart';
import '../../network/url_security_policy.dart';
import '../../network/web_proxy_config.dart';
import '../yt_utils.dart';
import 'yt_client_health_tracker.dart';
import 'yt_client_profiles.dart';
import 'yt_json_parsers.dart';
import 'yt_models.dart';

/// Client InnerTube 100 % autonome, sans dépendance à `youtube_explode_dart` ni `package:html`.
///
/// Intègre nativement :
/// - Rotation auto-adaptative des profils clients (`YtClientHealthTracker`) en cas de `403` / blocage.
/// - Cache mémoire TTL du `visitorData` (extrait dynamiquement des réponses InnerTube ou `/sw.js_data`).
/// - Validation stricte OWASP des identifiants, tailles de réponses (plafond 5 Mo) et hôtes médias.
class YtInnertubeClient {
  static const int maxJsonBytes = 5 * 1024 * 1024; // 5 Mo max par réponse JSON
  static const Duration _visitorDataTtl = Duration(hours: 1);

  static final RegExp _videoIdRegex = RegExp(r'^[a-zA-Z0-9_-]{11}$');
  static final RegExp _playlistIdRegex = RegExp(r'^[a-zA-Z0-9_-]{2,120}$');
  static final RegExp _channelIdRegex = RegExp(r'^UC[a-zA-Z0-9_-]{10,64}$');

  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final YtClientHealthTracker healthTracker;
  final HostResolver _hostResolver;
  final Duration retryInterval;

  final Map<String, ({String token, DateTime fetchedAt})>
      _visitorDataByProfile = {};

  YtInnertubeClient({
    http.Client? httpClient,
    YtClientHealthTracker? healthTracker,
    HostResolver hostResolver = InternetAddress.lookup,
    this.retryInterval = NetworkGuard.defaultRetryInterval,
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsHttpClient = httpClient == null,
        healthTracker = healthTracker ?? YtClientHealthTracker(),
        _hostResolver = hostResolver;

  /// Récupère le manifeste des flux audio/muxés d'une vidéo YouTube ou YouTube Music.
  ///
  /// Interroge les profils dans l'ordre optimal dicté par [healthTracker] et
  /// vérifie optionnellement l'accès réel au CDN (`Range: bytes=0-0`) afin de
  /// détecter immédiatement un `403` et basculer sur le profil sain suivant.
  Future<YtStreamManifest> getStreamManifest(
    String videoId, {
    List<YtClientProfile>? profiles,
    bool verifyStreamReachability = true,
    Duration timeout = const Duration(seconds: 10),
    CancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    final cleanId = videoId.trim();
    if (!_videoIdRegex.hasMatch(cleanId)) {
      throw ArgumentError.value(videoId, 'videoId', 'Identifiant vidéo YouTube invalide.');
    }

    await healthTracker.hydrate();
    cancelToken?.throwIfCancelled();

    final candidates = healthTracker.rankProfiles(
      profiles ?? YtClientProfiles.defaultPlayerProfiles,
    );

    Object? lastError;

    for (final profile in candidates) {
      cancelToken?.throwIfCancelled();
      for (var attempt = 0; attempt < 2; attempt++) {
        cancelToken?.throwIfCancelled();
        final hadCachedVisitor =
            profile.requiresVisitorData && _getFreshCachedVisitor(profile.id) != null;
        try {
          // Chaque profil possède son propre visitorData isolé : injecter un
          // visitorData WEB dans VISIONOS provoque des HTTP 400 FAILED_PRECONDITION.
          // Plafond court (4 s) pour éviter qu'un réseau lent bloque toute la liste
          // avant d'atteindre les profils directs sans visitorData (ex. android_sdkless).
          final visitorData = profile.requiresVisitorData
              ? await _resolveVisitorData(
                  profile,
                  timeout: timeout < const Duration(seconds: 4)
                      ? timeout
                      : const Duration(seconds: 4),
                  forceRefresh: attempt > 0,
                  cancelToken: cancelToken,
                )
              : null;

          final parsed = await _fetchParsedPlayerManifest(
            profile: profile,
            videoId: cleanId,
            visitorData: visitorData,
            timeout: timeout,
            cancelToken: cancelToken,
          );

          if (parsed.manifest.isEmpty) {
            if (attempt == 0 && hadCachedVisitor) {
              _visitorDataByProfile.remove(profile.id);
              continue;
            }
            healthTracker.recordFailure(profile.id);
            lastError = ContentUnavailableException(
              parsed.reason ??
                  'Aucun flux exploitable via ${profile.id} (${parsed.playabilityStatus}).',
            );
            break;
          }

          if (verifyStreamReachability) {
            // Sonde > 1 Mio (`bytes=0-1310719`) : une sonde d'1 octet passe
            // sur les clients bridés à 1 Mio sans PO Token, puis échoue en 403.
            final probeStream =
                parsed.manifest.audioOnly.withHighestBitrateOrNull() ??
                parsed.manifest.muxed.withHighestBitrateOrNull();
            if (probeStream != null) {
              final reachable = await _probeStreamReachability(
                probeStream.url,
                totalBytes: probeStream.totalBytes,
                userAgent: profile.userAgent,
                timeout: const Duration(seconds: 6),
                cancelToken: cancelToken,
              );
              if (!reachable) {
                healthTracker.recordFailure(profile.id);
                lastError = InvalidResponseException.status(403);
                break;
              }
            }
          }

          healthTracker.recordSuccess(profile.id);
          return parsed.manifest;
        } on RequestCancelledException {
          rethrow;
        } catch (e) {
          if (attempt == 0 &&
              hadCachedVisitor &&
              e is InvalidResponseException &&
              e.statusCode == 400) {
            _visitorDataByProfile.remove(profile.id);
            continue;
          }
          if (_shouldPenalizeProfile(e)) {
            healthTracker.recordFailure(profile.id);
          }
          lastError = e;
          if (kDebugMode) {
            debugPrint('[YtInnertubeClient] Profil ${profile.id} en échec pour $cleanId: $e');
          }
          break;
        }
      }
    }

    if (lastError is NetworkException) throw lastError;
    throw ContentUnavailableException(
      'Impossible de résoudre un manifeste audio pour la vidéo $cleanId.',
    );
  }

  /// Ouvre un flux d'octets sécurisé (HTTPS + anti-SSRF + redirections contrôlées)
  /// vers une URL média `googlevideo.com`, découpé en blocs HTTP `Range` bornés
  /// (256 Kio par défaut) pour éviter tout refus HTTP 403 du CDN YouTube.
  Stream<List<int>> openByteStream(
    YtStreamInfo streamInfo, {
    int start = 0,
    int? endExclusive,
    int maxChunkBytes = 256 * 1024,
    Duration timeout = const Duration(seconds: 15),
  }) async* {
    if (!YtClientProfiles.isAllowedMediaStreamUri(streamInfo.url)) {
      throw const SecurityValidationException('Hôte média YouTube non autorisé.');
    }
    final targetEnd = endExclusive ?? streamInfo.totalBytes;
    if (start < 0 ||
        targetEnd <= start ||
        (streamInfo.totalBytes > 0 && targetEnd > streamInfo.totalBytes)) {
      throw RangeError(
        'Plage octets invalide [$start, $endExclusive) sur ${streamInfo.totalBytes}.',
      );
    }

    var dnsValidatedForOrigin = false;
    var cursor = start;
    var chunkRetries = 0;
    const maxChunkRetries = NetworkGuard.defaultMaxAttempts;
    final userAgent = _userAgentForStream(streamInfo);

    while (cursor < targetEnd) {
      final chunkEnd = math.min(cursor + maxChunkBytes, targetEnd);
      try {
        final response = await NetworkGuard.getWithRedirects(
          client: _httpClient,
          uri: streamInfo.url,
          headers: {
            'Range': 'bytes=$cursor-${chunkEnd - 1}',
            'User-Agent': userAgent,
            'Accept': '*/*',
          },
          validate: (uri) async {
            if (!YtClientProfiles.isAllowedMediaStreamUri(uri)) {
              throw const SecurityValidationException(
                'Redirection vers un domaine hors CDN média YouTube refusée.',
              );
            }
            if (!dnsValidatedForOrigin || uri.host != streamInfo.url.host) {
              await UrlSecurityPolicy.validatePublicDestination(
                uri,
                resolver: _hostResolver,
              );
              if (uri.host == streamInfo.url.host) {
                dnsValidatedForOrigin = true;
              }
            }
          },
          timeout: timeout,
        );

        if (response.statusCode != 200 && response.statusCode != 206) {
          await response.stream.drain<void>().catchError((_) {});
          throw InvalidResponseException.status(response.statusCode);
        }

        var chunkReceived = 0;
        await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
          chunkReceived += chunk.length;
          cursor += chunk.length;
          yield chunk;
        }

        if (chunkReceived <= 0) {
          throw const InvalidResponseException('Flux audio interrompu prématurément par le CDN.');
        }
        chunkRetries = 0;
      } catch (e) {
        if (NetworkGuard.isTransient(e) && chunkRetries < maxChunkRetries) {
          chunkRetries++;
          await Future<void>.delayed(retryInterval);
          continue;
        }
        rethrow;
      }
    }
  }

  /// Recherche de vidéos YouTube en JSON pur (`POST /youtubei/v1/search`).
  Future<List<YtVideoItem>> searchVideos(
    String query, {
    int limit = 20,
    Duration timeout = const Duration(seconds: 6),
    CancelToken? cancelToken,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty || limit <= 0) return const [];

    final json = await _postWebEndpoint(
      'search',
      body: {
        'query': cleanQuery,
        'params': YtSearchFilter.video,
      },
      timeout: timeout,
      cancelToken: cancelToken,
    );
    return YtJsonParsers.parseSearchVideos(json, limit: limit);
  }

  /// Recherche de playlists YouTube en JSON pur (`POST /youtubei/v1/search`).
  Future<List<YtPlaylistItem>> searchPlaylists(
    String query, {
    int limit = 25,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty || limit <= 0) return const [];

    final json = await _postWebEndpoint(
      'search',
      body: {
        'query': cleanQuery,
        'params': YtSearchFilter.playlist,
      },
      timeout: timeout,
    );
    return YtJsonParsers.parseSearchPlaylists(json, limit: limit);
  }

  /// Recherche de chaînes YouTube en JSON pur (`POST /youtubei/v1/search`).
  Future<List<YtChannelItem>> searchChannels(
    String query, {
    int limit = 5,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty || limit <= 0) return const [];

    final json = await _postWebEndpoint(
      'search',
      body: {
        'query': cleanQuery,
        'params': YtSearchFilter.channel,
      },
      timeout: timeout,
    );
    return YtJsonParsers.parseSearchChannels(json, limit: limit);
  }

  /// Récupère les métadonnées et pistes d'une playlist via `POST /youtubei/v1/browse`
  /// (avec support automatique d'une page de continuation si `maxVideos` > 100).
  Future<YtPlaylistItem?> getPlaylist(
    String playlistId, {
    int maxVideos = 60,
    Duration timeout = const Duration(seconds: 8),
    CancelToken? cancelToken,
  }) async {
    final raw = playlistId.trim();
    final cleanId = raw.startsWith('VL') ? raw.substring(2) : raw;
    if (!_playlistIdRegex.hasMatch(cleanId)) return null;

    final browseId =
        (raw.startsWith('VL') || raw.startsWith('MPREb_')) ? raw : 'VL$cleanId';

    final json = await _postWebEndpoint(
      'browse',
      body: {'browseId': browseId},
      timeout: timeout,
      cancelToken: cancelToken,
    );

    final firstPage = YtJsonParsers.parsePlaylistBrowse(
      json,
      playlistId: cleanId,
      maxVideos: maxVideos,
    );

    final videos = <YtVideoItem>[...firstPage.playlist.videos];
    final seenIds = <String>{for (final v in videos) v.id};
    var token = firstPage.continuationToken;
    var pagesFetched = 1;

    while (token != null &&
        token.isNotEmpty &&
        videos.length < maxVideos &&
        pagesFetched < 4) {
      pagesFetched++;
      try {
        final nextJson = await _postWebEndpoint(
          'browse',
          body: {'continuation': token},
          timeout: timeout,
          cancelToken: cancelToken,
        );
        final nextPage = YtJsonParsers.parsePlaylistBrowse(
          nextJson,
          playlistId: cleanId,
          maxVideos: maxVideos - videos.length,
        );
        var added = 0;
        for (final v in nextPage.playlist.videos) {
          if (seenIds.add(v.id)) {
            videos.add(v);
            added++;
            if (videos.length >= maxVideos) break;
          }
        }
        if (added == 0 || nextPage.continuationToken == token) break;
        token = nextPage.continuationToken;
      } catch (_) {
        break;
      }
    }

    return YtPlaylistItem(
      id: firstPage.playlist.id,
      title: firstPage.playlist.title,
      author: firstPage.playlist.author,
      videoCount: firstPage.playlist.videoCount > videos.length
          ? firstPage.playlist.videoCount
          : videos.length,
      thumbnailUrl: firstPage.playlist.thumbnailUrl,
      videos: videos,
    );
  }

  /// Récupère les playlists créées par une chaîne YouTube via l'onglet Playlists
  /// de `/youtubei/v1/browse` (hors sections Saved/Liked/Featured et radios `RD...`).
  Future<List<YtPlaylistItem>> getChannelPlaylists(
    String channelId, {
    int maxPlaylists = 20,
    Duration timeout = const Duration(seconds: 6),
    CancelToken? cancelToken,
  }) async {
    final cleanId = channelId.trim();
    if (!_channelIdRegex.hasMatch(cleanId) || maxPlaylists <= 0) {
      return const [];
    }

    final json = await _postWebEndpoint(
      'browse',
      body: {
        'browseId': cleanId,
        // Protobuf base64 pour l'onglet Playlists d'une chaîne YouTube Web
        'params': 'EglwbGF5bGlzdHPyBgQKAkIA',
      },
      timeout: timeout,
      cancelToken: cancelToken,
    );

    return YtJsonParsers.parseChannelPlaylistsBrowse(
      json,
      channelId: cleanId,
      limit: maxPlaylists,
    );
  }

  /// Récupère l'identifiant de chaîne (`UC...`) ayant publié une vidéo via `/youtubei/v1/player`.
  Future<String?> getVideoChannelId(
    String videoId, {
    Duration timeout = const Duration(seconds: 5),
    CancelToken? cancelToken,
  }) async {
    final cleanId = videoId.trim();
    if (!_videoIdRegex.hasMatch(cleanId)) return null;

    final json = await _postWebEndpoint(
      'player',
      body: {'videoId': cleanId},
      timeout: timeout,
      cancelToken: cancelToken,
    );
    final videoDetails = json['videoDetails'];
    if (videoDetails is Map<String, dynamic>) {
      final chId = (videoDetails['channelId'] as String?)?.trim() ?? '';
      if (_channelIdRegex.hasMatch(chId)) return chId;
    }
    return null;
  }

  /// Récupère les détails HD d'une chaîne (`title`, `logoUrl`, `bannerUrl`) via `/youtubei/v1/browse`.
  Future<YtChannelItem?> getChannelDetails(
    String channelId, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final cleanId = channelId.trim();
    if (!_channelIdRegex.hasMatch(cleanId)) return null;

    final json = await _postWebEndpoint(
      'browse',
      body: {'browseId': cleanId},
      timeout: timeout,
    );
    return YtJsonParsers.parseChannelBrowse(json, channelId: cleanId);
  }

  void close() {
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  // --- Couche transport interne ---

  Future<({
    YtStreamManifest manifest,
    String playabilityStatus,
    String? reason,
  })> _fetchParsedPlayerManifest({
    required YtClientProfile profile,
    required String videoId,
    required String? visitorData,
    required Duration timeout,
    CancelToken? cancelToken,
  }) async {
    final payload = <String, dynamic>{
      'context': profile.buildContext(visitorData: visitorData),
      'videoId': videoId,
      'contentCheckOk': true,
      'racyCheckOk': true,
    };

    final json = await _postJson(
      Uri.parse(profile.endpointUrl),
      headers: profile.buildHeaders(visitorData: visitorData),
      body: payload,
      timeout: timeout,
      cancelToken: cancelToken,
    );
    _captureVisitorData(profile.id, json);

    return YtJsonParsers.parsePlayerResponse(
      json,
      clientId: profile.id,
    );
  }

  static String _userAgentForStream(YtStreamInfo streamInfo) {
    if (streamInfo.clientId.isNotEmpty) {
      for (final profile in YtClientProfiles.defaultPlayerProfiles) {
        if (profile.id == streamInfo.clientId) {
          return profile.userAgent;
        }
      }
    }
    return BrowserHttpClient.userAgentFor(streamInfo.url);
  }

  Future<Map<String, dynamic>> _postWebEndpoint(
    String endpoint, {
    required Map<String, dynamic> body,
    required Duration timeout,
    CancelToken? cancelToken,
  }) async {
    const web = YtClientProfiles.web;
    final webVisitor = _getFreshCachedVisitor(web.id);
    final uri = Uri.parse('${web.endpointUrl}/$endpoint?prettyPrint=false');
    final json = await _postJson(
      uri,
      headers: web.buildHeaders(visitorData: webVisitor),
      body: {
        'context': web.buildContext(visitorData: webVisitor),
        ...body,
      },
      timeout: timeout,
      cancelToken: cancelToken,
    );
    _captureVisitorData(web.id, json);
    return json;
  }

  Future<Map<String, dynamic>> _postJson(
    Uri uri, {
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    required Duration timeout,
    CancelToken? cancelToken,
  }) async {
    if (!UrlSecurityPolicy.isSafePublicHttpsUri(uri)) {
      throw const SecurityValidationException('Endpoint InnerTube non sécurisé.');
    }
    cancelToken?.throwIfCancelled();

    final rewritten = WebProxyConfig.rewriteInnertubeRequest(uri, headers);
    final effectiveUri = rewritten.uri;
    final effectiveHeaders = kIsWeb
        ? (<String, String>{
            'Content-Type': headers['Content-Type'] ?? 'application/json',
            if (headers['X-YouTube-Client-Name'] != null)
              'X-YouTube-Client-Name': headers['X-YouTube-Client-Name']!,
            if (headers['X-YouTube-Client-Version'] != null)
              'X-YouTube-Client-Version': headers['X-YouTube-Client-Version']!,
            if (headers['X-Goog-Visitor-Id'] != null)
              'X-Goog-Visitor-Id': headers['X-Goog-Visitor-Id']!,
            ...rewritten.extraHeaders,
          })
        : headers;

    return NetworkGuard.retryWithBackoff<Map<String, dynamic>>(
      maxAttempts: NetworkGuard.defaultMaxAttempts,
      baseDelay: retryInterval,
      cancelToken: cancelToken,
      operation: () async {
        try {
          final http.BaseRequest request = cancelToken != null
              ? (http.AbortableRequest('POST', effectiveUri, abortTrigger: cancelToken.trigger)
                ..headers.addAll(effectiveHeaders)
                ..body = jsonEncode(body))
              : (http.Request('POST', effectiveUri)
                ..headers.addAll(effectiveHeaders)
                ..body = jsonEncode(body));

          final streamed = await _httpClient.send(request).timeout(timeout);
          NetworkGuard.ensureSuccess(streamed);
          final bytes = await NetworkGuard.readLimited(
            streamed,
            maxBytes: maxJsonBytes,
          ).timeout(timeout);
          cancelToken?.throwIfCancelled();

          return await NetworkGuard.decodeJsonMapBytes(bytes);
        } on RequestCancelledException {
          rethrow;
        } on http.RequestAbortedException {
          throw const RequestCancelledException();
        } on TimeoutException {
          throw const NetworkTimeoutException();
        } on NetworkException {
          rethrow;
        } on SocketException catch (e) {
          throw NetworkUnavailableException(e.message);
        } on http.ClientException catch (e) {
          throw NetworkUnavailableException(e.message);
        } on FormatException catch (e) {
          throw InvalidResponseException('JSON InnerTube malformé: ${e.message}');
        }
      },
    );
  }

  Future<bool> _probeStreamReachability(
    Uri streamUri, {
    required int totalBytes,
    required String userAgent,
    required Duration timeout,
    CancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    try {
      final probeEnd = totalBytes > 1100000
          ? math.min(totalBytes - 1, 1310719)
          : (totalBytes > 0 ? totalBytes - 1 : 0);
      final http.BaseRequest req = cancelToken != null
          ? (http.AbortableRequest('GET', streamUri, abortTrigger: cancelToken.trigger)
            ..followRedirects = true
            ..headers['Range'] = 'bytes=0-$probeEnd'
            ..headers['User-Agent'] = userAgent
            ..headers['Accept'] = '*/*')
          : (http.Request('GET', streamUri)
            ..followRedirects = true
            ..headers['Range'] = 'bytes=0-$probeEnd'
            ..headers['User-Agent'] = userAgent
            ..headers['Accept'] = '*/*');

      final res = await _httpClient.send(req).timeout(timeout);
      final status = res.statusCode;
      // Ferme immédiatement le flux après réception des en-têtes pour ne pas
      // télécharger inutilement 1.25 Mo lors de la sonde.
      final sub = res.stream.listen((_) {}, onError: (_) {});
      await sub.cancel().catchError((_) {});
      // Ne disqualifie le profil que sur un refus explicite du CDN (401/403/404/410).
      if (status == 200 || status == 206) return true;
      if (status == 401 || status == 403 || status == 404 || status == 410) {
        return false;
      }
      return true;
    } on RequestCancelledException {
      rethrow;
    } on http.RequestAbortedException {
      throw const RequestCancelledException();
    } catch (_) {
      // Sur faible connexion (timeout / handshake lent), on ne jette pas une URL
      // valide : on la livre directement au lecteur pour démarrer le buffer audio.
      return true;
    }
  }

  String? _getFreshCachedVisitor(String profileId) {
    final entry = _visitorDataByProfile[profileId];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.fetchedAt) >= _visitorDataTtl) {
      _visitorDataByProfile.remove(profileId);
      return null;
    }
    return entry.token;
  }

  void _captureVisitorData(String profileId, Map<String, dynamic> json) {
    final extracted = YtJsonParsers.extractVisitorDataFromResponse(json);
    if (extracted != null && extracted.isNotEmpty) {
      _visitorDataByProfile[profileId] = (
        token: extracted,
        fetchedAt: DateTime.now(),
      );
    }
  }

  Future<String?> _resolveVisitorData(
    YtClientProfile profile, {
    required Duration timeout,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    if (!forceRefresh) {
      final cached = _getFreshCachedVisitor(profile.id);
      if (cached != null) return cached;
    }

    // 1. Voie JSON dédiée au profil : interroge `/youtubei/v1/guide` avec le
    // contexte exact du client (ex. VISIONOS ou IOS) pour obtenir un visitorData
    // exempt de flags d'expérimentation WEB incompatibles (zéro HTTP 400).
    try {
      final guideUri = Uri.parse(
        '${YtClientProfiles.web.endpointUrl}/guide?prettyPrint=false',
      );
      final guideJson = await _postJson(
        guideUri,
        headers: profile.buildHeaders(),
        body: {'context': profile.buildContext()},
        timeout: timeout,
        cancelToken: cancelToken,
      );
      final extracted = YtJsonParsers.extractVisitorDataFromResponse(guideJson);
      if (extracted != null && extracted.isNotEmpty) {
        _visitorDataByProfile[profile.id] = (
          token: extracted,
          fetchedAt: DateTime.now(),
        );
        return extracted;
      }
    } on RequestCancelledException {
      rethrow;
    } catch (_) {}

    cancelToken?.throwIfCancelled();
    // 2. Fallback sur `/sw.js_data` avec le User-Agent propre au profil
    try {
      final http.BaseRequest req = cancelToken != null
          ? (http.AbortableRequest(
              'GET',
              Uri.parse('https://www.youtube.com/sw.js_data'),
              abortTrigger: cancelToken.trigger,
            )..headers['User-Agent'] = profile.userAgent)
          : (http.Request(
              'GET',
              Uri.parse('https://www.youtube.com/sw.js_data'),
            )..headers['User-Agent'] = profile.userAgent);
      final res = await _httpClient.send(req).timeout(timeout);
      if (res.statusCode == 200) {
        final bytes =
            await NetworkGuard.readLimited(res, maxBytes: 512 * 1024);
        var raw = utf8.decode(bytes, allowMalformed: true);
        if (raw.startsWith(")]}'")) {
          raw = raw.substring(4);
        }
        final match = RegExp(r'"(Cgt[a-zA-Z0-9_%+/=-]{8,})"').firstMatch(raw);
        if (match != null) {
          final token = match.group(1)!;
          _visitorDataByProfile[profile.id] = (
            token: token,
            fetchedAt: DateTime.now(),
          );
          return token;
        }
      } else {
        await res.stream.drain<void>().catchError((_) {});
      }
    } on http.RequestAbortedException {
      throw const RequestCancelledException();
    } catch (_) {}

    return _visitorDataByProfile[profile.id]?.token;
  }

  bool _shouldPenalizeProfile(Object error) {
    // Une coupure réseau ou un timeout mobile transitoire ne doit pas mettre un
    // profil sain en quarantaine ; en revanche un 403, une réponse invalide ou
    // un contenu refusé sur ce client oui.
    return error is! NetworkUnavailableException &&
        error is! NetworkTimeoutException &&
        error is! TimeoutException;
  }
}
