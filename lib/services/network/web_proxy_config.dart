import 'package:flutter/foundation.dart';

/// Centralizes Same-Origin / Edge Relay URL rewriting when running as a Web PWA
/// (Cloudflare Pages Functions at `/api/...` by default, or configurable via
/// `--dart-define=PWA_PROXY_BASE=https://...`).
class WebProxyConfig {
  const WebProxyConfig._();

  /// Optional custom relay origin (e.g. `https://audiopulse.pages.dev`).
  /// Empty string means same-origin relative paths (`/api/...`) -> zero CORS preflight!
  static const String proxyBase = String.fromEnvironment(
    'PWA_PROXY_BASE',
    defaultValue: '',
  );

  /// Default public PWA URL displayed in `ShareView` QR code.
  static const String defaultPwaUrl = String.fromEnvironment(
    'PWA_PUBLIC_URL',
    defaultValue: 'https://audiopulse.pages.dev',
  );

  static const Set<String> allowedImageHosts = <String>{
    'i.ytimg.com',
    'img.youtube.com',
    'lh3.googleusercontent.com',
    'yt3.ggpht.com',
    'yt3.googleusercontent.com',
  };

  static const Set<String> allowedInnertubeHosts = <String>{
    'www.youtube.com',
    'music.youtube.com',
    'youtubei.googleapis.com',
  };

  static String get _cleanBase {
    final trimmed = proxyBase.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  /// Resolves a relative `/api/...` path to an absolute URI on Web
  /// (using `Uri.base` when same-origin).
  static Uri resolveRelative(String path, [Map<String, String>? queryParameters]) {
    final cleanPath = path.startsWith('/') ? path : '/$path';
    if (_cleanBase.isNotEmpty) {
      final base = Uri.parse(_cleanBase);
      return base.replace(
        path: '${base.path}$cleanPath',
        queryParameters: queryParameters,
      );
    }
    if (kIsWeb) {
      return Uri.base.replace(
        path: cleanPath,
        queryParameters: queryParameters,
        fragment: null,
      );
    }
    return Uri(
      scheme: 'https',
      host: 'audiopulse.pages.dev',
      path: cleanPath,
      queryParameters: queryParameters,
    );
  }

  /// Rewrites a YouTube InnerTube POST URL to `/api/innertube/<endpoint>` on Web.
  /// Returns the original URI unchanged on native platforms.
  static ({Uri uri, Map<String, String> extraHeaders}) rewriteInnertubeRequest(
    Uri originalUri,
    Map<String, String> originalHeaders, {
    bool forceWeb = false,
  }) {
    if (!kIsWeb && !forceWeb) {
      return (uri: originalUri, extraHeaders: const <String, String>{});
    }
    final host = originalUri.host.toLowerCase();
    if (!allowedInnertubeHosts.contains(host)) {
      return (uri: originalUri, extraHeaders: const <String, String>{});
    }
    // Extract path after `/youtubei/v1/` (e.g. `player`, `search`, `browse`, `guide`)
    final path = originalUri.path;
    const prefix = '/youtubei/v1/';
    final idx = path.indexOf(prefix);
    final endpoint = idx != -1 ? path.substring(idx + prefix.length) : path;
    final cleanEndpoint = endpoint.replaceAll(RegExp(r'^/+'), '');

    final rewrittenUri = resolveRelative(
      '/api/innertube/$cleanEndpoint',
      originalUri.queryParameters.isNotEmpty
          ? originalUri.queryParameters
          : null,
    );

    final forwarded = <String, String>{
      'X-AP-Target-Host': host,
    };
    final ua = originalHeaders['User-Agent'];
    if (ua != null && ua.isNotEmpty) {
      forwarded['X-AP-User-Agent'] = ua;
    }
    final origin = originalHeaders['Origin'];
    if (origin != null && origin.isNotEmpty) {
      forwarded['X-AP-Origin'] = origin;
    }
    return (uri: rewrittenUri, extraHeaders: forwarded);
  }

  /// Rewrites external artwork URLs through `/api/img` on Web so CanvasKit/Wasm
  /// can render textures & extract dominant colors without CORS `SecurityError`.
  static String rewriteImageUrl(String rawUrl, {bool forceWeb = false}) {
    final clean = rawUrl.trim();
    if ((!kIsWeb && !forceWeb) || clean.isEmpty) return clean;
    if (clean.startsWith('/api/img')) {
      return clean;
    }
    final uri = Uri.tryParse(clean);
    if (uri == null || uri.scheme != 'https') return clean;
    if (!allowedImageHosts.contains(uri.host.toLowerCase())) return clean;
    return resolveRelative('/api/img', <String, String>{'u': clean}).toString();
  }
}
