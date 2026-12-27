import 'dart:async';
import 'dart:typed_data';

/// Minimal compile-time stub for `dart:io` types on Flutter Web.
/// All runtime code paths on Web are guarded by `kIsWeb` and route to browser
/// APIs (`Cache Storage`, `IndexedDB` via `sqflite_common_ffi_web`, `WebProxyConfig`).
class Platform {
  static bool get isAndroid => false;
  static bool get isIOS => false;
  static bool get isMacOS => false;
  static bool get isWindows => false;
  static bool get isLinux => false;
  static String get version => 'web';
}

class OSError {
  final String message;
  final int errorCode;
  const OSError([this.message = '', this.errorCode = -1]);
}

class SocketException implements Exception {
  final String message;
  final OSError? osError;
  const SocketException(this.message, {this.osError});
  @override
  String toString() => 'SocketException: $message';
}

class HttpException implements Exception {
  final String message;
  final Uri? uri;
  const HttpException(this.message, {this.uri});
  @override
  String toString() => 'HttpException: $message';
}

class FileSystemException implements Exception {
  final String message;
  final String? path;
  const FileSystemException([this.message = '', this.path = '']);
  @override
  String toString() => 'FileSystemException: $message ($path)';
}

enum FileSystemEntityType { file, directory, link, notFound }

class FileStat {
  final FileSystemEntityType type;
  final int size;
  final DateTime modified;
  FileStat({
    this.type = FileSystemEntityType.notFound,
    this.size = 0,
    DateTime? modified,
  }) : modified = modified ?? DateTime.fromMillisecondsSinceEpoch(0);
}

abstract class FileSystemEntity {
  String get path;
  Future<bool> exists() async => false;
  bool existsSync() => false;
  Future<FileStat> stat() async => FileStat();
  FileStat statSync() => FileStat();
  Future<FileSystemEntity> delete({bool recursive = false}) async => this;
}

class IOSink {
  void add(List<int> data) {}
  Future<void> flush() async {}
  Future<void> close() async {}
}

class RandomAccessFile {
  Future<Uint8List> read(int count) async => Uint8List(0);
  Future<void> close() async {}
}

class File extends FileSystemEntity {
  @override
  final String path;
  File(this.path);

  Directory get parent => Directory('');
  Future<int> length() async => 0;
  int lengthSync() => 0;
  Future<File> writeAsBytes(List<int> bytes, {bool flush = false}) async => this;
  Future<File> rename(String newPath) async => File(newPath);
  IOSink openWrite() => IOSink();
  Stream<List<int>> openRead([int? start, int? end]) =>
      const Stream<List<int>>.empty();
  Future<RandomAccessFile> open() async => RandomAccessFile();
  Future<Uint8List> readAsBytes() async => Uint8List(0);
}

class Directory extends FileSystemEntity {
  @override
  final String path;
  Directory(this.path);

  Future<Directory> create({bool recursive = false}) async => this;
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) =>
      const Stream<FileSystemEntity>.empty();
}

class InternetAddressType {
  static const InternetAddressType IPv4 = InternetAddressType._('IPv4');
  static const InternetAddressType IPv6 = InternetAddressType._('IPv6');
  final String name;
  const InternetAddressType._(this.name);
}

class InternetAddress {
  final String address;
  final InternetAddressType type;
  final Uint8List rawAddress;

  InternetAddress(this.address)
      : type = address.contains(':')
            ? InternetAddressType.IPv6
            : InternetAddressType.IPv4,
        rawAddress = _parseRaw(address);

  static final RegExp _ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');

  static Uint8List _parseRaw(String host) {
    final m = _ipv4.firstMatch(host.trim());
    if (m != null) {
      return Uint8List.fromList([
        int.parse(m.group(1)!),
        int.parse(m.group(2)!),
        int.parse(m.group(3)!),
        int.parse(m.group(4)!),
      ]);
    }
    return Uint8List(16);
  }

  static InternetAddress? tryParse(String address) {
    final clean = address.trim();
    if (_ipv4.hasMatch(clean)) {
      final parts = clean.split('.').map(int.parse).toList();
      if (parts.every((p) => p >= 0 && p <= 255)) {
        return InternetAddress(clean);
      }
    }
    if (clean == '::1' || clean == '::') {
      return InternetAddress(clean);
    }
    return null;
  }

  static Future<List<InternetAddress>> lookup(String host) async => const [];
}

class ProcessResult {
  final int exitCode;
  final Object? stdout;
  final Object? stderr;
  const ProcessResult(this.exitCode, this.stdout, this.stderr);
}

class Process {
  static Future<ProcessResult> run(String executable, List<String> arguments) async =>
      const ProcessResult(1, '', 'Unsupported on Web');
}
