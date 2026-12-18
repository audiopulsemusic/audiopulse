import '../../network/url_security_policy.dart';

/// Filtres protobuf encodés en base64 pour `POST /youtubei/v1/search` (`params`).
class YtSearchFilter {
  const YtSearchFilter._();

  static const String video = 'EgIQAQ==';
  static const String channel = 'EgIQAg==';
  static const String playlist = 'EgIQAw==';
}

/// Profil déclaratif d'un client officiel YouTube InnerTube.
///
/// Centraliser ici toutes les versions et contextes clients permet de mettre à
/// jour un profil en une seule ligne lorsqu'une version expire côté YouTube.
class YtClientProfile {
  final String id;
  final String endpointUrl;
  final String origin;
  final String clientName;
  final String clientNameHeaderId;
  final String clientVersion;
  final String userAgent;
  final Map<String, dynamic> extraClientFields;
  final bool requiresVisitorData;

  const YtClientProfile({
    required this.id,
    required this.endpointUrl,
    required this.clientName,
    required this.clientNameHeaderId,
    required this.clientVersion,
    required this.userAgent,
    this.origin = 'https://www.youtube.com',
    this.extraClientFields = const {},
    this.requiresVisitorData = false,
  });

  Map<String, dynamic> buildContext({
    String? visitorData,
    String hl = 'en',
    String gl = 'US',
  }) {
    return {
      'client': {
        'clientName': clientName,
        'clientVersion': clientVersion,
        'userAgent': userAgent,
        'hl': hl,
        'gl': gl,
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
        ...extraClientFields,
        if (visitorData != null && visitorData.isNotEmpty)
          'visitorData': visitorData,
      },
    };
  }

  Map<String, String> buildHeaders({String? visitorData}) {
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'User-Agent': userAgent,
      'Origin': origin,
      'X-YouTube-Client-Name': clientNameHeaderId,
      'X-YouTube-Client-Version': clientVersion,
      if (visitorData != null && visitorData.isNotEmpty)
        'X-Goog-Visitor-Id': visitorData,
    };
  }
}

/// Registre unique des profils InnerTube et garde-fous de sécurité réseau (OWASP).
class YtClientProfiles {
  const YtClientProfiles._();

  static const String _ytPlayerUrl =
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false';

  /// 1. VISIONOS (Apple Vision Pro) : fournit des URLs directes M4A (itag 140)
  /// et Opus (itag 251) + HLS sans déchiffrement JS ni blocage 403 au-delà de 1 Mio.
  static const YtClientProfile visionOs = YtClientProfile(
    id: 'visionos',
    endpointUrl: _ytPlayerUrl,
    clientName: 'VISIONOS',
    clientNameHeaderId: '101',
    clientVersion: '0.1',
    userAgent:
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15',
    requiresVisitorData: true,
    extraClientFields: {
      'deviceMake': 'Apple',
      'deviceModel': 'RealityDevice14,1',
      'osName': 'visionOS',
      'osVersion': '1.3.21O771',
    },
  );

  /// 1. ANDROID sans `androidSdkVersion` (basé sur `android_sdkless` de yt-dlp).
  /// Ne requiert ni PO Token ni déchiffrement JS et évite les 403 fréquents.
  static const YtClientProfile androidSdkless = YtClientProfile(
    id: 'android_sdkless',
    endpointUrl: _ytPlayerUrl,
    clientName: 'ANDROID',
    clientNameHeaderId: '3',
    clientVersion: '20.10.38',
    userAgent:
        'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
    extraClientFields: {
      'osName': 'Android',
      'osVersion': '11',
    },
  );

  /// 4. ANDROID_VR (Meta Quest 3) : profil alternatif en dernier secours.
  static const YtClientProfile androidVr = YtClientProfile(
    id: 'android_vr',
    endpointUrl: _ytPlayerUrl,
    clientName: 'ANDROID_VR',
    clientNameHeaderId: '28',
    clientVersion: '1.56.21',
    userAgent:
        'com.google.android.apps.youtube.vr.oculus/1.56.21 '
        '(Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; '
        'Cronet/132.0.6808.3) gzip',
    extraClientFields: {
      'deviceMake': 'Oculus',
      'deviceModel': 'Quest 3',
      'osName': 'Android',
      'osVersion': '12',
      'androidSdkVersion': 32,
    },
  );

  /// 3. IOS : excellent fallback Apple/AAC, requiert un `visitorData` valide.
  static const YtClientProfile ios = YtClientProfile(
    id: 'ios',
    endpointUrl: _ytPlayerUrl,
    clientName: 'IOS',
    clientNameHeaderId: '5',
    clientVersion: '20.10.4',
    userAgent:
        'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    requiresVisitorData: true,
    extraClientFields: {
      'deviceMake': 'Apple',
      'deviceModel': 'iPhone16,2',
      'platform': 'MOBILE',
      'osName': 'iOS',
      'osVersion': '18.3.2.22D82',
    },
  );

  /// 4. ANDROID (SDK 30) : profil mobile historique très fiable en secours.
  static const YtClientProfile android = YtClientProfile(
    id: 'android',
    endpointUrl: _ytPlayerUrl,
    clientName: 'ANDROID',
    clientNameHeaderId: '3',
    clientVersion: '20.10.38',
    userAgent:
        'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
    extraClientFields: {
      'osName': 'Android',
      'osVersion': '11',
      'androidSdkVersion': 30,
    },
  );

  /// Profil WEB standard pour `/youtubei/v1/search` et `/youtubei/v1/browse`.
  static const YtClientProfile web = YtClientProfile(
    id: 'web',
    endpointUrl: 'https://www.youtube.com/youtubei/v1',
    clientName: 'WEB',
    clientNameHeaderId: '1',
    clientVersion: '2.20250312.04.00',
    userAgent:
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36',
  );

  /// Ordre par défaut des clients de résolution de flux audio
  /// (`visionos` en tête car il autorise la lecture complète et le téléchargement > 1 Mio sans 403).
  static const List<YtClientProfile> defaultPlayerProfiles = [
    visionOs,
    androidSdkless,
    ios,
    android,
    androidVr,
  ];

  /// Vérifie qu'une URL de flux provient bien d'un CDN média YouTube public en HTTPS
  /// (protection OWASP A10 contre le SSRF en cas de payload altéré).
  static bool isAllowedMediaStreamUri(Uri uri) {
    if (!UrlSecurityPolicy.isSafePublicHttpsUri(uri)) return false;
    final host = uri.host.toLowerCase();
    return host == 'googlevideo.com' ||
        host.endsWith('.googlevideo.com') ||
        host == 'youtube.com' ||
        host.endsWith('.youtube.com');
  }
}
