import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../../models/album.dart';
import '../../models/collection_type.dart';
import '../../utils/io_compat.dart';
import '../database_service.dart';
import '../network/cancel_token.dart';
import '../network/network_exception.dart';
import '../network/network_guard.dart';
import '../network/web_proxy_config.dart';
import 'innertube/yt_innertube.dart';
import 'yt_utils.dart';

/// Specialized service for YouTube Music InnerTube API requests (Official Artists, Albums, Discographies)
class YtMusicInnertubeService {
  final YoutubeExplode _client;
  final BrowserHttpClient _httpClient;
  final YtInnertubeClient _ytInnertubeClient;

  YtMusicInnertubeService({
    YoutubeExplode? client,
    BrowserHttpClient? httpClient,
    YtInnertubeClient? ytInnertubeClient,
  })  : _client = client ?? YoutubeExplode(),
        _httpClient = httpClient ?? BrowserHttpClient(),
        _ytInnertubeClient =
            ytInnertubeClient ?? YtInnertubeClient(httpClient: httpClient);

  // LRU Channel / Artist Details Cache
  final Map<String, ({String title, String logoUrl, String bannerUrl})> _channelCache = {};

  // LRU Artist Releases & Playlists Cache
  final Map<String, ({List<Album> releases, List<Album> playlists})> _artistDiscographyCache = {};

  void clearCache() {
    _channelCache.clear();
    _artistDiscographyCache.clear();
  }

  void invalidateArtistDiscographyCache(String artistName) {
    final clean = artistName.trim().toLowerCase();
    if (clean.isNotEmpty) {
      _artistDiscographyCache.remove(clean);
    }
  }

  static const Map<String, String> _ytHeaders = {
    'Content-Type': 'application/json',
    'X-YouTube-Client-Name': '67',
    'X-YouTube-Client-Version': '1.20250101.01.00',
    'Origin': 'https://music.youtube.com',
  };

  /// Posts to the YouTube Music InnerTube API, raising a typed [NetworkException]
  /// on timeout / connectivity failures instead of silently swallowing them.
  Future<http.Response> _postYT(
    String path,
    String body, {
    Duration timeout = const Duration(seconds: 6),
    CancelToken? cancelToken,
  }) async {
    try {
      final rawUri = Uri.parse('https://music.youtube.com$path');
      final rewritten =
          WebProxyConfig.rewriteInnertubeRequest(rawUri, _ytHeaders);
      final effectiveHeaders = kIsWeb
          ? <String, String>{
              'Content-Type': _ytHeaders['Content-Type']!,
              'X-YouTube-Client-Name': _ytHeaders['X-YouTube-Client-Name']!,
              'X-YouTube-Client-Version':
                  _ytHeaders['X-YouTube-Client-Version']!,
              ...rewritten.extraHeaders,
            }
          : _ytHeaders;
      final res = await NetworkGuard.postAbortable(
        _httpClient,
        rewritten.uri,
        headers: effectiveHeaders,
        body: body,
        cancelToken: cancelToken,
        timeout: timeout,
      );
      return NetworkGuard.ensureSuccess(res);
    } on RequestCancelledException {
      rethrow;
    } on TimeoutException {
      throw const NetworkTimeoutException();
    } on NetworkException {
      rethrow;
    } on SocketException catch (e) {
      throw NetworkUnavailableException(e.message);
    } on http.ClientException catch (e) {
      throw NetworkUnavailableException(e.message);
    }
  }

  static final RegExp _deluxeExtendedSuffixRegex = RegExp(
    r'\s*(?:[\(\[](?:super\s+deluxe|deluxe|extended)(?:\s+(?:edition|version|cut|mix|reissue|remaster(?:ed)?))?[\)\]]|[-–—]\s*(?:super\s+deluxe|deluxe|extended)(?:\s+(?:edition|version))?|\b(?:super\s+deluxe|deluxe|extended)\s+(?:edition|version)\b)\s*$',
    caseSensitive: false,
  );

  static int _editionPriority(String title) {
    final lower = title.toLowerCase();
    if (RegExp(r'\bsuper\s+deluxe\b').hasMatch(lower)) return 3;
    if (RegExp(r'\b(deluxe|extended)\b').hasMatch(lower)) return 2;
    return 0;
  }

  static String _albumBaseKey(String title) {
    var base = title.trim().toLowerCase();
    String prev;
    do {
      prev = base;
      base = base.replaceFirst(_deluxeExtendedSuffixRegex, '').trim();
    } while (base != prev);
    return base.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  /// Lorsqu'un même album existe en version standard et en version Deluxe / Extended,
  /// conserve uniquement la version Deluxe / Extended (les albums sans variante restent intacts).
  @visibleForTesting
  static List<Album> preferDeluxeExtendedAlbums(List<Album> releases) {
    final singles = <Album>[];
    final grouped = <String, List<Album>>{};

    for (final album in releases) {
      if (album.genre == 'Single' || album.tracksCount <= 1) {
        singles.add(album);
        continue;
      }
      final baseKey = _albumBaseKey(album.title);
      final groupKey = baseKey.isNotEmpty ? baseKey : album.id;
      (grouped[groupKey] ??= <Album>[]).add(album);
    }

    final keptAlbums = <Album>[];
    for (final variants in grouped.values) {
      if (variants.length == 1) {
        keptAlbums.add(variants.first);
        continue;
      }
      variants.sort((a, b) {
        final prioCmp = _editionPriority(b.title).compareTo(_editionPriority(a.title));
        if (prioCmp != 0) return prioCmp;
        final yearCmp = b.releaseYear.compareTo(a.releaseYear);
        if (yearCmp != 0) return yearCmp;
        return b.tracksCount.compareTo(a.tracksCount);
      });
      final bestPrio = _editionPriority(variants.first.title);
      if (bestPrio > 0) {
        keptAlbums.add(variants.first);
      } else {
        // Aucune variante Deluxe / Extended : conserve les sorties distinctes
        keptAlbums.addAll(variants);
      }
    }

    return [...keptAlbums, ...singles];
  }

  /// Retrieve separated releases and (optionally) playlists strictly tied to an artist's official catalog
  Future<({List<Album> releases, List<Album> playlists})> getArtistReleasesAndPlaylists(
    String artistName, {
    String artistId = '',
    int limit = 12,
    bool includePlaylists = false,
    CancelToken? cancelToken,
  }) async {
    final cleanName = artistName.trim();
    if (cleanName.isEmpty || cancelToken?.isCancelled == true) {
      return (releases: <Album>[], playlists: <Album>[]);
    }

    final cacheKey = cleanName.toLowerCase();
    if (_artistDiscographyCache.containsKey(cacheKey)) {
      final cached = _artistDiscographyCache[cacheKey]!;
      if (!includePlaylists && cached.playlists.isNotEmpty) {
        return (releases: cached.releases, playlists: const <Album>[]);
      }
      if (!includePlaylists || cached.playlists.isNotEmpty) {
        return cached;
      }
    }

    try {
      final List<Album> releases = [];
      final List<Album> playlists = [];
      final Set<String> seenIds = {};

      // 1. Utilise directement l'artistId officiel connu (UC... / MP...) si présent,
      // sinon recherche YouTube Music en vérifiant strictement le type Artiste.
      String? artistBrowseId =
          (artistId.startsWith('UC') || artistId.startsWith('MP'))
              ? artistId
              : null;

      if (artistBrowseId == null) {
        final searchBody = jsonEncode({
          'context': {
            'client': {
              'clientName': 'WEB_REMIX',
              'clientVersion': '1.20240101.01.00',
              'hl': 'en',
              'gl': 'US',
            }
          },
          'query': cleanName,
        });
        final searchRes = await _postYT(
          '/youtubei/v1/search',
          searchBody,
          timeout: const Duration(seconds: 5),
          cancelToken: cancelToken,
        );
        final searchJson = await NetworkGuard.decodeJsonMapBytes(searchRes.bodyBytes);
        final contents = searchJson['contents']?['tabbedSearchResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']?['sectionListRenderer']?['contents'] as List? ?? [];

        for (final s in contents) {
          if (s is Map<String, dynamic>) {
            // 1. Check musicCardShelfRenderer (Top result card — uniquement si c'est bien un artiste)
            final card = s['musicCardShelfRenderer'];
            if (card != null) {
              final nav = card['title']?['runs']?[0]?['navigationEndpoint'] ?? card['navigationEndpoint'];
              final bId = nav?['browseEndpoint']?['browseId'] as String?;
              final pageType = nav?['browseEndpoint']?['browseEndpointContextSupportedConfigs']?['browseEndpointContextMusicConfig']?['pageType'] as String?;
              if (bId != null &&
                  bId.isNotEmpty &&
                  (pageType == 'MUSIC_PAGE_TYPE_ARTIST' || bId.startsWith('UC'))) {
                artistBrowseId = bId;
                break;
              }
            }

            // 2. Check musicShelfRenderer items
            final items = s['musicShelfRenderer']?['contents'] as List? ?? [];
            for (final it in items) {
              final flex = it['musicResponsiveListItemRenderer']?['flexColumns'] as List? ?? [];
              for (final col in flex) {
                final runs = col['musicResponsiveListItemFlexColumnRenderer']?['text']?['runs'] as List? ?? [];
                for (final r in runs) {
                  final nav = r['navigationEndpoint']?['browseEndpoint'];
                  final bId = nav?['browseId'] as String?;
                  final pageType = nav?['browseEndpointContextSupportedConfigs']?['browseEndpointContextMusicConfig']?['pageType'] as String?;
                  if (bId != null && pageType == 'MUSIC_PAGE_TYPE_ARTIST') {
                    artistBrowseId = bId;
                    break;
                  }
                }
                if (artistBrowseId != null) break;
              }
              if (artistBrowseId != null) break;

              final navEndpoint = it['musicResponsiveListItemRenderer']?['navigationEndpoint'];
              final bId = navEndpoint?['browseEndpoint']?['browseId'] as String?;
              final pageType = navEndpoint?['browseEndpoint']?['browseEndpointContextSupportedConfigs']?['browseEndpointContextMusicConfig']?['pageType'] as String?;
              if (bId != null && pageType == 'MUSIC_PAGE_TYPE_ARTIST') {
                artistBrowseId = bId;
                break;
              }
            }
          }
          if (artistBrowseId != null) break;
        }
      }

      // 2. Si l'artiste a été trouvé sur YouTube Music, récupérer ses sorties officielles
      String extractedAvatar = '';
      if (artistBrowseId != null) {
        final browseBody = jsonEncode({
          'context': {
            'client': {
              'clientName': 'WEB_REMIX',
              'clientVersion': '1.20240101.01.00',
              'hl': 'en',
              'gl': 'US',
            }
          },
          'browseId': artistBrowseId,
        });
        final browseRes = await _postYT(
          '/youtubei/v1/browse',
          browseBody,
          cancelToken: cancelToken,
        );
        final browseJson = await NetworkGuard.decodeJsonMapBytes(browseRes.bodyBytes);

        // Extraire la bannière et l'avatar HD de l'artiste depuis le header de YouTube Music
        final header = browseJson['header'];
        final visualHeader = header?['musicVisualHeaderRenderer'] ??
            header?['musicImmersiveHeaderRenderer'] ??
            header?['musicHeaderRenderer'];
        if (visualHeader != null) {
          final bannerThumbs = visualHeader['thumbnail']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List? ?? [];
          var avatarThumbs = visualHeader['foregroundThumbnail']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List? ?? [];
          if (avatarThumbs.isEmpty) {
            avatarThumbs = visualHeader['avatar']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List? ?? [];
          }
          if (avatarThumbs.isEmpty) {
            avatarThumbs = visualHeader['thumbnail']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List? ?? [];
          }
          String banner = bannerThumbs.isNotEmpty ? bannerThumbs.last['url'] as String? ?? '' : '';
          String avatar = avatarThumbs.isNotEmpty ? avatarThumbs.last['url'] as String? ?? '' : '';

          if (banner.contains('=')) {
            banner = banner.split('=')[0] + '=w2880-h1200-l90-rj';
          }
          if (avatar.contains('=')) {
            avatar = avatar.split('=')[0] + '=w600-h600-l90-rj';
          }

          extractedAvatar = avatar;

          if (avatar.isNotEmpty || banner.isNotEmpty) {
            final cacheEntry = (
              title: cleanName,
              logoUrl: avatar,
              bannerUrl: banner,
            );
            _channelCache[cleanName.toLowerCase()] = cacheEntry;
            if (artistBrowseId.isNotEmpty) {
              _channelCache[artistBrowseId] = cacheEntry;
            }
            if (artistId.isNotEmpty) {
              _channelCache[artistId.toLowerCase()] = cacheEntry;
            }
          }
        }

        final sections = browseJson['contents']?['singleColumnBrowseResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']?['sectionListRenderer']?['contents'] as List? ??
            browseJson['contents']?['sectionListRenderer']?['contents'] as List? ??
            [];

        for (final sec in sections) {
          final shelf = sec['musicCarouselShelfRenderer'] ?? sec['musicShelfRenderer'];
          if (shelf == null) continue;

          final headerRuns = shelf['header']?['musicCarouselShelfBasicHeaderRenderer']?['title']?['runs'] as List? ?? [];
          final sectionTitle = headerRuns.map((r) => r['text']).join('').toLowerCase();

          final isSinglesShelf = sectionTitle.contains('single') || sectionTitle.contains('ep');
          final isAlbumsShelf = sectionTitle.contains('album') || sectionTitle.contains('release') || sectionTitle.contains('discograph');
          final isAlbumOrSingle = isAlbumsShelf || isSinglesShelf;
          final isPlaylistSection = sectionTitle.contains('playlist') || sectionTitle.contains('featured') || sectionTitle.contains('sélection') || sectionTitle.contains('mix') || sectionTitle.contains('appears on');

          // Économie CPU / RAM / réseau : ignore entièrement les étagères de playlists lorsqu'elles ne sont pas demandées
          if (!includePlaylists && isPlaylistSection && !isAlbumOrSingle) {
            continue;
          }

          void parseTwoRow(
            dynamic it, {
            required bool isAlbumOrSingle,
            required bool isPlaylistSection,
            required bool fromSinglesShelf,
          }) {
            final twoRow = it['musicTwoRowItemRenderer'];
            if (twoRow == null) return;

            final titleRuns = twoRow['title']?['runs'] as List? ?? [];
            final albumTitle = titleRuns.map((r) => r['text']).join('').trim();
            if (albumTitle.isEmpty) return;

            final nav = twoRow['navigationEndpoint']?['browseEndpoint'];
            final browseId = nav?['browseId'] as String? ?? '';
            if (browseId.isEmpty || seenIds.contains(browseId)) return;

            final subtitleRuns = twoRow['subtitle']?['runs'] as List? ?? [];
            final subtitleText = subtitleRuns.map((r) => r['text']).join(' ').toLowerCase();

            final rawLower = albumTitle.toLowerCase();
            final artistLower = cleanName.toLowerCase();
            final isArtistPlaylist = rawLower.contains(artistLower) ||
                subtitleText.contains(artistLower) ||
                sectionTitle.contains('by $artistLower');

            if (!isAlbumOrSingle && !isArtistPlaylist) {
              return;
            }

            seenIds.add(browseId);

            final thumbs = twoRow['thumbnailRenderer']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List? ?? [];
            String cover = thumbs.isNotEmpty ? thumbs.last['url'] as String? ?? '' : '';
            if (cover.contains('=')) {
              cover = cover.split('=')[0] + '=w600-h600-l90-rj';
            }

            int releaseYear = DateTime.now().year;
            for (final sub in subtitleRuns) {
              final txt = sub['text'] as String? ?? '';
              final y = int.tryParse(txt.trim());
              if (y != null && y > 1950 && y <= DateTime.now().year + 1) {
                releaseYear = y;
                break;
              }
            }

            final subtitleSaysAlbum = subtitleText.contains('album');
            final isEP = subtitleRuns.any((r) => (r['text'] as String? ?? '').trim().toLowerCase() == 'ep');
            final isSingle = subtitleText.contains('single') ||
                (fromSinglesShelf && !subtitleSaysAlbum && !isEP);

            final cleanedTitle = YtUtils.cleanTitle(albumTitle, artist: cleanName);
            final albumObj = Album(
              id: browseId,
              title: cleanedTitle,
              artist: cleanName,
              artistId: artistBrowseId ?? '',
              coverUrl: cover,
              releaseYear: releaseYear,
              tracksCount: isSingle ? 1 : (isEP ? 5 : 12),
              genre: isSingle
                  ? 'Single'
                  : (isEP
                      ? 'EP'
                      : (isAlbumOrSingle ? 'Sortie Officielle' : 'Playlist Officielle')),
              ambientColor: YtUtils.pickAmbientColor(browseId),
            );

            if (isAlbumOrSingle) {
              releases.add(albumObj);
            } else if (isPlaylistSection) {
              if (includePlaylists) playlists.add(albumObj);
            } else {
              releases.add(albumObj);
            }
          }

          final items = shelf['contents'] as List? ?? [];
          for (final it in items) {
            parseTwoRow(
              it,
              isAlbumOrSingle: isAlbumOrSingle,
              isPlaylistSection: isPlaylistSection,
              fromSinglesShelf: isSinglesShelf,
            );
          }

          // Charger la discographie intégrale via le bouton officiel "Voir tout" (More / Full Grid)
          final header = shelf['header']?['musicCarouselShelfBasicHeaderRenderer'];
          final moreEndpoint = header?['moreContentEndpoint']?['browseEndpoint'] ??
              header?['title']?['runs']?[0]?['navigationEndpoint']?['browseEndpoint'];
          final moreBrowseId = moreEndpoint?['browseId'] as String?;
          final moreParams = moreEndpoint?['params'] as String?;

          if (moreBrowseId != null && isAlbumOrSingle) {
            try {
              final moreRes = await _postYT(
                '/youtubei/v1/browse',
                jsonEncode({
                  'context': {
                    'client': {
                      'clientName': 'WEB_REMIX',
                      'clientVersion': '1.20240101.01.00',
                      'hl': 'en',
                      'gl': 'US',
                    }
                  },
                  'browseId': moreBrowseId,
                  if (moreParams != null) 'params': moreParams,
                }),
                timeout: const Duration(seconds: 5),
                cancelToken: cancelToken,
              );
              final moreJson = await NetworkGuard.decodeJsonMapBytes(moreRes.bodyBytes);
              final gridItems = moreJson['contents']?['singleColumnBrowseResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']?['sectionListRenderer']?['contents']?[0]?['gridRenderer']?['items'] as List? ??
                  moreJson['contents']?['sectionListRenderer']?['contents']?[0]?['gridRenderer']?['items'] as List? ??
                  [];
              for (final git in gridItems) {
                parseTwoRow(
                  git,
                  isAlbumOrSingle: isAlbumOrSingle,
                  isPlaylistSection: false,
                  fromSinglesShelf: isSinglesShelf,
                );
              }
            } catch (_) {}
          }
        }
      }

      // 2b. Économie réseau : ne lance les 3 recherches de secours par titres
      // QUE si la page officielle de l'artiste n'a remonté aucune sortie.
      final queriesToSearch = releases.isEmpty
          ? [cleanName, '$cleanName album']
          : const <String>[];
      for (final q in queriesToSearch) {
        try {
          final artistTracksSearch = await _postYT('/youtubei/v1/search', jsonEncode({
            'context': {
              'client': {
                'clientName': 'WEB_REMIX',
                'clientVersion': '1.20240101.01.00',
                'hl': 'en',
                'gl': 'FR',
              }
            },
            'query': q,
            'params': 'EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D', // Tracks filter
          }), timeout: const Duration(seconds: 4));
          final searchJson = NetworkGuard.decodeJsonObject(artistTracksSearch);

          void extractTrackAlbums(dynamic obj) {
            if (obj is Map<String, dynamic>) {
              if (obj.containsKey('musicResponsiveListItemRenderer')) {
                final renderer = obj['musicResponsiveListItemRenderer'];
                final flexColumns = renderer['flexColumns'] as List<dynamic>? ?? [];

                String trackArtist = '';
                String albumTitle = '';
                String albumBrowseId = '';

                if (flexColumns.length > 1) {
                  final runs = flexColumns[1]?['musicResponsiveListItemFlexColumnRenderer']?['text']?['runs'] as List<dynamic>?;
                  if (runs != null && runs.isNotEmpty) {
                    trackArtist = runs[0]['text'] ?? '';
                    for (final r in runs) {
                      final nav = r['navigationEndpoint']?['browseEndpoint']?['browseId'] as String?;
                      if (nav != null && (nav.startsWith('MPREb_') || nav.startsWith('OLAK5uy_') || nav.startsWith('VL') || nav.startsWith('PL'))) {
                        albumBrowseId = nav;
                        albumTitle = r['text'] ?? '';
                      }
                    }
                  }
                }

                if (flexColumns.length > 2) {
                  final runs = flexColumns[2]?['musicResponsiveListItemFlexColumnRenderer']?['text']?['runs'] as List<dynamic>?;
                  if (runs != null && runs.isNotEmpty) {
                    for (final r in runs) {
                      final nav = r['navigationEndpoint']?['browseEndpoint']?['browseId'] as String?;
                      if (nav != null && (nav.startsWith('MPREb_') || nav.startsWith('OLAK5uy_') || nav.startsWith('VL') || nav.startsWith('PL'))) {
                        albumBrowseId = nav;
                        albumTitle = r['text'] ?? '';
                        break;
                      }
                    }
                  }
                }

                // Si le morceau appartient bien à cet artiste et pointe vers un vrai album
                if (trackArtist.toLowerCase().contains(cleanName.toLowerCase()) &&
                    albumBrowseId.isNotEmpty &&
                    albumTitle.isNotEmpty &&
                    albumTitle != 'Single' &&
                    albumTitle != 'Single Web' &&
                    !seenIds.contains(albumBrowseId)) {
                  seenIds.add(albumBrowseId);

                  final thumbs = renderer['thumbnail']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List<dynamic>? ?? [];
                  String cover = thumbs.isNotEmpty ? thumbs.last['url'] as String? ?? '' : '';
                  if (cover.contains('=')) {
                    cover = cover.split('=')[0] + '=w600-h600-l90-rj';
                  }

                  releases.add(Album(
                    id: albumBrowseId,
                    title: YtUtils.cleanTitle(albumTitle, artist: cleanName),
                    artist: cleanName,
                    artistId: artistBrowseId ?? '',
                    coverUrl: cover,
                    releaseYear: DateTime.now().year,
                    tracksCount: 12,
                    genre: 'Sortie Officielle',
                    ambientColor: YtUtils.pickAmbientColor(albumBrowseId),
                  ));
                }
                return;
              }
              for (final v in obj.values) extractTrackAlbums(v);
            } else if (obj is List<dynamic>) {
              for (final item in obj) extractTrackAlbums(item);
            }
          }

          extractTrackAlbums(searchJson);
        } catch (_) {}
      }

      // 2c. Fusionner uniquement les vraies sorties officielles locales (sans fantômes
      // local_alb_/album_, sans playlists et sans doublons de titre avec YouTube Music).
      try {
        final seenTitles = <String>{
          for (final r in releases) r.title.trim().toLowerCase(),
        };
        final localAlbums = await DatabaseService.instance.getAlbumsByArtist(
          cleanName,
          artistId: artistBrowseId ?? '',
        );
        for (final loc in localAlbums) {
          final isPromotedUnofficialAlbum = loc.id.startsWith('PL') &&
              loc.collectionType == CollectionType.album &&
              !loc.genre.toLowerCase().contains('playlist');
          final isGhostOrSynthetic = loc.id.startsWith('local_alb_') ||
              loc.id.startsWith('album_') ||
              (!isPromotedUnofficialAlbum && loc.id.startsWith('PL')) ||
              loc.id.startsWith('VL');
          final isPlaylist = loc.genre.toLowerCase().contains('playlist');
          final titleKey = loc.title.trim().toLowerCase();
          if (isGhostOrSynthetic ||
              isPlaylist ||
              loc.coverUrl.isEmpty ||
              seenIds.contains(loc.id) ||
              (titleKey.isNotEmpty && seenTitles.contains(titleKey))) {
            continue;
          }
          seenIds.add(loc.id);
          if (titleKey.isNotEmpty) seenTitles.add(titleKey);
          releases.add(loc);
        }
      } catch (_) {}

      // Persister l'artiste en base SQLite
      if (artistBrowseId != null) {
        unawaited(DatabaseService.instance.saveArtistIndex(
          cleanName,
          artistId: artistBrowseId,
          avatarUrl: extractedAvatar,
        ));
      }

      // 3. Fallback standard YouTube si YouTube Music n'a rien renvoyé
      if (releases.isEmpty && playlists.isEmpty) {
        cancelToken?.throwIfCancelled();
        if (kIsWeb) {
          final ytPlaylists = await _ytInnertubeClient.searchPlaylists(
            '$cleanName Official Album',
            limit: 15,
          );
          for (final item in ytPlaylists) {
            if (!seenIds.contains(item.id)) {
              seenIds.add(item.id);
              final title = item.title.trim();
              final isRelease = item.videoCount <= 28;
              final alb = Album(
                id: item.id,
                title: title,
                artist: cleanName,
                artistId: artistId,
                coverUrl: item.thumbnailUrl,
                releaseYear: DateTime.now().year,
                tracksCount: item.videoCount,
                genre: isRelease ? 'Sortie Officielle' : 'Playlist Artiste',
                ambientColor: YtUtils.pickAmbientColor(item.id),
              );
              if (isRelease) {
                releases.add(alb);
              } else if (includePlaylists) {
                playlists.add(alb);
              }
            }
          }
        } else {
          final ytSearch = await NetworkGuard.retryWithBackoff<List<SearchResult>>(
            cancelToken: cancelToken,
            operation: () async {
              try {
                return await _client.search
                    .searchContent('$cleanName Official Album', filter: TypeFilters.playlist)
                    .timeout(const Duration(seconds: 6))
                    .then((v) => v.toList());
              } on TimeoutException {
                throw const NetworkTimeoutException();
              } on SocketException catch (e) {
                throw NetworkUnavailableException(e.message);
              } on http.ClientException catch (e) {
                throw NetworkUnavailableException(e.message);
              }
            },
            maxAttempts: 2,
          );

          for (final item in ytSearch) {
            if (item is SearchPlaylist && !seenIds.contains(item.id.value)) {
              seenIds.add(item.id.value);
              final title = item.title.trim();
              final isRelease = item.videoCount <= 28;

              final alb = Album(
                id: item.id.value,
                title: title,
                artist: cleanName,
                artistId: artistId,
                coverUrl: item.thumbnails.isNotEmpty ? item.thumbnails.last.url.toString() : '',
                releaseYear: DateTime.now().year,
                tracksCount: item.videoCount,
                genre: isRelease ? 'Sortie Officielle' : 'Playlist Artiste',
                ambientColor: YtUtils.pickAmbientColor(item.id.value),
              );

              if (isRelease) {
                releases.add(alb);
              } else if (includePlaylists) {
                playlists.add(alb);
              }
            }
          }
        }
      }

      // 4. Conserve uniquement les versions Deluxe / Extended lorsqu'elles coexistent
      // avec l'album standard, puis tri chronologique (plus récent -> plus ancien).
      final dedupedReleases = preferDeluxeExtendedAlbums(releases);
      releases
        ..clear()
        ..addAll(dedupedReleases);
      releases.sort((a, b) {
        final yearCmp = b.releaseYear.compareTo(a.releaseYear);
        if (yearCmp != 0) return yearCmp;
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });

      final result = (releases: releases, playlists: playlists);
      if (_artistDiscographyCache.length >= 40) {
        _artistDiscographyCache.remove(_artistDiscographyCache.keys.first);
      }
      _artistDiscographyCache[cacheKey] = result;
      return result;
    } on RequestCancelledException {
      return (releases: <Album>[], playlists: <Album>[]);
    } catch (e) {
      if (kDebugMode) debugPrint('[Innertube] Error fetching releases: $e');
      if (e is NetworkException) rethrow;
      return (releases: <Album>[], playlists: <Album>[]);
    }
  }

  /// Get HD Channel details (Avatar, Banner, Title)
  Future<({String title, String logoUrl, String bannerUrl})?> getChannelDetails(String channelId) async {
    if (channelId.isEmpty) return null;
    if (_channelCache.containsKey(channelId)) return _channelCache[channelId];

    try {
      final ({String title, String logoUrl, String bannerUrl}) result;
      if (kIsWeb) {
        final channel = await _ytInnertubeClient.getChannelDetails(channelId);
        if (channel == null) return null;
        result = (
          title: channel.title,
          logoUrl: channel.logoUrl,
          bannerUrl: channel.bannerUrl,
        );
      } else {
        final channel = await _client.channels.get(channelId).timeout(const Duration(seconds: 4));
        result = (
          title: channel.title,
          logoUrl: channel.logoUrl,
          bannerUrl: channel.bannerUrl,
        );
      }
      if (_channelCache.length >= 60) _channelCache.remove(_channelCache.keys.first);
      _channelCache[channelId] = result;
      return result;
    } catch (_) {
      return null;
    }
  }

  /// Extrait uniquement le header HD (logo + bannière) de l'artiste sur YouTube Music
  /// en maximum 1 ou 2 requêtes légères, sans aspirer toute la discographie ni les grilles.
  Future<({String title, String logoUrl, String bannerUrl})?> _fetchArtistHeaderOnly(
    String cleanName, {
    String artistId = '',
    CancelToken? cancelToken,
  }) async {
    try {
      String? artistBrowseId =
          (artistId.startsWith('UC') || artistId.startsWith('MP')) ? artistId : null;

      if (artistBrowseId == null) {
        final searchBody = jsonEncode({
          'context': {
            'client': {
              'clientName': 'WEB_REMIX',
              'clientVersion': '1.20240101.01.00',
              'hl': 'en',
              'gl': 'US',
            }
          },
          'query': cleanName,
        });
        final searchRes = await _postYT(
          '/youtubei/v1/search',
          searchBody,
          timeout: const Duration(seconds: 5),
          cancelToken: cancelToken,
        );
        final searchJson = await NetworkGuard.decodeJsonMapBytes(searchRes.bodyBytes);
        final contents = searchJson['contents']?['tabbedSearchResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']?['sectionListRenderer']?['contents'] as List? ?? [];
        for (final s in contents) {
          if (s is! Map<String, dynamic>) continue;
          final card = s['musicCardShelfRenderer'];
          if (card != null) {
            final nav = card['title']?['runs']?[0]?['navigationEndpoint'] ?? card['navigationEndpoint'];
            final bId = nav?['browseEndpoint']?['browseId'] as String?;
            if (bId != null && bId.isNotEmpty) {
              artistBrowseId = bId;
              break;
            }
          }
          final items = s['musicShelfRenderer']?['contents'] as List? ?? [];
          for (final it in items) {
            final navEndpoint = it['musicResponsiveListItemRenderer']?['navigationEndpoint'];
            final bId = navEndpoint?['browseEndpoint']?['browseId'] as String?;
            final pageType = navEndpoint?['browseEndpoint']?['browseEndpointContextSupportedConfigs']?['browseEndpointContextMusicConfig']?['pageType'] as String?;
            if (bId != null && pageType == 'MUSIC_PAGE_TYPE_ARTIST') {
              artistBrowseId = bId;
              break;
            }
          }
          if (artistBrowseId != null) break;
        }
      }

      if (artistBrowseId == null || cancelToken?.isCancelled == true) return null;

      final browseRes = await _postYT(
        '/youtubei/v1/browse',
        jsonEncode({
          'context': {
            'client': {
              'clientName': 'WEB_REMIX',
              'clientVersion': '1.20240101.01.00',
              'hl': 'en',
              'gl': 'US',
            }
          },
          'browseId': artistBrowseId,
        }),
        cancelToken: cancelToken,
      );
      final browseJson = await NetworkGuard.decodeJsonMapBytes(browseRes.bodyBytes);
      final header = browseJson['header'];
      final visualHeader = header?['musicVisualHeaderRenderer'] ??
          header?['musicImmersiveHeaderRenderer'] ??
          header?['musicHeaderRenderer'];
      if (visualHeader == null) return null;

      final bannerThumbs = visualHeader['thumbnail']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List? ?? [];
      var avatarThumbs = visualHeader['foregroundThumbnail']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List? ?? [];
      if (avatarThumbs.isEmpty) {
        avatarThumbs = visualHeader['avatar']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'] as List? ?? [];
      }
      if (avatarThumbs.isEmpty) {
        avatarThumbs = bannerThumbs;
      }
      var banner = bannerThumbs.isNotEmpty ? (bannerThumbs.last['url'] as String? ?? '') : '';
      var avatar = avatarThumbs.isNotEmpty ? (avatarThumbs.last['url'] as String? ?? '') : '';
      if (banner.contains('=')) banner = '${banner.split('=')[0]}=w2880-h1200-l90-rj';
      if (avatar.contains('=')) avatar = '${avatar.split('=')[0]}=w600-h600-l90-rj';

      if (avatar.isEmpty && banner.isEmpty) return null;
      final entry = (title: cleanName, logoUrl: avatar, bannerUrl: banner);
      if (_channelCache.length >= 60) _channelCache.remove(_channelCache.keys.first);
      _channelCache[cleanName.toLowerCase()] = entry;
      _channelCache[artistBrowseId] = entry;
      if (artistId.isNotEmpty) _channelCache[artistId.toLowerCase()] = entry;
      return entry;
    } catch (_) {
      return null;
    }
  }

  /// Get HD artist channel details by artist name or ID
  Future<({String title, String logoUrl, String bannerUrl})?> getArtistChannelDetails(
    String artistName, {
    String artistId = '',
    CancelToken? cancelToken,
  }) async {
    final cleanName = artistName.trim();
    final cacheKey = artistId.isNotEmpty ? artistId : cleanName.toLowerCase();
    if (_channelCache.containsKey(cacheKey) && _channelCache[cacheKey]!.logoUrl.isNotEmpty) {
      return _channelCache[cacheKey];
    }
    if (_channelCache.containsKey(cleanName.toLowerCase()) &&
        _channelCache[cleanName.toLowerCase()]!.logoUrl.isNotEmpty) {
      return _channelCache[cleanName.toLowerCase()];
    }

    if (cleanName.isEmpty || cancelToken?.isCancelled == true) return null;

    // 1. Extraction légère uniquement du header YouTube Music (sans aspirer la discographie)
    final headerDetails = await _fetchArtistHeaderOnly(
      cleanName,
      artistId: artistId,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled == true) return null;
    if (headerDetails != null && headerDetails.logoUrl.isNotEmpty) {
      return headerDetails;
    }

    if (cancelToken?.isCancelled == true) return null;
    // 2. Si artistId (ex: UC...) est présent, charger les détails de la chaîne YouTube
    if (artistId.isNotEmpty && artistId.startsWith('UC')) {
      final details = await getChannelDetails(artistId);
      if (cancelToken?.isCancelled == true) return null;
      if (details != null && details.logoUrl.isNotEmpty) {
        _channelCache[cacheKey] = details;
        return details;
      }
    }

    if (cancelToken?.isCancelled == true) return null;
    // 3. Fallback: recherche de la chaîne YouTube officielle de l'artiste pour extraire son avatar HD
    try {
      if (kIsWeb) {
        final channels = await _ytInnertubeClient.searchChannels(cleanName, limit: 1);
        if (channels.isNotEmpty) {
          final ch = channels.first;
          final details = (await getChannelDetails(ch.id)) ??
              (title: ch.title, logoUrl: ch.logoUrl, bannerUrl: ch.bannerUrl);
          if (details.logoUrl.isNotEmpty) {
            _channelCache[cacheKey] = details;
            return details;
          }
        }
      } else {
        final channels = await _client.search.search(cleanName, filter: TypeFilters.channel).timeout(const Duration(seconds: 3));
        if (channels.isNotEmpty) {
          final chId = channels.first.id.value;
          final details = await getChannelDetails(chId);
          if (details != null && details.logoUrl.isNotEmpty) {
            _channelCache[cacheKey] = details;
            return details;
          }
        }
      }
    } catch (_) {}

    if (_channelCache.containsKey(cacheKey)) return _channelCache[cacheKey];
    return null;
  }
}
