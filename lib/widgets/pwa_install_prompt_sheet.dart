import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/web/web_pwa_env.dart';
import '../theme/app_theme.dart';

/// Guide visuel OLED Black Card affiché une seule fois sur Safari iOS (hors mode
/// standalone) pour accompagner l'installation en 2 taps sur l'écran d'accueil.
class PwaInstallPromptSheet extends StatelessWidget {
  const PwaInstallPromptSheet({super.key});

  static const String _prefDismissedKey = 'pwa_ios_install_prompt_dismissed';

  static Future<void> showIfRelevant(BuildContext context) async {
    if (!WebPwaEnv.isIosSafariBrowser) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefDismissedKey) == true) return;
      if (!context.mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) => const PwaInstallPromptSheet(),
      );
      await prefs.setBool(_prefDismissedKey, true);
    } catch (_) {}
  }

  Widget _buildStep(int index, IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: AppTheme.surfaceCard,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: AppTheme.borderLight),
          ),
          alignment: Alignment.center,
          child: Text(
            '$index',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Row(
            children: [
              Icon(icon, size: 16, color: AppTheme.textSilver),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppTheme.textSilver,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        padding: const EdgeInsets.all(22),
        decoration: AppTheme.blackCardDecoration(borderRadius: 24, elevated: true),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(LucideIcons.smartphone, size: 20, color: AppTheme.textPrimary),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Installer Audio Pulse sur iPhone',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(LucideIcons.x, size: 18, color: AppTheme.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Sans PC ni expiration : profitez du plein écran OLED, du mode hors-ligne et des contrôles écran verrouillé / CarPlay.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppTheme.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 18),
            _buildStep(
              1,
              LucideIcons.share,
              'Appuyez sur le bouton Partager en bas de Safari.',
            ),
            const SizedBox(height: 12),
            _buildStep(
              2,
              LucideIcons.square_plus,
              'Sélectionnez « Sur l\'écran d\'accueil » puis « Ajouter ».',
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(),
              style: AppTheme.primaryCtaStyle(borderRadius: 14),
              child: const Text(
                'Compris',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
