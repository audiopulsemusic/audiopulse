import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../providers/audio_provider.dart';
import '../services/library_csv_service.dart';
import '../theme/app_theme.dart';
import '../widgets/apple_music_import_wizard.dart';
import '../widgets/view_hero_banner.dart';

class QueueImportView extends StatelessWidget {
  const QueueImportView({super.key});

  Future<void> _exportCsv(BuildContext context) async {
    try {
      final exported = await LibraryCsvService.instance.exportLibraryCsv();
      if (!context.mounted) return;
      if (exported) {
        AppTheme.showToast(context, 'Bibliothèque exportée en fichier CSV.');
      }
    } catch (_) {
      if (!context.mounted) return;
      AppTheme.showToast(context, 'Impossible d\'exporter la bibliothèque en CSV.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isApple = !kIsWeb && (Platform.isIOS || Platform.isMacOS);
    final hasTrack = context.select<AudioProvider, bool>((a) => a.currentTrack != null);
    final tracksCount = context.select<AudioProvider, int>((a) => a.allTracks.length);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ViewHeroBanner(
                  margin: const EdgeInsets.only(top: 14, bottom: 20),
                  tagIcon: isApple ? LucideIcons.wand : LucideIcons.file_spreadsheet,
                  tagLabel: isApple ? 'APPLE MUSIC & CSV' : 'SAUVEGARDE CSV ULTRA-LÉGÈRE',
                  title: isApple ? 'Import & Export' : 'Import & Export CSV',
                  subtitle: isApple
                      ? 'Synchronisez Apple Music ou importez/exportez votre bibliothèque en fichier CSV.'
                      : 'Importez ou sauvegardez votre bibliothèque complète en un seul fichier CSV léger.',
                  accentColor: isApple ? AppTheme.primaryPink : AppTheme.accentEmerald,
                  secondaryColor: isApple ? AppTheme.accentPurple : AppTheme.accentCyan,
                  trailing: Text(
                    '$tracksCount ${tracksCount > 1 ? "titres" : "titre"}',
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppTheme.textSecondary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),

                if (isApple) ...[
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: const Color(0x1FFFFFFF)),
                    ),
                    child: Column(
                      children: [
                        const Icon(
                          LucideIcons.eighth_notes,
                          size: 44,
                          color: AppTheme.primaryPink,
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Bibliothèque Apple Music',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Importez vos titres, artistes et albums depuis l\'application Musique (iOS & macOS).',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          onPressed: () => AppleMusicImportWizard.show(context),
                          icon: const Icon(LucideIcons.download, size: 18),
                          label: const Text(
                            'Importer depuis Apple Music',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryPink,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(double.infinity, 50),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            elevation: 0,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // Carte Export / Restauration CSV (Android, iOS & macOS)
                Container(
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: const Color(0x1FFFFFFF)),
                  ),
                  child: Column(
                    children: [
                      const Icon(
                        LucideIcons.file_spreadsheet,
                        size: 42,
                        color: AppTheme.accentEmerald,
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Bibliothèque en fichier CSV',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Sauvegardez ou restaurez vos morceaux en 1 fichier CSV ultra-léger (quelques kilo-octets, sans compte).',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton.icon(
                        onPressed: () => AppleMusicImportWizard.showCsv(context),
                        icon: const Icon(LucideIcons.upload, size: 18),
                        label: const Text(
                          'Importer un fichier CSV',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.accentEmerald,
                          foregroundColor: Colors.black,
                          minimumSize: const Size(double.infinity, 50),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          elevation: 0,
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: tracksCount > 0 ? () => _exportCsv(context) : null,
                        icon: const Icon(LucideIcons.download, size: 17),
                        label: const Text(
                          'Exporter ma bibliothèque (CSV)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          disabledForegroundColor: AppTheme.textMuted,
                          side: const BorderSide(color: AppTheme.borderMedium),
                          minimumSize: const Size(double.infinity, 48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                SizedBox(height: AppTheme.bottomDockClearance(context, hasTrack: hasTrack)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
