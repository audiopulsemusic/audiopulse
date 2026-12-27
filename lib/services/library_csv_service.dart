import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../models/track.dart';
import 'database_service.dart';
import 'web/web_csv_bridge.dart';

/// Service d'export et d'import de bibliothèque au format CSV ultra-léger (~65 octets/titre),
/// durci OWASP (bornes taille/lignes, RFC 4180 strict, protection contre l'injection CSV).
class LibraryCsvService {
  LibraryCsvService._();
  static final LibraryCsvService instance = LibraryCsvService._();

  static const int maxCsvBytes = 2 * 1024 * 1024; // 2 Mo max
  static const int maxCsvRows = 10000;
  static const int maxFieldLength = 250;
  static const MethodChannel _channel = MethodChannel('com.audiopulse/library_csv');

  static final RegExp _videoIdRegex = RegExp(r'^[a-zA-Z0-9_-]{11}$');

  /// Sérialise une liste de morceaux en CSV ultra-léger (`title,artist,album,duration,video_id,source`).
  static String encodeTracksToCsv(List<Track> tracks) {
    final buffer = StringBuffer()..writeln('title,artist,album,duration,video_id,source');
    final seen = <String>{};

    for (final track in tracks) {
      final title = _cleanText(track.title);
      final artist = _cleanText(track.artist);
      if (title.isEmpty || artist.isEmpty) continue;

      final dedupKey = _videoIdRegex.hasMatch(track.id)
          ? track.id
          : '${title.toLowerCase()}|||${artist.toLowerCase()}';
      if (!seen.add(dedupKey)) continue;

      final album = _cleanText(track.album.isNotEmpty ? track.album : 'Single');
      final duration = track.duration > 0 ? track.duration.clamp(1, 36000) : 180;
      final videoId = _extractValidVideoId(track);
      final source = (track.source == 'youtube' || track.source == 'music')
          ? track.source
          : 'apple_import';

      buffer.writeln(
        '${_escapeCsvCell(title)},'
        '${_escapeCsvCell(artist)},'
        '${_escapeCsvCell(album)},'
        '$duration,'
        '$videoId,'
        '$source',
      );
    }
    return buffer.toString();
  }

  /// Parse un contenu CSV RFC 4180 (séparateur `,` ou `;`, avec ou sans en-tête)
  /// et retourne les entrées prêtes pour `LibrarySyncService.syncReleases`.
  static List<String> parseCsvToSyncReleases(String rawContent) {
    if (utf8.encode(rawContent).length > maxCsvBytes) {
      throw const FormatException('Fichier CSV trop volumineux (max 2 Mo).');
    }

    var content = rawContent;
    if (content.startsWith('\uFEFF')) {
      content = content.substring(1);
    }
    if (content.trim().isEmpty) return const [];

    final firstLineEnd = content.indexOf('\n');
    final headerSample =
        firstLineEnd == -1 ? content : content.substring(0, firstLineEnd);
    final delimiter = _detectDelimiter(headerSample);

    final rows = _parseRfc4180Rows(content, delimiter: delimiter);
    if (rows.isEmpty) return const [];

    int startRow = 0;
    int titleCol = 0;
    int artistCol = 1;
    int albumCol = 2;
    int durationCol = 3;
    int videoIdCol = 4;
    int sourceCol = 5;

    final firstNormalized =
        rows.first.map((c) => c.trim().toLowerCase()).toList();
    final hasHeader = firstNormalized.any(
      (c) =>
          c == 'title' ||
          c == 'titre' ||
          c == 'track' ||
          c == 'artist' ||
          c == 'artiste' ||
          c == 'name',
    );

    if (hasHeader) {
      startRow = 1;
      titleCol = _findColumnIndex(firstNormalized, ['title', 'titre', 'track', 'song', 'name'], fallback: 0);
      artistCol = _findColumnIndex(firstNormalized, ['artist', 'artiste', 'author'], fallback: 1);
      albumCol = _findColumnIndex(firstNormalized, ['album', 'release'], fallback: 2);
      durationCol = _findColumnIndex(firstNormalized, ['duration', 'duree', 'durée', 'seconds'], fallback: 3);
      videoIdCol = _findColumnIndex(firstNormalized, ['video_id', 'videoid', 'yt_id', 'id'], fallback: 4);
      sourceCol = _findColumnIndex(firstNormalized, ['source', 'origin'], fallback: 5);
    }

    final releases = <String>[];
    for (var i = startRow; i < rows.length; i++) {
      final row = rows[i];
      if (row.isEmpty || row.every((c) => c.trim().isEmpty)) continue;

      final rawTitle = _cellAt(row, titleCol);
      final rawArtist = _cellAt(row, artistCol);
      final title = _cleanImportedText(rawTitle);
      final artist = _cleanImportedText(rawArtist);
      if (title.isEmpty || artist.isEmpty) continue;

      final rawAlbum = _cleanImportedText(_cellAt(row, albumCol));
      final album = rawAlbum.isNotEmpty ? rawAlbum : 'Single';

      final parsedDuration = int.tryParse(_cellAt(row, durationCol).trim()) ?? 180;
      final duration = parsedDuration > 0 ? parsedDuration.clamp(1, 36000) : 180;

      final rawVideoId = _cellAt(row, videoIdCol).trim();
      final videoId = _videoIdRegex.hasMatch(rawVideoId) ? rawVideoId : '';

      final rawSource = _cellAt(row, sourceCol).trim().toLowerCase();
      final source = videoId.isNotEmpty
          ? (rawSource == 'youtube' ? 'youtube' : 'music')
          : 'apple_import';

      releases.add('$title|||$artist|||$album|||$duration|||$videoId|||$source');
      if (releases.length >= maxCsvRows) break;
    }

    return releases;
  }

  /// Exporte toute la bibliothèque locale vers un fichier `.csv` via la feuille de partage / sauvegarde native (ou Web Share API sur PWA iOS).
  Future<bool> exportLibraryCsv() async {
    final tracks = await DatabaseService.instance.getAllTracks();
    final csv = encodeTracksToCsv(tracks);
    final now = DateTime.now();
    final dateTag =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final filename = 'audiopulse_library_$dateTag.csv';

    if (kIsWeb) {
      return webExportCsvFile(filename, csv);
    }

    final saved = await _channel.invokeMethod<bool>('exportCsv', {
      'filename': filename,
      'content': csv,
    });
    return saved ?? false;
  }

  /// Ouvre le sélecteur de fichier natif `.csv` (ou `<input type="file">` sur Web PWA), valide le contenu et retourne les entrées de synchronisation.
  Future<List<String>?> pickCsvReleases() async {
    final raw = kIsWeb
        ? await webPickCsvFile(maxBytes: maxCsvBytes)
        : await _channel.invokeMethod<String>('pickCsv');
    if (raw == null) return null;
    return parseCsvToSyncReleases(raw);
  }

  static String _extractValidVideoId(Track track) {
    if (_videoIdRegex.hasMatch(track.id)) return track.id;
    final url = track.audioUrl.trim();
    if (url.startsWith('yt://')) {
      final candidate = url.substring(5).trim();
      if (_videoIdRegex.hasMatch(candidate)) return candidate;
    }
    return '';
  }

  static String _cleanText(String raw) {
    var cleaned = raw.replaceAll(RegExp(r'[\r\n\x00]+'), ' ').trim();
    if (cleaned.length > maxFieldLength) {
      cleaned = cleaned.substring(0, maxFieldLength).trim();
    }
    return cleaned;
  }

  static String _cleanImportedText(String raw) {
    var cleaned = _cleanText(raw).replaceAll('|||', ' ');
    // Restaure l'éventuelle apostrophe anti-injection ajoutée à l'export
    if (cleaned.length >= 2 &&
        cleaned.startsWith("'") &&
        const ['=', '+', '-', '@'].contains(cleaned[1])) {
      cleaned = cleaned.substring(1);
    }
    return cleaned;
  }

  /// Échappe une cellule RFC 4180 et neutralise les formules Excel (`=`, `+`, `-`, `@`).
  static String _escapeCsvCell(String value) {
    var safe = value;
    if (safe.isNotEmpty &&
        const ['=', '+', '-', '@', '\t'].contains(safe[0])) {
      safe = "'$safe";
    }
    final needsQuotes =
        safe.contains(',') || safe.contains('"') || safe.contains(';');
    if (!needsQuotes) return safe;
    return '"${safe.replaceAll('"', '""')}"';
  }

  static String _detectDelimiter(String headerSample) {
    int commas = 0;
    int semicolons = 0;
    bool inQuotes = false;
    for (var i = 0; i < headerSample.length; i++) {
      final ch = headerSample[i];
      if (ch == '"') {
        inQuotes = !inQuotes;
      } else if (!inQuotes) {
        if (ch == ',') commas++;
        if (ch == ';') semicolons++;
      }
    }
    return semicolons > commas ? ';' : ',';
  }

  static int _findColumnIndex(
    List<String> headers,
    List<String> aliases, {
    required int fallback,
  }) {
    for (final alias in aliases) {
      final idx = headers.indexOf(alias);
      if (idx != -1) return idx;
    }
    return fallback;
  }

  static String _cellAt(List<String> row, int index) {
    if (index < 0 || index >= row.length) return '';
    return row[index];
  }

  static List<List<String>> _parseRfc4180Rows(
    String input, {
    required String delimiter,
  }) {
    final rows = <List<String>>[];
    var currentRow = <String>[];
    final cell = StringBuffer();
    bool inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < input.length && input[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == delimiter) {
          currentRow.add(cell.toString());
          cell.clear();
        } else if (ch == '\r') {
          if (i + 1 < input.length && input[i + 1] == '\n') {
            i++;
          }
          currentRow.add(cell.toString());
          cell.clear();
          rows.add(currentRow);
          currentRow = <String>[];
          if (rows.length > maxCsvRows + 1) break;
        } else if (ch == '\n') {
          currentRow.add(cell.toString());
          cell.clear();
          rows.add(currentRow);
          currentRow = <String>[];
          if (rows.length > maxCsvRows + 1) break;
        } else {
          cell.write(ch);
        }
      }
    }

    if (cell.isNotEmpty || currentRow.isNotEmpty) {
      currentRow.add(cell.toString());
      rows.add(currentRow);
    }

    return rows;
  }
}
