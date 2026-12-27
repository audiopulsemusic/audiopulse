import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/io_compat.dart';

import 'network/cancel_token.dart';
import 'network/network_exception.dart';
import 'network/network_guard.dart';
import 'network/url_security_policy.dart';

/// Exception levée lorsque l'empreinte SHA-256 d'un fichier téléchargé ne
/// correspond pas à celle annoncée par GitHub Releases.
class UpdateIntegrityException implements Exception {
  final String message;

  const UpdateIntegrityException([
    this.message = 'L\'empreinte SHA-256 du fichier téléchargé est invalide.',
  ]);

  @override
  String toString() => message;
}

/// Résultat d'un téléchargement de mise à jour en local.
class UpdateDownloadResult {
  final String filePath;
  final bool sha256Verified;
  final bool fromCache;

  const UpdateDownloadResult({
    required this.filePath,
    required this.sha256Verified,
    this.fromCache = false,
  });
}

/// Métadonnées d'une release GitHub plus récente que la version installée.
class AppUpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String tagName;
  final Uri releasePageUrl;
  final Uri downloadUrl;
  final String releaseNotes;
  final String? assetFileName;
  final int? assetSizeBytes;
  final String? expectedSha256;

  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releasePageUrl,
    required this.downloadUrl,
    this.releaseNotes = '',
    this.assetFileName,
    this.assetSizeBytes,
    this.expectedSha256,
  });

  bool get isApkAsset =>
      (assetFileName ?? downloadUrl.path).toLowerCase().endsWith('.apk');

  bool get isIpaAsset =>
      (assetFileName ?? downloadUrl.path).toLowerCase().endsWith('.ipa');
}

/// Statut d'une vérification de mise à jour GitHub.
enum UpdateCheckStatus { updateAvailable, upToDate, failed }

/// Résultat structuré d'une vérification de mise à jour.
class UpdateCheckResult {
  final UpdateCheckStatus status;
  final AppUpdateInfo? updateInfo;

  const UpdateCheckResult._({
    required this.status,
    this.updateInfo,
  });

  const UpdateCheckResult.available(AppUpdateInfo info)
      : this._(status: UpdateCheckStatus.updateAvailable, updateInfo: info);

  const UpdateCheckResult.upToDate()
      : this._(status: UpdateCheckStatus.upToDate);

  const UpdateCheckResult.failed()
      : this._(status: UpdateCheckStatus.failed);
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

/// Vérifie de façon non bloquante les nouvelles versions publiées sur GitHub Releases
/// et gère leur téléchargement sécurisé en local.
class AppUpdateService {
  static final AppUpdateService instance = AppUpdateService();

  /// Version de repli si [init] n'a pas encore été appelé ou échoue (ex. tests).
  static const String fallbackVersion = '2.0.0';

  static String _currentVersion = fallbackVersion;

  /// Version applicative courante, résolue dynamiquement au démarrage via [init].
  static String get currentVersion => _currentVersion;

  /// Version plus récente connue localement (alimentée même après « Plus tard »)
  /// afin d'afficher un indicateur discret dans les Paramètres.
  static final ValueNotifier<String?> availableVersionNotifier =
      ValueNotifier<String?>(null);

  /// Initialise [currentVersion] depuis les métadonnées natives du package (`pubspec.yaml`),
  /// synchronise la pastille Paramètres et nettoie les anciens paquets en cache.
  static Future<void> init({
    Future<PackageInfo> Function()? packageInfoLoader,
    SharedPreferences? prefs,
    bool cleanupCache = true,
  }) async {
    try {
      final info = await (packageInfoLoader ?? PackageInfo.fromPlatform)();
      final normalized = normalizeVersion(info.version);
      if (normalized.isNotEmpty) {
        _currentVersion = normalized;
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AppUpdateService] Lecture PackageInfo ignorée: $e');
      }
    }

    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      final storedAvailable = store.getString(_prefsAvailableVersionKey);
      if (storedAvailable != null &&
          compareVersions(storedAvailable, _currentVersion) > 0) {
        availableVersionNotifier.value = normalizeVersion(storedAvailable);
      } else {
        if (storedAvailable != null) {
          await store.remove(_prefsAvailableVersionKey);
        }
        availableVersionNotifier.value = null;
      }
    } catch (_) {}

    if (cleanupCache && !kIsWeb && Platform.isAndroid) {
      unawaited(instance.cleanupOldUpdateFiles());
    }
  }

  @visibleForTesting
  static void resetVersionForTesting([String version = fallbackVersion]) {
    _currentVersion = version;
    availableVersionNotifier.value = null;
  }

  static const String _repoOwner = 'audiopulsemusic';
  static const String _repoName = 'audiopulse';
  static const Duration defaultCheckInterval = Duration(hours: 24);
  static const int _maxResponseBytes = 512 * 1024; // 512 Kio
  static const int maxUpdatePackageBytes = 250 * 1024 * 1024; // 250 Mio
  static const String _updatesSubdir = 'updates';

  static const String _prefsLastCheckKey = 'github_update_last_check_ms';
  static const String _prefsDismissedVersionKey = 'github_update_dismissed_version';
  static const String _prefsAvailableVersionKey = 'github_update_available_version';

  static final Uri latestReleaseApiUri = Uri.parse(
    'https://api.github.com/repos/$_repoOwner/$_repoName/releases/latest',
  );
  static final Uri fallbackReleasesPageUri = Uri.parse(
    'https://github.com/$_repoOwner/$_repoName/releases/latest',
  );
  static final Uri altStoreSourceUri = Uri.parse(
    'https://raw.githubusercontent.com/$_repoOwner/$_repoName/main/altstore-source.json',
  );

  static Uri buildAltStoreAddSourceUri() => Uri.parse(
        'altstore://source?url=${Uri.encodeComponent(altStoreSourceUri.toString())}',
      );

  static Uri buildSideStoreAddSourceUri() => Uri.parse(
        'sidestore://source?url=${Uri.encodeComponent(altStoreSourceUri.toString())}',
      );

  /// Formate une taille en octets de façon lisible (`42,8 Mo`, `850 Ko`).
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 o';
    if (bytes < 1024 * 1024) {
      final kb = (bytes / 1024).round();
      return '$kb Ko';
    }
    final mb = (bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',');
    return '$mb Mo';
  }

  final http.Client _httpClient;
  final DateTime Function() _clock;
  final String? _installedVersionOverride;
  final bool _isAndroid;
  final bool _isIos;
  final String? _androidAbiOverride;
  final Future<Directory> Function()? _cacheDirProvider;
  final Future<void> Function(Uri uri)? _destinationValidator;

  String get _installedVersion => _installedVersionOverride ?? currentVersion;

  AppUpdateService({
    http.Client? httpClient,
    DateTime Function()? clock,
    String? installedVersion,
    bool? isAndroid,
    bool? isIos,
    String? androidAbi,
    Future<Directory> Function()? cacheDirProvider,
    Future<void> Function(Uri uri)? destinationValidator,
  })  : _httpClient = httpClient ?? http.Client(),
        _clock = clock ?? DateTime.now,
        _installedVersionOverride = installedVersion,
        _isAndroid = isAndroid ?? (!kIsWeb && Platform.isAndroid),
        _isIos = isIos ?? (!kIsWeb && Platform.isIOS),
        _androidAbiOverride = androidAbi,
        _cacheDirProvider = cacheDirProvider,
        _destinationValidator = destinationValidator;

  /// Normalise une chaîne de version (`v1.2.3+4` -> `1.2.3`).
  @visibleForTesting
  static String normalizeVersion(String raw) {
    var v = raw.trim();
    if (v.startsWith('v') || v.startsWith('V')) {
      v = v.substring(1);
    }
    final plusIdx = v.indexOf('+');
    if (plusIdx != -1) {
      v = v.substring(0, plusIdx);
    }
    final dashIdx = v.indexOf('-');
    if (dashIdx != -1) {
      v = v.substring(0, dashIdx);
    }
    return v.trim();
  }

  /// Compare deux versions sémantiques `major.minor.patch`.
  /// Retourne `> 0` si [a] > [b], `< 0` si [a] < [b], `0` si égales.
  static int compareVersions(String a, String b) {
    final partsA = _parseVersionParts(normalizeVersion(a));
    final partsB = _parseVersionParts(normalizeVersion(b));
    final len = partsA.length > partsB.length ? partsA.length : partsB.length;
    for (var i = 0; i < len; i++) {
      final va = i < partsA.length ? partsA[i] : 0;
      final vb = i < partsB.length ? partsB[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  static List<int> _parseVersionParts(String normalized) {
    if (normalized.isEmpty) return const [0];
    return normalized
        .split('.')
        .map((segment) => int.tryParse(segment.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList(growable: false);
  }

  /// Allowlist stricte des URLs GitHub autorisées à être ouvertes côté client (OWASP A10).
  static bool isAllowedGitHubUri(Uri uri) {
    if (!UrlSecurityPolicy.isSafePublicHttpsUri(uri)) return false;
    final host = uri.host.toLowerCase();
    return host == 'github.com' ||
        host.endsWith('.github.com') ||
        host == 'objects.githubusercontent.com' ||
        host.endsWith('.githubusercontent.com');
  }

  /// Vérifie sur GitHub Releases s'il existe une version plus récente.
  ///
  /// - Si [force] est `false`, ne réinterroge pas GitHub plus d'une fois toutes
  ///   les 24h et ignore une version déjà reportée via [dismissVersion].
  /// - Ne lève jamais d'exception bloquante si hors-ligne ou rate-limité.
  Future<AppUpdateInfo?> checkForUpdate({
    bool force = false,
    SharedPreferences? prefs,
  }) async {
    final result = await checkForUpdateResult(force: force, prefs: prefs);
    return result.updateInfo;
  }

  /// Variante détaillée de [checkForUpdate] distinguant « à jour » et « échec réseau ».
  Future<UpdateCheckResult> checkForUpdateResult({
    bool force = false,
    SharedPreferences? prefs,
  }) async {
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      final now = _clock();

      if (!force) {
        final lastCheckMs = store.getInt(_prefsLastCheckKey) ?? 0;
        if (lastCheckMs > 0) {
          final elapsed = now.millisecondsSinceEpoch - lastCheckMs;
          if (elapsed >= 0 && elapsed < defaultCheckInterval.inMilliseconds) {
            return const UpdateCheckResult.upToDate();
          }
        }
      }

      final req = http.Request('GET', latestReleaseApiUri)
        ..headers['Accept'] = 'application/vnd.github+json'
        ..headers['X-GitHub-Api-Version'] = '2022-11-28'
        ..headers['User-Agent'] = 'AudioPulse/$_installedVersion';

      final streamed =
          await _httpClient.send(req).timeout(const Duration(seconds: 8));

      // Toujours mémoriser l'horodatage après un contact réseau réussi ou rate-limité
      // pour éviter de marteler l'API GitHub.
      if (streamed.statusCode == 200 ||
          streamed.statusCode == 403 ||
          streamed.statusCode == 429) {
        await store.setInt(_prefsLastCheckKey, now.millisecondsSinceEpoch);
      }

      if (streamed.statusCode != 200) {
        await streamed.stream.drain<void>().catchError((_) {});
        return const UpdateCheckResult.failed();
      }

      final bytes = await NetworkGuard.readLimited(
        streamed,
        maxBytes: _maxResponseBytes,
      ).timeout(const Duration(seconds: 8));

      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (decoded is! Map<String, dynamic>) {
        return const UpdateCheckResult.failed();
      }

      // Conserve l'indicateur de mise à jour disponible pour les Paramètres
      // même si la popup automatique a été reportée (« Plus tard »).
      final latestInfo = parseReleasePayload(decoded);
      if (latestInfo != null) {
        await store.setString(_prefsAvailableVersionKey, latestInfo.latestVersion);
        availableVersionNotifier.value = latestInfo.latestVersion;
      } else if (decoded['draft'] != true && decoded['prerelease'] != true) {
        await store.remove(_prefsAvailableVersionKey);
        availableVersionNotifier.value = null;
      }

      final update = parseReleasePayload(
        decoded,
        dismissedVersion:
            force ? null : store.getString(_prefsDismissedVersionKey),
      );
      if (update != null) {
        return UpdateCheckResult.available(update);
      }
      return const UpdateCheckResult.upToDate();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AppUpdateService] Vérification GitHub ignorée: $e');
      }
      return const UpdateCheckResult.failed();
    }
  }

  /// Parse et valide le payload JSON d'une release GitHub.
  @visibleForTesting
  AppUpdateInfo? parseReleasePayload(
    Map<String, dynamic> payload, {
    String? dismissedVersion,
  }) {
    if (payload['draft'] == true || payload['prerelease'] == true) {
      return null;
    }

    final rawTag = (payload['tag_name'] as String?)?.trim() ?? '';
    final latestNormalized = normalizeVersion(rawTag);
    if (latestNormalized.isEmpty) return null;

    if (compareVersions(latestNormalized, _installedVersion) <= 0) {
      return null;
    }

    if (dismissedVersion != null &&
        normalizeVersion(dismissedVersion) == latestNormalized) {
      return null;
    }

    final parsedHtml = Uri.tryParse((payload['html_url'] as String?)?.trim() ?? '');
    final releasePageUrl =
        (parsedHtml != null && isAllowedGitHubUri(parsedHtml))
            ? parsedHtml
            : fallbackReleasesPageUri;

    final picked = _pickPlatformAsset(
      payload['assets'],
      fallback: releasePageUrl,
    );

    final rawNotes = (payload['body'] as String?)?.trim() ?? '';
    final notes = rawNotes.length > 4000
        ? '${rawNotes.substring(0, 4000).trimRight()}…'
        : rawNotes;

    return AppUpdateInfo(
      currentVersion: normalizeVersion(_installedVersion),
      latestVersion: latestNormalized,
      tagName: rawTag.startsWith('v') || rawTag.startsWith('V')
          ? rawTag
          : 'v$latestNormalized',
      releasePageUrl: releasePageUrl,
      downloadUrl: picked.uri,
      releaseNotes: notes,
      assetFileName: picked.fileName,
      assetSizeBytes: picked.sizeBytes,
      expectedSha256: picked.sha256,
    );
  }

  ({Uri uri, String? fileName, int? sizeBytes, String? sha256}) _pickPlatformAsset(
    dynamic assets, {
    required Uri fallback,
  }) {
    const empty = (uri: null, fileName: null, sizeBytes: null, sha256: null);
    if (assets is! List) {
      return (uri: fallback, fileName: empty.fileName, sizeBytes: null, sha256: null);
    }

    final targetExt = _isAndroid ? '.apk' : (_isIos ? '.ipa' : '');
    if (targetExt.isEmpty) {
      return (uri: fallback, fileName: null, sizeBytes: null, sha256: null);
    }

    final candidates = <({
      String lowerName,
      String fileName,
      Uri uri,
      int? sizeBytes,
      String? sha256,
    })>[];

    for (final item in assets) {
      if (item is! Map<String, dynamic>) continue;
      final rawName = (item['name'] as String?)?.trim() ?? '';
      final lowerName = rawName.toLowerCase();
      if (!lowerName.endsWith(targetExt)) continue;

      final rawUrl = (item['browser_download_url'] as String?)?.trim() ?? '';
      final uri = Uri.tryParse(rawUrl);
      if (uri == null || !isAllowedGitHubUri(uri)) continue;

      final rawSize = item['size'];
      final sizeBytes = rawSize is int && rawSize > 0 ? rawSize : null;
      final sha256 = _parseSha256Digest(item['digest']);

      candidates.add((
        lowerName: lowerName,
        fileName: rawName,
        uri: uri,
        sizeBytes: sizeBytes,
        sha256: sha256,
      ));
    }

    if (candidates.isEmpty) {
      return (uri: fallback, fileName: null, sizeBytes: null, sha256: null);
    }

    var selected = candidates.first;
    if (candidates.length > 1 && _isAndroid) {
      final abi = _androidAbiOverride ?? _detectAndroidAbiToken(Platform.version);
      if (abi == null) {
        return (uri: fallback, fileName: null, sizeBytes: null, sha256: null);
      }
      final matched = candidates.where((c) => c.lowerName.contains(abi)).toList();
      if (matched.isEmpty) {
        return (uri: fallback, fileName: null, sizeBytes: null, sha256: null);
      }
      selected = matched.first;
    }

    return (
      uri: selected.uri,
      fileName: selected.fileName,
      sizeBytes: selected.sizeBytes,
      sha256: selected.sha256,
    );
  }

  static String? _parseSha256Digest(dynamic rawDigest) {
    if (rawDigest is! String) return null;
    final trimmed = rawDigest.trim().toLowerCase();
    if (!trimmed.startsWith('sha256:')) return null;
    final hex = trimmed.substring('sha256:'.length).trim();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hex)) return null;
    return hex;
  }

  static String? _detectAndroidAbiToken(String platformVersion) {
    final lower = platformVersion.toLowerCase();
    if (lower.contains('android_arm64')) return 'arm64-v8a';
    if (lower.contains('android_arm')) return 'armeabi-v7a';
    if (lower.contains('android_x64')) return 'x86_64';
    return null;
  }

  static String _sanitizeSegment(String input, {required String fallback}) {
    final sanitized = input.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    if (sanitized.isEmpty || sanitized == '.' || sanitized == '..') {
      return fallback;
    }
    return sanitized;
  }

  Future<Directory> _resolveUpdatesRootDir() async {
    if (_cacheDirProvider != null) {
      final base = await _cacheDirProvider();
      return Directory(p.join(base.path, _updatesSubdir));
    }
    final base = await getTemporaryDirectory();
    return Directory(p.join(base.path, _updatesSubdir));
  }

  Future<File> _targetFileFor(AppUpdateInfo info) async {
    final root = await _resolveUpdatesRootDir();
    final safeTag = _sanitizeSegment(info.tagName, fallback: info.latestVersion);
    final rawName = info.assetFileName ??
        (info.downloadUrl.pathSegments.isNotEmpty
            ? info.downloadUrl.pathSegments.last
            : 'audiopulse-${info.latestVersion}.apk');
    final safeName = _sanitizeSegment(rawName, fallback: 'audiopulse.apk');
    return File(p.join(root.path, safeTag, safeName));
  }

  /// Retourne le chemin d'un APK déjà en cache s'il existe et passe les contrôles
  /// de taille et d'empreinte SHA-256 (lorsqu'elle est fournie par la release).
  Future<String?> getCachedApkPath(AppUpdateInfo info) async {
    if (!info.isApkAsset) return null;
    try {
      final file = await _targetFileFor(info);
      if (!await file.exists()) return null;

      final length = await file.length();
      if (length <= 0 ||
          (info.assetSizeBytes != null && length != info.assetSizeBytes)) {
        await file.delete().catchError((_) => file);
        return null;
      }

      if (info.expectedSha256 != null) {
        final actual = (await sha256.bind(file.openRead()).first).toString();
        if (actual.toLowerCase() != info.expectedSha256!.toLowerCase()) {
          await file.delete().catchError((_) => file);
          return null;
        }
      }

      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Télécharge l'APK d'[info] en local dans le dossier cache `updates/` avec
  /// progression en streaming, support d'annulation et vérification SHA-256.
  Future<UpdateDownloadResult> downloadUpdate(
    AppUpdateInfo info, {
    void Function(int receivedBytes, int? totalBytes)? onProgress,
    CancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();

    if (!isAllowedGitHubUri(info.downloadUrl)) {
      throw const SecurityValidationException(
        'URL de téléchargement GitHub non autorisée.',
      );
    }

    final cached = await getCachedApkPath(info);
    if (cached != null) {
      final total = info.assetSizeBytes;
      if (total != null) onProgress?.call(total, total);
      return UpdateDownloadResult(
        filePath: cached,
        sha256Verified: info.expectedSha256 != null,
        fromCache: true,
      );
    }

    final targetFile = await _targetFileFor(info);
    await targetFile.parent.create(recursive: true);
    final partFile = File('${targetFile.path}.part');
    if (await partFile.exists()) {
      await partFile.delete().catchError((_) => partFile);
    }

    final response = await NetworkGuard.getWithRedirects(
      client: _httpClient,
      uri: info.downloadUrl,
      maxRedirects: 5,
      timeout: const Duration(seconds: 20),
      cancelToken: cancelToken,
      headers: {'User-Agent': 'AudioPulse/$_installedVersion'},
      validate: (uri) async {
        if (!isAllowedGitHubUri(uri)) {
          throw const SecurityValidationException(
            'Redirection hors domaine GitHub bloquée.',
          );
        }
        await (_destinationValidator ?? UrlSecurityPolicy.validatePublicDestination)(
          uri,
        );
      },
    );

    if (response.statusCode != 200) {
      await response.stream.drain<void>().catchError((_) {});
      throw InvalidResponseException.status(response.statusCode);
    }

    final contentLength = response.contentLength ?? info.assetSizeBytes;
    if (contentLength != null && contentLength > maxUpdatePackageBytes) {
      await response.stream.drain<void>().catchError((_) {});
      throw const SecurityValidationException(
        'Le fichier de mise à jour dépasse la taille maximale autorisée.',
      );
    }

    final digestSink = _SingleDigestSink();
    final hashInput = sha256.startChunkedConversion(digestSink);
    final fileSink = partFile.openWrite();
    var received = 0;

    try {
      await for (final chunk in response.stream) {
        cancelToken?.throwIfCancelled();
        received += chunk.length;
        if (received > maxUpdatePackageBytes) {
          throw const SecurityValidationException(
            'Le fichier de mise à jour dépasse la taille maximale autorisée.',
          );
        }
        fileSink.add(chunk);
        hashInput.add(chunk);
        onProgress?.call(received, contentLength);
      }

      cancelToken?.throwIfCancelled();
      await fileSink.flush();
      await fileSink.close();
      hashInput.close();

      if (received <= 0) {
        throw const InvalidResponseException('Fichier de mise à jour vide.');
      }

      if (info.expectedSha256 != null) {
        final actual = digestSink.value?.toString().toLowerCase();
        if (actual != info.expectedSha256!.toLowerCase()) {
          await partFile.delete().catchError((_) => partFile);
          throw const UpdateIntegrityException();
        }
      }

      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await partFile.rename(targetFile.path);

      return UpdateDownloadResult(
        filePath: targetFile.path,
        sha256Verified: info.expectedSha256 != null,
        fromCache: false,
      );
    } catch (e) {
      try {
        await fileSink.close();
      } catch (_) {}
      hashInput.close();
      if (await partFile.exists()) {
        await partFile.delete().catchError((_) => partFile);
      }
      rethrow;
    }
  }

  /// Supprime les dossiers d'APK en cache devenus obsolètes (version <= courante).
  Future<void> cleanupOldUpdateFiles() async {
    try {
      final root = await _resolveUpdatesRootDir();
      if (!await root.exists()) return;
      await for (final entity in root.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final folderVersion = normalizeVersion(p.basename(entity.path));
        if (folderVersion.isEmpty ||
            compareVersions(folderVersion, _installedVersion) <= 0) {
          await entity.delete(recursive: true).catchError((_) => entity);
        }
      }
    } catch (_) {}
  }

  /// Mémorise que l'utilisateur souhaite reporter cette version précise.
  Future<void> dismissVersion(
    String version, {
    SharedPreferences? prefs,
  }) async {
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      await store.setString(
        _prefsDismissedVersionKey,
        normalizeVersion(version),
      );
    } catch (_) {}
  }
}
