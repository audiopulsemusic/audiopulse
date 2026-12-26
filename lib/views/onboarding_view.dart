import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../theme/app_theme.dart';

class OnboardingView extends StatefulWidget {
  final Function(bool) onComplete;
  final VoidCallback? onCompleteWithCsv;

  const OnboardingView({
    super.key,
    required this.onComplete,
    this.onCompleteWithCsv,
  });

  @override
  State<OnboardingView> createState() => _OnboardingViewState();
}

class _OnboardingViewState extends State<OnboardingView> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _nextPage() {
    if (_currentPage < 2) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  Widget _buildStep({
    required IconData icon,
    required String title,
    required String description,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - 32).clamp(0.0, double.infinity),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const RadialGradient(
                      center: Alignment(-0.3, -0.4),
                      radius: 1.0,
                      colors: [
                        Color(0x22FFFFFF),
                        Color(0x0AFFFFFF),
                      ],
                    ),
                    border: Border.all(
                      color: AppTheme.borderMedium,
                      width: 1.0,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x14FFFFFF),
                        blurRadius: 30,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: Icon(icon, size: 42, color: AppTheme.textPrimary),
                ),
                const SizedBox(height: 28),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                    letterSpacing: -0.6,
                    height: 1.18,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  description,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14.5,
                    color: AppTheme.textSecondary,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final showAppleMusicButton = !kIsWeb && (Platform.isMacOS || Platform.isIOS);

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Stack(
        children: [
          // Halo d'horizon monochrome subtil (inspiration Black Card)
          const Positioned(
            top: -120,
            left: -80,
            right: -80,
            height: 460,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0.0, -0.15),
                    radius: 0.95,
                    colors: [
                      Color(0x16FFFFFF),
                      Color(0x06FFFFFF),
                      Colors.transparent,
                    ],
                    stops: [0.0, 0.5, 1.0],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: PageView(
                    controller: _pageController,
                    onPageChanged: (index) => setState(() => _currentPage = index),
                    physics: const BouncingScrollPhysics(),
                    children: [
                      _buildStep(
                        icon: LucideIcons.play,
                        title: "Basé sur YouTube\net Libre",
                        description:
                            "Audio Pulse puise dans le vaste catalogue musical de YouTube de façon libre et open-source. Toute la musique du monde, à portée de main.",
                      ),
                      _buildStep(
                        icon: LucideIcons.shield_check,
                        title: "Zéro télémétrie,\nzéro compte",
                        description:
                            "Vos données restent sur votre appareil. Pas d'inscription, pas de suivi, pas de revente. Juste vous et votre musique en toute intimité.",
                      ),
                      _buildStep(
                        icon: LucideIcons.ban,
                        title: "Zéro publicité",
                        description:
                            "Profitez d'une écoute ininterrompue. Pas de coupures pub, pas d'abonnements cachés. Une expérience musicale pure et fluide.",
                      ),
                    ],
                  ),
                ),

                // Indicators
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(3, (index) {
                    final isActive = _currentPage == index;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: isActive ? 26 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: isActive
                            ? AppTheme.accentPure
                            : const Color(0x2EFFFFFF),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    );
                  }),
                ),

                const SizedBox(height: 16),

                // Actions
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                  child: _currentPage == 2
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ElevatedButton(
                              onPressed: () => widget.onComplete(false),
                              style: AppTheme.primaryCtaStyle(
                                borderRadius: 16,
                                padding: const EdgeInsets.symmetric(vertical: 16),
                              ),
                              child: const Text(
                                "C'est parti !",
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            if (showAppleMusicButton) ...[
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: () => widget.onComplete(true),
                                style: AppTheme.glassOutlinedStyle(
                                  borderRadius: 16,
                                  padding: const EdgeInsets.symmetric(vertical: 16),
                                ),
                                icon: const Icon(LucideIcons.eighth_notes, size: 18),
                                label: const Text(
                                  "Lancer l'import Apple Music",
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (widget.onCompleteWithCsv != null) ...[
                                const SizedBox(height: 6),
                                TextButton.icon(
                                  onPressed: widget.onCompleteWithCsv,
                                  icon: const Icon(
                                    LucideIcons.file_spreadsheet,
                                    size: 15,
                                    color: AppTheme.textSecondary,
                                  ),
                                  label: const Text(
                                    "Ou importer un fichier CSV",
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ] else if (!kIsWeb && widget.onCompleteWithCsv != null) ...[
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: widget.onCompleteWithCsv,
                                style: AppTheme.glassOutlinedStyle(
                                  borderRadius: 16,
                                  padding: const EdgeInsets.symmetric(vertical: 16),
                                ),
                                icon: const Icon(LucideIcons.file_spreadsheet, size: 18),
                                label: const Text(
                                  "Importer un fichier CSV",
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ElevatedButton(
                              onPressed: _nextPage,
                              style: AppTheme.primaryCtaStyle(
                                borderRadius: 16,
                                padding: const EdgeInsets.symmetric(vertical: 16),
                              ),
                              child: const Text(
                                "Suivant",
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
