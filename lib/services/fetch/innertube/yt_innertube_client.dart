import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../network/network_exception.dart';
import '../../network/network_guard.dart';
import '../../network/url_security_policy.dart';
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

  String? _cachedVisitorData;
  DateTime _visitorDataFetchedAt = DateTime.fromMillisecondsSinceEpoch(0);

  YtInnertubeClient({
    http.Client? httpClient,
    YtClientHealthTracker? healthTracker,
    HostResolver hostResolver = InternetAddress.lookup,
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
  }) async {
    final cleanId = videoId.trim();
    if (!_videoIdRegex.hasMatch(cleanId)) {
      throw ArgumentError.value(videoId, 'videoId', 'Identifiant vidéo YouTube invalide.');
    }

    await healthTracker.hydrate();

    final candidates = healthTracker.rankProfiles(
      profiles ?? YtClientProfiles.defaultPlayerProfiles,
    );

    Object? lastError;

    for (final profile in candidates) {
      try {
        // Important : ne jamais injecter le visitorData d'un client (ex. ANDROID)
        // dans un autre profil (ex. ANDROID_VR), sinon YouTube détecte une
        // incohérence d'empreinte ("Sign in to confirm you're not a bot").
        final visitorData = profile.requiresVisitorData
            ? await _resolveVisitorData(timeout: timeout)
            : null;

        final payload = <String, dynamic>{
          'context': profile.buildContext(visitorData: visitorData),
          'videoId': cleanId,
          'contentCheckOk': true,
          'racyCheckOk': true,
        };

        final json = await _postJson(
          Uri.parse(profile.endpointUrl),
          headers: profile.buildHeaders(visitorData: visitorData),
          body: payload,
          timeout: timeout,
        );

        final parsed = YtJsonParsers.parsePlayerResponse(
          json,
          clientId: profile.id,
        );

        if (parsed.manifest.isEmpty) {
          healthTracker.recordFailure(profile.id);
          lastError = ContentUnavailableException(
            parsed.reason ??
                'Aucun flux exploitable via ${profile.id} (${parsed.playabilityStatus}).',
          );
          continue;
        }

        if (verifyStreamReachability) {
          // On sonde en priorité un flux MP4/M4A (itag 140) au-delà de 1 Mio lorsque
          // le fichier dépasse 1.1 Mo, afin d'écarter immédiatement les clients bridés à 1 Mio.
          final mp4Audio = parsed.manifest.audioOnly
              .where((s) => s.container == YtStreamContainer.mp4)
              .withHighestBitrateOrNull();
          final probeStream = mp4Audio ??
              parsed.manifest.audioOnly.withHighestBitrateOrNull() ??
              parsed.manifest.muxed.withHighestBitrateOrNull();
          if (probeStream != null) {
            final probeOffset =
                probeStream.totalBytes > 1100000 ? 1048576 : 0;
            final reachable = await _probeStreamByte(
              probeStream.url,
              offset: probeOffset,
              userAgent: profile.userAgent,
              timeout: const Duration(seconds: 6),
            );
            if (!reachable) {
              healthTracker.recordFailure(profile.id);
              lastError = InvalidResponseException.status(403);
              continue;
            }
          }
        }

        healthTracker.recordSuccess(profile.id);
        return parsed.manifest;
      } catch (e) {
        if (_shouldPenalizeProfile(e)) {
          healthTracker.recordFailure(profile.id);
        }
        lastError = e;
        if (kDebugMode) {
          debugPrint('[YtInnertubeClient] Profil ${profile.id} en échec pour $cleanId: $e');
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

    while (cursor < targetEnd) {
      final chunkEnd = math.min(cursor + maxChunkBytes, targetEnd);
      final response = await NetworkGuard.getWithRedirects(
        client: _httpClient,
        uri: streamInfo.url,
        headers: {
          'Range': 'bytes=$cursor-${chunkEnd - 1}',
          'User-Agent': BrowserHttpClient.userAgentFor(streamInfo.url),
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
        yield chunk;
      }

      if (chunkReceived <= 0) {
        throw const InvalidResponseException('Flux audio interrompu prématurément par le CDN.');
      }
      cursor += chunkReceived;
    }
  }

  /// Recherche de vidéos YouTube en JSON pur (`POST /youtubei/v1/search`).
  Future<List<YtVideoItem>> searchVideos(
    String query, {
    int limit = 20,
    Duration timeout = const Duration(seconds: 6),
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

  Future<Map<String, dynamic>> _postWebEndpoint(
    String endpoint, {
    required Map<String, dynamic> body,
    required Duration timeout,
  }) async {
    const web = YtClientProfiles.web;
    final uri = Uri.parse('${web.endpointUrl}/$endpoint?prettyPrint=false');
    final json = await _postJson(
      uri,
      headers: web.buildHeaders(visitorData: _cachedVisitorData),
      body: {
        'context': web.buildContext(visitorData: _cachedVisitorData),
        ...body,
      },
      timeout: timeout,
    );
    _captureVisitorData(json);
    return json;
  }

  Future<Map<String, dynamic>> _postJson(
    Uri uri, {
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    required Duration timeout,
  }) async {
    if (!UrlSecurityPolicy.isSafePublicHttpsUri(uri)) {
      throw const SecurityValidationException('Endpoint InnerTube non sécurisé.');
    }

    try {
      final request = http.Request('POST', uri)
        ..headers.addAll(headers)
        ..body = jsonEncode(body);

      final streamed = await _httpClient.send(request).timeout(timeout);
      NetworkGuard.ensureSuccess(streamed);
      final bytes = await NetworkGuard.readLimited(
        streamed,
        maxBytes: maxJsonBytes,
      ).timeout(timeout);

      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic>) {
        throw const InvalidResponseException('Objet JSON InnerTube attendu.');
      }
      return decoded;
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
  }

  Future<bool> _probeStreamByte(
    Uri streamUri, {
    int offset = 0,
    required String userAgent,
    required Duration timeout,
  }) async {
    try {
      final req = http.Request('GET', streamUri)
        ..followRedirects = true
        ..headers['Range'] = 'bytes=$offset-$offset'
        ..headers['User-Agent'] = userAgent
        ..headers['Accept'] = '*/*';

      final res = await _httpClient.send(req).timeout(timeout);
      final ok = res.statusCode == 200 || res.statusCode == 206;
      await res.stream.drain<void>().catchError((_) {});
      return ok;
    } catch (_) {
      return false;
    }
  }

  void _captureVisitorData(Map<String, dynamic> json) {
    final extracted = YtJsonParsers.extractVisitorDataFromResponse(json);
    if (extracted != null && extracted.isNotEmpty) {
      _cachedVisitorData = extracted;
      _visitorDataFetchedAt = DateTime.now();
    }
  }

  Future<String?> _resolveVisitorData({required Duration timeout}) async {
    if (_cachedVisitorData != null &&
        DateTime.now().difference(_visitorDataFetchedAt) < _visitorDataTtl) {
      return _cachedVisitorData;
    }

    // 1. Voie JSON propre : appel léger sur `guide` pour récupérer `responseContext.visitorData`
    try {
      final guideJson = await _postWebEndpoint(
        'guide',
        body: const {},
        timeout: timeout,
      );
      final extracted = YtJsonParsers.extractVisitorDataFromResponse(guideJson);
      if (extracted != null && extracted.isNotEmpty) {
        return extracted;
      }
    } catch (_) {}

    // 2. Fallback sur `/sw.js_data` avec recherche tolérante aux changements d'index
    try {
      final req = http.Request(
        'GET',
        Uri.parse('https://www.youtube.com/sw.js_data'),
      )..headers['User-Agent'] = YtClientProfiles.ios.userAgent;
      final res = await _httpClient.send(req).timeout(timeout);
      if (res.statusCode == 200) {
        final bytes =
            await NetworkGuard.readLimited(res, maxBytes: 512 * 1024);
        var raw = utf8.decode(bytes, allowMalformed: true);
        if (raw.startsWith(")]}'")) {
          raw = raw.substring(4);
        }
        final match = RegExp(r'"(Cgt[a-zA-Z0-9_-]{8,}[^"]*)"').firstMatch(raw);
        if (match != null) {
          _cachedVisitorData = match.group(1);
          _visitorDataFetchedAt = DateTime.now();
          return _cachedVisitorData;
        }
      } else {
        await res.stream.drain<void>().catchError((_) {});
      }
    } catch (_) {}

    return _cachedVisitorData;
  }

  bool _shouldPenalizeProfile(Object error) {
    // Une coupure Wi-Fi globale ne doit pas mettre un profil en quarantaine ;
    // en revanche un 403, une réponse invalide ou un contenu refusé sur ce client oui.
    return error is! NetworkUnavailableException;
  }
}
