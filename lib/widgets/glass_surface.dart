import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../theme/scroll_light_physics.dart';

/// Surface en verre poli translucide (flou optique, reflet spéculaire supérieur
/// et léger rebond lumineux inférieur) conçue pour dominer sur un fond noir OLED.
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
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _ScrollLightDispersionPainter(
                            physics: ScrollLightPhysics.instance,
                            borderRadius: borderRadius,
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

/// Peint la dispersion lumineuse optique et le reflet spéculaire étiré
/// qui suivent le défilement à travers le verre poli transparent.
/// Zéro rebuild widget : redessiné uniquement via `repaint: physics`.
class _ScrollLightDispersionPainter extends CustomPainter {
  final ScrollLightPhysics physics;
  final double borderRadius;

  _ScrollLightDispersionPainter({
    required this.physics,
    required this.borderRadius,
  }) : super(repaint: physics);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final shift = physics.shimmerShift; // [-0.92 .. +0.92]
    final stretch = physics.stretch; // [0.0 .. 1.0]
    final dir = physics.direction; // -1 ou +1

    final centerX = size.width * (0.5 + shift * 0.42);
    // Étirement optique proportionnel à la vitesse de défilement
    final beamHalfWidth = size.width * (0.20 + stretch * 0.28);
    final skew = dir * (size.height * (0.14 + stretch * 0.26));

    // 1. Faisceau oblique diffus traversant l'épaisseur du verre transparent
    final bodyRect = Offset.zero & size;
    final beamPath = Path()
      ..moveTo(centerX - beamHalfWidth + skew, 0)
      ..lineTo(centerX + beamHalfWidth + skew, 0)
      ..lineTo(centerX + beamHalfWidth - skew, size.height)
      ..lineTo(centerX - beamHalfWidth - skew, size.height)
      ..close();

    final beamPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment(shift - 0.55 - stretch * 0.25, -0.6),
        end: Alignment(shift + 0.55 + stretch * 0.25, 0.8),
        colors: [
          Colors.transparent,
          Colors.white.withValues(alpha: 0.055 + stretch * 0.065),
          Colors.white.withValues(alpha: 0.015 + stretch * 0.025),
          Colors.transparent,
        ],
        stops: const [0.0, 0.42, 0.68, 1.0],
      ).createShader(bodyRect);
    canvas.drawPath(beamPath, beamPaint);

    // 2. Micro-dispersion chromatique (franges optiques froide/chaude ultra-fines)
    final dispersionAlpha = 0.032 + stretch * 0.058;
    final fringeSpread = 10.0 + stretch * 22.0;

    final cyanCenter = centerX - fringeSpread * dir;
    final cyanPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment(
          ((cyanCenter / size.width) * 2.0 - 1.0).clamp(-1.2, 1.2),
          -0.95,
        ),
        radius: 0.55 + stretch * 0.35,
        colors: [
          Color.fromRGBO(136, 232, 255, dispersionAlpha),
          const Color(0x0088E8FF),
        ],
      ).createShader(bodyRect);
    canvas.drawRect(bodyRect, cyanPaint);

    final warmCenter = centerX + fringeSpread * dir;
    final warmPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment(
          ((warmCenter / size.width) * 2.0 - 1.0).clamp(-1.2, 1.2),
          -0.95,
        ),
        radius: 0.50 + stretch * 0.32,
        colors: [
          Color.fromRGBO(255, 194, 218, dispersionAlpha * 0.85),
          const Color(0x00FFC2DA),
        ],
      ).createShader(bodyRect);
    canvas.drawRect(bodyRect, warmPaint);

    // 3. Arête spéculaire supérieure étirée et mobile le long du biseau poli
    final rimStartLimit = borderRadius * 0.65;
    final rimEndLimit = size.width - borderRadius * 0.65;
    if (rimEndLimit <= rimStartLimit) return;

    final rimHalfWidth =
        ((size.width * (0.24 + stretch * 0.24))).clamp(28.0, size.width * 0.48);
    final rimLeft = (centerX - rimHalfWidth).clamp(rimStartLimit, rimEndLimit);
    final rimRight = (centerX + rimHalfWidth).clamp(rimStartLimit, rimEndLimit);
    if (rimRight <= rimLeft) return;

    final rimRect = Rect.fromLTWH(rimLeft, 0.4, rimRight - rimLeft, 1.1);
    final rimPaint = Paint()
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round
      ..shader = LinearGradient(
        colors: [
          Colors.transparent,
          Color.fromRGBO(165, 236, 255, 0.35 + stretch * 0.28),
          Color.fromRGBO(255, 255, 255, 0.58 + stretch * 0.32),
          Color.fromRGBO(255, 206, 224, 0.28 + stretch * 0.24),
          Colors.transparent,
        ],
        stops: const [0.0, 0.28, 0.50, 0.74, 1.0],
      ).createShader(rimRect);

    canvas.drawLine(
      Offset(rimLeft, 0.9),
      Offset(rimRight, 0.9),
      rimPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ScrollLightDispersionPainter oldDelegate) {
    return oldDelegate.borderRadius != borderRadius ||
        oldDelegate.physics != physics;
  }
}
