import 'dart:convert';
import 'dart:io';

import 'package:audiopulse_flutter/services/app_update_service.dart';
import 'package:audiopulse_flutter/services/network/cancel_token.dart';
import 'package:audiopulse_flutter/services/network/network_exception.dart';
import 'package:audiopulse_flutter/widgets/update_available_dialog.dart';
import 'package:crypto/crypto.dart';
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
        cleanupCache: false,
      );
      expect(AppUpdateService.currentVersion, '1.0.5');

      // En cas d'erreur, conserve la dernière version connue sans lever d'exception
      await AppUpdateService.init(
        packageInfoLoader: () async => throw Exception('platform unavailable'),
        cleanupCache: false,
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

    test('altstore-source.json et deep links SideStore/AltStore sont conformes au schéma Swift Codable', () {
      final sideUri = AppUpdateService.buildSideStoreAddSourceUri();
      final altUri = AppUpdateService.buildAltStoreAddSourceUri();

      expect(sideUri.scheme, 'sidestore');
      expect(sideUri.host, 'source');
      expect(sideUri.toString(), isNot(contains('+')));
      expect(sideUri.toString(), contains('url=https%3A%2F%2F'));
      expect(sideUri.queryParameters['url'], AppUpdateService.altStoreSourceUri.toString());

      expect(altUri.scheme, 'altstore');
      expect(altUri.host, 'source');
      expect(altUri.toString(), isNot(contains('+')));
      expect(altUri.queryParameters['url'], AppUpdateService.altStoreSourceUri.toString());

      final rawJson = File('altstore-source.json').readAsStringSync();
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;

      // Clés racine obligatoires pour le JSONDecoder Swift d'AltStore & SideStore
      expect(decoded['name'], isA<String>());
      expect((decoded['identifier'] as String?)?.isNotEmpty, isTrue);
      expect(decoded['news'], isA<List<dynamic>>());
      expect(decoded['userInfo'], isA<Map<String, dynamic>>());

      final apps = decoded['apps'] as List<dynamic>;
      expect(apps, isNotEmpty);
      final app = apps.first as Map<String, dynamic>;
      expect(app['bundleIdentifier'], 'com.audiopulse.audiopulseFlutter');
      expect(app['screenshotURLs'], isA<List<dynamic>>());
      expect((app['size'] as int?) ?? 0, greaterThan(0));

      final versions = app['versions'] as List<dynamic>;
      expect(versions, isNotEmpty);
      for (final entry in versions) {
        final v = entry as Map<String, dynamic>;
        expect((v['version'] as String?)?.isNotEmpty, isTrue);
        expect((v['date'] as String?)?.isNotEmpty, isTrue);
        expect((v['size'] as int?) ?? 0, greaterThan(0));
        final dl = Uri.tryParse((v['downloadURL'] as String?) ?? '');
        expect(dl, isNotNull);
        expect(AppUpdateService.isAllowedGitHubUri(dl!), isTrue);
        expect(dl.path.toLowerCase(), endsWith('.ipa'));
      }
    });
  });

  group('AppUpdateService — Détection GitHub Releases, Throttle 24h & Assets plateforme', () {
    test('sélectionne .apk sur Android, .ipa sur iOS, taille/sha256 et fallback sécurisé', () async {
      const validDigest =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final payload = {
        'tag_name': 'v1.1.0',
        'draft': false,
        'prerelease': false,
        'html_url': 'https://github.com/audiopulsemusic/audiopulse/releases/tag/v1.1.0',
        'body': '- Moteur InnerTube autonome\n- Correctifs AVPlayer',
        'assets': [
          {
            'name': 'app-arm64-v8a-release.apk',
            'size': 44879052,
            'digest': 'sha256:$validDigest',
            'browser_download_url':
                'https://github.com/audiopulsemusic/audiopulse/releases/download/v1.1.0/app-arm64-v8a-release.apk',
          },
          {
            'name': 'AudioPulse.ipa',
            'size': 38000000,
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
      expect(androidUpdate.assetFileName, 'app-arm64-v8a-release.apk');
      expect(androidUpdate.assetSizeBytes, 44879052);
      expect(androidUpdate.expectedSha256, validDigest);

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
      expect(iosUpdate.expectedSha256, isNull);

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

    test('ignore les drafts/prereleases, respecte le throttle 24h et mémorise dismissVersion + badge', () async {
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
      expect(AppUpdateService.availableVersionNotifier.value, '1.2.0');

      // 2e appel automatique 2h plus tard -> throttlé (0 requête réseau)
      now = now.add(const Duration(hours: 2));
      expect(await service.checkForUpdate(), isNull);
      expect(calls, 1);

      // L'utilisateur reporte cette version
      await service.dismissVersion('1.2.0');

      // 25h plus tard, même si GitHub est réinterrogé, v1.2.0 reste ignorée en auto
      // mais le badge Paramètres reste actif
      now = now.add(const Duration(hours: 25));
      expect(await service.checkForUpdate(), isNull);
      expect(calls, 2);
      expect(AppUpdateService.availableVersionNotifier.value, '1.2.0');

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

  group('AppUpdateService — Téléchargement sécurisé, SHA-256 & Cache', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('audiopulse_update_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('télécharge via redirection GitHub, vérifie SHA-256 et réutilise le cache', () async {
      final apkBytes = utf8.encode('FAKE_APK_PAYLOAD_v2_1_0');
      final expectedHash = sha256.convert(apkBytes).toString();
      var downloadHits = 0;

      final mockHttp = MockClient((request) async {
        if (request.url.host == 'github.com') {
          return http.Response(
            '',
            302,
            headers: {
              'location':
                  'https://objects.githubusercontent.com/releases/app-arm64-v8a-release.apk',
            },
          );
        }
        downloadHits++;
        return http.Response.bytes(apkBytes, 200);
      });

      final service = AppUpdateService(
        httpClient: mockHttp,
        installedVersion: '2.0.0',
        isAndroid: true,
        cacheDirProvider: () async => tempDir,
        destinationValidator: (_) async {},
      );

      final info = AppUpdateInfo(
        currentVersion: '2.0.0',
        latestVersion: '2.1.0',
        tagName: 'v2.1.0',
        releasePageUrl: ValueUri.release,
        downloadUrl: Uri.parse(
          'https://github.com/audiopulsemusic/audiopulse/releases/download/v2.1.0/app-arm64-v8a-release.apk',
        ),
        assetFileName: 'app-arm64-v8a-release.apk',
        assetSizeBytes: apkBytes.length,
        expectedSha256: expectedHash,
      );

      final progressSteps = <int>[];
      final first = await service.downloadUpdate(
        info,
        onProgress: (received, _) => progressSteps.add(received),
      );

      expect(first.sha256Verified, isTrue);
      expect(first.fromCache, isFalse);
      expect(File(first.filePath).existsSync(), isTrue);
      expect(progressSteps, isNotEmpty);
      expect(downloadHits, 1);

      // Deuxième appel : réutilise le cache sans requête HTTP
      final second = await service.downloadUpdate(info);
      expect(second.fromCache, isTrue);
      expect(second.filePath, first.filePath);
      expect(downloadHits, 1);
    });

    test('rejette une redirection hors GitHub et supprime un APK au hash invalide', () async {
      final evilRedirectService = AppUpdateService(
        httpClient: MockClient(
          (_) async => http.Response(
            '',
            302,
            headers: {'location': 'https://evil.example.com/payload.apk'},
          ),
        ),
        installedVersion: '2.0.0',
        isAndroid: true,
        cacheDirProvider: () async => tempDir,
        destinationValidator: (_) async {},
      );

      final info = AppUpdateInfo(
        currentVersion: '2.0.0',
        latestVersion: '2.1.0',
        tagName: 'v2.1.0',
        releasePageUrl: ValueUri.release,
        downloadUrl: Uri.parse(
          'https://github.com/audiopulsemusic/audiopulse/releases/download/v2.1.0/app-arm64-v8a-release.apk',
        ),
        assetFileName: 'app-arm64-v8a-release.apk',
        expectedSha256:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );

      await expectLater(
        () => evilRedirectService.downloadUpdate(info),
        throwsA(isA<SecurityValidationException>()),
      );

      final corruptedService = AppUpdateService(
        httpClient: MockClient(
          (_) async => http.Response.bytes(utf8.encode('TAMPERED_BYTES'), 200),
        ),
        installedVersion: '2.0.0',
        isAndroid: true,
        cacheDirProvider: () async => tempDir,
        destinationValidator: (_) async {},
      );

      await expectLater(
        () => corruptedService.downloadUpdate(info),
        throwsA(isA<UpdateIntegrityException>()),
      );

      final updatesDir = Directory('${tempDir.path}/updates/v2.1.0');
      expect(
        updatesDir.existsSync() ? updatesDir.listSync() : const [],
        isEmpty,
      );
    });

    test('autorise un téléchargement sans SHA-256 avec sha256Verified=false et gère CancelToken', () async {
      final noHashService = AppUpdateService(
        httpClient: MockClient(
          (_) async => http.Response.bytes(utf8.encode('APK_NO_HASH'), 200),
        ),
        installedVersion: '2.0.0',
        isAndroid: true,
        cacheDirProvider: () async => tempDir,
        destinationValidator: (_) async {},
      );

      final info = AppUpdateInfo(
        currentVersion: '2.0.0',
        latestVersion: '2.1.0',
        tagName: 'v2.1.0',
        releasePageUrl: ValueUri.release,
        downloadUrl: Uri.parse(
          'https://github.com/audiopulsemusic/audiopulse/releases/download/v2.1.0/app-arm64-v8a-release.apk',
        ),
        assetFileName: 'app-arm64-v8a-release.apk',
      );

      final token = CancelToken()..cancel();
      await expectLater(
        () => noHashService.downloadUpdate(info, cancelToken: token),
        throwsA(isA<RequestCancelledException>()),
      );

      final result = await noHashService.downloadUpdate(info);
      expect(result.sha256Verified, isFalse);
      expect(File(result.filePath).existsSync(), isTrue);
    });

    test('cleanupOldUpdateFiles supprime les dossiers <= version courante et garde les plus récents', () async {
      final oldDir = Directory('${tempDir.path}/updates/v1.9.0')..createSync(recursive: true);
      final currentDir = Directory('${tempDir.path}/updates/v2.0.0')..createSync(recursive: true);
      final newerDir = Directory('${tempDir.path}/updates/v2.1.0')..createSync(recursive: true);

      final service = AppUpdateService(
        installedVersion: '2.0.0',
        cacheDirProvider: () async => tempDir,
      );
      await service.cleanupOldUpdateFiles();

      expect(oldDir.existsSync(), isFalse);
      expect(currentDir.existsSync(), isFalse);
      expect(newerDir.existsSync(), isTrue);
    });
  });

  group('UpdateAvailableDialog — Rendu UI & Flux Android/iOS', () {
    testWidgets('Android : affiche avertissement SHA-256 absent, télécharge et lance installApk', (tester) async {
      String? installedPath;
      final fakeService = _InMemoryUpdateService(
        downloadResult: const UpdateDownloadResult(
          filePath: '/cache/updates/v2.1.0/app-arm64-v8a-release.apk',
          sha256Verified: false,
        ),
      );

      final info = AppUpdateInfo(
        currentVersion: '2.0.0',
        latestVersion: '2.1.0',
        tagName: 'v2.1.0',
        releasePageUrl: ValueUri.release,
        downloadUrl: Uri.parse(
          'https://github.com/audiopulsemusic/audiopulse/releases/download/v2.1.0/app-arm64-v8a-release.apk',
        ),
        releaseNotes: 'Amélioration du streaming audio',
        assetFileName: 'app-arm64-v8a-release.apk',
        assetSizeBytes: 42 * 1024 * 1024,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateAvailableDialog(
              updateInfo: info,
              updateService: fakeService,
              isAndroidOverride: true,
              isIosOverride: false,
              canRequestPackageInstalls: () async => true,
              installApk: (path) async {
                installedPath = path;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Mise à jour disponible'), findsOneWidget);
      expect(find.text('v2.0.0  →  v2.1.0'), findsOneWidget);
      expect(find.text('42,0 Mo'), findsOneWidget);
      expect(find.textContaining('Aucun checksum SHA-256'), findsOneWidget);
      expect(find.text('Mettre à jour'), findsOneWidget);

      await tester.tap(find.text('Mettre à jour'));
      await tester.pumpAndSettle();

      expect(installedPath, '/cache/updates/v2.1.0/app-arm64-v8a-release.apk');
      expect(find.text('Installer maintenant'), findsOneWidget);
    });

    testWidgets('iOS : propose SideStore lorsque détecté', (tester) async {
      Uri? launchedUri;
      final info = AppUpdateInfo(
        currentVersion: '2.0.0',
        latestVersion: '2.1.0',
        tagName: 'v2.1.0',
        releasePageUrl: ValueUri.release,
        downloadUrl: Uri.parse(
          'https://github.com/audiopulsemusic/audiopulse/releases/download/v2.1.0/AudioPulse.ipa',
        ),
        assetFileName: 'AudioPulse.ipa',
        releaseNotes: 'Correctifs iOS',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateAvailableDialog(
              updateInfo: info,
              isAndroidOverride: false,
              isIosOverride: true,
              canLaunchUri: (uri) async => uri.scheme == 'sidestore',
              launchUri: (uri) async {
                launchedUri = uri;
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Via SideStore'), findsOneWidget);
      expect(find.text('Fichier .ipa'), findsOneWidget);

      await tester.tap(find.text('Via SideStore'));
      await tester.pumpAndSettle();

      expect(launchedUri?.scheme, 'sidestore');
    });
  });
}

class ValueUri {
  static final Uri release = Uri.parse(
    'https://github.com/audiopulsemusic/audiopulse/releases/tag/v1.1.0',
  );
}

class _InMemoryUpdateService extends AppUpdateService {
  final UpdateDownloadResult downloadResult;

  _InMemoryUpdateService({
    required this.downloadResult,
  }) : super(installedVersion: '2.0.0', isAndroid: true, isIos: false);

  @override
  Future<String?> getCachedApkPath(AppUpdateInfo info) async => null;

  @override
  Future<UpdateDownloadResult> downloadUpdate(
    AppUpdateInfo info, {
    void Function(int receivedBytes, int? totalBytes)? onProgress,
    CancelToken? cancelToken,
  }) async {
    onProgress?.call(info.assetSizeBytes ?? 1024, info.assetSizeBytes ?? 1024);
    return downloadResult;
  }
}
