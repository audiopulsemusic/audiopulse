import 'dart:convert';
import 'dart:io' as io;
import 'dart:isolate';

import '../services/network/network_exception.dart';

/// Native implementation of low-level I/O helpers (Android, iOS, Desktop).
Future<bool> ioFileExists(String path) async {
  try {
    final file = io.File(path);
    return await file.exists() && await file.length() > 0;
  } catch (_) {
    return false;
  }
}

bool ioFileExistsSync(String path) {
  try {
    final file = io.File(path);
    final stat = file.statSync();
    return stat.type == io.FileSystemEntityType.file && stat.size > 0;
  } catch (_) {
    return false;
  }
}

Future<void> ioDeleteFileIfExists(String path) async {
  try {
    final file = io.File(path);
    if (await file.exists()) {
      await file.delete();
    }
  } catch (_) {}
}

int ioCurrentRssBytes() => io.ProcessInfo.currentRss;

String ioPlatformVersion() => io.Platform.version;

bool ioIsSocketException(Object error) => error is io.SocketException;

bool ioIsTransientSocketError(Object error) {
  if (error is io.SocketException) {
    return error.osError?.errorCode != null ||
        error.message.contains('Connection refused');
  }
  return false;
}

bool ioIsHttpException(Object error) => error is io.HttpException;

String ioErrorMessage(Object error) {
  if (error is io.SocketException) return error.message;
  if (error is io.HttpException) return error.message;
  return error.toString();
}

Exception ioCreateHttpException(String message, {Uri? uri}) =>
    io.HttpException(message, uri: uri);

Exception ioCreateFileSystemException(String message, [String path = '']) =>
    io.FileSystemException(message, path);

Future<Map<String, dynamic>> ioDecodeJsonMapBytes(List<int> bytes) async {
  final Object? decoded = bytes.length > 65536
      ? await Isolate.run<Object?>(() => jsonDecode(utf8.decode(bytes)))
      : jsonDecode(utf8.decode(bytes));
  if (decoded is! Map<String, dynamic>) {
    throw const InvalidResponseException(
      'Réponse JSON inattendue (objet attendu).',
    );
  }
  return decoded;
}

/// Checks whether [host] is a literal reserved/private IP address.
bool ioIsReservedIpLiteral(String host) {
  final parsed = io.InternetAddress.tryParse(host);
  if (parsed == null) return false;
  return _isReservedAddress(parsed);
}

/// Resolves DNS for [host] and returns true if any resolved IP is reserved.
Future<bool> ioResolvesToReservedAddress(String host) async {
  if (io.InternetAddress.tryParse(host) != null) {
    return ioIsReservedIpLiteral(host);
  }
  try {
    final addresses = await io.InternetAddress.lookup(host);
    return addresses.isEmpty || addresses.any(_isReservedAddress);
  } on io.SocketException catch (error) {
    throw NetworkUnavailableException(error.message);
  }
}

bool _isReservedAddress(io.InternetAddress address) {
  final bytes = address.rawAddress;
  if (address.type == io.InternetAddressType.IPv4 && bytes.length == 4) {
    final a = bytes[0], b = bytes[1];
    return a == 0 ||
        a == 10 ||
        a == 127 ||
        (a == 100 && b >= 64 && b <= 127) ||
        (a == 169 && b == 254) ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 0) ||
        (a == 192 && b == 168) ||
        (a == 198 && (b == 18 || b == 19)) ||
        a >= 224;
  }
  if (address.type == io.InternetAddressType.IPv6 && bytes.length == 16) {
    final allZeroExceptLast = bytes.take(15).every((b) => b == 0);
    return bytes.every((b) => b == 0) ||
        (allZeroExceptLast && bytes[15] == 1) ||
        (bytes[0] & 0xFE) == 0xFC ||
        (bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80) ||
        bytes[0] == 0xFF;
  }
  return true;
}
