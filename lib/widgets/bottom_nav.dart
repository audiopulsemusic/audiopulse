import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../models/track.dart';
import '../providers/audio_provider.dart';
import '../theme/app_theme.dart';
import 'glass_surface.dart';
import 'mini_player.dart';

class BottomNavBar extends StatelessWidget {
  const BottomNavBar({super.key});

  /// Constantes géométriques uniques du dock « Golden Arc » partagées avec `MiniPlayer`.
  /// Règle stricte : R_arc = dockOuterRadius - dockBorderWidth - dockInnerPad = 21.0
  static const double dockOuterRadius = 30.0;
  static const double dockBorderWidth = 1.0;
  static const double dockInnerPad = 8.0;
  static const double arcCornerRadius =
      dockOuterRadius - dockBorderWidth - dockInnerPad; // 21.0
  static const double tightCornerRadius = 8.0;

  BorderRadius _tabBorderRadius(int index, int count) {
    final isFirst = index == 0;
    final isLast = index == count - 1;
    return BorderRadius.only(
      topLeft: const Radius.circular(tightCornerRadius),
      topRight: const Radius.circular(tightCornerRadius),
      bottomLeft: Radius.circular(
        isFirst ? arcCornerRadius : tightCornerRadius,
      ),
      bottomRight: Radius.circular(
        isLast ? arcCornerRadius : tightCornerRadius,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final track = context.select<AudioProvider, Track?>((a) => a.currentTrack);
    final hasTrack = track != null;
    final activeView = context.select<AudioProvider, String>((a) => a.activeView);

    final navItems = [
      {'id': 'home', 'label': 'Bibliothèque', 'icon': LucideIcons.library},
      {'id': 'search', 'label': 'Recherche', 'icon': LucideIcons.search},
      if (!kIsWeb)
        {'id': 'queueImport', 'label': 'Import', 'icon': LucideIcons.download},
      {'id': 'share', 'label': 'Partager', 'icon': LucideIcons.qr_code},
      {'id': 'settings', 'label': 'Paramètres', 'icon': LucideIcons.settings},
    ];

    return GlassSurface(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 12),
      borderRadius: dockOuterRadius,
      blurSigma: 16,
      // Effet glace translucide : léger voile sombre (~18%) pour laisser
      // nettement apparaître les formes et couleurs floutées derrière le dock.
      color: const Color(0x2E050507),
      borderColor: hasTrack ? const Color(0x4DFFFFFF) : const Color(0x38FFFFFF),
      borderWidth: dockBorderWidth,
      boxShadow: const [
        BoxShadow(
          color: Color(0xCC000000),
          blurRadius: 28,
          offset: Offset(0, 10),
          blurStyle: BlurStyle.outer,
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1. Mini-lecteur intégré (pochette topLeft=21 / bouton suivant topRight=21 / autres=8)
          if (hasTrack) ...[
            const MiniPlayer(),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 18),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.transparent,
                      AppTheme.borderLight,
                      Colors.transparent,
                    ],
                  ),
                ),
                child: SizedBox(width: double.infinity, height: 1),
              ),
            ),
          ],

          // 2. Onglets de navigation alignés sur la même règle (bottomLeft/bottomRight=21 / autres=8)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              dockInnerPad,
              6,
              dockInnerPad,
              dockInnerPad,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: List.generate(navItems.length, (index) {
                final item = navItems[index];
                final isSelected = activeView == item['id'];
                final tabRadius = _tabBorderRadius(index, navItems.length);

                return Expanded(
                  child: InkWell(
                    onTap: () => context
                        .read<AudioProvider>()
                        .setActiveView(item['id'] as String),
                    borderRadius: tabRadius,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(vertical: 6.5),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? const Color(0x1CFFFFFF)
                            : Colors.transparent,
                        borderRadius: tabRadius,
                        border: Border.all(
                          color: isSelected
                              ? const Color(0x2EFFFFFF)
                              : Colors.transparent,
                          width: 0.75,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            item['icon'] as IconData,
                            size: 19,
                            color: isSelected
                                ? AppTheme.textPrimary
                                : AppTheme.textMuted,
                          ),
                          const SizedBox(height: 2.5),
                          Text(
                            item['label'] as String,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: isSelected
                                  ? AppTheme.textPrimary
                                  : AppTheme.textSilver,
                              letterSpacing: -0.2,
                              shadows: const [
                                Shadow(
                                  color: Color(0xAA000000),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}
