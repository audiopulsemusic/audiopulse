import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../network/web_proxy_config.dart';

/// Stores offline audio tracks (`.m4a`) and covers (`.jpg`) in the browser's
/// `Cache Storage API` (`audiopulse-offline-media-v1`), served locally with
/// full HTTP 206 Partial Content Range support by `web/pwa_sw.js`.
class WebOfflineMediaStore {
  WebOfflineMediaStore._();
  static final WebOfflineMediaStore instance = WebOfflineMediaStore._();

  static const String _cacheName = 'audiopulse-offline-media-v1';
  static const int _maxAudioBytes = 150 * 1024 * 1024; // 150 MB ceiling
  static const int _maxCoverBytes = 5 * 1024 * 1024; // 5 MB ceiling

  bool _persistenceRequested = false;

  Future<bool> requestPersistentStorage() async {
    if (_persistenceRequested) return true;
    _persistenceRequested = true;
    try {
      final storage = web.window.navigator.storage;
      final granted = await storage.persist().toDart;
      return granted.toDart;
    } catch (_) {
      return false;
    }
  }

  Future<({int usedBytes, int quotaBytes})?> getStorageEstimate() async {
    try {
      final estimate = await web.window.navigator.storage.estimate().toDart;
      return (
        usedBytes: estimate.usage,
        quotaBytes: estimate.quota,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> downloadTrackAudio(
    String trackId,
    Uri streamUri, {
    void Function(double progress)? onProgress,
  }) async {
    await requestPersistentStorage();
    try {
      final response = await web.window.fetch(streamUri.toString().toJS).toDart;
      if (!response.ok) return null;

      final contentLengthHeader = response.headers.get('content-length');
      final totalBytes = int.tryParse(contentLengthHeader ?? '') ?? 0;
      if (totalBytes > _maxAudioBytes) return null;

      final contentType =
          response.headers.get('content-type') ?? 'audio/mp4';

      final body = response.body;
      Uint8List bytes;
      if (body != null && onProgress != null) {
        final reader = body.getReader() as web.ReadableStreamDefaultReader;
        final builder = BytesBuilder(copy: false);
        var received = 0;
        while (true) {
          final chunkResult = await reader.read().toDart;
          if (chunkResult.done) break;
          final jsChunk = chunkResult.value as JSUint8Array?;
          if (jsChunk == null) continue;
          final dartChunk = jsChunk.toDart;
          received += dartChunk.length;
          if (received > _maxAudioBytes) {
            await reader.cancel().toDart;
            return null;
          }
          builder.add(dartChunk);
          if (totalBytes > 0) {
            onProgress((received / totalBytes).clamp(0.0, 0.99));
          }
        }
        bytes = builder.takeBytes();
      } else {
        final buffer = await response.arrayBuffer().toDart;
        bytes = buffer.toDart.asUint8List();
        if (bytes.length > _maxAudioBytes) return null;
      }

      if (bytes.isEmpty) return null;

      final headers = web.Headers()
        ..set('Content-Type', contentType)
        ..set('Content-Length', bytes.length.toString())
        ..set('Accept-Ranges', 'bytes')
        ..set('Cache-Control', 'public, max-age=31536000, immutable');

      final cachedResponse = web.Response(
        bytes.toJS,
        web.ResponseInit(status: 200, headers: headers),
      );

      final virtualPath = WebProxyConfig.offlineTrackPath(trackId);
      final cache = await web.window.caches.open(_cacheName).toDart;
      await cache.put(virtualPath.toJS, cachedResponse).toDart;
      onProgress?.call(1.0);
      return virtualPath;
    } catch (_) {
      return null;
    }
  }

  Future<String?> cacheArtwork(String hash, Uri imageUri) async {
    try {
      final virtualPath = WebProxyConfig.offlineCoverPath(hash);
      final cache = await web.window.caches.open(_cacheName).toDart;
      final existing = await cache.match(virtualPath.toJS).toDart;
      if (existing != null) return virtualPath;

      final response = await web.window.fetch(imageUri.toString().toJS).toDart;
      if (!response.ok) return null;
      final buffer = await response.arrayBuffer().toDart;
      final bytes = buffer.toDart.asUint8List();
      if (bytes.isEmpty || bytes.length > _maxCoverBytes) return null;

      final contentType = response.headers.get('content-type') ?? 'image/jpeg';
      final headers = web.Headers()
        ..set('Content-Type', contentType)
        ..set('Content-Length', bytes.length.toString())
        ..set('Cache-Control', 'public, max-age=31536000, immutable');

      final cachedResponse = web.Response(
        bytes.toJS,
        web.ResponseInit(status: 200, headers: headers),
      );
      await cache.put(virtualPath.toJS, cachedResponse).toDart;
      return virtualPath;
    } catch (_) {
      return null;
    }
  }

  Future<bool> hasOfflineTrack(String trackId) async {
    try {
      final cache = await web.window.caches.open(_cacheName).toDart;
      final match =
          await cache.match(WebProxyConfig.offlineTrackPath(trackId).toJS).toDart;
      return match != null;
    } catch (_) {
      return false;
    }
  }

  Future<bool> hasOfflineCover(String hash) async {
    try {
      final cache = await web.window.caches.open(_cacheName).toDart;
      final match =
          await cache.match(WebProxyConfig.offlineCoverPath(hash).toJS).toDart;
      return match != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> deleteOfflineTrack(String trackId) async {
    try {
      final cache = await web.window.caches.open(_cacheName).toDart;
      await cache.delete(WebProxyConfig.offlineTrackPath(trackId).toJS).toDart;
    } catch (_) {}
  }

  Future<void> deleteOfflineCover(String hash) async {
    try {
      final cache = await web.window.caches.open(_cacheName).toDart;
      await cache.delete(WebProxyConfig.offlineCoverPath(hash).toJS).toDart;
    } catch (_) {}
  }

  Future<void> clearAll() async {
    try {
      await web.window.caches.delete(_cacheName).toDart;
    } catch (_) {}
  }
}
