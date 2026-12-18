import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'network/network_guard.dart';
import 'network/url_security_policy.dart';

/// Métadonnées d'une release GitHub plus récente que la version installée.
class AppUpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String tagName;
  final Uri releasePageUrl;
  final Uri downloadUrl;
  final String releaseNotes;

  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releasePageUrl,
    required this.downloadUrl,
    this.releaseNotes = '',
  });
}

/// Vérifie de façon non bloquante les nouvelles versions publiées sur GitHub Releases.
class AppUpdateService {
  static final AppUpdateService instance = AppUpdateService();

  /// Version applicative courante alignée avec `pubspec.yaml` (`version: 1.0.3+4`).
  static const String currentVersion = '1.0.3';

  static const String _repoOwner = 'audiopulsemusic';
  static const String _repoName = 'audiopulse';
  static const Duration defaultCheckInterval = Duration(hours: 24);
  static const int _maxResponseBytes = 512 * 1024; // 512 Kio

  static const String _prefsLastCheckKey = 'github_update_last_check_ms';
  static const String _prefsDismissedVersionKey = 'github_update_dismissed_version';

  static final Uri latestReleaseApiUri = Uri.parse(
    'https://api.github.com/repos/$_repoOwner/$_repoName/releases/latest',
  );
  static final Uri fallbackReleasesPageUri = Uri.parse(
    'https://github.com/$_repoOwner/$_repoName/releases/latest',
  );

  final http.Client _httpClient;
  final DateTime Function() _clock;
  final String _installedVersion;
  final bool _isAndroid;
  final bool _isIos;

  AppUpdateService({
    http.Client? httpClient,
    DateTime Function()? clock,
    String installedVersion = currentVersion,
    bool? isAndroid,
    bool? isIos,
  })  : _httpClient = httpClient ?? http.Client(),
        _clock = clock ?? DateTime.now,
        _installedVersion = installedVersion,
        _isAndroid = isAndroid ?? (!kIsWeb && Platform.isAndroid),
        _isIos = isIos ?? (!kIsWeb && Platform.isIOS);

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
  @visibleForTesting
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
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      final now = _clock();

      if (!force) {
        final lastCheckMs = store.getInt(_prefsLastCheckKey) ?? 0;
        if (lastCheckMs > 0) {
          final elapsed = now.millisecondsSinceEpoch - lastCheckMs;
          if (elapsed >= 0 && elapsed < defaultCheckInterval.inMilliseconds) {
            return null;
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
        return null;
      }

      final bytes = await NetworkGuard.readLimited(
        streamed,
        maxBytes: _maxResponseBytes,
      ).timeout(const Duration(seconds: 8));

      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (decoded is! Map<String, dynamic>) return null;

      return parseReleasePayload(
        decoded,
        dismissedVersion:
            force ? null : store.getString(_prefsDismissedVersionKey),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AppUpdateService] Vérification GitHub ignorée: $e');
      }
      return null;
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

    final downloadUrl = _pickPlatformDownloadUri(
      payload['assets'],
      fallback: releasePageUrl,
    );

    final rawNotes = (payload['body'] as String?)?.trim() ?? '';
    final notes = rawNotes.length > 600
        ? '${rawNotes.substring(0, 600).trimRight()}…'
        : rawNotes;

    return AppUpdateInfo(
      currentVersion: normalizeVersion(_installedVersion),
      latestVersion: latestNormalized,
      tagName: rawTag.startsWith('v') || rawTag.startsWith('V')
          ? rawTag
          : 'v$latestNormalized',
      releasePageUrl: releasePageUrl,
      downloadUrl: downloadUrl,
      releaseNotes: notes,
    );
  }

  Uri _pickPlatformDownloadUri(dynamic assets, {required Uri fallback}) {
    if (assets is! List) return fallback;

    final targetExt = _isAndroid ? '.apk' : (_isIos ? '.ipa' : '');
    if (targetExt.isEmpty) return fallback;

    for (final item in assets) {
      if (item is! Map<String, dynamic>) continue;
      final name = (item['name'] as String?)?.toLowerCase() ?? '';
      if (!name.endsWith(targetExt)) continue;
      final rawUrl = (item['browser_download_url'] as String?)?.trim() ?? '';
      final uri = Uri.tryParse(rawUrl);
      if (uri != null && isAllowedGitHubUri(uri)) {
        return uri;
      }
    }
    return fallback;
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
