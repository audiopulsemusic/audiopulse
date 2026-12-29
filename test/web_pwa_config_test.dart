import 'package:flutter_test/flutter_test.dart';
import 'package:audiopulse_flutter/services/audio_player_service.dart';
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

    test('rewrites allowlisted image hosts and rejects untrusted hosts', () {
      const ytThumb = 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg';
      final proxied = WebProxyConfig.rewriteImageUrl(ytThumb, forceWeb: true);
      final parsed = Uri.parse(proxied);
      expect(parsed.path, '/api/img');
      expect(parsed.queryParameters['u'], ytThumb);

      // Non-allowlisted host is returned unchanged (no open proxy)
      const untrusted = 'https://evil.example.com/pic.jpg';
      expect(
        WebProxyConfig.rewriteImageUrl(untrusted, forceWeb: true),
        untrusted,
      );
    });
  });

  group('AudioPlayerService.extractYtIframeVideoId', () {
    test('extracts case-sensitive 11-char videoId from yt-iframe URI path', () {
      final uri = Uri(scheme: 'yt-iframe', path: 'khnokW3Mw24');
      expect(AudioPlayerService.extractYtIframeVideoId(uri), 'khnokW3Mw24');
    });

    test('rejects invalid schemes and malformed IDs', () {
      expect(
        AudioPlayerService.extractYtIframeVideoId(
          Uri.parse('https://example.com/khnokW3Mw24'),
        ),
        isNull,
      );
      expect(
        AudioPlayerService.extractYtIframeVideoId(
          Uri(scheme: 'yt-iframe', path: 'short'),
        ),
        isNull,
      );
      expect(
        AudioPlayerService.extractYtIframeVideoId(
          Uri(scheme: 'yt-iframe', path: '../evil1234'),
        ),
        isNull,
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
