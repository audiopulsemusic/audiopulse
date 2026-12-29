import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../providers/audio_provider.dart';
import '../services/app_update_service.dart';
import '../theme/app_theme.dart';
import '../widgets/update_available_dialog.dart';
import '../widgets/view_hero_banner.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  bool _isCheckingUpdate = false;

  @override
  Widget build(BuildContext context) {
    final autoPlayNext = context.select<AudioProvider, bool>((a) => a.autoPlayNext);
    final autoDownload = context.select<AudioProvider, bool>((a) => a.autoDownload);
    final hasTrack = context.select<AudioProvider, bool>((a) => a.currentTrack != null);

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.only(
        top: 16,
        bottom: AppTheme.bottomDockClearance(context, hasTrack: hasTrack),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Banner Section
          ViewHeroBanner(
            tagIcon: LucideIcons.sliders_horizontal,
            tagLabel: 'CONFIGURATION & SYSTÈME',
            title: kIsWeb ? 'Paramètres' : 'Paramètres & Stockage',
            subtitle: kIsWeb
                ? 'Personnalisez la lecture et gérez vos données de session.'
                : 'Personnalisez la lecture, le téléchargement automatique et le cache.',
            trailing: Text(
              'v${AppUpdateService.currentVersion}',
              style: const TextStyle(
                fontSize: 10,
                color: AppTheme.textSilver,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),

          const SizedBox(height: 24),

          // Section 1: Lecture
          _buildSectionTitle('LECTURE & ENCHAÎNEMENT'),
          const SizedBox(height: 10),
          _buildSettingsCard(
            children: [
              _buildSettingTile(
                icon: LucideIcons.fast_forward,
                title: 'Lecture automatique de la suite',
                subtitle: 'Enchaîne automatiquement avec le morceau suivant à la fin du titre.',
                value: autoPlayNext,
                onChanged: (val) => context.read<AudioProvider>().setAutoPlayNext(val),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Section 2: Téléchargement & Mode Hors-Ligne (natif uniquement)
          if (!kIsWeb) ...[
            _buildSectionTitle('TÉLÉCHARGEMENT & HORS-LIGNE'),
            const SizedBox(height: 10),
            _buildSettingsCard(
              children: [
                _buildSettingTile(
                  icon: LucideIcons.download,
                  title: 'Téléchargement automatique',
                  subtitle: 'Télécharge automatiquement en local chaque morceau écouté pour le mode hors-ligne.',
                  value: autoDownload,
                  onChanged: (val) => context.read<AudioProvider>().setAutoDownload(val),
                ),
              ],
            ),

            const SizedBox(height: 24),
          ],

          // Section 3: Données & Réinitialisation (Rouge carmin mat maîtrisé)
          _buildSectionTitle(kIsWeb ? 'DONNÉES DE L\'APPLICATION' : 'STOCKAGE & DONNÉES'),
          const SizedBox(height: 10),
          _buildSettingsCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: AppTheme.accentDestructiveBg,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: AppTheme.accentDestructiveBorder,
                          width: 0.7,
                        ),
                      ),
                      child: const Icon(
                        LucideIcons.trash,
                        color: AppTheme.accentDestructiveSoft,
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Vider les données de l\'application',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Efface les morceaux récents, métadonnées et vide le cache.',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () => _showClearDataDialog(context),
                      style: AppTheme.destructiveButtonStyle(borderRadius: 11),
                      child: const Text(
                        'Vider',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Section 4: Partage
          _buildSectionTitle('APPLICATION & PARTAGE'),
          const SizedBox(height: 10),
          _buildSettingsCard(
            children: [
              InkWell(
                onTap: () => context.read<AudioProvider>().setActiveView('share'),
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      _buildIconBadge(LucideIcons.qr_code),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Partager l\'application (QR Code)',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Générez le QR code instantané pour iOS ou Android.',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(LucideIcons.chevron_right, size: 18, color: AppTheme.textMuted),
                    ],
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Section 5: Confidentialité & Mentions Légales (Exigence Google Play Store TECH-03)
          _buildSectionTitle('CONFIDENTIALITÉ & MENTIONS LÉGALES'),
          const SizedBox(height: 10),
          _buildSettingsCard(
            children: [
              InkWell(
                onTap: () => _showPrivacyPolicySheet(context),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      _buildIconBadge(LucideIcons.shield_check),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Politique de confidentialité',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              kIsWeb
                                  ? 'Traitement des données et flux réseau.'
                                  : 'Stockage local, traitement des données et flux réseau.',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(LucideIcons.chevron_right, size: 18, color: AppTheme.textMuted),
                    ],
                  ),
                ),
              ),
              const Divider(color: AppTheme.borderSubtle, height: 1),
              InkWell(
                borderRadius: kIsWeb
                    ? const BorderRadius.vertical(bottom: Radius.circular(20))
                    : BorderRadius.zero,
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Audio Pulse',
                  applicationVersion: AppUpdateService.currentVersion,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      _buildIconBadge(LucideIcons.file_text),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Licences Open-Source',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Crédits et licences des bibliothèques tierces utilisées.',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(LucideIcons.chevron_right, size: 18, color: AppTheme.textMuted),
                    ],
                  ),
                ),
              ),
              if (!kIsWeb) ...[
                const Divider(color: AppTheme.borderSubtle, height: 1),
                InkWell(
                  onTap: _isCheckingUpdate ? null : () => _checkUpdateManually(context),
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(20)),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: ValueListenableBuilder<String?>(
                      valueListenable: AppUpdateService.availableVersionNotifier,
                      builder: (context, availableVersion, _) {
                        final hasAvailable = availableVersion != null &&
                            AppUpdateService.compareVersions(
                                  availableVersion,
                                  AppUpdateService.currentVersion,
                                ) >
                                0;
                        return Row(
                          children: [
                            _buildIconBadge(LucideIcons.refresh_cw),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Vérifier les mises à jour',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    hasAvailable
                                        ? 'Nouvelle version v$availableVersion disponible.'
                                        : 'Rechercher une nouvelle version sur GitHub Releases.',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_isCheckingUpdate)
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppTheme.accentPure,
                                ),
                              )
                            else ...[
                              if (hasAvailable) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppTheme.surfaceActive,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: AppTheme.borderSpecular,
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Text(
                                    'v$availableVersion',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              const Icon(
                                LucideIcons.chevron_right,
                                size: 18,
                                color: AppTheme.textMuted,
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _checkUpdateManually(BuildContext context) async {
    if (_isCheckingUpdate) return;
    setState(() => _isCheckingUpdate = true);
    try {
      final result = await AppUpdateService.instance.checkForUpdateResult(force: true);
      if (!context.mounted) return;
      switch (result.status) {
        case UpdateCheckStatus.updateAvailable:
          await UpdateAvailableDialog.show(
            context,
            result.updateInfo!,
            persistDismissal: false,
          );
        case UpdateCheckStatus.upToDate:
          AppTheme.showToast(
            context,
            'Audio Pulse v${AppUpdateService.currentVersion} est à jour.',
          );
        case UpdateCheckStatus.failed:
          AppTheme.showToast(
            context,
            'Impossible de vérifier les mises à jour pour le moment.',
          );
      }
    } finally {
      if (mounted) {
        setState(() => _isCheckingUpdate = false);
      }
    }
  }

  void _showPrivacyPolicySheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.surfaceSheet,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
        expand: false,
        builder: (ctx, scrollController) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(LucideIcons.shield_check, color: AppTheme.textPrimary, size: 22),
                      SizedBox(width: 10),
                      Text(
                        'Politique de Confidentialité',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(LucideIcons.x, color: Colors.white70, size: 20),
                  ),
                ],
              ),
              const Divider(color: Colors.white12, height: 20),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  physics: const BouncingScrollPhysics(),
                  children: const [
                    Text(
                      '1. Absence de compte et de pistage publicitaire',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Audio Pulse fonctionne sans création de compte utilisateur, sans identifiant publicitaire et sans SDK d\'analyse comportementale tiers. Aucune donnée personnelle n\'est vendue ni partagée à des courtiers de données.',
                      style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.45),
                    ),
                    SizedBox(height: 16),
                    Text(
                      kIsWeb
                          ? '2. Données enregistrées dans votre navigateur'
                          : '2. Stockage local sur votre appareil',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    SizedBox(height: 6),
                    Text(
                      kIsWeb
                          ? 'Votre bibliothèque, vos favoris, vos playlists et votre historique de recherche sont enregistrés dans votre navigateur sans serveur tiers.'
                          : 'Votre bibliothèque, vos favoris, vos playlists, votre historique de recherche et vos fichiers mis en cache hors-ligne sont enregistrés exclusivement en local dans l\'espace privé de l\'application (SQLite & SharedPreferences).',
                      style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.45),
                    ),
                    SizedBox(height: 16),
                    Text(
                      '3. Requêtes réseau lors des recherches et de la lecture',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Lorsque vous effectuez une recherche musicale ou lancez un flux en streaming, votre appareil se connecte directement aux serveurs de catalogues musicaux et de contenus multimédias (ce qui implique techniquement la transmission standard de votre adresse IP aux serveurs interrogés). Les polices d\'écriture sont intégrées localement sans appel externe.',
                      style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.45),
                    ),
                    SizedBox(height: 16),
                    Text(
                      '4. Suppression intégrale des données',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Vous pouvez à tout moment effacer l\'intégralité de la base locale, de l\'historique et du cache via le bouton « Vider les données de l\'application » dans les Paramètres, ou en désinstallant l\'application.',
                      style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.45),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Color(0x33FFFFFF)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('Fermer'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showClearDataDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        backgroundColor: AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0x22FFFFFF)),
        ),
        title: const Row(
          children: [
            Icon(LucideIcons.trash, color: AppTheme.accentDestructiveSoft, size: 20),
            SizedBox(width: 10),
            Text(
              'Vider les données ?',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
            ),
          ],
        ),
        content: const Text(
          'Cette action va effacer tous les morceaux de votre liste, réinitialiser la file d\'attente et vider le cache en mémoire.',
          style: TextStyle(fontSize: 12, color: AppTheme.textMuted, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Annuler', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await context.read<AudioProvider>().clearTracksAndCache();
              if (context.mounted) {
                AppTheme.showToast(
                  context,
                  'Données et cache de l\'application vidés',
                );
              }
            },
            style: AppTheme.destructiveButtonStyle(
              borderRadius: 12,
              solid: true,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            ),
            child: const Text('Vider', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: AppTheme.textMuted,
          letterSpacing: 1.1,
        ),
      ),
    );
  }

  Widget _buildIconBadge(IconData icon) {
    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: AppTheme.borderLight, width: 0.7),
      ),
      child: Icon(
        icon,
        color: AppTheme.textSilver,
        size: 19,
      ),
    );
  }

  Widget _buildSettingsCard({required List<Widget> children}) {
    return Container(
      decoration: AppTheme.blackCardDecoration(
        borderRadius: 20,
        elevated: true,
      ),
      child: Column(
        children: children,
      ),
    );
  }

  Widget _buildSettingTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _buildIconBadge(icon),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch.adaptive(
            value: value,
            activeTrackColor: AppTheme.accentPure,
            activeThumbColor: AppTheme.inkInverse,
            inactiveThumbColor: AppTheme.textSecondary,
            inactiveTrackColor: const Color(0x1FFFFFFF),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
