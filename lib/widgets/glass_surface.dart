import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Surface en verre poli translucide (flou optique, léger dégradé de profondeur
/// et liseré spéculaire supérieur statique) conçue pour dominer sur fond noir OLED.
/// À réserver aux éléments flottants (dock, tiroirs, barre de contrôle du lecteur)
/// pour préserver un défilement fluide 60/120 FPS dans les listes.
class GlassSurface extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final double blurSigma;
  final Color color;
  final Color borderColor;
  final double borderWidth;
  final List<BoxShadow>? boxShadow;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final bool topSpecularHighlight;

  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 26,
    this.blurSigma = 26,
    this.color = AppTheme.surfaceGlassDock,
    this.borderColor = const Color(0x2EFFFFFF),
    this.borderWidth = 1.0,
    this.boxShadow,
    this.padding,
    this.margin,
    this.topSpecularHighlight = true,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(borderRadius);

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: boxShadow ??
            const [
              BoxShadow(
                color: Color(0xB3000000),
                blurRadius: 28,
                offset: Offset(0, 10),
                blurStyle: BlurStyle.outer,
              ),
            ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: radius,
              border: Border.all(color: borderColor, width: borderWidth),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                gradient: topSpecularHighlight
                    ? const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x2EFFFFFF),
                          Color(0x10FFFFFF),
                          Color(0x06FFFFFF),
                          Color(0x18FFFFFF),
                        ],
                        stops: [0.0, 0.25, 0.72, 1.0],
                      )
                    : null,
              ),
              child: Stack(
                children: [
                  if (topSpecularHighlight)
                    Positioned(
                      top: 0.5,
                      left: borderRadius * 0.65,
                      right: borderRadius * 0.65,
                      height: 1.0,
                      child: const IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.transparent,
                                Color(0x47FFFFFF),
                                Colors.transparent,
                              ],
                              stops: [0.0, 0.5, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (padding != null)
                    Padding(padding: padding!, child: child)
                  else
                    child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
