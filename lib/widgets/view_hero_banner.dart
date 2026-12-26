import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Bannière d'en-tête « Black Card » unifiée pour les écrans principaux d'Audio Pulse.
/// Conserve l'API existante (`accentColor`, `secondaryColor`, `tagTextColor`)
/// pour compatibilité, tout en appliquant une finition obsidienne & platine cohérente.
class ViewHeroBanner extends StatelessWidget {
  final IconData tagIcon;
  final String tagLabel;
  final String title;
  final String subtitle;
  final Color accentColor;
  final Color secondaryColor;
  final Color? tagTextColor;
  final Widget? trailing;
  final EdgeInsetsGeometry margin;

  const ViewHeroBanner({
    super.key,
    required this.tagIcon,
    required this.tagLabel,
    required this.title,
    required this.subtitle,
    this.accentColor = AppTheme.accentPure,
    this.secondaryColor = AppTheme.textSilver,
    this.tagTextColor,
    this.trailing,
    this.margin = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: margin,
      decoration: BoxDecoration(
        color: const Color(0x2E050507),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0x38FFFFFF), width: 0.95),
        boxShadow: const [
          BoxShadow(
            color: Color(0x99000000),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          children: [
            // Glaçage verre poli transparent (aligné sur le dock du mini-lecteur)
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(0x26FFFFFF),
                      Color(0x0EFFFFFF),
                      Color(0x05FFFFFF),
                      Color(0x16FFFFFF),
                    ],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.0, 0.25, 0.72, 1.0],
                  ),
                ),
              ),
            ),
            // Halo d'horizon monochrome subtil
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(-0.85, -1.0),
                    radius: 1.35,
                    colors: [
                      Color(0x18FFFFFF),
                      Color(0x06FFFFFF),
                      Colors.transparent,
                    ],
                    stops: [0.0, 0.45, 1.0],
                  ),
                ),
              ),
            ),
            // Reflet spéculaire capillaire supérieur (verre poli)
            const Positioned(
              top: 0,
              left: 24,
              right: 24,
              height: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.transparent,
                      Color(0x6BFFFFFF),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4.5,
                          ),
                          decoration: AppTheme.polishedGlassPill(
                            borderColor: const Color(0x38FFFFFF),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                tagIcon,
                                size: 11,
                                color: AppTheme.textSilver,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  tagLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textSilver,
                                    letterSpacing: 1.25,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (trailing != null) ...[
                        const SizedBox(width: 8),
                        DefaultTextStyle.merge(
                          style: const TextStyle(
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                          child: trailing!,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 13),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                      letterSpacing: -0.65,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                      height: 1.38,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
