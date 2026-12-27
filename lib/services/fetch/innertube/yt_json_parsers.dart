import '../../network/url_security_policy.dart';
import '../yt_utils.dart';
import 'yt_client_profiles.dart';
import 'yt_models.dart';

/// Parseurs JSON InnerTube purs (zéro I/O) et résilients aux réorganisations d'arbre.
///
/// Au lieu de dépendre de chemins JSON rigides ou de scraper du HTML avec `package:html`,
/// ces fonctions utilisent un visiteur récursif borné (`maxDepth`) ciblant les
/// blocs sémantiques de YouTube (`videoRenderer`, `playlistRenderer`, `lockupViewModel`,
/// `channelRenderer`, `playlistVideoRenderer`, `pageHeaderViewModel`, etc.).
class YtJsonParsers {
  const YtJsonParsers._();

  static const int _defaultMaxDepth = 25;
  static final RegExp _clenRegex = RegExp(r'[?&]clen=(\d+)');
  static final RegExp _mimeRegex =
      RegExp(r'^([a-zA-Z0-9.+-]+)/([a-zA-Z0-9.+-]+)(?:;\s*codecs="([^"]+)")?');
  static final RegExp _videoIdRegex = RegExp(r'^[a-zA-Z0-9_-]{11}$');

  /// Extrait le `visitorData` éventuellement renvoyé dans `responseContext`.
  static String? extractVisitorDataFromResponse(Map<String, dynamic> root) {
    final responseContext = root['responseContext'];
    if (responseContext is! Map<String, dynamic>) return null;
    final direct = responseContext['visitorData'];
    if (direct is String && direct.isNotEmpty) return direct;
    final ext = responseContext['webResponseContextExtensionData'];
    if (ext is Map<String, dynamic>) {
      final ytCfg = ext['ytConfigData'];
      if (ytCfg is Map<String, dynamic>) {
        final v = ytCfg['visitorData'];
        if (v is String && v.isNotEmpty) return v;
      }
    }
    return null;
  }

  /// Parse la réponse de `POST /youtubei/v1/player`.
  static ({
    YtStreamManifest manifest,
    String playabilityStatus,
    String? reason,
  }) parsePlayerResponse(
    Map<String, dynamic> root, {
    String clientId = '',
  }) {
    final playability = root['playabilityStatus'];
    final status = (playability is Map<String, dynamic>
            ? playability['status']?.toString()
            : null) ??
        'UNKNOWN';
    final reason = playability is Map<String, dynamic>
        ? _readText(playability['reason'])
        : null;

    if (status.toUpperCase() != 'OK') {
      return (
        manifest: YtStreamManifest(const []),
        playabilityStatus: status,
        reason: reason,
      );
    }

    final streamingData = root['streamingData'];
    if (streamingData is! Map<String, dynamic>) {
      return (
        manifest: YtStreamManifest(const []),
        playabilityStatus: status,
        reason: 'streamingData absent',
      );
    }

    final collected = <YtStreamInfo>[];

    // 1. Flux progressifs muxés (vidéo + audio, ex: itag 18)
    final formats = streamingData['formats'];
    if (formats is List) {
      for (final raw in formats) {
        if (raw is Map<String, dynamic>) {
          final parsed =
              _parseFormat(raw, isAdaptive: false, clientId: clientId);
          if (parsed != null) collected.add(parsed);
        }
      }
    }

    // 2. Flux adaptatifs : on ne retient que les flux audio purs (audio/*)
    // afin de ne jamais polluer le manifeste audio avec des pistes vidéo muettes.
    final adaptiveFormats = streamingData['adaptiveFormats'];
    if (adaptiveFormats is List) {
      for (final raw in adaptiveFormats) {
        if (raw is Map<String, dynamic>) {
          final parsed =
              _parseFormat(raw, isAdaptive: true, clientId: clientId);
          if (parsed != null && parsed.isAudioOnly) {
            collected.add(parsed);
          }
        }
      }
    }

    return (
      manifest: YtStreamManifest(collected),
      playabilityStatus: status,
      reason: reason,
    );
  }

  static YtStreamInfo? _parseFormat(
    Map<String, dynamic> raw, {
    required bool isAdaptive,
    required String clientId,
  }) {
    final tag = _asInt(raw['itag']);
    if (tag <= 0) return null;

    // On n'accepte que les URLs directes (les clients mobiles renvoient `url` directement ;
    // `signatureCipher` sans `url` nécessiterait un solveur JS).
    final rawUrl = raw['url'];
    if (rawUrl is! String || rawUrl.isEmpty) return null;

    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !YtClientProfiles.isAllowedMediaStreamUri(uri)) {
      return null;
    }

    final totalBytes = _asInt(raw['contentLength']) > 0
        ? _asInt(raw['contentLength'])
        : int.tryParse(_clenRegex.firstMatch(rawUrl)?.group(1) ?? '') ?? 0;
    if (totalBytes <= 0) return null;

    final bitrate = _asInt(raw['bitrate']) > 0
        ? _asInt(raw['bitrate'])
        : _asInt(raw['averageBitrate']);
    if (bitrate <= 0) return null;

    final mimeRaw = (raw['mimeType'] as String?)?.trim() ?? '';
    final mimeMatch = _mimeRegex.firstMatch(mimeRaw);
    final mediaType = mimeMatch?.group(1)?.toLowerCase() ?? '';
    final subtype = mimeMatch?.group(2)?.toLowerCase() ?? '';
    final codecsRaw = mimeMatch?.group(3)?.toLowerCase();

    final isAudioOnly = mediaType == 'audio';
    if (isAdaptive && !isAudioOnly) {
      return null;
    }

    String? audioCodec;
    String? videoCodec;
    if (codecsRaw != null && codecsRaw.isNotEmpty) {
      final parts = codecsRaw.split(',').map((s) => s.trim()).toList();
      if (isAudioOnly) {
        audioCodec = parts.first;
      } else {
        videoCodec = parts.first;
        if (parts.length > 1) audioCodec = parts.last;
      }
    }

    return YtStreamInfo(
      tag: tag,
      url: uri,
      container: YtStreamContainer.fromMimeSubtype(subtype),
      totalBytes: totalBytes,
      bitrateBps: bitrate,
      isAudioOnly: isAudioOnly,
      audioCodec: audioCodec,
      videoCodec: videoCodec,
      clientId: clientId,
    );
  }

  /// Extrait les vidéos depuis `POST /youtubei/v1/search`.
  static List<YtVideoItem> parseSearchVideos(
    Map<String, dynamic> root, {
    int limit = 20,
  }) {
    final results = <YtVideoItem>[];
    final seenIds = <String>{};

    _visitMaps(root, (map) {
      if (results.length >= limit) return;
      final renderer = map['videoRenderer'];
      if (renderer is! Map<String, dynamic>) return;

      final id = (renderer['videoId'] as String?)?.trim() ?? '';
      if (!_videoIdRegex.hasMatch(id) || !seenIds.add(id)) return;

      final title = _readText(renderer['title']).trim();
      if (title.isEmpty) return;

      final author = _readText(renderer['ownerText']).isNotEmpty
          ? _readText(renderer['ownerText']).trim()
          : _readText(renderer['longBylineText']).trim();

      final channelId = _extractFirstBrowseId(
            renderer['ownerText'] ?? renderer['longBylineText'],
            prefix: 'UC',
          ) ??
          '';

      final durationText = _readText(renderer['lengthText']);
      final durationSeconds = YtUtils.parseDurationString(durationText);

      final viewCount = _parseDigits(_readText(renderer['viewCountText']));
      final isLive = durationSeconds == 0 &&
          renderer['badges'] is List &&
          renderer['badges'].toString().contains('LIVE');

      results.add(YtVideoItem(
        id: id,
        title: title,
        author: author,
        channelId: channelId,
        durationSeconds: durationSeconds,
        thumbnailUrl:
            _pickBestThumbnail(renderer['thumbnail'], fallbackVideoId: id),
        viewCount: viewCount,
        isLive: isLive,
      ));
    });

    return results;
  }

  /// Extrait les playlists depuis `POST /youtubei/v1/search`
  /// (compatible `playlistRenderer`, `radioRenderer` et nouveau `lockupViewModel`).
  static List<YtPlaylistItem> parseSearchPlaylists(
    Map<String, dynamic> root, {
    int limit = 25,
  }) {
    final results = <YtPlaylistItem>[];
    final seenIds = <String>{};

    _visitMaps(root, (map) {
      if (results.length >= limit) return;

      // 1. Format classique : playlistRenderer / radioRenderer
      final classic = map['playlistRenderer'] ?? map['radioRenderer'];
      if (classic is Map<String, dynamic>) {
        final id = (classic['playlistId'] as String?)?.trim() ?? '';
        final title = _readText(classic['title']).trim();
        if (id.isNotEmpty && title.isNotEmpty && seenIds.add(id)) {
          final rawCount = _asInt(classic['videoCount']) > 0
              ? _asInt(classic['videoCount'])
              : _parseDigits(_readText(classic['videoCountText']));
          results.add(YtPlaylistItem(
            id: id,
            title: title,
            author: _readText(classic['shortBylineText']).trim(),
            videoCount: rawCount,
            thumbnailUrl: _pickBestThumbnail(
                classic['thumbnails'] ?? classic['thumbnail']),
          ));
        }
      }

      // 2. Nouveau format YouTube 2025+ : lockupViewModel
      final lockup = map['lockupViewModel'];
      if (lockup is Map<String, dynamic>) {
        final contentType = (lockup['contentType'] as String?) ?? '';
        if (!contentType.contains('PLAYLIST') &&
            !contentType.contains('ALBUM')) {
          return;
        }
        final id = (lockup['contentId'] as String?)?.trim() ?? '';
        final metadata = lockup['metadata'];
        final metaVm = metadata is Map<String, dynamic>
            ? metadata['lockupMetadataViewModel']
            : null;
        final title = _readText(
          metaVm is Map<String, dynamic> ? metaVm['title'] : null,
        ).trim();
        if (id.isEmpty || title.isEmpty || !seenIds.add(id)) return;

        final badgeText = _extractLockupBadgeText(lockup['contentImage']);
        results.add(YtPlaylistItem(
          id: id,
          title: title,
          videoCount: _parseDigits(badgeText),
          thumbnailUrl: _pickBestThumbnail(lockup['contentImage']),
        ));
      }
    });

    return results;
  }

  /// Extrait les chaînes depuis `POST /youtubei/v1/search`.
  static List<YtChannelItem> parseSearchChannels(
    Map<String, dynamic> root, {
    int limit = 5,
  }) {
    final results = <YtChannelItem>[];
    final seenIds = <String>{};

    _visitMaps(root, (map) {
      if (results.length >= limit) return;
      final renderer = map['channelRenderer'];
      if (renderer is! Map<String, dynamic>) return;

      final id = (renderer['channelId'] as String?)?.trim() ?? '';
      final title = _readText(renderer['title']).trim();
      if (id.isEmpty || title.isEmpty || !seenIds.add(id)) return;

      results.add(YtChannelItem(
        id: id,
        title: title,
        logoUrl: _pickBestThumbnail(renderer['thumbnail']),
      ));
    });

    return results;
  }

  /// Extrait les métadonnées, vidéos et jeton de pagination d'une playlist depuis `/youtubei/v1/browse`.
  static ({YtPlaylistItem playlist, String? continuationToken})
      parsePlaylistBrowse(
    Map<String, dynamic> root, {
    required String playlistId,
    int maxVideos = 60,
  }) {
    String title = '';
    String author = '';
    int declaredCount = 0;

    final metadata = root['metadata'];
    if (metadata is Map<String, dynamic>) {
      final plMeta = metadata['playlistMetadataRenderer'];
      if (plMeta is Map<String, dynamic>) {
        title = _readText(plMeta['title']).trim();
      }
    }

    final header = root['header'];
    if (header is Map<String, dynamic>) {
      final plHeader = header['playlistHeaderRenderer'];
      if (plHeader is Map<String, dynamic>) {
        if (title.isEmpty) title = _readText(plHeader['title']).trim();
        author = _readText(plHeader['ownerText']).trim();
        declaredCount = _parseDigits(_readText(plHeader['numVideosText']));
      }
      final pageHeader = header['pageHeaderRenderer'];
      if (pageHeader is Map<String, dynamic> && title.isEmpty) {
        title = _readText(pageHeader['pageTitle']).trim();
      }
    }

    if (declaredCount == 0) {
      final sidebar = root['sidebar'];
      _visitMaps(sidebar, (map) {
        if (declaredCount > 0) return;
        final primary = map['playlistSidebarPrimaryInfoRenderer'];
        if (primary is Map<String, dynamic>) {
          final stats = primary['stats'];
          if (stats is List && stats.isNotEmpty) {
            declaredCount = _parseDigits(_readText(stats.first));
          }
        }
      }, maxDepth: 12);
    }

    final videos = <YtVideoItem>[];
    final seenVideoIds = <String>{};
    String? continuationToken;

    _visitMaps(root, (map) {
      // 1. Format classique : playlistVideoRenderer
      final pv = map['playlistVideoRenderer'];
      if (pv is Map<String, dynamic> && videos.length < maxVideos) {
        final vId = (pv['videoId'] as String?)?.trim() ?? '';
        final vTitle = _readText(pv['title']).trim();
        if (_videoIdRegex.hasMatch(vId) &&
            vTitle.isNotEmpty &&
            seenVideoIds.add(vId)) {
          final vAuthor = _readText(pv['shortBylineText']).isNotEmpty
              ? _readText(pv['shortBylineText']).trim()
              : _readText(pv['ownerText']).trim();
          final vChannelId = _extractFirstBrowseId(
                pv['shortBylineText'] ?? pv['ownerText'],
                prefix: 'UC',
              ) ??
              '';
          final dur = _asInt(pv['lengthSeconds']) > 0
              ? _asInt(pv['lengthSeconds'])
              : YtUtils.parseDurationString(_readText(pv['lengthText']));

          videos.add(YtVideoItem(
            id: vId,
            title: vTitle,
            author: vAuthor,
            channelId: vChannelId,
            durationSeconds: dur,
            thumbnailUrl:
                _pickBestThumbnail(pv['thumbnail'], fallbackVideoId: vId),
          ));
        }
      }

      // 2. Format moderne YouTube 2026 : lockupViewModel (LOCKUP_CONTENT_TYPE_VIDEO)
      final lockup = map['lockupViewModel'];
      if (lockup is Map<String, dynamic> && videos.length < maxVideos) {
        final contentType = (lockup['contentType'] as String?) ?? '';
        final vId = (lockup['contentId'] as String?)?.trim() ?? '';
        if (contentType == 'LOCKUP_CONTENT_TYPE_VIDEO' &&
            _videoIdRegex.hasMatch(vId)) {
          final metaNode = lockup['metadata'];
          final metaVm = metaNode is Map<String, dynamic>
              ? metaNode['lockupMetadataViewModel']
              : null;
          final vTitle = _readText(
            metaVm is Map<String, dynamic> ? metaVm['title'] : null,
          ).trim();

          if (vTitle.isNotEmpty && seenVideoIds.add(vId)) {
            final vAuthor = _extractLockupFirstMetadataPart(metaVm);
            final vChannelId =
                _extractFirstBrowseId(metaVm, prefix: 'UC') ?? '';
            final badgeDur = YtUtils.parseDurationString(
              _extractLockupBadgeText(lockup['contentImage']),
            );

            videos.add(YtVideoItem(
              id: vId,
              title: vTitle,
              author: vAuthor,
              channelId: vChannelId,
              durationSeconds: badgeDur,
              thumbnailUrl: _pickBestThumbnail(
                lockup['contentImage'],
                fallbackVideoId: vId,
              ),
            ));
          }
        }
      }

      if (continuationToken == null) {
        final cont =
            map['continuationItemRenderer'] ?? map['continuationItemViewModel'];
        if (cont is Map<String, dynamic>) {
          continuationToken = _extractContinuationToken(cont);
        }
      }
    });

    final finalCount =
        declaredCount > videos.length ? declaredCount : videos.length;
    final cover = videos.isNotEmpty ? videos.first.thumbnailUrl : '';

    return (
      playlist: YtPlaylistItem(
        id: playlistId,
        title: title,
        author: author,
        videoCount: finalCount,
        thumbnailUrl: cover,
        videos: videos,
      ),
      continuationToken: continuationToken,
    );
  }

  /// Extrait le titre, l'avatar HD et la bannière d'une chaîne depuis `/youtubei/v1/browse`
  /// (compatible `channelMetadataRenderer`, `c4TabbedHeaderRenderer` et `pageHeaderViewModel`).
  static YtChannelItem? parseChannelBrowse(
    Map<String, dynamic> root, {
    required String channelId,
  }) {
    String title = '';
    String logoUrl = '';
    String bannerUrl = '';

    final metadata = root['metadata'];
    if (metadata is Map<String, dynamic>) {
      final chMeta = metadata['channelMetadataRenderer'];
      if (chMeta is Map<String, dynamic>) {
        title = _readText(chMeta['title']).trim();
        logoUrl = _pickBestThumbnail(chMeta['avatar']);
      }
    }

    final header = root['header'];
    if (header is Map<String, dynamic>) {
      final c4 = header['c4TabbedHeaderRenderer'];
      if (c4 is Map<String, dynamic>) {
        if (title.isEmpty) title = _readText(c4['title']).trim();
        if (logoUrl.isEmpty) logoUrl = _pickBestThumbnail(c4['avatar']);
        bannerUrl = _pickBestThumbnail(c4['banner']);
      }

      final pageHeader = header['pageHeaderRenderer'];
      if (pageHeader is Map<String, dynamic>) {
        if (title.isEmpty) title = _readText(pageHeader['pageTitle']).trim();
        final vm = (pageHeader['content']
            as Map<String, dynamic>?)?['pageHeaderViewModel'];
        if (vm is Map<String, dynamic>) {
          if (title.isEmpty) title = _readText(vm['title']).trim();
          if (logoUrl.isEmpty) logoUrl = _pickBestThumbnail(vm['image']);
          if (bannerUrl.isEmpty) bannerUrl = _pickBestThumbnail(vm['banner']);
        }
      }
    }

    if (title.isEmpty && logoUrl.isEmpty) return null;

    return YtChannelItem(
      id: channelId,
      title: title,
      logoUrl: logoUrl,
      bannerUrl: bannerUrl,
    );
  }

  /// Extrait les playlists **créées par la chaîne** depuis l'onglet Playlists
  /// de `/youtubei/v1/browse`, en excluant les sections Saved/Liked/Featured
  /// ainsi que les mixes/radios (`RD...`).
  static List<YtPlaylistItem> parseChannelPlaylistsBrowse(
    Map<String, dynamic> root, {
    required String channelId,
    int limit = 20,
  }) {
    if (limit <= 0) return const [];

    final results = <YtPlaylistItem>[];
    final seenIds = <String>{};

    bool isExcludedSectionTitle(String title) {
      final lower = title.toLowerCase();
      return lower.contains('saved') ||
          lower.contains('enregistr') ||
          lower.contains('liked') ||
          lower.contains('aimé') ||
          lower.contains('featured') ||
          lower.contains('sélection') ||
          lower.contains('subscription') ||
          lower.contains('abonnement');
    }

    String normalizePlaylistId(String rawId) {
      final trimmed = rawId.trim();
      if (trimmed.startsWith('VL')) return trimmed.substring(2);
      return trimmed;
    }

    void addPlaylistIfValid({
      required String rawId,
      required String title,
      required int videoCount,
      required String thumbnailUrl,
      String author = '',
      String bylineChannelId = '',
    }) {
      if (results.length >= limit) return;
      final id = normalizePlaylistId(rawId);
      if (!id.startsWith('PL') || id.length < 4) return;
      if (bylineChannelId.isNotEmpty &&
          channelId.isNotEmpty &&
          bylineChannelId != channelId) {
        return;
      }
      if (title.isEmpty || !seenIds.add(id)) return;

      results.add(YtPlaylistItem(
        id: id,
        title: title,
        author: author,
        videoCount: videoCount,
        thumbnailUrl: thumbnailUrl,
      ));
    }

    void collectPlaylistsFromNode(dynamic node) {
      _visitMaps(node, (map) {
        if (results.length >= limit) return;

        // 1. Format classique : gridPlaylistRenderer / playlistRenderer
        final classic = map['gridPlaylistRenderer'] ?? map['playlistRenderer'];
        if (classic is Map<String, dynamic>) {
          final id = (classic['playlistId'] as String?) ?? '';
          final title = _readText(classic['title']).trim();
          final rawCount = _asInt(classic['videoCount']) > 0
              ? _asInt(classic['videoCount'])
              : _parseDigits(_readText(classic['videoCountText']));
          final bylineNode =
              classic['shortBylineText'] ?? classic['longBylineText'];
          final bylineChannelId =
              _extractFirstBrowseId(bylineNode, prefix: 'UC') ?? '';
          addPlaylistIfValid(
            rawId: id,
            title: title,
            videoCount: rawCount,
            thumbnailUrl: _pickBestThumbnail(
              classic['thumbnail'] ?? classic['thumbnails'],
            ),
            author: _readText(bylineNode).trim(),
            bylineChannelId: bylineChannelId,
          );
        }

        // 2. Format moderne YouTube : lockupViewModel
        final lockup = map['lockupViewModel'];
        if (lockup is Map<String, dynamic>) {
          final contentType = (lockup['contentType'] as String?) ?? '';
          if (!contentType.contains('PLAYLIST')) return;

          final id = (lockup['contentId'] as String?) ?? '';
          final metadata = lockup['metadata'];
          final metaVm = metadata is Map<String, dynamic>
              ? metadata['lockupMetadataViewModel']
              : null;
          final title = _readText(
            metaVm is Map<String, dynamic> ? metaVm['title'] : null,
          ).trim();
          final bylineChannelId =
              _extractFirstBrowseId(metaVm, prefix: 'UC') ?? '';
          final badgeText = _extractLockupBadgeText(lockup['contentImage']);

          addPlaylistIfValid(
            rawId: id,
            title: title,
            videoCount: _parseDigits(badgeText),
            thumbnailUrl: _pickBestThumbnail(lockup['contentImage']),
            author: _extractLockupFirstMetadataPart(metaVm),
            bylineChannelId: bylineChannelId,
          );
        }
      });
    }

    // Parcours par sections pour exclure les playlists enregistrées d'autres créateurs
    final sectionNodes = <dynamic>[];
    final contents = root['contents'];
    if (contents is Map<String, dynamic>) {
      final twoCol = contents['twoColumnBrowseResultsRenderer'];
      final singleCol = contents['singleColumnBrowseResultsRenderer'];
      final tabs = (twoCol is Map<String, dynamic>
              ? twoCol['tabs']
              : (singleCol is Map<String, dynamic> ? singleCol['tabs'] : null))
          as List?;
      if (tabs != null) {
        for (final tab in tabs) {
          final tabRenderer =
              tab is Map<String, dynamic> ? tab['tabRenderer'] : null;
          if (tabRenderer is! Map<String, dynamic>) continue;
          final sectionList =
              (tabRenderer['content'] as Map<String, dynamic>?)?['sectionListRenderer'];
          if (sectionList is Map<String, dynamic> &&
              sectionList['contents'] is List) {
            sectionNodes.addAll(sectionList['contents'] as List);
          }
        }
      }

      if (sectionNodes.isEmpty) {
        final directSectionList = contents['sectionListRenderer'];
        if (directSectionList is Map<String, dynamic> &&
            directSectionList['contents'] is List) {
          sectionNodes.addAll(directSectionList['contents'] as List);
        }
      }
    }

    if (sectionNodes.isEmpty) {
      collectPlaylistsFromNode(root);
      return results;
    }

    for (final sec in sectionNodes) {
      if (results.length >= limit) break;
      if (sec is! Map<String, dynamic>) continue;

      final itemSection = sec['itemSectionRenderer'];
      final innerList = itemSection is Map<String, dynamic>
          ? (itemSection['contents'] as List?)
          : null;
      final candidates = innerList ?? <dynamic>[sec];

      for (final node in candidates) {
        if (results.length >= limit) break;
        if (node is! Map<String, dynamic>) continue;

        final shelf = node['shelfRenderer'] ?? node['richShelfRenderer'];
        if (shelf is Map<String, dynamic>) {
          final headerTitle = _readText(shelf['title']).trim();
          if (headerTitle.isNotEmpty && isExcludedSectionTitle(headerTitle)) {
            continue;
          }
          collectPlaylistsFromNode(shelf);
          continue;
        }

        final grid = node['gridRenderer'] ?? node['richGridRenderer'];
        if (grid is Map<String, dynamic>) {
          final header = grid['header'];
          final headerTitle = header is Map<String, dynamic>
              ? _readText(
                  (header['gridHeaderRenderer'] as Map<String, dynamic>?)?['title'] ??
                      header['title'],
                ).trim()
              : '';
          if (headerTitle.isNotEmpty && isExcludedSectionTitle(headerTitle)) {
            continue;
          }
          collectPlaylistsFromNode(grid);
          continue;
        }

        collectPlaylistsFromNode(node);
      }
    }

    return results;
  }

  // --- Helpers internes bornés et sûrs ---

  static void _visitMaps(
    dynamic node,
    void Function(Map<String, dynamic> map) visitor, {
    int maxDepth = _defaultMaxDepth,
  }) {
    void walk(dynamic current, int depth) {
      if (current == null || depth > maxDepth) return;
      if (current is Map<String, dynamic>) {
        visitor(current);
        for (final value in current.values) {
          walk(value, depth + 1);
        }
      } else if (current is List) {
        for (final element in current) {
          walk(element, depth + 1);
        }
      }
    }

    walk(node, 0);
  }

  static String _readText(dynamic node) {
    if (node == null) return '';
    if (node is String) return node;
    if (node is Map<String, dynamic>) {
      final simple = node['simpleText'];
      if (simple is String) return simple;
      final content = node['content'];
      if (content is String) return content;
      final dynamicText = node['dynamicTextViewModel'];
      if (dynamicText is Map<String, dynamic>) {
        return _readText(dynamicText['text']);
      }
      final runs = node['runs'];
      if (runs is List) {
        final buffer = StringBuffer();
        for (final run in runs) {
          if (run is Map && run['text'] is String) {
            buffer.write(run['text'] as String);
          }
        }
        return buffer.toString();
      }
    }
    return '';
  }

  static String? _extractFirstBrowseId(dynamic node, {String? prefix}) {
    String? found;
    _visitMaps(node, (map) {
      if (found != null) return;
      final browseId = map['browseId'];
      if (browseId is String && browseId.isNotEmpty) {
        if (prefix == null || browseId.startsWith(prefix)) {
          found = browseId;
        }
      }
    }, maxDepth: 14);
    return found;
  }

  static String? _extractContinuationToken(Map<String, dynamic> node) {
    String? token;
    _visitMaps(node, (map) {
      if (token != null) return;
      final cmd = map['continuationCommand'];
      if (cmd is Map<String, dynamic>) {
        final raw = cmd['token'];
        if (raw is String && raw.isNotEmpty) {
          token = raw;
        }
      }
    }, maxDepth: 10);
    return token;
  }

  static String _extractLockupBadgeText(dynamic contentImage) {
    String badge = '';
    _visitMaps(contentImage, (map) {
      if (badge.isNotEmpty) return;
      final vm = map['thumbnailBadgeViewModel'];
      if (vm is Map<String, dynamic>) {
        final t = vm['text'];
        if (t is String && t.isNotEmpty) badge = t;
      }
    }, maxDepth: 12);
    return badge;
  }

  static String _extractLockupFirstMetadataPart(dynamic lockupMetaVm) {
    String author = '';
    _visitMaps(lockupMetaVm, (map) {
      if (author.isNotEmpty) return;
      final rows = map['metadataRows'];
      if (rows is List && rows.isNotEmpty) {
        final firstRow = rows.first;
        if (firstRow is Map<String, dynamic>) {
          final parts = firstRow['metadataParts'];
          if (parts is List && parts.isNotEmpty) {
            final firstPart = parts.first;
            if (firstPart is Map<String, dynamic>) {
              author = _readText(firstPart['text']).trim();
            }
          }
        }
      }
    }, maxDepth: 10);
    return author;
  }

  static String _pickBestThumbnail(
    dynamic node, {
    String fallbackVideoId = '',
  }) {
    if (fallbackVideoId.isNotEmpty && _videoIdRegex.hasMatch(fallbackVideoId)) {
      // hqdefault.jpg est garanti HTTP 200 sur 100 % des vidéos YouTube
      // (contrairement à maxresdefault.jpg qui retourne 404 sur les vidéos SD).
      return 'https://i.ytimg.com/vi/$fallbackVideoId/hqdefault.jpg';
    }

    final candidates = <({String url, int width})>[];
    _visitMaps(node, (map) {
      for (final key in const ['thumbnails', 'sources']) {
        final list = map[key];
        if (list is List) {
          for (final item in list) {
            if (item is Map<String, dynamic>) {
              final normalized = _normalizeImageUrl(item['url']);
              if (normalized.isNotEmpty) {
                candidates.add((
                  url: normalized,
                  width: _asInt(item['width']),
                ));
              }
            }
          }
        }
      }
    }, maxDepth: 12);

    if (candidates.isEmpty) return '';
    candidates.sort((a, b) => a.width.compareTo(b.width));
    return candidates.last.url;
  }

  static String _normalizeImageUrl(dynamic raw) {
    if (raw is! String) return '';
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('//')) {
      trimmed = 'https:$trimmed';
    }
    return UrlSecurityPolicy.isSafePublicHttps(trimmed) ? trimmed : '';
  }

  static int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? 0;
    return 0;
  }

  static int _parseDigits(String raw) {
    if (raw.isEmpty) return 0;
    final digitsOnly = raw.replaceAll(RegExp(r'[^0-9]'), '');
    return int.tryParse(digitsOnly) ?? 0;
  }
}
