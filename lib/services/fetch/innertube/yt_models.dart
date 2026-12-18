/// Conteneur média d'un flux YouTube.
enum YtStreamContainer {
  mp4,
  webm,
  other;

  static YtStreamContainer fromMimeSubtype(String subtype) {
    switch (subtype.toLowerCase().trim()) {
      case 'mp4':
      case 'm4a':
        return YtStreamContainer.mp4;
      case 'webm':
        return YtStreamContainer.webm;
      default:
        return YtStreamContainer.other;
    }
  }
}

/// Flux média individuel résolu depuis `/youtubei/v1/player`.
class YtStreamInfo {
  final int tag;
  final Uri url;
  final YtStreamContainer container;
  final int totalBytes;
  final int bitrateBps;
  final bool isAudioOnly;
  final String? audioCodec;
  final String? videoCodec;
  final String clientId;

  const YtStreamInfo({
    required this.tag,
    required this.url,
    required this.container,
    required this.totalBytes,
    required this.bitrateBps,
    required this.isAudioOnly,
    this.audioCodec,
    this.videoCodec,
    this.clientId = '',
  });

  /// Débit déclaré en kbps (pour un flux muxé, inclut la piste vidéo).
  int get bitrateKbps => (bitrateBps / 1000.0).round();

  /// Débit audio réel estimé en kbps (extrait la part audio des flux muxés).
  int get trueAudioBitrateKbps {
    if (isAudioOnly) return bitrateKbps;
    switch (tag) {
      case 22:
      case 37:
      case 38:
        return 192;
      case 17:
      case 36:
        return 32;
      case 18:
      default:
        return 96;
    }
  }

  bool get hasRateBypass =>
      tag == 18 || url.queryParameters['ratebypass'] == 'yes';

  @override
  String toString() =>
      'YtStreamInfo(itag: $tag, container: ${container.name}, '
      'audioOnly: $isAudioOnly, kbps: $trueAudioBitrateKbps, bytes: $totalBytes, client: $clientId)';
}

/// Manifeste regroupant l'ensemble des flux valides d'une vidéo.
class YtStreamManifest {
  final List<YtStreamInfo> streams;

  YtStreamManifest(Iterable<YtStreamInfo> rawStreams)
      : streams = List.unmodifiable(_deduplicateByTag(rawStreams));

  Iterable<YtStreamInfo> get audioOnly =>
      streams.where((s) => s.isAudioOnly);

  Iterable<YtStreamInfo> get muxed =>
      streams.where((s) => !s.isAudioOnly);

  bool get isEmpty => streams.isEmpty;
  bool get isNotEmpty => streams.isNotEmpty;

  static List<YtStreamInfo> _deduplicateByTag(Iterable<YtStreamInfo> input) {
    final seen = <int, YtStreamInfo>{};
    for (final s in input) {
      seen.putIfAbsent(s.tag, () => s);
    }
    return seen.values.toList(growable: false);
  }
}

extension YtStreamSelectionExt on Iterable<YtStreamInfo> {
  /// Retourne le flux ayant le débit binaire le plus élevé, ou `null` si vide.
  YtStreamInfo? withHighestBitrateOrNull() {
    YtStreamInfo? best;
    for (final stream in this) {
      if (best == null || stream.bitrateBps > best.bitrateBps) {
        best = stream;
      }
    }
    return best;
  }

  /// Retourne le flux ayant le débit binaire le plus élevé (lève `StateError` si vide).
  YtStreamInfo withHighestBitrate() {
    final best = withHighestBitrateOrNull();
    if (best == null) {
      throw StateError('Aucun flux disponible dans la sélection.');
    }
    return best;
  }
}

/// Résumé léger d'une vidéo issue d'une recherche ou d'une playlist InnerTube.
class YtVideoItem {
  final String id;
  final String title;
  final String author;
  final String channelId;
  final int durationSeconds;
  final String thumbnailUrl;
  final int viewCount;
  final bool isLive;

  const YtVideoItem({
    required this.id,
    required this.title,
    required this.author,
    this.channelId = '',
    this.durationSeconds = 0,
    this.thumbnailUrl = '',
    this.viewCount = 0,
    this.isLive = false,
  });
}

/// Résumé léger d'une playlist issue d'une recherche ou d'un appel `browse`.
class YtPlaylistItem {
  final String id;
  final String title;
  final String author;
  final int videoCount;
  final String thumbnailUrl;
  final List<YtVideoItem> videos;

  const YtPlaylistItem({
    required this.id,
    required this.title,
    this.author = '',
    this.videoCount = 0,
    this.thumbnailUrl = '',
    this.videos = const [],
  });
}

/// Résumé léger d'une chaîne YouTube (recherche ou `browse`).
class YtChannelItem {
  final String id;
  final String title;
  final String logoUrl;
  final String bannerUrl;

  const YtChannelItem({
    required this.id,
    required this.title,
    this.logoUrl = '',
    this.bannerUrl = '',
  });
}
