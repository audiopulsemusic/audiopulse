import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_view.dart';
import '../providers/audio_provider.dart';
import '../services/app_update_service.dart';
import '../services/network/url_security_policy.dart';
import '../services/network/web_proxy_config.dart';
import '../services/web/web_pwa_env.dart';
import '../theme/app_theme.dart';
import '../utils/io_compat.dart';
import '../utils/platform_env.dart';
import '../widgets/view_hero_banner.dart';

enum SharePlatform { ios, android }

enum IosShareMode { sideStore, altStore, webPwa, ipaDirect }

class ShareView extends StatefulWidget {
  const ShareView({super.key});

  @override
  State<ShareView> createState() => _ShareViewState();
}

class _ShareViewState extends State<ShareView> {
  static const MethodChannel _brightnessChannel = MethodChannel('com.audiopulse/media_scraper');

  SharePlatform _selectedPlatform = SharePlatform.ios;
  IosShareMode _iosShareMode = IosShareMode.sideStore;

  static const String _defaultIosUrl =
      'https://github.com/audiopulsemusic/audiopulse/releases/latest/download/AudioPulse.ipa';
  static const String _defaultAndroidUrl =
      'https://github.com/audiopulsemusic/audiopulse/releases/latest/download/app-arm64-v8a-release.apk';

  // Liens officiels de téléchargement direct GitHub Releases
  String _iosUrl = _defaultIosUrl;
  String _androidUrl = _defaultAndroidUrl;

  bool _wasActive = false;

  bool get _isMobilePlatform =>
      !PlatformEnv.isWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    _loadCustomUrls();
    _boostBrightness();
  }

  Future<void> _loadCustomUrls() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedIos = prefs.getString('share_url_ios');
      final savedAndroid = prefs.getString('share_url_android');
      if (mounted) {
        setState(() {
          if (savedIos != null && UrlSecurityPolicy.isSafePublicHttps(savedIos)) {
            _iosUrl = savedIos;
          }
          if (savedAndroid != null && UrlSecurityPolicy.isSafePublicHttps(savedAndroid)) {
            _androidUrl = savedAndroid;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _saveCustomUrl(SharePlatform platform, String url) async {
    if (!UrlSecurityPolicy.isSafePublicHttps(url)) {
      if (mounted) {
        AppTheme.showToast(
          context,
          'Lien invalide : veuillez saisir une URL publique sécurisée (https://).',
        );
      }
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (platform == SharePlatform.ios) {
        if (url == _defaultIosUrl) {
          await prefs.remove('share_url_ios');
        } else {
          await prefs.setString('share_url_ios', url);
        }
        setState(() => _iosUrl = url);
      } else {
        if (url == _defaultAndroidUrl) {
          await prefs.remove('share_url_android');
        } else {
          await prefs.setString('share_url_android', url);
        }
        setState(() => _androidUrl = url);
      }
    } catch (_) {}
  }

  // Luminosité gérée directement par initState()/dispose() puisque ShareView
  // est démonté lorsqu'il n'est plus actif (zéro context.watch hors-écran).
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isActive =
        context.read<AudioProvider>().activeAppView == AppView.share;
    if (isActive != _wasActive) {
      _wasActive = isActive;
      if (isActive) {
        _boostBrightness();
      } else {
        _restoreBrightness();
      }
    }
  }

  Future<void> _boostBrightness() async {
    // Désactivé sur macOS / Desktop / Web (uniquement iOS & Android)
    if (!_isMobilePlatform) return;
    try {
      await _brightnessChannel.invokeMethod('setMaxBrightness');
    } catch (_) {}
  }

  Future<void> _restoreBrightness() async {
    // Désactivé sur macOS / Desktop / Web (uniquement iOS & Android)
    if (!_isMobilePlatform) return;
    try {
      await _brightnessChannel.invokeMethod('resetBrightness');
    } catch (_) {}
  }

  @override
  void dispose() {
    _restoreBrightness();
    super.dispose();
  }

  String get _pwaUrl {
    final origin = WebPwaEnv.currentOriginUrl;
    if (origin.isNotEmpty && UrlSecurityPolicy.isSafePublicHttps(origin)) {
      return origin;
    }
    return WebProxyConfig.defaultPwaUrl;
  }

  String get _currentUrl {
    if (_selectedPlatform == SharePlatform.android) return _androidUrl;
    switch (_iosShareMode) {
      case IosShareMode.sideStore:
        return AppUpdateService.buildSideStoreAddSourceUri().toString();
      case IosShareMode.altStore:
        return AppUpdateService.buildAltStoreAddSourceUri().toString();
      case IosShareMode.webPwa:
        return _pwaUrl;
      case IosShareMode.ipaDirect:
        return _iosUrl;
    }
  }

  String get _copyableUrl {
    if (_selectedPlatform == SharePlatform.ios &&
        (_iosShareMode == IosShareMode.sideStore ||
            _iosShareMode == IosShareMode.altStore)) {
      return AppUpdateService.altStoreSourceUri.toString();
    }
    return _currentUrl;
  }

  Future<void> _copyCurrentUrl() async {
    await Clipboard.setData(ClipboardData(text: _copyableUrl));
    if (!mounted) return;
    final label = _selectedPlatform == SharePlatform.android
        ? 'Lien Android copié dans le presse-papier !'
        : switch (_iosShareMode) {
            IosShareMode.ipaDirect => 'Lien .ipa iOS copié dans le presse-papier !',
            IosShareMode.webPwa => 'Lien Web App (PWA) copié dans le presse-papier !',
            IosShareMode.sideStore || IosShareMode.altStore =>
              'URL de la source SideStore/AltStore copiée !',
          };
    AppTheme.showToast(context, label);
  }

  Future<void> _showEditUrlDialog() async {
    final editingUrl =
        _selectedPlatform == SharePlatform.ios ? _iosUrl : _androidUrl;
    final controller = TextEditingController(text: editingUrl);
    final platformName = _selectedPlatform == SharePlatform.ios ? 'iOS (.ipa)' : 'Android';
    final defaultUrl =
        _selectedPlatform == SharePlatform.ios ? _defaultIosUrl : _defaultAndroidUrl;

    final newUrl = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        backgroundColor: AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0x33FFFFFF)),
        ),
        title: Text(
          'Modifier le lien $platformName',
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Entrez l\'URL de téléchargement ou d\'installation (ex: GitHub Releases, IzzyOnDroid, F-Droid, AltStore) :',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                filled: true,
                fillColor: AppTheme.surfaceInput,
                hintText: 'https://...',
                hintStyle: const TextStyle(color: Colors.white30),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppTheme.borderLight),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppTheme.borderLight),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppTheme.accentPure),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, defaultUrl),
            child: const Text('Réinitialiser', style: TextStyle(color: AppTheme.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler', style: TextStyle(color: Colors.white60)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            style: AppTheme.primaryCtaStyle(
              borderRadius: 12,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
            child: const Text('Enregistrer', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (newUrl != null && newUrl.isNotEmpty) {
      await _saveCustomUrl(_selectedPlatform, newUrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isIos = _selectedPlatform == SharePlatform.ios;
    final hasTrack = context.select<AudioProvider, bool>((a) => a.currentTrack != null);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SingleChildScrollView(
        padding: EdgeInsets.only(
          bottom: AppTheme.bottomDockClearance(context, hasTrack: hasTrack),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Banner Section
            ViewHeroBanner(
              margin: const EdgeInsets.only(top: 14, bottom: 20),
              tagIcon: LucideIcons.qr_code,
              tagLabel: 'PARTAGE INSTANTANÉ',
              title: 'Partager Audio Pulse',
              subtitle: 'Faites scanner ce QR code pour installer l\'application instantanément sur iPhone ou Android.',
              trailing: _isMobilePlatform
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0x1EFFFFFF),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppTheme.borderMedium, width: 0.8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(LucideIcons.sun, size: 11, color: AppTheme.textPrimary),
                          SizedBox(width: 4),
                          Text(
                            'LUMINOSITÉ MAX',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.textPrimary,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ],
                      ),
                    )
                  : null,
            ),

            // Sélecteur de plateforme (iOS / Android) en pilule verre poli
            Container(
              padding: const EdgeInsets.all(4),
              decoration: AppTheme.polishedGlassPill(),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _selectedPlatform = SharePlatform.ios),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: isIos
                            ? AppTheme.polishedGlassPill(
                                isActive: true,
                                highContrastActive: true,
                              )
                            : const BoxDecoration(color: Colors.transparent),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              LucideIcons.apple,
                              size: 16,
                              color: isIos ? AppTheme.inkInverse : AppTheme.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'iOS (iPhone)',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: isIos ? AppTheme.inkInverse : AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _selectedPlatform = SharePlatform.android),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: !isIos
                            ? AppTheme.polishedGlassPill(
                                isActive: true,
                                highContrastActive: true,
                              )
                            : const BoxDecoration(color: Colors.transparent),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              LucideIcons.smartphone,
                              size: 16,
                              color: !isIos ? AppTheme.inkInverse : AppTheme.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Android',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: !isIos ? AppTheme.inkInverse : AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            if (isIos) ...[
              _buildIosModeSelector(),
              const SizedBox(height: 14),
            ],

            // Carte principale du QR Code
            Container(
              padding: const EdgeInsets.all(24),
              decoration: AppTheme.blackCardDecoration(
                borderRadius: 24,
                elevated: true,
              ),
              child: Column(
                children: [
                  // Badge Plateforme
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        isIos ? LucideIcons.apple : LucideIcons.smartphone,
                        size: 18,
                        color: AppTheme.textPrimary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        isIos ? 'Téléchargement pour iOS' : 'Téléchargement pour Android',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // QR Code Box (Fond blanc pur + quiet zone calibrée pour un scan caméra optimal)
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.white.withValues(alpha: 0.15),
                          blurRadius: 24,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: QrImageView(
                      key: ValueKey<String>(_currentUrl),
                      data: _currentUrl,
                      version: QrVersions.auto,
                      size: 220,
                      gapless: true,
                      backgroundColor: Colors.white,
                      padding: EdgeInsets.zero,
                      // Les deep links encodés (> 100 car.) utilisent le niveau L pour
                      // garder des modules larges et nets face à l'appareil photo iOS.
                      errorCorrectionLevel: _currentUrl.length > 100
                          ? QrErrorCorrectLevel.L
                          : QrErrorCorrectLevel.M,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.square,
                        color: Colors.black,
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: Colors.black,
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Conteneur d'affichage du lien lisible (cohérent avec le bouton Copier)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0x0DFFFFFF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.borderLight),
                    ),
                    child: Row(
                      children: [
                        const Icon(LucideIcons.link, size: 14, color: AppTheme.textMuted),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _copyableUrl,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white70,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Actions : Copier et Modifier
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _copyCurrentUrl,
                          icon: const Icon(LucideIcons.copy, size: 14),
                          label: const Text('Copier le lien', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                          style: AppTheme.glassOutlinedStyle(
                            borderRadius: 999,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            borderColor: const Color(0x33FFFFFF),
                          ),
                        ),
                      ),
                      if (!isIos || _iosShareMode == IosShareMode.ipaDirect) ...[
                        const SizedBox(width: 10),
                        OutlinedButton.icon(
                          onPressed: _showEditUrlDialog,
                          icon: const Icon(LucideIcons.pencil, size: 14),
                          label: const Text('Modifier', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                          style: AppTheme.glassOutlinedStyle(
                            borderRadius: 999,
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                            foregroundColor: AppTheme.textSilver,
                            borderColor: const Color(0x33FFFFFF),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // Guide rapide d'utilisation contextuel
            _buildInstallGuide(isIos: isIos),
          ],
        ),
      ),
    );
  }

  Widget _buildIosModeSelector() {
    return Row(
      children: [
        _buildIosModeChip(
          mode: IosShareMode.sideStore,
          label: 'SideStore',
          recommended: true,
        ),
        const SizedBox(width: 8),
        _buildIosModeChip(
          mode: IosShareMode.altStore,
          label: 'AltStore',
        ),
        const SizedBox(width: 8),
        _buildIosModeChip(
          mode: IosShareMode.webPwa,
          label: 'Web App',
        ),
        const SizedBox(width: 8),
        _buildIosModeChip(
          mode: IosShareMode.ipaDirect,
          label: 'Fichier .ipa',
        ),
      ],
    );
  }

  Widget _buildIosModeChip({
    required IosShareMode mode,
    required String label,
    bool recommended = false,
  }) {
    final active = _iosShareMode == mode;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _iosShareMode = mode),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
          decoration: BoxDecoration(
            color: active ? AppTheme.surfaceActive : AppTheme.surfaceCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? AppTheme.borderSpecular : AppTheme.borderSubtle,
              width: 0.9,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: active ? AppTheme.textPrimary : AppTheme.textSecondary,
                ),
              ),
              if (recommended) ...[
                const SizedBox(height: 2),
                Text(
                  'MAJ auto',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: active ? AppTheme.textSilver : AppTheme.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInstallGuide({required bool isIos}) {
    final String title;
    final String steps;

    if (!isIos) {
      title = 'Installation sur Android';
      steps = '1. Scannez le QR code avec l\'appareil photo du téléphone.\n'
          '2. Touchez la bannière pour télécharger l\'APK.\n'
          '3. Ouvrez le fichier téléchargé et validez l\'installation (les futures mises à jour se feront ensuite directement dans l\'app).';
    } else {
      switch (_iosShareMode) {
        case IosShareMode.sideStore:
          title = 'Installation recommandée sur iPhone (SideStore)';
          steps = '1. Prérequis : SideStore doit déjà être installé sur l\'iPhone (sinon utilisez « Fichier .ipa »).\n'
              '2. Scannez ce QR code avec l\'appareil photo : touchez « Ouvrir dans SideStore » pour ajouter la source.\n'
              '3. Installez Audio Pulse en 1 tap — les mises à jour seront automatiques.';
        case IosShareMode.altStore:
          title = 'Installation sur iPhone (AltStore)';
          steps = '1. Prérequis : AltStore doit déjà être installé sur l\'iPhone (sinon utilisez « Fichier .ipa »).\n'
              '2. Scannez ce QR code avec l\'appareil photo : touchez « Ouvrir dans AltStore » pour ajouter la source.\n'
              '3. Installez Audio Pulse en 1 tap — les mises à jour apparaîtront dans AltStore.';
        case IosShareMode.webPwa:
          title = 'Installation instantanée sans PC (Web App Safari)';
          steps = '1. Scannez ce QR code avec l\'appareil photo de l\'iPhone pour ouvrir Safari.\n'
              '2. Touchez le bouton Partager en bas de l\'écran puis « Sur l\'écran d\'accueil ».\n'
              '3. Ouvrez Audio Pulse depuis l\'icône : plein écran OLED, hors-ligne et zéro expiration.';
        case IosShareMode.ipaDirect:
          title = 'Installation manuelle (.ipa / Sideloadly)';
          steps = '1. Scannez ce QR code pour télécharger AudioPulse.ipa dans Fichiers (ou copiez le lien vers un Mac/PC).\n'
              '2. Installez le fichier avec Sideloadly (ordinateur) ou importez-le manuellement dans SideStore / AltStore.';
      }
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0x0FFFFFFF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x14FFFFFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(LucideIcons.info, size: 15, color: AppTheme.textSilver),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            steps,
            style: const TextStyle(
              fontSize: 12,
              color: Colors.white70,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
