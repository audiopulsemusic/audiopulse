import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Pont natif Android pour vérifier la permission d'installation d'APK,
/// ouvrir les réglages dédiés et déclencher l'installateur système via FileProvider.
class AndroidApkInstaller {
  static const MethodChannel _channel = MethodChannel('com.audiopulse/app_updater');

  const AndroidApkInstaller._();

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  /// Indique si Audio Pulse est autorisé à installer des paquets APK (Android 8+).
  static Future<bool> canRequestPackageInstalls() async {
    if (!isSupported) return false;
    final allowed = await _channel.invokeMethod<bool>('canRequestPackageInstalls');
    return allowed ?? false;
  }

  /// Ouvre la page de réglages système « Installer des applis inconnues » pour Audio Pulse.
  static Future<void> openUnknownSourcesSettings() async {
    if (!isSupported) return;
    await _channel.invokeMethod<void>('openUnknownSourcesSettings');
  }

  /// Lance l'installateur système Android pour l'APK situé à [filePath].
  static Future<void> installApk(String filePath) async {
    if (!isSupported) {
      throw UnsupportedError('L\'installation directe d\'APK est réservée à Android.');
    }
    await _channel.invokeMethod<void>('installApk', <String, Object?>{
      'filePath': filePath,
    });
  }
}
