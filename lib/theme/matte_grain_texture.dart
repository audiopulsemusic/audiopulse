import 'dart:typed_data';
import 'package:flutter/painting.dart';

/// Génère une seule fois en mémoire une micro-texture PNG 64×64 sans couture
/// (bruit haute-fréquence passe-haut) reproduisant la rugosité minérale sèche
/// d'un verre sablé / dépoli mat (« glace sans le gel »), sans fichier externe
/// ni coût CPU au défilement (répétition matérielle GPU `ImageRepeat.repeat`).
class MatteGrainTexture {
  MatteGrainTexture._();

  static const int _size = 64;

  /// Texture dédiée aux surfaces teintées actives (grain sablé tactile marqué).
  static final MemoryImage activeGrain = MemoryImage(
    _buildSeamlessHighPassPng(peakWhiteAlpha: 42, pitBlackAlpha: 62),
  );

  /// Texture subtile pour les surfaces en verre dépoli neutres au repos.
  static final MemoryImage subtleGrain = MemoryImage(
    _buildSeamlessHighPassPng(peakWhiteAlpha: 16, pitBlackAlpha: 26),
  );

  static Uint8List _buildSeamlessHighPassPng({
    required int peakWhiteAlpha,
    required int pitBlackAlpha,
  }) {
    // 1. Bruit déterministe uniforme [-1.0, 1.0] sur grille 64×64
    final rawGrid = Float32List(_size * _size);
    var seed = 0x5EED2026;
    for (var i = 0; i < rawGrid.length; i++) {
      // Xorshift32 rapide et déterministe
      seed ^= (seed << 13) & 0xFFFFFFFF;
      seed ^= (seed >> 17);
      seed ^= (seed << 5) & 0xFFFFFFFF;
      final normalized = ((seed & 0xFFFF) / 32767.5) - 1.0;
      rawGrid[i] = normalized;
    }

    // 2. Filtre passe-haut torique 3×3 : supprime toute tache basse-fréquence
    //    et garantit un tuilage 64×64 strictement invisible.
    final scanlines = BytesBuilder(copy: false);
    for (var y = 0; y < _size; y++) {
      scanlines.addByte(0); // Filtre PNG None
      for (var x = 0; x < _size; x++) {
        var sum = 0.0;
        for (var dy = -1; dy <= 1; dy++) {
          final yy = (y + dy) & (_size - 1);
          final rowOffset = yy * _size;
          for (var dx = -1; dx <= 1; dx++) {
            final xx = (x + dx) & (_size - 1);
            sum += rawGrid[rowOffset + xx];
          }
        }
        final center = rawGrid[y * _size + x];
        final highPass = center - (sum / 9.0); // ~[-1.3, +1.3]

        // Micro-relief asymétrique : plus de micro-cavités sombres que de crêtes
        // claires afin d'obtenir une rugosité mate minérale sans voile laiteux.
        if (highPass >= 0) {
          final a = (highPass * peakWhiteAlpha).round().clamp(0, peakWhiteAlpha);
          scanlines.addByte(236);
          scanlines.addByte(236);
          scanlines.addByte(240);
          scanlines.addByte(a);
        } else {
          final a = (-highPass * pitBlackAlpha).round().clamp(0, pitBlackAlpha);
          scanlines.addByte(0);
          scanlines.addByte(0);
          scanlines.addByte(0);
          scanlines.addByte(a);
        }
      }
    }

    return _encodeUncompressedRgbaPng(_size, _size, scanlines.takeBytes());
  }

  /// Encode un PNG RGBA 8-bit valide avec flux zlib/DEFLATE non compressé
  /// (100 % pur Dart, compatible mobile, desktop, web et tests widgets).
  static Uint8List _encodeUncompressedRgbaPng(
    int width,
    int height,
    Uint8List filteredScanlines,
  ) {
    final out = BytesBuilder(copy: false)
      ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

    // Chunk IHDR (width, height, bitDepth=8, colorType=6 RGBA)
    final ihdr = ByteData(13)
      ..setUint32(0, width)
      ..setUint32(4, height)
      ..setUint8(8, 8)
      ..setUint8(9, 6)
      ..setUint8(10, 0)
      ..setUint8(11, 0)
      ..setUint8(12, 0);
    _writePngChunk(out, const [0x49, 0x48, 0x44, 0x52], ihdr.buffer.asUint8List());

    // Flux zlib (CMF=0x78, FLG=0x01) + blocs DEFLATE stored (max 65535 octets) + Adler32
    final zlibStream = BytesBuilder(copy: false)..add(const [0x78, 0x01]);
    var offset = 0;
    final total = filteredScanlines.length;
    while (offset < total) {
      final remaining = total - offset;
      final blockLen = remaining > 65535 ? 65535 : remaining;
      final isFinal = (offset + blockLen) >= total ? 1 : 0;
      final nlen = (~blockLen) & 0xFFFF;
      zlibStream
        ..addByte(isFinal)
        ..addByte(blockLen & 0xFF)
        ..addByte((blockLen >> 8) & 0xFF)
        ..addByte(nlen & 0xFF)
        ..addByte((nlen >> 8) & 0xFF)
        ..add(Uint8List.sublistView(filteredScanlines, offset, offset + blockLen));
      offset += blockLen;
    }

    final adler = _adler32(filteredScanlines);
    final adlerBytes = ByteData(4)..setUint32(0, adler);
    zlibStream.add(adlerBytes.buffer.asUint8List());

    _writePngChunk(out, const [0x49, 0x44, 0x41, 0x54], zlibStream.takeBytes());
    _writePngChunk(out, const [0x49, 0x45, 0x4E, 0x44], Uint8List(0));
    return out.takeBytes();
  }

  static void _writePngChunk(BytesBuilder out, List<int> type, Uint8List data) {
    final lenBytes = ByteData(4)..setUint32(0, data.length);
    out
      ..add(lenBytes.buffer.asUint8List())
      ..add(type)
      ..add(data);
    final crc = _crc32(type, data);
    final crcBytes = ByteData(4)..setUint32(0, crc);
    out.add(crcBytes.buffer.asUint8List());
  }

  static int _adler32(Uint8List bytes) {
    var s1 = 1;
    var s2 = 0;
    for (var i = 0; i < bytes.length; i++) {
      s1 = (s1 + bytes[i]) % 65521;
      s2 = (s2 + s1) % 65521;
    }
    return ((s2 << 16) | s1) & 0xFFFFFFFF;
  }

  static final Uint32List _crcTable = () {
    final table = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      table[n] = c;
    }
    return table;
  }();

  static int _crc32(List<int> type, Uint8List data) {
    var c = 0xFFFFFFFF;
    for (final b in type) {
      c = _crcTable[(c ^ b) & 0xFF] ^ (c >>> 8);
    }
    for (var i = 0; i < data.length; i++) {
      c = _crcTable[(c ^ data[i]) & 0xFF] ^ (c >>> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}
