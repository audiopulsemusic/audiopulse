import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Detects iOS Safari vs installed Home Screen Standalone PWA mode.
class WebPwaEnv {
  const WebPwaEnv._();

  static bool get isStandalonePwa {
    try {
      final mediaStandalone =
          web.window.matchMedia('(display-mode: standalone)').matches;
      if (mediaStandalone) return true;
      final navObj = web.window.navigator as JSObject;
      if (navObj.hasProperty('standalone'.toJS).toDart) {
        final val = navObj.getProperty('standalone'.toJS);
        return val != null && (val as JSBoolean).toDart;
      }
    } catch (_) {}
    return false;
  }

  static bool get isIosSafariBrowser {
    if (isStandalonePwa) return false;
    try {
      final ua = web.window.navigator.userAgent.toLowerCase();
      final isIos = ua.contains('iphone') ||
          ua.contains('ipad') ||
          ua.contains('ipod') ||
          (ua.contains('macintosh') && web.window.navigator.maxTouchPoints > 1);
      final isSafari = ua.contains('safari') &&
          !ua.contains('crios') &&
          !ua.contains('fxios') &&
          !ua.contains('edgios');
      return isIos && isSafari;
    } catch (_) {
      return false;
    }
  }

  static String get currentOriginUrl {
    try {
      return web.window.location.origin;
    } catch (_) {
      return '';
    }
  }
}
