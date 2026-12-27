import 'package:flutter/foundation.dart';

/// Web-safe platform detection built exclusively on `package:flutter/foundation.dart`
/// (zero `dart:io` dependency so the exact same codebase compiles on Android, iOS,
/// macOS, Windows, Linux, and Web / iOS Safari PWA).
class PlatformEnv {
  const PlatformEnv._();

  static bool get isWeb => kIsWeb;
  static bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  static bool get isMacOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
  static bool get isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  static bool get isLinux =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  static bool get isMobileNative => isAndroid || isIOS;
  static bool get isAppleNative => isIOS || isMacOS;
  static bool get isDesktopNative => isMacOS || isWindows || isLinux;

  /// True when running inside Safari / WebKit on iOS or macOS.
  static bool get isAppleWeb =>
      kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// True on native Apple platforms OR Safari iOS/macOS Web (prefers AAC/M4A).
  static bool get prefersAppleAudio => isAppleNative || isAppleWeb;
}
