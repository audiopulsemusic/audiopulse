import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../providers/audio_provider.dart';
import '../services/fetch/apple_music_service.dart';
import '../services/library_csv_service.dart';
import '../services/library_sync_service.dart';
import '../theme/app_theme.dart';

enum ImportStep { intro, scanning, confirm, importing, success }

enum ImportSourceMode { appleMusic, csvFile }

class AppleMusicImportWizard extends StatefulWidget {
  final ImportSourceMode mode;

  const AppleMusicImportWizard({
    super.key,
    this.mode = ImportSourceMode.appleMusic,
  });

  /// Affiche l'assistant d'importation Apple Music (iOS & macOS uniquement).
  static void show(BuildContext context) {
    if (kIsWeb || (!Platform.isMacOS && !Platform.isIOS)) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => const AppleMusicImportWizard(mode: ImportSourceMode.appleMusic),
    );
  }

  /// Affiche le même assistant configuré pour l'importation d'un fichier CSV (Android, iOS & macOS).
  static void showCsv(BuildContext context) {
    if (kIsWeb) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => const AppleMusicImportWizard(mode: ImportSourceMode.csvFile),
    );
  }

  @override
  State<AppleMusicImportWizard> createState() => _AppleMusicImportWizardState();
}

class _AppleMusicImportWizardState extends State<AppleMusicImportWizard> {
  ImportStep _currentStep = ImportStep.intro;
  List<String> _releases = [];
  String _errorMessage = '';
  bool _isPaused = false;
  bool _isImportActive = false;

  @override
  void dispose() {
    if (_isImportActive) {
      LibrarySyncService.instance.cancel();
    }
    super.dispose();
  }

  Future<void> _startScan() async {
    setState(() {
      _currentStep = ImportStep.scanning;
      _errorMessage = '';
    });

    if (widget.mode == ImportSourceMode.csvFile) {
      try {
        final releases = await LibraryCsvService.instance.pickCsvReleases();
        if (!mounted) return;
        if (releases == null) {
          setState(() => _currentStep = ImportStep.intro);
          return;
        }
        if (releases.isEmpty) {
          setState(() {
            _errorMessage = "Aucun morceau valide détecté dans ce fichier CSV.";
            _currentStep = ImportStep.intro;
          });
        } else {
          setState(() {
            _releases = releases;
            _currentStep = ImportStep.confirm;
          });
        }
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _errorMessage = "Fichier CSV invalide ou trop volumineux.";
          _currentStep = ImportStep.intro;
        });
      }
      return;
    }

    final appleService = AppleMusicService();
    final releases = await appleService.getLocalReleases();

    if (!mounted) return;

    if (releases.isEmpty) {
      setState(() {
        _errorMessage = "Aucune sortie trouvée ou permission refusée.";
        _currentStep = ImportStep.intro;
      });
    } else {
      setState(() {
        _releases = releases;
        _currentStep = ImportStep.confirm;
      });
    }
  }

  int _currentIndex = 0;
  String _currentArtist = '';

  Future<void> _startImport() async {
    setState(() {
      _currentStep = ImportStep.importing;
      _currentIndex = 0;
      _currentArtist = _releases.firstOrNull ?? '';
      _isPaused = false;
      _isImportActive = true;
    });

    // Appel du véritable moteur de synchronisation en arrière-plan
    await LibrarySyncService.instance.syncReleases(
      _releases,
      onProgress: (index, total, itemName) {
        if (mounted) {
          setState(() {
            _currentIndex = index;
            _currentArtist = itemName;
          });
        }
      },
    );
    _isImportActive = false;

    if (!mounted) return;
    try {
      await context.read<AudioProvider>().refreshTracksFromDatabase();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _currentStep = ImportStep.success;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceSheet,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppTheme.borderMedium),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 30,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: AnimatedSize(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 400),
              child: _buildCurrentStep(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCurrentStep() {
    switch (_currentStep) {
      case ImportStep.intro:
        return _buildIntroStep();
      case ImportStep.scanning:
        return _buildScanningStep();
      case ImportStep.confirm:
        return _buildConfirmStep();
      case ImportStep.importing:
        return _buildImportingStep();
      case ImportStep.success:
        return _buildSuccessStep();
    }
  }

  Widget _buildIntroStep() {
    final isCsv = widget.mode == ImportSourceMode.csvFile;
    return Column(
      key: const ValueKey('intro'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0x14FFFFFF),
            shape: BoxShape.circle,
            border: Border.all(color: AppTheme.borderMedium, width: 0.8),
          ),
          child: Icon(
            isCsv ? LucideIcons.file_spreadsheet : LucideIcons.eighth_notes,
            size: 40,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 24),
        Text(
          isCsv ? "Importer un fichier CSV" : "Retrouvez votre musique",
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          isCsv
              ? "Sélectionnez un fichier .csv exporté depuis Audio Pulse ou un tableur (titre, artiste, album, durée)."
              : "Importez instantanément vos artistes favoris depuis la bibliothèque de votre appareil vers Audio Pulse.",
          style: const TextStyle(fontSize: 14, color: AppTheme.textSecondary, height: 1.5),
          textAlign: TextAlign.center,
        ),
        if (_errorMessage.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            _errorMessage,
            style: const TextStyle(fontSize: 13, color: AppTheme.accentDestructiveSoft),
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 32),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: _startScan,
            style: AppTheme.primaryCtaStyle(borderRadius: 16),
            child: Text(
              isCsv ? "Choisir un fichier .csv" : "Analyser ma bibliothèque",
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text("Plus tard", style: TextStyle(color: AppTheme.textMuted)),
        )
      ],
    );
  }

  Widget _buildScanningStep() {
    final isCsv = widget.mode == ImportSourceMode.csvFile;
    return Column(
      key: const ValueKey('scanning'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 40),
        const CircularProgressIndicator(
          color: AppTheme.accentPure,
          strokeWidth: 2.5,
        ),
        const SizedBox(height: 24),
        Text(
          isCsv ? "Lecture du fichier CSV..." : "Analyse en cours...",
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        const SizedBox(height: 8),
        Text(
          isCsv
              ? "Validation et préparation des morceaux."
              : "Nous cherchons vos artistes locaux.",
          style: const TextStyle(color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 40),
      ],
    );
  }

  Widget _buildConfirmStep() {
    return Column(
      key: const ValueKey('confirm'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0x14FFFFFF),
            shape: BoxShape.circle,
            border: Border.all(color: AppTheme.borderMedium, width: 0.8),
          ),
          child: const Icon(LucideIcons.users, size: 40, color: AppTheme.textPrimary),
        ),
        const SizedBox(height: 24),
        Text(
          "${_releases.length} morceaux trouvés !",
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        const Text(
          "Voulez-vous lancer l'importation de ces catalogues via notre moteur de recherche unifié ?",
          style: TextStyle(fontSize: 14, color: AppTheme.textSecondary, height: 1.5),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 32),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: _startImport,
            style: AppTheme.primaryCtaStyle(borderRadius: 16),
            child: const Text("Lancer l'importation", style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text("Annuler", style: TextStyle(color: AppTheme.textMuted)),
        )
      ],
    );
  }

  Widget _buildImportingStep() {
    final double progress = _releases.isEmpty ? 0 : (_currentIndex / _releases.length);
    final int percent = (progress * 100).toInt();

    return Column(
      key: const ValueKey('importing'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 30),
        Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 80,
              height: 80,
              child: CircularProgressIndicator(
                value: progress > 0 ? progress : null,
                strokeWidth: 5,
                backgroundColor: AppTheme.borderLight,
                color: _isPaused ? AppTheme.textSecondary : AppTheme.accentPure,
              ),
            ),
            Text(
              "$percent%",
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
            )
          ],
        ),
        const SizedBox(height: 24),
        Text(
          _isPaused ? "Synchronisation en pause" : "Synchronisation en cours...",
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        const SizedBox(height: 12),
        Text(
          "Association de la sortie :\n$_currentArtist",
          style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600, height: 1.4),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 4),
        Text(
          "($_currentIndex sur ${_releases.length} morceaux)",
          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ElevatedButton.icon(
              onPressed: () {
                setState(() {
                  _isPaused = !_isPaused;
                });
                if (_isPaused) {
                  LibrarySyncService.instance.pause();
                } else {
                  LibrarySyncService.instance.resume();
                }
              },
              icon: Icon(_isPaused ? LucideIcons.play : LucideIcons.pause, size: 16),
              label: Text(_isPaused ? "Reprendre" : "Pause"),
              style: ElevatedButton.styleFrom(
                backgroundColor: _isPaused
                    ? AppTheme.accentPure
                    : const Color(0x16FFFFFF),
                foregroundColor: _isPaused
                    ? AppTheme.inkInverse
                    : AppTheme.textPrimary,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: _isPaused ? AppTheme.accentPure : AppTheme.borderMedium,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            ElevatedButton.icon(
              onPressed: () {
                _isImportActive = false;
                LibrarySyncService.instance.cancel();
                setState(() {
                  _currentStep = ImportStep.success;
                });
              },
              icon: const Icon(LucideIcons.square, size: 16),
              label: const Text("Arrêter"),
              style: AppTheme.destructiveButtonStyle(
                borderRadius: 12,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildSuccessStep() {
    return Column(
      key: const ValueKey('success'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0x1AFFFFFF),
            shape: BoxShape.circle,
            border: Border.all(color: AppTheme.borderSpecular, width: 0.9),
          ),
          child: const Icon(LucideIcons.check, size: 40, color: AppTheme.textPrimary),
        ),
        const SizedBox(height: 24),
        const Text(
          "Importation réussie !",
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        const Text(
          "Tous vos artistes sont maintenant disponibles dans votre bibliothèque Audio Pulse.",
          style: TextStyle(fontSize: 14, color: AppTheme.textSecondary, height: 1.5),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 32),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: () => Navigator.of(context).pop(),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white10,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              elevation: 0,
            ),
            child: const Text("Fermer", style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          ),
        ),
      ],
    );
  }
}

