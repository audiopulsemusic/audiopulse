import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'yt_client_profiles.dart';

/// Circuit-Breaker léger et auto-adaptatif pour les profils clients InnerTube.
///
/// Objectif « faible maintenance » : si YouTube bloque soudainement un profil
/// (ex. `403` ou `LOGIN_REQUIRED` sur `android_sdkless`), ce tracker met
/// automatiquement le profil fautif en quarantaine temporaire et promeut le
/// client sain suivant en première position, sans latence perdue ni mise à jour
/// applicative urgente.
class YtClientHealthTracker {
  static const String _legacyPrefsKey = 'yt_innertube_client_health_v1';
  static const String _prefsKey = 'yt_innertube_client_health_v2';

  final int failureThreshold;
  final Duration cooldownDuration;
  final DateTime Function() _clock;

  final Map<String, _ProfileHealthState> _states = {};
  bool _hydrated = false;

  YtClientHealthTracker({
    this.failureThreshold = 3,
    this.cooldownDuration = const Duration(hours: 6),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Charge l'état persisté depuis `SharedPreferences` (optionnel, non bloquant).
  Future<void> hydrate([SharedPreferences? prefs]) async {
    if (_hydrated) return;
    _hydrated = true;
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      if (store.containsKey(_legacyPrefsKey)) {
        await store.remove(_legacyPrefsKey);
      }
      final raw = store.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      decoded.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          _states[key] = _ProfileHealthState.fromJson(value);
        }
      });
    } catch (_) {
      // Fail-safe : en environnement de test sans plugin ou JSON corrompu,
      // on continue simplement avec l'état mémoire vierge.
    }
  }

  /// Retourne les profils triés par santé :
  /// 1. Les profils sains dans leur ordre de priorité nominal (avec bonus au
  ///    profil ayant le moins d'échecs récents).
  /// 2. En dernier recours seulement, les profils actuellement en quarantaine
  ///    (au cas où tous les profils seraient simultanément dégradés).
  List<YtClientProfile> rankProfiles(List<YtClientProfile> candidates) {
    final now = _clock();
    final healthy = <({YtClientProfile profile, int index, int failures})>[];
    final coolingDown = <({YtClientProfile profile, DateTime until})>[];

    for (var i = 0; i < candidates.length; i++) {
      final profile = candidates[i];
      final state = _states[profile.id];
      final until = state?.cooldownUntil;
      if (until != null && now.isBefore(until)) {
        coolingDown.add((profile: profile, until: until));
      } else {
        healthy.add((
          profile: profile,
          index: i,
          failures: state?.consecutiveFailures ?? 0,
        ));
      }
    }

    healthy.sort((a, b) {
      final byFailures = a.failures.compareTo(b.failures);
      if (byFailures != 0) return byFailures;
      return a.index.compareTo(b.index);
    });

    coolingDown.sort((a, b) => a.until.compareTo(b.until));

    return [
      for (final item in healthy) item.profile,
      for (final item in coolingDown) item.profile,
    ];
  }

  bool isInCooldown(String profileId) {
    final until = _states[profileId]?.cooldownUntil;
    return until != null && _clock().isBefore(until);
  }

  int consecutiveFailuresOf(String profileId) =>
      _states[profileId]?.consecutiveFailures ?? 0;

  void recordSuccess(String profileId) {
    final existing = _states[profileId];
    if (existing == null ||
        (existing.consecutiveFailures == 0 && existing.cooldownUntil == null)) {
      return;
    }
    _states[profileId] = const _ProfileHealthState();
    _persistAsync();
  }

  void recordFailure(String profileId) {
    final current = _states[profileId] ?? const _ProfileHealthState();
    final nextFailures = current.consecutiveFailures + 1;
    final DateTime? nextCooldown = nextFailures >= failureThreshold
        ? _clock().add(cooldownDuration)
        : current.cooldownUntil;

    _states[profileId] = _ProfileHealthState(
      consecutiveFailures: nextFailures,
      cooldownUntil: nextCooldown,
    );
    _persistAsync();
  }

  void reset() {
    _states.clear();
    _persistAsync();
  }

  void _persistAsync() {
    if (!_hydrated) return;
    SharedPreferences.getInstance().then((prefs) {
      final map = <String, dynamic>{
        for (final entry in _states.entries) entry.key: entry.value.toJson(),
      };
      return prefs.setString(_prefsKey, jsonEncode(map));
    }).catchError((_) => false);
  }
}

class _ProfileHealthState {
  final int consecutiveFailures;
  final DateTime? cooldownUntil;

  const _ProfileHealthState({
    this.consecutiveFailures = 0,
    this.cooldownUntil,
  });

  Map<String, dynamic> toJson() => {
        'failures': consecutiveFailures,
        if (cooldownUntil != null)
          'cooldownUntilMs': cooldownUntil!.millisecondsSinceEpoch,
      };

  factory _ProfileHealthState.fromJson(Map<String, dynamic> json) {
    final rawFailures = json['failures'];
    final rawUntil = json['cooldownUntilMs'];
    return _ProfileHealthState(
      consecutiveFailures: rawFailures is int ? rawFailures : 0,
      cooldownUntil: rawUntil is int
          ? DateTime.fromMillisecondsSinceEpoch(rawUntil)
          : null,
    );
  }
}
