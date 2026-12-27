import 'dart:async';
import 'dart:convert';
import 'package:just_audio/just_audio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../models/track.dart';
import '../models/album.dart';
import '../models/artist.dart';
import '../models/search_engine_response.dart';
import 'fetch/innertube/yt_innertube.dart';
import 'fetch/yt_utils.dart';
import 'fetch/yt_music_innertube_service.dart';
import 'fetch/yt_stream_resolver.dart';
import 'fetch/yt_search_service.dart';
import 'database_service.dart';
import 'network/cancel_token.dart';

export 'fetch/yt_utils.dart';
export 'fetch/yt_music_innertube_service.dart';
export 'fetch/yt_stream_resolver.dart';
export 'fetch/yt_search_service.dart';

/// Lightweight facade orchestrating specialized fetch services
class AudioFetchService {
  static final AudioFetchService instance = AudioFetchService._create();

  final BrowserHttpClient _browserClient;
  final YoutubeExplode _client;
  final YtMusicInnertubeService _innertubeService;
  final YtStreamResolver _streamResolver;
  final YtSearchService _searchService;

  factory AudioFetchService._create({
    BrowserHttpClient? browserClient,
    YoutubeExplode? client,
  }) {
    final sharedBrowser = browserClient ?? BrowserHttpClient();
    final sharedClient = client ?? YoutubeExplode();
    final sharedYtInnertubeClient = YtInnertubeClient(httpClient: sharedBrowser);
    final sharedInnertube = YtMusicInnertubeService(
      client: sharedClient,
      httpClient: sharedBrowser,
      ytInnertubeClient: sharedYtInnertubeClient,
    );
    return AudioFetchService._internal(
      browserClient: sharedBrowser,
      client: sharedClient,
      innertubeService: sharedInnertube,
      streamResolver: YtStreamResolver(browserClient: sharedBrowser),
      searchService: YtSearchService(
        client: sharedClient,
        innertubeService: sharedInnertube,
        httpClient: sharedBrowser,
        ytInnertubeClient: sharedYtInnertubeClient,
      ),
    );
  }

  AudioFetchService._internal({
    required BrowserHttpClient browserClient,
    required YoutubeExplode client,
    required YtMusicInnertubeService innertubeService,
    required YtStreamResolver streamResolver,
    required YtSearchService searchService,
  })  : _browserClient = browserClient,
        _client = client,
        _innertubeService = innertubeService,
        _streamResolver = streamResolver,
        _searchService = searchService;

  // Service Accessors
  YoutubeExplode get ytClient => _client;
  YtMusicInnertubeService get innertubeService => _innertubeService;
  YtStreamResolver get streamResolver => _streamResolver;
  YtSearchService get searchService => _searchService;

  // Utility Delegations for Backwards Compatibility
  Map<String, String> parseCleanTitleAndArtist(String rawTitle, String author) =>
      YtUtils.parseCleanTitleAndArtist(rawTitle, author);

  int parseDurationString(String durationStr) =>
      YtUtils.parseDurationString(durationStr);

  String getBestThumbnail(Video video) =>
      YtUtils.getBestThumbnail(video);

  String formatCompactViews(int views) =>
      YtUtils.formatCompactViews(views);

  bool matchesExplicitRequirement(String videoTitle, bool targetExplicit) =>
      YtUtils.matchesExplicitRequirement(videoTitle, targetExplicit);

  dynamic findDeepKey(dynamic obj, String targetKey) =>
      YtUtils.findDeepKey(obj, targetKey);

  void clearCache() {
    _innertubeService.clearCache();
    _streamResolver.clearCache();
    _searchService.clearCache();
  }

  void dispose() {
    _searchService.dispose();
    _client.close();
    _browserClient.close();
  }

  // --- YouTube Music InnerTube Delegations ---

  Future<({List<Album> releases, List<Album> playlists})> getArtistReleasesAndPlaylists(
    String artistName, {
    String artistId = '',
    int limit = 60,
    bool includePlaylists = false,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      return (releases: <Album>[], playlists: <Album>[]);
    }
    final cacheKey = 'youtube:discography:v2:$artistId:$artistName';
    final cached = await DatabaseService.instance.readSearchCache(cacheKey);
    if (cancelToken?.isCancelled == true) {
      return (releases: <Album>[], playlists: <Album>[]);
    }
    if (cached != null) {
      final payload = jsonDecode(cached) as Map<String, dynamic>;
      final cachedReleases = (payload['releases'] as List<dynamic>? ?? [])
          .map((item) => Album.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList();
      return (
        releases: YtMusicInnertubeService.preferDeluxeExtendedAlbums(cachedReleases),
        playlists: includePlaylists
            ? (payload['playlists'] as List<dynamic>? ?? [])
                .map((item) => Album.fromJson(Map<String, dynamic>.from(item as Map)))
                .toList()
            : const <Album>[],
      );
    }

    final result = await _innertubeService.getArtistReleasesAndPlaylists(
      artistName,
      artistId: artistId,
      limit: limit,
      includePlaylists: includePlaylists,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled == true) return result;
    unawaited(DatabaseService.instance.writeSearchCache(
      cacheKey: cacheKey,
      cacheType: 'youtube_discography',
      queryText: artistName,
      payload: jsonEncode({
        'artistId': artistId,
        'artistName': artistName,
        'releases': result.releases.map((item) => item.toJson()).toList(),
        'playlists': result.playlists.map((item) => item.toJson()).toList(),
      }),
      ttl: const Duration(minutes: 15),
    ));
    return result;
  }

  Future<({String title, String logoUrl, String bannerUrl})?> getChannelDetails(String channelId) =>
      _innertubeService.getChannelDetails(channelId);

  Future<({String title, String logoUrl, String bannerUrl})?> getArtistChannelDetails(
    String artistName, {
    String artistId = '',
    CancelToken? cancelToken,
  }) =>
      _innertubeService.getArtistChannelDetails(
        artistName,
        artistId: artistId,
        cancelToken: cancelToken,
      );

  // --- Search Delegations ---

  Future<List<Track>> searchInnerTubeMusicTracks(
    String query, {
    int limit = 3,
    CancelToken? cancelToken,
  }) =>
      _searchService.searchInnerTubeMusicTracks(query, limit: limit, cancelToken: cancelToken);

  Future<List<Artist>> searchInnerTubeArtists(
    String query, {
    int limit = 5,
    CancelToken? cancelToken,
  }) =>
      _searchService.searchInnerTubeArtists(query, limit: limit, cancelToken: cancelToken);

  Future<List<Track>> searchOnlineTracks(
    String query, {
    int limit = 3,
    CancelToken? cancelToken,
  }) =>
      _searchService.searchOnlineTracks(query, limit: limit, cancelToken: cancelToken);

  Future<List<Album>> searchPlaylists(String query, {int limit = 25}) =>
      _searchService.searchPlaylists(query, limit: limit);

  Future<SearchEngineResponse> searchCatalog(String query, {CancelToken? cancelToken}) =>
      _searchService.searchCatalog(query, cancelToken: cancelToken);

  Future<({String? albumName, List<Track> tracks})> fetchAlbumDetailsAndTracks(
    Track track, {
    CancelToken? cancelToken,
  }) =>
      _searchService.fetchAlbumDetailsAndTracks(track, cancelToken: cancelToken);

  Future<({Track? matchedTrack, Album? matchedAlbum, Track? matchedPlaylistTrack, Album? matchedPlaylist, List<Album> allReleases, List<Album> allPlaylists})> findMatchingReleaseTrack(
    Track firstTrack, {
    String cleanQuery = '',
    String artistId = '',
  }) =>
      _searchService.findMatchingReleaseTrack(firstTrack, cleanQuery: cleanQuery, artistId: artistId);

  Future<
    ({
      Artist officialArtist,
      String uploaderChannelId,
      List<Album> candidateAlbums,
    })?
  > resolveUnofficialTrackToOfficialArtistAndAlbums(
    Track track, {
    CancelToken? cancelToken,
  }) =>
      _searchService.resolveUnofficialTrackToOfficialArtistAndAlbums(
        track,
        cancelToken: cancelToken,
      );

  Future<void> invalidateArtistDiscographyCache(
    String artistName, {
    String artistId = '',
  }) async {
    _innertubeService.invalidateArtistDiscographyCache(artistName);
    await DatabaseService.instance.deleteSearchCacheByTypeAndQuery(
      'youtube_discography',
      artistName,
    );
  }

  // --- Stream Resolution & Download Delegations ---

  Future<String?> resolveVideoId(Track track) =>
      _streamResolver.resolveVideoId(track);

  Future<YtStreamInfo?> getAudioStreamInfo(String videoId) =>
      _streamResolver.getAudioStreamInfo(videoId);

  Future<String?> getAudioStreamUrl(String videoId) =>
      _streamResolver.getAudioStreamUrl(videoId);

  Future<AudioSource?> resolveAudioSource(
    Track track, {
    dynamic tag,
    void Function(int bitrate)? onBitrateResolved,
    CancelToken? cancelToken,
  }) =>
      _streamResolver.resolveAudioSource(
        track,
        tag: tag,
        onBitrateResolved: onBitrateResolved,
        cancelToken: cancelToken,
      );

  Future<String> resolvePlayableAudioUrl(Track track) =>
      _streamResolver.resolvePlayableAudioUrl(track);

  Future<String?> downloadAudioStream(
    Track track, {
    String? directStreamUrl,
    void Function(double progress)? onProgress,
    void Function(int bitrate)? onBitrateResolved,
  }) =>
      _streamResolver.downloadAudioStream(
        track,
        directStreamUrl: directStreamUrl,
        onProgress: onProgress,
        onBitrateResolved: onBitrateResolved,
      );
}
