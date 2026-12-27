import 'dart:convert';

import '../services/network/network_exception.dart';

/// Web implementation of low-level I/O helpers (zero `dart:io` / `dart:isolate`).
Future<bool> ioFileExists(String path) async => false;

bool ioFileExistsSync(String path) => false;

Future<void> ioDeleteFileIfExists(String path) async {}

int ioCurrentRssBytes() => 0;

String ioPlatformVersion() => 'web';

bool ioIsSocketException(Object error) => false;

bool ioIsTransientSocketError(Object error) => false;

bool ioIsHttpException(Object error) => false;

String ioErrorMessage(Object error) => error.toString();

Exception ioCreateHttpException(String message, {Uri? uri}) =>
    NetworkUnavailableException(message);

Exception ioCreateFileSystemException(String message, [String path = '']) =>
    Exception(path.isEmpty ? message : '$message ($path)');

Future<Map<String, dynamic>> ioDecodeJsonMapBytes(List<int> bytes) async {
  final Object? decoded = jsonDecode(utf8.decode(bytes));
  if (decoded is! Map<String, dynamic>) {
    throw const InvalidResponseException(
      'Réponse JSON inattendue (objet attendu).',
    );
  }
  return decoded;
}

final RegExp _ipv4Regex = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');

bool ioIsReservedIpLiteral(String host) {
  final clean = host.trim().toLowerCase();
  if (clean == '::1' || clean == '::' || clean.startsWith('fc') || clean.startsWith('fd') || clean.startsWith('fe80:')) {
    return true;
  }
  final match = _ipv4Regex.firstMatch(clean);
  if (match == null) return false;
  final a = int.tryParse(match.group(1)!) ?? 255;
  final b = int.tryParse(match.group(2)!) ?? 255;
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

/// DNS lookup is not exposed in browsers; SSRF DNS validation is enforced by
/// the Cloudflare Edge relay. We still block literal private/local hosts here.
Future<bool> ioResolvesToReservedAddress(String host) async =>
    ioIsReservedIpLiteral(host);
