import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/android_apk_installer.dart';
import '../services/app_update_service.dart';
import '../services/network/cancel_token.dart';
import '../theme/app_theme.dart';

enum _UpdateDialogPhase {
  idle,
  downloading,
  needsPermission,
  readyToInstall,
  error,
}

/// Boîte de dialogue non bloquante gérant la vérification, le téléchargement
/// in-app (Android), l'intégration AltStore/SideStore (iOS) et l'installation.
class UpdateAvailableDialog extends StatefulWidget {
  final AppUpdateInfo updateInfo;
  final VoidCallback? onDismissed;
  final AppUpdateService? updateService;
  final bool? isAndroidOverride;
  final bool? isIosOverride;
  final Future<bool> Function()? canRequestPackageInstalls;
  final Future<void> Function()? openUnknownSourcesSettings;
  final Future<void> Function(String filePath)? installApk;
  final Future<bool> Function(Uri uri)? canLaunchUri;
  final Future<bool> Function(Uri uri)? launchUri;

  const UpdateAvailableDialog({
    super.key,
    required this.updateInfo,
    this.onDismissed,
    this.updateService,
    this.isAndroidOverride,
    this.isIosOverride,
    this.canRequestPackageInstalls,
    this.openUnknownSourcesSettings,
    this.installApk,
    this.canLaunchUri,
    this.launchUri,
  });

  static Future<void> show(
    BuildContext context,
    AppUpdateInfo updateInfo, {
    bool persistDismissal = true,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => UpdateAvailableDialog(
        updateInfo: updateInfo,
        onDismissed: persistDismissal
            ? () => AppUpdateService.instance.dismissVersion(updateInfo.latestVersion)
            : null,
      ),
    );
  }

  @override
  State<UpdateAvailableDialog> createState() => _UpdateAvailableDialogState();
}

class _UpdateAvailableDialogState extends State<UpdateAvailableDialog>
    with WidgetsBindingObserver {
  _UpdateDialogPhase _phase = _UpdateDialogPhase.idle;
  int _receivedBytes = 0;
  int? _totalBytes;
  String? _downloadedApkPath;
  bool _sha256Verified = false;
  String? _errorMessage;
  CancelToken? _cancelToken;

  bool _hasSideStore = false;
  bool _hasAltStore = false;

  AppUpdateService get _service => widget.updateService ?? AppUpdateService.instance;
  bool get _isAndroid =>
      widget.isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  bool get _isIos => widget.isIosOverride ?? (!kIsWeb && Platform.isIOS);
  bool get _supportsInAppApk => _isAndroid && widget.updateInfo.isApkAsset;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _totalBytes = widget.updateInfo.assetSizeBytes;
    _probePlatformCapabilities();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelToken?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _phase == _UpdateDialogPhase.needsPermission) {
      unawaited(_resumeAfterPermissionGrant());
    }
  }

  Future<void> _probePlatformCapabilities() async {
    if (_supportsInAppApk) {
      final cached = await _service.getCachedApkPath(widget.updateInfo);
      if (!mounted || cached == null) return;
      setState(() {
        _downloadedApkPath = cached;
        _sha256Verified = widget.updateInfo.expectedSha256 != null;
        _phase = _UpdateDialogPhase.readyToInstall;
      });
      return;
    }

    if (_isIos) {
      final checker = widget.canLaunchUri ?? canLaunchUrl;
      final sideStore = await checker(AppUpdateService.buildSideStoreAddSourceUri())
          .catchError((_) => false);
      final altStore = await checker(AppUpdateService.buildAltStoreAddSourceUri())
          .catchError((_) => false);
      if (!mounted) return;
      setState(() {
        _hasSideStore = sideStore;
        _hasAltStore = altStore;
      });
    }
  }

  Future<bool> _checkInstallPermission() {
    final fn = widget.canRequestPackageInstalls ??
        AndroidApkInstaller.canRequestPackageInstalls;
    return fn();
  }

  Future<void> _openUnknownSources() {
    final fn = widget.openUnknownSourcesSettings ??
        AndroidApkInstaller.openUnknownSourcesSettings;
    return fn();
  }

  Future<void> _launchApkInstaller(String filePath) {
    final fn = widget.installApk ?? AndroidApkInstaller.installApk;
    return fn(filePath);
  }

  Future<void> _resumeAfterPermissionGrant() async {
    final allowed = await _checkInstallPermission().catchError((_) => false);
    if (!mounted || !allowed) return;
    final path = _downloadedApkPath;
    if (path == null) {
      setState(() => _phase = _UpdateDialogPhase.idle);
      return;
    }
    setState(() => _phase = _UpdateDialogPhase.readyToInstall);
    await _triggerInstall();
  }

  Future<void> _startDownloadAndInstall() async {
    if (!_supportsInAppApk) {
      await _openExternalUrl(widget.updateInfo.downloadUrl);
      return;
    }

    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _phase = _UpdateDialogPhase.downloading;
      _receivedBytes = 0;
      _totalBytes = widget.updateInfo.assetSizeBytes;
      _errorMessage = null;
    });

    try {
      final result = await _service.downloadUpdate(
        widget.updateInfo,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            if (total != null && total > 0) {
              _totalBytes = total;
            }
          });
        },
      );
      if (!mounted) return;
      _downloadedApkPath = result.filePath;
      _sha256Verified = result.sha256Verified;
      await _triggerInstall();
    } on RequestCancelledException {
      if (!mounted) return;
      setState(() {
        _phase = _UpdateDialogPhase.idle;
        _receivedBytes = 0;
      });
    } on UpdateIntegrityException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdateDialogPhase.error;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdateDialogPhase.error;
        _errorMessage =
            'Échec du téléchargement de la mise à jour. Vérifiez votre connexion ou utilisez GitHub.';
      });
    } finally {
      if (identical(_cancelToken, token)) {
        _cancelToken = null;
      }
    }
  }

  Future<void> _triggerInstall() async {
    final path = _downloadedApkPath;
    if (path == null) return;

    try {
      final allowed = await _checkInstallPermission();
      if (!mounted) return;
      if (!allowed) {
        setState(() => _phase = _UpdateDialogPhase.needsPermission);
        return;
      }
      setState(() => _phase = _UpdateDialogPhase.readyToInstall);
      await _launchApkInstaller(path);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdateDialogPhase.error;
        _errorMessage =
            'Impossible d\'ouvrir l\'installateur Android. Vous pouvez installer la mise à jour depuis GitHub.';
      });
    }
  }

  void _cancelDownload() {
    _cancelToken?.cancel();
  }

  Future<void> _openExternalUrl(Uri uri) async {
    final launcher = widget.launchUri ??
        (Uri target) => launchUrl(target, mode: LaunchMode.externalApplication);

    final isAllowedScheme = uri.scheme == 'altstore' ||
        uri.scheme == 'sidestore' ||
        AppUpdateService.isAllowedGitHubUri(uri);
    if (!isAllowedScheme) return;

    final launched = await launcher(uri);
    if (!launched && uri != widget.updateInfo.releasePageUrl) {
      await launcher(widget.updateInfo.releasePageUrl);
    }
    if (mounted) {
      await Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.updateInfo;
    final sizeLabel = info.assetSizeBytes != null
        ? AppUpdateService.formatBytes(info.assetSizeBytes!)
        : null;

    return AlertDialog(
      backgroundColor: AppTheme.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: AppTheme.borderLight, width: 0.9),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0x16FFFFFF),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.borderLight, width: 0.7),
            ),
            child: const Icon(
              LucideIcons.sparkles,
              color: AppTheme.textPrimary,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Mise à jour disponible',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0x16FFFFFF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.borderMedium, width: 0.8),
                  ),
                  child: Text(
                    'v${info.currentVersion}  →  ${info.tagName}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (sizeLabel != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0x0DFFFFFF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.borderSubtle, width: 0.8),
                    ),
                    child: Text(
                      sizeLabel,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _buildBodyForPhase(info),
          ],
        ),
      ),
      actions: _buildActionsForPhase(info),
    );
  }

  Widget _buildBodyForPhase(AppUpdateInfo info) {
    switch (_phase) {
      case _UpdateDialogPhase.downloading:
        final total = _totalBytes;
        final progress = (total != null && total > 0)
            ? (_receivedBytes / total).clamp(0.0, 1.0)
            : null;
        final percent = progress != null ? '${(progress * 100).round()} %' : '';
        final progressText = total != null && total > 0
            ? '${AppUpdateService.formatBytes(_receivedBytes)} / ${AppUpdateService.formatBytes(total)}'
            : '${AppUpdateService.formatBytes(_receivedBytes)} téléchargés';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Téléchargement de la mise à jour en cours…',
              style: TextStyle(fontSize: 13, color: Colors.white),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 7,
                backgroundColor: const Color(0x1AFFFFFF),
                valueColor: const AlwaysStoppedAnimation<Color>(
                  AppTheme.accentPure,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  progressText,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                if (percent.isNotEmpty)
                  Text(
                    percent,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ],
        );

      case _UpdateDialogPhase.needsPermission:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0x0DFFFFFF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.borderMedium),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Autorisation requise',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              SizedBox(height: 6),
              Text(
                'Le fichier est prêt. Autorisez « Installer des applis inconnues » pour Audio Pulse dans les réglages Android afin de lancer la mise à jour.',
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
          ),
        );

      case _UpdateDialogPhase.readyToInstall:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0x0DFFFFFF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _sha256Verified
                      ? AppTheme.borderMedium
                      : const Color(0x55F59E0B),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _sha256Verified
                        ? LucideIcons.shield_check
                        : Icons.warning_amber_rounded,
                    size: 16,
                    color: _sha256Verified
                        ? AppTheme.textPrimary
                        : const Color(0xFFFBBF24),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _sha256Verified
                          ? 'Paquet téléchargé et vérifié (SHA-256). Prêt à être installé.'
                          : 'Empreinte SHA-256 absente sur cette release. Vérifiez la provenance avant de confirmer l\'installation.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (info.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 10),
              _buildReleaseNotesBox(info.releaseNotes),
            ],
          ],
        );

      case _UpdateDialogPhase.error:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.accentDestructiveBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.accentDestructiveBorder),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 16,
                color: AppTheme.accentDestructiveSoft,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _errorMessage ?? 'Une erreur est survenue.',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.white,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        );

      case _UpdateDialogPhase.idle:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _supportsInAppApk
                  ? 'Une nouvelle version d’Audio Pulse est prête à être téléchargée et installée directement.'
                  : (_isIos && (_hasSideStore || _hasAltStore))
                      ? 'Une nouvelle version est disponible. Vous pouvez l\'installer automatiquement via ${_hasSideStore ? 'SideStore' : 'AltStore'}.'
                      : 'Une nouvelle version d’Audio Pulse est disponible sur GitHub.',
              style: const TextStyle(
                fontSize: 13,
                color: Colors.white,
                height: 1.4,
              ),
            ),
            if (_supportsInAppApk && info.expectedSha256 == null) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0x14F59E0B),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0x44F59E0B)),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 14,
                      color: Color(0xFFFBBF24),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Aucun checksum SHA-256 fourni par cette release : l\'intégrité ne pourra pas être vérifiée automatiquement.',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSilver,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_isIos && !_hasSideStore && !_hasAltStore) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0x0DFFFFFF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: const Text(
                  'Astuce iOS : ajoutez la source Audio Pulse dans SideStore ou AltStore pour recevoir les mises à jour automatiquement.',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
            if (info.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 10),
              _buildReleaseNotesBox(info.releaseNotes),
            ],
          ],
        );
    }
  }

  Widget _buildReleaseNotesBox(String releaseNotes) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 200),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0x0DFFFFFF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0x1AFFFFFF)),
      ),
      child: SingleChildScrollView(
        child: Text(
          releaseNotes,
          style: const TextStyle(
            fontSize: 11.5,
            color: AppTheme.textSecondary,
            height: 1.38,
          ),
        ),
      ),
    );
  }

  List<Widget> _buildActionsForPhase(AppUpdateInfo info) {
    switch (_phase) {
      case _UpdateDialogPhase.downloading:
        return [
          TextButton(
            onPressed: _cancelDownload,
            child: const Text(
              'Annuler',
              style: TextStyle(color: AppTheme.textMuted),
            ),
          ),
        ];

      case _UpdateDialogPhase.needsPermission:
        return [
          TextButton(
            onPressed: () {
              widget.onDismissed?.call();
              Navigator.of(context).pop();
            },
            child: const Text(
              'Plus tard',
              style: TextStyle(color: AppTheme.textMuted),
            ),
          ),
          ElevatedButton.icon(
            onPressed: _openUnknownSources,
            style: AppTheme.primaryCtaStyle(
              borderRadius: 12,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            icon: const Icon(LucideIcons.settings, size: 15),
            label: const Text(
              'Autoriser',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ];

      case _UpdateDialogPhase.readyToInstall:
        return [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(
              'Fermer',
              style: TextStyle(color: AppTheme.textMuted),
            ),
          ),
          ElevatedButton.icon(
            onPressed: _triggerInstall,
            style: AppTheme.primaryCtaStyle(
              borderRadius: 12,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            icon: const Icon(LucideIcons.package_check, size: 15),
            label: const Text(
              'Installer maintenant',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ];

      case _UpdateDialogPhase.error:
        return [
          TextButton(
            onPressed: () => _openExternalUrl(info.releasePageUrl),
            child: const Text(
              'Ouvrir GitHub',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ),
          ElevatedButton.icon(
            onPressed: _startDownloadAndInstall,
            style: AppTheme.primaryCtaStyle(
              borderRadius: 12,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            icon: const Icon(LucideIcons.refresh_cw, size: 15),
            label: const Text(
              'Réessayer',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ];

      case _UpdateDialogPhase.idle:
        if (_isIos && (_hasSideStore || _hasAltStore)) {
          final storeUri = _hasSideStore
              ? AppUpdateService.buildSideStoreAddSourceUri()
              : AppUpdateService.buildAltStoreAddSourceUri();
          final storeName = _hasSideStore ? 'SideStore' : 'AltStore';
          return [
            TextButton(
              onPressed: () {
                widget.onDismissed?.call();
                Navigator.of(context).pop();
              },
              child: const Text(
                'Plus tard',
                style: TextStyle(color: AppTheme.textMuted),
              ),
            ),
            TextButton(
              onPressed: () => _openExternalUrl(info.downloadUrl),
              child: const Text(
                'Fichier .ipa',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
            ElevatedButton.icon(
              onPressed: () => _openExternalUrl(storeUri),
              style: AppTheme.primaryCtaStyle(
                borderRadius: 12,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              icon: const Icon(LucideIcons.sparkles, size: 15),
              label: Text(
                'Via $storeName',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ];
        }

        return [
          TextButton(
            onPressed: () {
              widget.onDismissed?.call();
              Navigator.of(context).pop();
            },
            child: const Text(
              'Plus tard',
              style: TextStyle(color: AppTheme.textMuted),
            ),
          ),
          ElevatedButton.icon(
            onPressed: _startDownloadAndInstall,
            style: AppTheme.primaryCtaStyle(
              borderRadius: 12,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            icon: const Icon(LucideIcons.download, size: 15),
            label: Text(
              _supportsInAppApk ? 'Mettre à jour' : 'Télécharger',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ];
    }
  }
}
