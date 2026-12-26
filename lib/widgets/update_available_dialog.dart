import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_update_service.dart';
import '../theme/app_theme.dart';

/// Boîte de dialogue non bloquante notifiant l'utilisateur d'une nouvelle
/// version publiée sur GitHub Releases.
class UpdateAvailableDialog extends StatelessWidget {
  final AppUpdateInfo updateInfo;
  final VoidCallback? onDismissed;

  const UpdateAvailableDialog({
    super.key,
    required this.updateInfo,
    this.onDismissed,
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

  Future<void> _openUpdateUrl(BuildContext context) async {
    Navigator.of(context).pop();
    final uri = updateInfo.downloadUrl;
    if (!AppUpdateService.isAllowedGitHubUri(uri)) return;
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && uri != updateInfo.releasePageUrl) {
      await launchUrl(
        updateInfo.releasePageUrl,
        mode: LaunchMode.externalApplication,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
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
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0x16FFFFFF),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.borderMedium, width: 0.8),
              ),
              child: Text(
                'v${updateInfo.currentVersion}  →  ${updateInfo.tagName}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Une nouvelle version d’Audio Pulse est disponible sur GitHub.',
              style: TextStyle(
                fontSize: 13,
                color: Colors.white,
                height: 1.4,
              ),
            ),
            if (updateInfo.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0x0DFFFFFF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0x1AFFFFFF)),
                ),
                child: Text(
                  updateInfo.releaseNotes,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            onDismissed?.call();
            Navigator.of(context).pop();
          },
          child: const Text(
            'Plus tard',
            style: TextStyle(color: AppTheme.textMuted),
          ),
        ),
        ElevatedButton.icon(
          onPressed: () => _openUpdateUrl(context),
          style: AppTheme.primaryCtaStyle(
            borderRadius: 12,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          ),
          icon: const Icon(LucideIcons.download, size: 15),
          label: const Text(
            'Télécharger',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
