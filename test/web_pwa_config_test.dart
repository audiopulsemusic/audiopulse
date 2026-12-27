import 'package:flutter_test/flutter_test.dart';
import 'package:audiopulse_flutter/services/network/web_proxy_config.dart';
import 'package:audiopulse_flutter/utils/platform_env.dart';

void main() {
  group('WebProxyConfig', () {
    test('rewrites allowed YouTube InnerTube POST URLs when Web mode is forced', () {
      final original = Uri.parse(
        'https://music.youtube.com/youtubei/v1/search?prettyPrint=false',
      );
      final headers = {
        'Content-Type': 'application/json',
        'Origin': 'https://music.youtube.com',
        'User-Agent': 'Mozilla/5.0',
      };

      final rewritten = WebProxyConfig.rewriteInnertubeRequest(
        original,
        headers,
        forceWeb: true,
      );

      expect(rewritten.uri.path, '/api/innertube/search');
      expect(rewritten.uri.queryParameters['prettyPrint'], 'false');
      expect(rewritten.extraHeaders['X-AP-Target-Host'], 'music.youtube.com');
      expect(rewritten.extraHeaders['X-AP-User-Agent'], 'Mozilla/5.0');
      expect(rewritten.extraHeaders['X-AP-Origin'], 'https://music.youtube.com');
    });

    test('leaves requests untouched on native platforms by default', () {
      final original = Uri.parse(
        'https://music.youtube.com/youtubei/v1/search?prettyPrint=false',
      );
      final rewritten = WebProxyConfig.rewriteInnertubeRequest(
        original,
        const {'Content-Type': 'application/json'},
      );
      expect(rewritten.uri, original);
      expect(rewritten.extraHeaders, isEmpty);
    });

    test('leaves non-InnerTube hosts untouched even on Web', () {
      final original = Uri.parse('https://example.com/youtubei/v1/search');
      final rewritten = WebProxyConfig.rewriteInnertubeRequest(
        original,
        const {'Content-Type': 'application/json'},
        forceWeb: true,
      );
      expect(rewritten.uri, original);
      expect(rewritten.extraHeaders, isEmpty);
    });

    test('builds valid /api/stream URI and rejects malformed video IDs', () {
      final uri = WebProxyConfig.streamUri('dQw4w9WgXcQ');
      expect(uri, isNotNull);
      expect(uri!.path, '/api/stream');
      expect(uri.queryParameters['v'], 'dQw4w9WgXcQ');
      expect(uri.queryParameters['format'], 'mp4');

      expect(WebProxyConfig.streamUri('../evil'), isNull);
      expect(WebProxyConfig.streamUri('short'), isNull);
      expect(WebProxyConfig.streamUri(''), isNull);
    });

    test('rewrites allowlisted image hosts and preserves offline-media URLs', () {
      const ytThumb = 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg';
      final proxied = WebProxyConfig.rewriteImageUrl(ytThumb, forceWeb: true);
      final parsed = Uri.parse(proxied);
      expect(parsed.path, '/api/img');
      expect(parsed.queryParameters['u'], ytThumb);

      const offlineCover = '/offline-media/covers/abc123.jpg';
      expect(
        WebProxyConfig.rewriteImageUrl(offlineCover, forceWeb: true),
        offlineCover,
      );

      // Non-allowlisted host is returned unchanged (no open proxy)
      const untrusted = 'https://evil.example.com/pic.jpg';
      expect(
        WebProxyConfig.rewriteImageUrl(untrusted, forceWeb: true),
        untrusted,
      );
    });

    test('builds virtual offline media paths', () {
      expect(
        WebProxyConfig.offlineTrackPath('dQw4w9WgXcQ'),
        '/offline-media/tracks/dQw4w9WgXcQ.m4a',
      );
      expect(
        WebProxyConfig.offlineCoverPath('hash_123'),
        '/offline-media/covers/hash_123.jpg',
      );
    });
  });

  group('PlatformEnv', () {
    test('reports non-Web in Flutter VM test runner', () {
      expect(PlatformEnv.isWeb, isFalse);
      expect(
        PlatformEnv.isDesktopNative || PlatformEnv.isMobileNative,
        isTrue,
      );
    });
  });
}
