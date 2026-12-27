/// Native stub for PWA standalone / iOS Safari detection.
class WebPwaEnv {
  const WebPwaEnv._();

  static bool get isStandalonePwa => false;
  static bool get isIosSafariBrowser => false;
  static String get currentOriginUrl => '';
}
