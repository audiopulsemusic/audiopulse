import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/track.dart';
import '../utils/io_compat.dart';
import 'fetch/yt_utils.dart';
import 'network/network_guard.dart';
import 'network/url_security_policy.dart';
import 'network/web_proxy_config.dart';
import 'web/web_offline_media_store.dart';

/// Manages atomic local disk storage and offline resolution for album covers
/// and artist artwork.
class LocalArtworkService {
  LocalArtworkService({
    http.Client? httpClient,
    Directory? coversDir,
    Future<void> Function(Uri uri)? destinationValidator,
  })  : _httpClient = httpClient ?? BrowserHttpClient(),
        _explicitCoversDir = coversDir,
        _validateDestination =
            destinationValidator ?? UrlSecurityPolicy.validatePublicDestination;

  static final LocalArtworkService instance = LocalArtworkService();

  static const int maxArtworkBytes = 5 * 1024 * 1024; // 5 MB ceiling
  static const List<String> _supportedExts = ['jpg', 'png', 'webp', 'gif'];
  static const String androidArtworkAuthority = 'com.audiopulse.app.artwork';
  static final RegExp _cachedArtworkFilenameRegex = RegExp(
    r'^art_(?:yt43_)?[0-9a-f]{16}\.(?:jpg|png|webp|gif)$',
  );

  final http.Client _httpClient;
  final Directory? _explicitCoversDir;
  final Future<void> Function(Uri uri) _validateDestination;

  final Map<String, String> _hashToLocalPath = {};
  final Map<String, Future<String?>> _inFlight = {};
  Directory? _resolvedCoversDir;
  Future<void>? _initFuture;
  bool _isIndexLoaded = false;

  /// Normalizes remote artwork URLs to clean square HD variants where supported.
  static String normalizeArtworkUrl(String rawUrl) {
    final cleanUrl = rawUrl.trim();
    if (cleanUrl.isEmpty) return '';
    if (cleanUrl.startsWith('/') || cleanUrl.startsWith('file://')) {
      return cleanUrl.startsWith('file://')
          ? cleanUrl.replaceFirst('file://', '')
          : cleanUrl;
    }
    if (cleanUrl.contains('maxresdefault.jpg')) {
      return cleanUrl.replaceFirst('maxresdefault.jpg', 'hqdefault.jpg');
    }
    if ((cleanUrl.contains('googleusercontent.com') ||
            cleanUrl.contains('ggpht.com')) &&
        cleanUrl.contains('=')) {
      final base = cleanUrl.split('=')[0];
      return '$base=w544-h544-l90-rj';
    }
    return cleanUrl;
  }

  /// True for 4:3 letterboxed YouTube video thumbnails (online URL or tagged local file).
  static bool isYoutubeLetterboxed(String urlOrPath, {String? localPath}) {
    if (localPath != null && p.basename(localPath).contains('_yt43_')) {
      return true;
    }
    if (p.basename(urlOrPath).contains('_yt43_')) {
      return true;
    }
    final normalized = normalizeArtworkUrl(urlOrPath);
    return (normalized.contains('i.ytimg.com') ||
            normalized.contains('img.youtube.com')) &&
        (normalized.contains('hqdefault.jpg') ||
            normalized.contains('mqdefault.jpg') ||
            normalized.contains('default.jpg'));
  }

  /// Portable 64-bit deterministic hex digest (two 32-bit FNV-1a lanes, safe on VM & Web).
  @visibleForTesting
  static String hashArtworkKey(String normalizedUrl) {
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    for (final unit in normalizedUrl.codeUnits) {
      h1 ^= unit;
      h1 = (h1 * 0x01000193) & 0xFFFFFFFF;
      h2 ^= (unit ^ 0x5A);
      h2 = (h2 * 0x85ebca6b) & 0xFFFFFFFF;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  @visibleForTesting
  static bool isAllowedImageContentType(String contentType) {
    final clean = contentType.toLowerCase().split(';').first.trim();
    return clean.startsWith('image/') || clean == 'application/octet-stream';
  }

  /// Detects real image format from magic bytes (rejects HTML/JSON error pages).
  @visibleForTesting
  static String? detectImageExtension(List<int> bytes) {
    if (bytes.length < 4) return null;
    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'jpg';
    }
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'png';
    }
    // WebP: "RIFF" .... "WEBP"
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    // GIF: "GIF8"
    if (bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return 'gif';
    }
    return null;
  }

  Future<Directory?> _getCoversDirectory() async {
    if (kIsWeb) return null;
    if (_explicitCoversDir != null) {
      if (!await _explicitCoversDir.exists()) {
        await _explicitCoversDir.create(recursive: true);
      }
      _resolvedCoversDir = _explicitCoversDir;
      return _explicitCoversDir;
    }
    if (_resolvedCoversDir != null) return _resolvedCoversDir;
    try {
      final supportDir = await getApplicationSupportDirectory();
      final dir = Directory(p.join(supportDir.path, 'covers'));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _resolvedCoversDir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  /// Indexes existing cover files from disk into memory for 0-ms synchronous UI lookup.
  Future<void> initialize() => _initFuture ??= _scanExistingCovers();

  Future<void> _scanExistingCovers() async {
    if (kIsWeb) return;
    final dir = await _getCoversDirectory();
    if (dir == null || !await dir.exists()) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('._tmp_')) {
          try {
            final stat = await entity.stat();
            if (DateTime.now().difference(stat.modified) > const Duration(hours: 6)) {
              await entity.delete();
            }
          } catch (_) {}
          continue;
        }
        final hash = _extractHashFromFilename(name);
        if (hash != null) {
          _hashToLocalPath[hash] = entity.path;
        }
      }
    } catch (_) {} finally {
      _isIndexLoaded = true;
    }
  }

  static String? _extractHashFromFilename(String filename) {
    final match = RegExp(r'^art_(?:yt43_)?([0-9a-f]{16})\.[a-z0-9]+$').firstMatch(filename);
    return match?.group(1);
  }

  /// Synchronously resolves a local file path or cached remote URL to an existing [File].
  File? resolveLocalFileSync(String? urlOrPath, {String? explicitLocalPath}) {
    if (kIsWeb) return null;

    if (explicitLocalPath != null && explicitLocalPath.trim().isNotEmpty) {
      final direct = _existingLocalFileSync(explicitLocalPath.trim());
      if (direct != null) return direct;
    }

    final clean = urlOrPath?.trim() ?? '';
    if (clean.isEmpty) return null;

    if (clean.startsWith('/') || clean.startsWith('file://')) {
      return _existingLocalFileSync(clean);
    }

    final normalized = normalizeArtworkUrl(clean);
    final hash = hashArtworkKey(normalized);
    final cachedPath = _hashToLocalPath[hash];
    if (cachedPath != null) {
      // Une fois l'index mémoire chargé (hors dossier explicite de test), on évite
      // tout syscall statSync() bloquant sur le thread UI pendant le scroll.
      // Si un fichier a été supprimé extérieurement, AppNetworkImage appelle evictLocalPath().
      if (_isIndexLoaded && _explicitCoversDir == null) {
        return File(cachedPath);
      }
      final file = _existingLocalFileSync(cachedPath);
      if (file != null) return file;
      _hashToLocalPath.remove(hash);
    }

    // Une fois l'index mémoire chargé (hors dossier explicite de test), un miss
    // sur une URL distante répond en O(1) sans aucun syscall disque au scroll.
    if (_isIndexLoaded && _explicitCoversDir == null) {
      return null;
    }

    final dir = _explicitCoversDir ?? _resolvedCoversDir;
    if (dir != null) {
      final tag = isYoutubeLetterboxed(normalized) ? 'yt43_' : '';
      for (final ext in _supportedExts) {
        final candidatePath = p.join(dir.path, 'art_$tag$hash.$ext');
        final file = _existingLocalFileSync(candidatePath);
        if (file != null) {
          _hashToLocalPath[hash] = file.path;
          return file;
        }
      }
    } else if (_initFuture == null) {
      unawaited(initialize());
    }

    return null;
  }

  static File? _existingLocalFileSync(String rawPath) {
    final cleanPath = rawPath.startsWith('file://')
        ? rawPath.replaceFirst('file://', '')
        : rawPath;
    if (!cleanPath.startsWith('/')) return null;
    try {
      final file = File(cleanPath);
      final stat = file.statSync();
      if (stat.type == FileSystemEntityType.file && stat.size > 0) {
        return file;
      }
    } catch (_) {}
    return null;
  }

  /// Resolves the optimal `artUri` (`content://` on Android for cached covers in
  /// `covers/`, `file://` on iOS/local paths, or `https://...` otherwise) for
  /// Android Auto, notifications, and iOS Lock Screen (`MPNowPlayingInfoCenter`).
  Uri? resolveArtUri(
    String urlOrPath, {
    String? localCoverPath,
    bool? useAndroidContentUri,
  }) {
    if (kIsWeb) {
      if (localCoverPath != null &&
          localCoverPath.trim().startsWith('/offline-media/')) {
        return WebProxyConfig.resolveRelative(localCoverPath.trim());
      }
      final clean = urlOrPath.trim();
      if (clean.isEmpty) return null;
      if (clean.startsWith('/offline-media/')) {
        return WebProxyConfig.resolveRelative(clean);
      }
      final rewritten = WebProxyConfig.rewriteImageUrl(
        normalizeArtworkUrl(clean),
      );
      return Uri.tryParse(rewritten);
    }
    final localFile = resolveLocalFileSync(
      urlOrPath,
      explicitLocalPath: localCoverPath,
    );
    if (localFile != null) {
      final preferContentUri = useAndroidContentUri ??
          (!kIsWeb &&
              Platform.isAndroid &&
              _explicitCoversDir == null &&
              p.basename(p.dirname(localFile.path)) == 'covers');
      if (preferContentUri) {
        final basename = p.basename(localFile.path);
        if (_cachedArtworkFilenameRegex.hasMatch(basename)) {
          return Uri(
            scheme: 'content',
            host: androidArtworkAuthority,
            pathSegments: <String>[basename],
          );
        }
      }
      return Uri.file(localFile.path);
    }
    final clean = urlOrPath.trim();
    if (clean.isEmpty) return null;
    if (clean.startsWith('/')) return Uri.file(clean);
    return Uri.tryParse(clean);
  }

  /// Downloads a track's cover artwork locally and returns the saved file path.
  Future<String?> downloadTrackArtwork(Track track) {
    if (track.localCoverPath != null) {
      final existing = _existingLocalFileSync(track.localCoverPath!);
      if (existing != null) return Future<String?>.value(existing.path);
    }
    return downloadArtwork(track.coverUrl);
  }

  /// Atomically downloads and persists an image URL to `<ApplicationSupport>/covers/`
  /// (or `Cache Storage` on Web PWA for offline playback & Lock Screen artwork).
  Future<String?> downloadArtwork(String rawUrl) async {
    final clean = rawUrl.trim();
    if (clean.isEmpty) return null;

    if (kIsWeb) {
      if (clean.startsWith('/offline-media/')) return clean;
      final normalized = normalizeArtworkUrl(clean);
      if (!UrlSecurityPolicy.isSafePublicHttps(normalized)) return null;
      final hash = hashArtworkKey(normalized);
      final proxied = WebProxyConfig.rewriteImageUrl(normalized);
      final uri = Uri.tryParse(proxied);
      if (uri == null) return null;
      return WebOfflineMediaStore.instance.cacheArtwork(hash, uri);
    }

    if (clean.startsWith('/') || clean.startsWith('file://')) {
      return _existingLocalFileSync(clean)?.path;
    }

    await initialize();

    final existing = resolveLocalFileSync(clean);
    if (existing != null) return existing.path;

    final normalized = normalizeArtworkUrl(clean);
    if (!UrlSecurityPolicy.isSafePublicHttps(normalized)) return null;

    final hash = hashArtworkKey(normalized);
    final active = _inFlight[hash];
    if (active != null) return active;

    final future = _performDownload(
      rawUrl: clean,
      normalizedUrl: normalized,
      hash: hash,
    );
    _inFlight[hash] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(hash);
    }
  }

  Future<String?> _performDownload({
    required String rawUrl,
    required String normalizedUrl,
    required String hash,
  }) async {
    final dir = await _getCoversDirectory();
    if (dir == null) return null;

    final candidates = <String>[
      normalizedUrl,
      if (rawUrl != normalizedUrl && UrlSecurityPolicy.isSafePublicHttps(rawUrl))
        rawUrl,
    ];

    for (final candidateUrl in candidates) {
      File? tmpFile;
      try {
        final uri = Uri.parse(candidateUrl);
        final response = await NetworkGuard.getWithRedirects(
          client: _httpClient,
          uri: uri,
          validate: _validateDestination,
          headers: {
            'User-Agent': BrowserHttpClient.userAgentFor(uri),
            'Accept': 'image/jpeg,image/png,image/webp,image/*;q=0.9,*/*;q=0.5',
          },
          timeout: const Duration(seconds: 10),
        );

        if (response.statusCode != 200) {
          await response.stream.drain<void>().catchError((_) {});
          continue;
        }

        final contentType = response.headers['content-type'] ?? '';
        if (contentType.isNotEmpty && !isAllowedImageContentType(contentType)) {
          await response.stream.drain<void>().catchError((_) {});
          continue;
        }

        final bytes = await NetworkGuard.readLimited(
          response,
          maxBytes: maxArtworkBytes,
        ).timeout(const Duration(seconds: 15));

        final ext = detectImageExtension(bytes);
        if (ext == null || bytes.isEmpty) continue;

        final ytTag = isYoutubeLetterboxed(normalizedUrl) ? 'yt43_' : '';
        final finalPath = p.join(dir.path, 'art_$ytTag$hash.$ext');
        if (!p.isWithin(dir.path, finalPath)) return null;

        tmpFile = File(p.join(
          dir.path,
          '._tmp_art_$hash.${DateTime.now().microsecondsSinceEpoch}.partial',
        ));
        await tmpFile.writeAsBytes(bytes, flush: true);
        await tmpFile.rename(finalPath);
        tmpFile = null;

        _hashToLocalPath[hash] = finalPath;
        return finalPath;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[LocalArtworkService] Artwork download attempt failed ($candidateUrl): $e');
        }
      } finally {
        if (tmpFile != null) {
          try {
            if (await tmpFile.exists()) await tmpFile.delete();
          } catch (_) {}
        }
      }
    }
    return null;
  }

  /// Deletes a local cover file only if no other downloaded entity still references it.
  Future<void> deleteIfUnreferenced({
    String? localCoverPath,
    String? coverUrl,
    required Iterable<Track> remainingDownloadedTracks,
  }) async {
    if (kIsWeb) return;
    final file = resolveLocalFileSync(coverUrl, explicitLocalPath: localCoverPath);
    if (file == null) return;

    final targetPath = file.path;
    final targetHash = _extractHashFromFilename(p.basename(targetPath));

    for (final other in remainingDownloadedTracks) {
      if (!other.isDownloaded) continue;
      if (other.localCoverPath == targetPath) return;
      if (targetHash != null && other.coverUrl.isNotEmpty) {
        final otherHash = hashArtworkKey(normalizeArtworkUrl(other.coverUrl));
        if (otherHash == targetHash) return;
      }
    }

    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
    if (targetHash != null) {
      _hashToLocalPath.remove(targetHash);
    }
  }

  /// Invalide une entrée du cache mémoire si le fichier local a disparu du disque.
  void evictLocalPath(String urlOrPath) {
    final clean = urlOrPath.trim();
    if (clean.isEmpty) return;
    if (clean.startsWith('/') || clean.startsWith('file://')) {
      final normalizedPath =
          clean.startsWith('file://') ? clean.replaceFirst('file://', '') : clean;
      _hashToLocalPath.removeWhere((_, path) => path == normalizedPath);
      return;
    }
    final hash = hashArtworkKey(normalizeArtworkUrl(clean));
    _hashToLocalPath.remove(hash);
  }

  /// Exposed for unit tests to confirm in-memory index readiness.
  @visibleForTesting
  bool get isIndexLoaded => _isIndexLoaded;

  /// Removes all cached local artwork files (used when clearing app data).
  Future<void> clearAllCovers() async {
    _hashToLocalPath.clear();
    _isIndexLoaded = true;
    if (kIsWeb) {
      await WebOfflineMediaStore.instance.clearAll();
      return;
    }
    final dir = await _getCoversDirectory();
    if (dir == null || !await dir.exists()) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  void dispose() {
    _httpClient.close();
  }
}
