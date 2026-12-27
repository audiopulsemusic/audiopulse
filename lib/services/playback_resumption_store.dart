import 'package:shared_preferences/shared_preferences.dart';

/// Persists minimal playback session state so Android Auto Media Resumption,
/// lock screen controls, and cold starts resume cleanly where the user left off.
class PlaybackResumptionState {
  final String? trackId;
  final List<String> queueIds;
  final int positionSeconds;
  final bool isShuffle;
  final String repeatMode;
  final List<String> recentTrackIds;

  const PlaybackResumptionState({
    this.trackId,
    this.queueIds = const [],
    this.positionSeconds = 0,
    this.isShuffle = false,
    this.repeatMode = 'off',
    this.recentTrackIds = const [],
  });
}

class PlaybackResumptionStore {
  static const String _keyTrackId = 'resumption_track_id';
  static const String _keyQueueIds = 'resumption_queue_ids';
  static const String _keyPositionSec = 'resumption_position_sec';
  static const String _keyIsShuffle = 'resumption_is_shuffle';
  static const String _keyRepeatMode = 'resumption_repeat_mode';
  static const String _keyRecentTrackIds = 'resumption_recent_track_ids';

  static const int maxPersistedQueueIds = 100;
  static const int maxRecentTrackIds = 25;

  static Future<PlaybackResumptionState> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawRepeat = prefs.getString(_keyRepeatMode) ?? 'off';
      final repeatMode =
          (rawRepeat == 'all' || rawRepeat == 'one') ? rawRepeat : 'off';
      final pos = prefs.getInt(_keyPositionSec) ?? 0;
      return PlaybackResumptionState(
        trackId: prefs.getString(_keyTrackId),
        queueIds: prefs.getStringList(_keyQueueIds) ?? const [],
        positionSeconds: pos > 0 ? pos : 0,
        isShuffle: prefs.getBool(_keyIsShuffle) ?? false,
        repeatMode: repeatMode,
        recentTrackIds: prefs.getStringList(_keyRecentTrackIds) ?? const [],
      );
    } catch (_) {
      return const PlaybackResumptionState();
    }
  }

  static Future<String?> loadLastTrackId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getString(_keyTrackId)?.trim();
      if (id != null && id.isNotEmpty) return id;
      final recent = prefs.getStringList(_keyRecentTrackIds);
      if (recent != null && recent.isNotEmpty) return recent.first;
    } catch (_) {}
    return null;
  }

  static Future<List<String>> loadRecentTrackIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList(_keyRecentTrackIds) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveSession({
    String? trackId,
    List<String>? queueIds,
    int? positionSeconds,
    bool? isShuffle,
    String? repeatMode,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (trackId != null && trackId.isNotEmpty) {
        await prefs.setString(_keyTrackId, trackId);
      }
      if (queueIds != null) {
        final capped = queueIds
            .where((id) => id.isNotEmpty)
            .take(maxPersistedQueueIds)
            .toList(growable: false);
        await prefs.setStringList(_keyQueueIds, capped);
      }
      if (positionSeconds != null) {
        await prefs.setInt(
          _keyPositionSec,
          positionSeconds < 0 ? 0 : positionSeconds,
        );
      }
      if (isShuffle != null) {
        await prefs.setBool(_keyIsShuffle, isShuffle);
      }
      if (repeatMode != null) {
        await prefs.setString(_keyRepeatMode, repeatMode);
      }
    } catch (_) {}
  }

  static Future<void> recordRecentTrack(String trackId) async {
    final cleanId = trackId.trim();
    if (cleanId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getStringList(_keyRecentTrackIds) ?? const [];
      final next = <String>[
        cleanId,
        for (final id in existing)
          if (id != cleanId && id.isNotEmpty) id,
      ];
      if (next.length > maxRecentTrackIds) {
        next.removeRange(maxRecentTrackIds, next.length);
      }
      await prefs.setStringList(_keyRecentTrackIds, next);
      await prefs.setString(_keyTrackId, cleanId);
    } catch (_) {}
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await Future.wait([
        prefs.remove(_keyTrackId),
        prefs.remove(_keyQueueIds),
        prefs.remove(_keyPositionSec),
        prefs.remove(_keyIsShuffle),
        prefs.remove(_keyRepeatMode),
        prefs.remove(_keyRecentTrackIds),
      ]);
    } catch (_) {}
  }
}
