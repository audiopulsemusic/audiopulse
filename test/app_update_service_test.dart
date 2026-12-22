import 'dart:convert';

import 'package:audiopulse_flutter/services/app_update_service.dart';
import 'package:audiopulse_flutter/widgets/update_available_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppUpdateService.resetVersionForTesting();
  });

  tearDown(() {
    AppUpdateService.resetVersionForTesting();
  });

  group('AppUpdateService — Comparaison SemVer & Sécurité URL', () {
    test('init résout dynamiquement currentVersion depuis PackageInfo et gère les erreurs', () async {
      await AppUpdateService.init(
        packageInfoLoader: () async => PackageInfo(
          appName: 'Audio Pulse',
          packageName: 'com.audiopulse.app',
          version: 'v1.0.5+6',
          buildNumber: '6',
        ),
      );
      expect(AppUpdateService.currentVersion, '1.0.5');

      // En cas d'erreur, conserve la dernière version connue sans lever d'exception
      await AppUpdateService.init(
        packageInfoLoader: () async => throw Exception('platform unavailable'),
      );
      expect(AppUpdateService.currentVersion, '1.0.5');
    });

    test('compareVersions gère préfixes v, suffixes +build et numéros multi-chiffres', () {
      expect(AppUpdateService.compareVersions('v1.0.10', '1.0.2'), greaterThan(0));
      expect(AppUpdateService.compareVersions('v1.1.0', '1.0.9'), greaterThan(0));
      expect(AppUpdateService.compareVersions('v1.0.2+3', '1.0.2'), 0);
      expect(AppUpdateService.compareVersions('1.0.1', '1.0.2'), lessThan(0));
    });

    test('isAllowedGitHubUri autorise uniquement GitHub HTTPS et rejette toute redirection suspecte', () {
      expect(
        AppUpdateService.isAllowedGitHubUri(
          Uri.parse('https://github.com/audiopulsemusic/audiopulse/releases/tag/v1.1.0'),
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isAllowedGitHubUri(
          Uri.parse('https://objects.githubusercontent.com/github-production-release-asset/app.apk'),
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isAllowedGitHubUri(
          Uri.parse('http://github.com/audiopulsemusic/audiopulse/releases'),
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isAllowedGitHubUri(
          Uri.parse('https://evil.example.com/malware.apk'),
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isAllowedGitHubUri(
          Uri.parse('https://127.0.0.1/app.apk'),
        ),
        isFalse,
      );
    });
  });

  group('AppUpdateService — Détection GitHub Releases, Throttle 24h & Assets plateforme', () {
    test('sélectionne .apk sur Android, .ipa sur iOS et fallback page release si URL asset suspecte', () async {
      final payload = {
        'tag_name': 'v1.1.0',
        'draft': false,
        'prerelease': false,
        'html_url': 'https://github.com/audiopulsemusic/audiopulse/releases/tag/v1.1.0',
        'body': '- Moteur InnerTube autonome\n- Correctifs AVPlayer',
        'assets': [
          {
            'name': 'app-arm64-v8a-release.apk',
            'browser_download_url':
                'https://github.com/audiopulsemusic/audiopulse/releases/download/v1.1.0/app-arm64-v8a-release.apk',
          },
          {
            'name': 'AudioPulse.ipa',
            'browser_download_url':
                'https://github.com/audiopulsemusic/audiopulse/releases/download/v1.1.0/AudioPulse.ipa',
          },
        ],
      };

      final androidService = AppUpdateService(
        httpClient: MockClient(
          (_) async => http.Response.bytes(utf8.encode(jsonEncode(payload)), 200),
        ),
        installedVersion: '1.0.2',
        isAndroid: true,
        isIos: false,
      );
      final androidUpdate = await androidService.checkForUpdate(force: true);
      expect(androidUpdate, isNotNull);
      expect(androidUpdate!.latestVersion, '1.1.0');
      expect(androidUpdate.tagName, 'v1.1.0');
      expect(androidUpdate.downloadUrl.path, endsWith('.apk'));

      final iosService = AppUpdateService(
        httpClient: MockClient(
          (_) async => http.Response.bytes(utf8.encode(jsonEncode(payload)), 200),
        ),
        installedVersion: '1.0.2',
        isAndroid: false,
        isIos: true,
      );
      final iosUpdate = await iosService.checkForUpdate(force: true);
      expect(iosUpdate, isNotNull);
      expect(iosUpdate!.downloadUrl.path, endsWith('.ipa'));

      // Rejette une URL d'asset malveillante hors GitHub -> retombe sur releasePageUrl
      final maliciousPayload = {
        ...payload,
        'assets': [
          {
            'name': 'app-arm64-v8a-release.apk',
            'browser_download_url': 'https://evil.example.com/fake.apk',
          },
        ],
      };
      final parsedSafe = androidService.parseReleasePayload(maliciousPayload);
      expect(parsedSafe!.downloadUrl, parsedSafe.releasePageUrl);
    });

    test('ignore les drafts/prereleases, respecte le throttle 24h et mémorise dismissVersion', () async {
      var now = DateTime.utc(2026, 12, 18, 12, 0);
      int calls = 0;

      final mockHttp = MockClient((_) async {
        calls++;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'tag_name': 'v1.2.0',
              'draft': false,
              'prerelease': false,
              'html_url': 'https://github.com/audiopulsemusic/audiopulse/releases/tag/v1.2.0',
              'body': 'Nouveautés v1.2.0',
            }),
          ),
          200,
        );
      });

      final service = AppUpdateService(
        httpClient: mockHttp,
        clock: () => now,
        installedVersion: '1.0.2',
        isAndroid: false,
        isIos: false,
      );

      expect(
        service.parseReleasePayload({
          'tag_name': 'v9.9.9',
          'prerelease': true,
        }),
        isNull,
      );

      // 1er appel automatique -> interroge GitHub
      final first = await service.checkForUpdate();
      expect(first, isNotNull);
      expect(calls, 1);

      // 2e appel automatique 2h plus tard -> throttlé (0 requête réseau)
      now = now.add(const Duration(hours: 2));
      expect(await service.checkForUpdate(), isNull);
      expect(calls, 1);

      // L'utilisateur reporte cette version
      await service.dismissVersion('1.2.0');

      // 25h plus tard, même si GitHub est réinterrogé, v1.2.0 reste ignorée en auto
      now = now.add(const Duration(hours: 25));
      expect(await service.checkForUpdate(), isNull);
      expect(calls, 2);

      // Mais une vérification manuelle (force: true) la réaffiche bien
      final forced = await service.checkForUpdate(force: true);
      expect(forced, isNotNull);
      expect(forced!.latestVersion, '1.2.0');
    });

    test('sélectionne le bon APK selon ABI Android et fallback releasePageUrl si ambigu', () {
      final multiAbiPayload = {
        'tag_name': 'v1.1.0',
        'draft': false,
        'prerelease': false,
        'html_url': 'https://github.com/audiopulsemusic/audiopulse/releases/tag/v1.1.0',
        'assets': [
          {
            'name': 'app-arm64-v8a-release.apk',
            'browser_download_url':
                'https://github.com/audiopulsemusic/audiopulse/releases/download/v1.1.0/app-arm64-v8a-release.apk',
          },
          {
            'name': 'app-armeabi-v7a-release.apk',
            'browser_download_url':
                'https://github.com/audiopulsemusic/audiopulse/releases/download/v1.1.0/app-armeabi-v7a-release.apk',
          },
          {
            'name': 'app-x86_64-release.apk',
            'browser_download_url':
                'https://github.com/audiopulsemusic/audiopulse/releases/download/v1.1.0/app-x86_64-release.apk',
          },
        ],
      };

      final arm32 = AppUpdateService(
        installedVersion: '1.0.5',
        isAndroid: true,
        isIos: false,
        androidAbi: 'armeabi-v7a',
      ).parseReleasePayload(multiAbiPayload);
      expect(arm32!.downloadUrl.path, endsWith('app-armeabi-v7a-release.apk'));

      final unknownAbi = AppUpdateService(
        installedVersion: '1.0.5',
        isAndroid: true,
        isIos: false,
        androidAbi: 'mips64',
      ).parseReleasePayload(multiAbiPayload);
      expect(unknownAbi!.downloadUrl, unknownAbi.releasePageUrl);
    });

    test('checkForUpdateResult distingue erreur réseau, app à jour et mise à jour disponible', () async {
      final failedService = AppUpdateService(
        httpClient: MockClient((_) async => http.Response('rate limit', 403)),
        installedVersion: '1.0.5',
      );
      final failed = await failedService.checkForUpdateResult(force: true);
      expect(failed.status, UpdateCheckStatus.failed);
      expect(failed.updateInfo, isNull);

      final upToDateService = AppUpdateService(
        httpClient: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(jsonEncode({'tag_name': 'v1.0.5', 'draft': false, 'prerelease': false})),
            200,
          ),
        ),
        installedVersion: '1.0.5',
      );
      final upToDate = await upToDateService.checkForUpdateResult(force: true);
      expect(upToDate.status, UpdateCheckStatus.upToDate);
      expect(upToDate.updateInfo, isNull);

      final availableService = AppUpdateService(
        httpClient: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(jsonEncode({'tag_name': 'v1.0.6', 'draft': false, 'prerelease': false})),
            200,
          ),
        ),
        installedVersion: '1.0.5',
      );
      final available = await availableService.checkForUpdateResult(force: true);
      expect(available.status, UpdateCheckStatus.updateAvailable);
      expect(available.updateInfo?.latestVersion, '1.0.6');
    });
  });

  group('UpdateAvailableDialog — Rendu UI', () {
    testWidgets('affiche les versions et les notes de release', (tester) async {
      final info = AppUpdateInfo(
        currentVersion: '1.0.2',
        latestVersion: '1.1.0',
        tagName: 'v1.1.0',
        releasePageUrl: ValueUri.release,
        downloadUrl: ValueUri.release,
        releaseNotes: 'Amélioration du streaming audio',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateAvailableDialog(updateInfo: info),
          ),
        ),
      );

      expect(find.text('Mise à jour disponible'), findsOneWidget);
      expect(find.text('v1.0.2  →  v1.1.0'), findsOneWidget);
      expect(find.text('Amélioration du streaming audio'), findsOneWidget);
      expect(find.text('Télécharger'), findsOneWidget);
      expect(find.text('Plus tard'), findsOneWidget);
    });
  });
}

class ValueUri {
  static final Uri release = Uri.parse(
    'https://github.com/audiopulsemusic/audiopulse/releases/tag/v1.1.0',
  );
}
