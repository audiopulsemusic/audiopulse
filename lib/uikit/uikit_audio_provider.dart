import 'package:flutter/material.dart';

import '../models/app_view.dart';
import '../models/track.dart';
import '../providers/audio_provider.dart';
import '../services/audio_player_service.dart';
import '../theme/app_theme.dart';
import 'uikit_data.dart';

/// Provider en mémoire pilotant les vrais widgets de l'app dans le UI Kit Web
/// sans déclencher de requêtes SQLite, réseau YouTube ou plugins natifs.
class UiKitAudioProvider extends AudioProvider {
  UiKitAudioProvider() : super(AudioPlayerService()) {
    _kitTracks = List<Track>.from(UiKitData.tracks);
    _kitQueue = List<Track>.from(_kitTracks);
    _kitCurrentTrack = _kitTracks.first;
    _kitAccentColor = AppTheme.parseHexColor(_kitCurrentTrack!.ambientColor);
    _kitDuration = Duration(seconds: _kitCurrentTrack!.duration);
    _kitPosition = const Duration(seconds: 74);
    positionNotifier.value = _kitPosition;
    _kitAlbumTracks = List<Track>.from(_kitTracks);
    _kitDownloadProgress[_kitTracks[1].id] = 0.62;
  }

  late List<Track> _kitTracks;
  late List<Track> _kitQueue;
  Track? _kitCurrentTrack;
  Color? _kitAccentColor;
  bool _kitPlaying = true;
  Duration _kitPosition = const Duration(seconds: 74);
  Duration _kitDuration = const Duration(seconds: 224);
  int _kitQueueIndex = 0;
  bool _kitFullPlayerOpen = false;
  bool _kitQueueOpen = false;
  bool _kitShuffle = false;
  String _kitRepeat = 'off';
  double _kitVolume = 0.85;
  bool _kitMuted = false;
  AppView _kitActiveView = AppView.home;
  late List<Track> _kitAlbumTracks;
  final Map<String, double> _kitDownloadProgress = {};

  @override
  Track? get currentTrack => _kitCurrentTrack;

  @override
  Color? get currentTrackAccentColor => _kitAccentColor;

  @override
  bool get isPlaying => _kitPlaying;

  @override
  Duration get currentPosition => _kitPosition;

  @override
  Duration get duration => _kitDuration;

  @override
  List<Track> get queue => List.unmodifiable(_kitQueue);

  @override
  int get queueIndex => _kitQueueIndex;

  @override
  List<Track> get allTracks => List.unmodifiable(_kitTracks);

  @override
  Track? findLocalTrack(Track track) {
    for (final t in _kitTracks) {
      if (t.id == track.id) return t;
    }
    return null;
  }

  @override
  bool get isFullPlayerOpen => _kitFullPlayerOpen;

  @override
  bool get isQueueOpen => _kitQueueOpen;

  @override
  bool get isShuffle => _kitShuffle;

  @override
  String get repeatMode => _kitRepeat;

  @override
  double get volume => _kitVolume;

  @override
  bool get isMuted => _kitMuted;

  @override
  String get activeView => _kitActiveView.id;

  @override
  AppView get activeAppView => _kitActiveView;

  @override
  List<Track> get currentAlbumTracks => List.unmodifiable(_kitAlbumTracks);

  @override
  bool get isLoadingAlbumTracks => false;

  @override
  Map<String, double> get downloadProgress => _kitDownloadProgress;

  @override
  String? get loadingTrackId => null;

  @override
  bool get isLoadingStream => false;

  @override
  void setActiveView(dynamic view) {
    if (view is AppView) {
      _kitActiveView = view;
    } else if (view is String) {
      _kitActiveView = AppView.fromString(view);
    }
    notifyListeners();
  }

  @override
  Future<void> playTrack(
    Track track, [
    List<Track>? newQueue,
  ]) async {
    if (newQueue != null && newQueue.isNotEmpty) {
      _kitQueue = List<Track>.from(newQueue);
    }
    final idx = _kitQueue.indexWhere((t) => t.id == track.id);
    _kitQueueIndex = idx >= 0 ? idx : 0;
    _kitCurrentTrack = track;
    _kitAccentColor = AppTheme.parseHexColor(track.ambientColor);
    _kitDuration = Duration(seconds: track.duration > 0 ? track.duration : 210);
    _kitPosition = const Duration(seconds: 42);
    positionNotifier.value = _kitPosition;
    _kitPlaying = true;
    notifyListeners();
  }

  @override
  Future<void> togglePlayPause() async {
    _kitPlaying = !_kitPlaying;
    notifyListeners();
  }

  @override
  Future<void> playNext() async {
    if (_kitQueue.isEmpty) return;
    _kitQueueIndex = (_kitQueueIndex + 1) % _kitQueue.length;
    await playTrack(_kitQueue[_kitQueueIndex]);
  }

  @override
  Future<void> playPrevious() async {
    if (_kitQueue.isEmpty) return;
    _kitQueueIndex = (_kitQueueIndex - 1 + _kitQueue.length) % _kitQueue.length;
    await playTrack(_kitQueue[_kitQueueIndex]);
  }

  @override
  Future<void> seek(Duration position) async {
    _kitPosition = position;
    positionNotifier.value = position;
    notifyListeners();
  }

  @override
  void setIsFullPlayerOpen(bool isOpen) {
    _kitFullPlayerOpen = isOpen;
    notifyListeners();
  }

  @override
  void setIsQueueOpen(bool isOpen) {
    _kitQueueOpen = isOpen;
    notifyListeners();
  }

  @override
  void toggleShuffle() {
    _kitShuffle = !_kitShuffle;
    notifyListeners();
  }

  @override
  void toggleRepeat() {
    _kitRepeat = _kitRepeat == 'off'
        ? 'all'
        : (_kitRepeat == 'all' ? 'one' : 'off');
    notifyListeners();
  }

  Future<void> setVolume(double volume) async {
    _kitVolume = volume.clamp(0.0, 1.0);
    _kitMuted = _kitVolume == 0;
    notifyListeners();
  }

  @override
  Future<void> toggleMute() async {
    _kitMuted = !_kitMuted;
    notifyListeners();
  }

  @override
  Future<void> toggleFavorite(String trackId) async {
    _kitTracks = _kitTracks
        .map((t) => t.id == trackId ? t.copyWith(isFavorite: !t.isFavorite) : t)
        .toList();
    _kitQueue = _kitQueue
        .map((t) => t.id == trackId ? t.copyWith(isFavorite: !t.isFavorite) : t)
        .toList();
    if (_kitCurrentTrack?.id == trackId) {
      _kitCurrentTrack =
          _kitCurrentTrack!.copyWith(isFavorite: !_kitCurrentTrack!.isFavorite);
    }
    notifyListeners();
  }

  @override
  void addToQueue(Track track) {
    if (!_kitQueue.any((t) => t.id == track.id)) {
      _kitQueue.add(track);
      notifyListeners();
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _kitQueue.length) return;
    _kitQueueIndex = index;
    await playTrack(_kitQueue[index]);
  }

  @override
  void removeFromQueue(int index) {
    if (index < 0 || index >= _kitQueue.length) return;
    _kitQueue.removeAt(index);
    if (_kitQueueIndex >= _kitQueue.length && _kitQueue.isNotEmpty) {
      _kitQueueIndex = _kitQueue.length - 1;
    }
    notifyListeners();
  }

  @override
  Future<void> loadAlbumTracks(Track track) async {
    _kitAlbumTracks = List<Track>.from(_kitTracks);
    notifyListeners();
  }
}
