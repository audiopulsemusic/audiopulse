import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/album.dart';
import '../models/collection_type.dart';
import '../models/track.dart';
import '../services/app_update_service.dart';
import '../widgets/ghost_candidate_picker_sheet.dart';

/// Jeu de données déterministe pour le UI Kit Web (zéro dépendance SQLite/YouTube).
class UiKitData {
  UiKitData._();

  /// Génère une pochette PNG Data-URI valide (carrée 16×16) pour afficher des
  /// dégradés nets dans `AppNetworkImage` sans dépendre d'un CDN externe.
  static String makeGradientCoverDataUri(Color topLeft, Color bottomRight) {
    const size = 16;
    final raw = BytesBuilder(copy: false);
    for (var y = 0; y < size; y++) {
      raw.addByte(0); // filter type None
      final ty = y / (size - 1);
      for (var x = 0; x < size; x++) {
        final tx = x / (size - 1);
        final t = (tx * 0.55 + ty * 0.45).clamp(0.0, 1.0);
        final c = Color.lerp(topLeft, bottomRight, t)!;
        raw.addByte((c.r * 255.0).round().clamp(0, 255));
        raw.addByte((c.g * 255.0).round().clamp(0, 255));
        raw.addByte((c.b * 255.0).round().clamp(0, 255));
        raw.addByte(255);
      }
    }
    final png = _encodeRgbaPng(size, size, raw.toBytes());
    return 'data:image/png;base64,${base64Encode(png)}';
  }

  static final String coverObsidianRose = makeGradientCoverDataUri(
    const Color(0xFF9D4EDD),
    const Color(0xFF14111F),
  );
  static final String coverCyanMineral = makeGradientCoverDataUri(
    const Color(0xFF0EA5E9),
    const Color(0xFF0B1320),
  );
  static final String coverAmberStone = makeGradientCoverDataUri(
    const Color(0xFFD97706),
    const Color(0xFF18110B),
  );
  static final String coverEmeraldSlate = makeGradientCoverDataUri(
    const Color(0xFF10B981),
    const Color(0xFF0A1713),
  );
  static final String coverCrimsonVelvet = makeGradientCoverDataUri(
    const Color(0xFFE11D48),
    const Color(0xFF160B10),
  );

  static final List<Track> tracks = [
    Track(
      id: 'uikit-track-1',
      title: 'Midnight Glass Resonance',
      artist: 'Klara Vance',
      artistId: 'artist-klara',
      album: 'Obsidian Sessions',
      albumId: 'album-obsidian',
      coverUrl: coverObsidianRose,
      duration: 224,
      genre: 'Electronic',
      releaseYear: 2026,
      isExplicit: true,
      ambientColor: '#9D4EDD',
      isDownloaded: true,
      localFilePath: '/uikit/virtual/midnight.m4a',
      isFavorite: true,
      source: 'music',
      bitrate: 160,
      artistAvatarUrl: coverObsidianRose,
      lyrics:
          '00:00 Reflections through obsidian glass\n00:18 Low frequencies drift across the room\n00:42 Hold the signal steady until dawn',
    ),
    Track(
      id: 'uikit-track-2',
      title: 'Mineral Echoes (Live Edit)',
      artist: 'Klara Vance',
      artistId: 'artist-klara',
      album: 'Obsidian Sessions',
      albumId: 'album-obsidian',
      coverUrl: coverCyanMineral,
      duration: 196,
      genre: 'Ambient',
      releaseYear: 2026,
      isExplicit: false,
      ambientColor: '#0EA5E9',
      isDownloaded: false,
      isFavorite: false,
      source: 'music',
      bitrate: 112,
      artistAvatarUrl: coverObsidianRose,
    ),
    Track(
      id: 'uikit-track-3',
      title: 'Signal Zero — Analog Tape',
      artist: 'Soren & The Pulse',
      artistId: 'artist-soren',
      album: 'Nocturne 04',
      albumId: 'album-nocturne',
      coverUrl: coverAmberStone,
      duration: 248,
      genre: 'Synthwave',
      releaseYear: 2025,
      isExplicit: false,
      ambientColor: '#D97706',
      isDownloaded: false,
      isFavorite: true,
      source: 'youtube',
      bitrate: 72,
      artistAvatarUrl: coverAmberStone,
    ),
    Track(
      id: 'uikit-track-4',
      title: 'Velvet Horizon',
      artist: 'Mira Sol',
      artistId: 'artist-mira',
      album: 'Glass Horizon',
      albumId: 'album-horizon',
      coverUrl: coverEmeraldSlate,
      duration: 185,
      genre: 'Downtempo',
      releaseYear: 2026,
      isExplicit: true,
      ambientColor: '#10B981',
      isDownloaded: false,
      isFavorite: false,
      source: 'music',
      bitrate: 144,
      artistAvatarUrl: coverEmeraldSlate,
    ),
  ];

  static final Track ghostSeedTrack = Track(
    id: 'uikit-ghost-seed',
    title: 'Afterglow (Extended)',
    artist: 'Klara Vance',
    album: 'Obsidian Sessions',
    coverUrl: '',
    duration: 215,
    source: 'apple_import',
  );

  static GhostResolutionRequest buildGhostRequest() {
    return GhostResolutionRequest(
      ghostTrack: ghostSeedTrack,
      candidates: [tracks[0], tracks[1], tracks[3]],
    );
  }

  static final List<Album> albums = [
    Album(
      id: 'album-obsidian',
      title: 'Obsidian Sessions',
      artist: 'Klara Vance',
      artistId: 'artist-klara',
      coverUrl: coverObsidianRose,
      releaseYear: 2026,
      tracksCount: 9,
      genre: 'Electronic',
      collectionType: CollectionType.album,
      ambientColor: '#9D4EDD',
      tracks: [tracks[0], tracks[1]],
    ),
    Album(
      id: 'album-nocturne',
      title: 'Nocturne 04',
      artist: 'Soren & The Pulse',
      artistId: 'artist-soren',
      coverUrl: coverAmberStone,
      releaseYear: 2025,
      tracksCount: 4,
      genre: 'Synthwave',
      collectionType: CollectionType.ep,
      ambientColor: '#D97706',
      tracks: [tracks[2]],
    ),
    Album(
      id: 'album-horizon',
      title: 'Glass Horizon',
      artist: 'Mira Sol',
      artistId: 'artist-mira',
      coverUrl: coverEmeraldSlate,
      releaseYear: 2026,
      tracksCount: 1,
      genre: 'Downtempo',
      collectionType: CollectionType.single,
      ambientColor: '#10B981',
      tracks: [tracks[3]],
    ),
    Album(
      id: 'playlist-late-night',
      title: 'Late Night Monochrome',
      artist: 'Audio Pulse Mix',
      coverUrl: coverCrimsonVelvet,
      releaseYear: 2026,
      tracksCount: 14,
      genre: 'Playlist',
      collectionType: CollectionType.playlist,
      ambientColor: '#E11D48',
      tracks: tracks,
    ),
  ];

  static final AppUpdateInfo sampleAndroidUpdateWithSha = AppUpdateInfo(
    currentVersion: '2.0.2',
    latestVersion: '2.1.0',
    tagName: 'v2.1.0',
    releasePageUrl: AppUpdateService.fallbackReleasesPageUri,
    downloadUrl: Uri.parse(
      'https://github.com/audiopulsemusic/audiopulse/releases/download/v2.1.0/app-arm64-v8a-release.apk',
    ),
    releaseNotes:
        '• Amélioration du moteur de lecture et transition fluide.\n'
        '• Vérification SHA-256 intégrée avant installation APK.\n'
        '• Optimisation mémoire sur les longues files d\'attente.',
    assetFileName: 'app-arm64-v8a-release.apk',
    assetSizeBytes: 25452579,
    expectedSha256:
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
  );

  static final AppUpdateInfo sampleAndroidUpdateWithoutSha = AppUpdateInfo(
    currentVersion: '2.0.2',
    latestVersion: '2.1.0',
    tagName: 'v2.1.0',
    releasePageUrl: AppUpdateService.fallbackReleasesPageUri,
    downloadUrl: Uri.parse(
      'https://github.com/audiopulsemusic/audiopulse/releases/download/v2.1.0/app-arm64-v8a-release.apk',
    ),
    releaseNotes: 'Correctifs mineurs et améliorations de stabilité.',
    assetFileName: 'app-arm64-v8a-release.apk',
    assetSizeBytes: 25452579,
  );

  static final AppUpdateInfo sampleIosUpdate = AppUpdateInfo(
    currentVersion: '2.0.2',
    latestVersion: '2.1.0',
    tagName: 'v2.1.0',
    releasePageUrl: AppUpdateService.fallbackReleasesPageUri,
    downloadUrl: Uri.parse(
      'https://github.com/audiopulsemusic/audiopulse/releases/download/v2.1.0/AudioPulse.ipa',
    ),
    releaseNotes: 'Support optimisé SideStore / AltStore et CarPlay.',
    assetFileName: 'AudioPulse.ipa',
    assetSizeBytes: 14965200,
  );

  /// Encode un PNG RGBA minimal sans dépendance externe (deflate stored blocks).
  static Uint8List _encodeRgbaPng(int width, int height, Uint8List rawScanlines) {
    final out = BytesBuilder(copy: false);
    out.add(const [137, 80, 78, 71, 13, 10, 26, 10]); // PNG signature

    final ihdr = ByteData(13)
      ..setUint32(0, width)
      ..setUint32(4, height)
      ..setUint8(8, 8) // bit depth
      ..setUint8(9, 6) // RGBA
      ..setUint8(10, 0)
      ..setUint8(11, 0)
      ..setUint8(12, 0);
    _writeChunk(out, 'IHDR', ihdr.buffer.asUint8List());

    final zlib = _zlibUncompressed(rawScanlines);
    _writeChunk(out, 'IDAT', zlib);
    _writeChunk(out, 'IEND', Uint8List(0));
    return out.toBytes();
  }

  static Uint8List _zlibUncompressed(Uint8List data) {
    final len = data.length;
    final out = BytesBuilder(copy: false);
    out.add(const [0x78, 0x01]); // zlib header (no compression)
    out.addByte(0x01); // final stored block
    out.addByte(len & 0xFF);
    out.addByte((len >> 8) & 0xFF);
    final nlen = (~len) & 0xFFFF;
    out.addByte(nlen & 0xFF);
    out.addByte((nlen >> 8) & 0xFF);
    out.add(data);

    var s1 = 1;
    var s2 = 0;
    for (final b in data) {
      s1 = (s1 + b) % 65521;
      s2 = (s2 + s1) % 65521;
    }
    final adler = (s2 << 16) | s1;
    out.add([
      (adler >> 24) & 0xFF,
      (adler >> 16) & 0xFF,
      (adler >> 8) & 0xFF,
      adler & 0xFF,
    ]);
    return out.toBytes();
  }

  static void _writeChunk(BytesBuilder out, String type, Uint8List payload) {
    final lenBytes = ByteData(4)..setUint32(0, payload.length);
    out.add(lenBytes.buffer.asUint8List());
    final typeBytes = ascii.encode(type);
    out.add(typeBytes);
    out.add(payload);
    final crcInput = BytesBuilder(copy: false)
      ..add(typeBytes)
      ..add(payload);
    final crc = _crc32(crcInput.toBytes());
    final crcBytes = ByteData(4)..setUint32(0, crc);
    out.add(crcBytes.buffer.asUint8List());
  }

  static int _crc32(Uint8List bytes) {
    var crc = 0xFFFFFFFF;
    for (final b in bytes) {
      crc ^= b;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : (crc >> 1);
      }
    }
    return crc ^ 0xFFFFFFFF;
  }
}
