import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/album.dart';
import '../models/track.dart';
import '../models/artist.dart';
import 'fetch/yt_utils.dart';
import 'database_service.dart';

class LibrarySyncService {
  static final LibrarySyncService instance = LibrarySyncService._internal();
  LibrarySyncService._internal();

  static final RegExp _videoIdRegex = RegExp(r'^[a-zA-Z0-9_-]{11}$');

  bool _isPaused = false;
  bool _isCancelled = false;

  void pause() => _isPaused = true;
  void resume() => _isPaused = false;
  void cancel() => _isCancelled = true;

  /// Synchronise une liste d'entrées provenant d'Apple Music ou d'un fichier CSV.
  ///
  /// Formats acceptés :
  /// - Apple Music : `"Titre|||Artiste|||Album|||Duration"`
  /// - CSV enrichi : `"Titre|||Artiste|||Album|||Duration|||VideoId|||Source"`
  Future<void> syncReleases(
    List<String> releases, {
    required Function(int currentIndex, int total, String currentItemName) onProgress,
  }) async {
    _isPaused = false;
    _isCancelled = false;
    final total = releases.length;

    final List<Track> batchTracks = [];
    final List<Album> batchAlbums = [];
    final List<Artist> batchArtists = [];

    for (int i = 0; i < total; i++) {
      if (_isCancelled) break;

      while (_isPaused) {
        if (_isCancelled) break;
        await Future.delayed(const Duration(milliseconds: 500));
      }
      if (_isCancelled) break;

      final release = releases[i];
      final parts = release.split('|||');
      if (parts.length < 2) continue;

      final trackTitle = parts[0].trim();
      String rawArtistName = parts[1].trim();
      final albumName = parts.length > 2 && parts[2].trim().isNotEmpty
          ? parts[2].trim()
          : 'Single';
      final durationStr = parts.length > 3 ? parts[3].trim() : '0';
      final int duration = int.tryParse(durationStr) ?? 0;
      final rawVideoId = parts.length > 4 ? parts[4].trim() : '';
      final hasValidVideoId = _videoIdRegex.hasMatch(rawVideoId);
      final rawSource = parts.length > 5 ? parts[5].trim().toLowerCase() : '';

      if (trackTitle.isEmpty || trackTitle.toLowerCase() == 'inconnu' || trackTitle.toLowerCase() == 'unknown') continue;
      if (rawArtistName.isEmpty || rawArtistName.toLowerCase() == 'inconnu' || rawArtistName.toLowerCase() == 'unknown artist') continue;
      if (duration <= 0) continue;

      // Règle de l'utilisateur : nettoyer l'artiste
      String artistName = rawArtistName;
      if (artistName.contains(' & ')) {
        artistName = artistName.split(' & ')[0].trim();
      }
      if (artistName.contains(', ')) {
        artistName = artistName.split(', ')[0].trim();
      }
      final xCollabMatch = RegExp(r'\s+x\s+', caseSensitive: false).firstMatch(artistName);
      if (xCollabMatch != null) {
        artistName = artistName.substring(0, xCollabMatch.start).trim();
      }

      if (i % 10 == 0) {
        onProgress(i + 1, total, "$trackTitle - $artistName");
      }

      try {
        final artistId = "local_art_${artistName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_')}";
        final albumId = "local_alb_${albumName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_')}_$artistId";
        final trackId = hasValidVideoId
            ? rawVideoId
            : "local_trk_${trackTitle.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_')}_$albumId";
        final source = hasValidVideoId
            ? (rawSource == 'youtube' ? 'youtube' : 'music')
            : 'apple_import';
        final coverUrl = hasValidVideoId
            ? 'https://i.ytimg.com/vi/$rawVideoId/hqdefault.jpg'
            : '';
        final audioUrl = hasValidVideoId ? 'yt://$rawVideoId' : '';
        final ambientColor = hasValidVideoId
            ? YtUtils.pickAmbientColor(rawVideoId)
            : '#1A1A1A';

        batchArtists.add(Artist(
          id: artistId,
          name: artistName,
          avatarUrl: '',
          bannerUrl: '',
        ));

        batchAlbums.add(Album(
          id: albumId,
          title: albumName,
          artist: artistName,
          artistId: artistId,
          coverUrl: coverUrl,
          releaseYear: DateTime.now().year,
          tracksCount: 1,
          genre: hasValidVideoId ? 'Streaming Hi-Fi' : 'Imported',
          ambientColor: ambientColor,
        ));

        batchTracks.add(Track(
          id: trackId,
          title: trackTitle,
          artist: artistName,
          artistId: artistId,
          album: albumName,
          albumId: albumId,
          coverUrl: coverUrl,
          audioUrl: audioUrl,
          duration: duration,
          genre: hasValidVideoId ? 'Streaming Hi-Fi' : 'Imported',
          ambientColor: ambientColor,
          isFavorite: true,
          source: source,
        ));

        if (batchTracks.length >= 250 || i == total - 1) {
          onProgress(i + 1, total, "Sauvegarde en base...");

          final currentTracks = List<Track>.from(batchTracks);
          final currentAlbums = List<Album>.from(batchAlbums);
          final currentArtists = List<Artist>.from(batchArtists);

          batchTracks.clear();
          batchAlbums.clear();
          batchArtists.clear();

          await DatabaseService.instance.saveRawImportBatch(currentTracks, currentAlbums, currentArtists);

          // Libère le thread principal et SQLite pour que l'UI reste parfaitement fluide
          await Future.delayed(const Duration(milliseconds: 50));
        }

      } catch (e) {
        if (kDebugMode) {
          debugPrint("⚠️ [LibrarySyncService] Erreur synchro brute $trackTitle : $e");
        }
      }
    }
  }
}

