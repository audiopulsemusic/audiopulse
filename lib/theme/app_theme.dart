import 'package:flutter/material.dart';
import 'matte_grain_texture.dart';

class AppTheme {
  // === Surfaces Noir Absolu & Obsidienne (OLED) ===
  static const Color background = Color(0xFF000000);
  static const Color surface = Color(0xFF000000);
  static const Color surfaceCard = Color(0x0DFFFFFF);
  static const Color surfaceCardHover = Color(0x14FFFFFF);
  static const Color surfaceActive = Color(0x1AFFFFFF);
  static const Color surfaceElevated = Color(0xFF0D0D0F);
  static const Color surfaceSheet = Color(0xF508080A);
  static const Color surfaceGlassDock = Color(0xCC0A0A0C);
  static const Color surfaceInput = Color(0x10FFFFFF);
  static const Color surfaceToast = Color(0xFF161618);

  // === Palette Monochrome Black Card (Blanc / Platine / Titane / Graphite) ===
  static const Color accentPure = Color(0xFFFFFFFF);
  static const Color inkInverse = Color(0xFF000000);
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSilver = Color(0xFFE4E4E7);
  static const Color textSecondary = Color(0xFFA1A1AA);
  static const Color textMuted = Color(0xFF71717A);

  // === Unique Accent Sémantique : Rouge Carmin Mat (Actions Destructrices) ===
  static const Color accentDestructive = Color(0xFFE5484D);
  static const Color accentDestructiveSoft = Color(0xFFF26D71);
  static const Color accentDestructiveBg = Color(0x1AE5484D);
  static const Color accentDestructiveBorder = Color(0x47E5484D);

  // === Bordures Capillaires Spéculaires (Hairline Rims) ===
  static const Color borderSubtle = Color(0x12FFFFFF);
  static const Color borderLight = Color(0x1EFFFFFF);
  static const Color borderMedium = Color(0x33FFFFFF);
  static const Color borderSpecular = Color(0x52FFFFFF);

  // === Alias de compatibilité (mappés vers la gamme Black Card) ===
  static const Color primaryPink = accentPure;
  static const Color accentPurple = textSilver;
  static const Color accentEmerald = Color(0xFFD4D4D8);
  static const Color accentCyan = textSilver;
  static const Color accentBlue = textSecondary;
  static const Color accentAmber = textSecondary;
  static const Color accentRed = accentDestructive;

  static String formatDuration(int totalSeconds) {
    if (totalSeconds <= 0) return '0:00';
    final mins = totalSeconds ~/ 60;
    final secs = totalSeconds % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  /// Hauteur de dégagement sous les listes défilables pour laisser respirer le contenu
  /// au-dessus du dock flottant (`BottomNavBar` + `MiniPlayer` éventuel + `SafeArea`).
  static double bottomDockClearance(
    BuildContext context, {
    required bool hasTrack,
  }) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return (hasTrack ? 176.0 : 108.0) + safeBottom;
  }

  static void showToast(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: textPrimary,
            letterSpacing: -0.1,
          ),
        ),
        backgroundColor: surfaceToast,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: borderLight, width: 0.8),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  static Color parseHexColor(
    String hexString, {
    Color fallback = textSilver,
  }) {
    try {
      final buffer = StringBuffer();
      if (hexString.length == 6 || hexString.length == 7) buffer.write('ff');
      buffer.write(hexString.replaceFirst('#', ''));
      return Color(int.parse(buffer.toString(), radix: 16));
    } catch (_) {
      return fallback;
    }
  }

  /// Tempère une couleur extraite pour lui donner la densité sourde et minérale
  /// d'un verre sablé mat teinté dans la masse (sans saturation fluo ni effet gel).
  static Color toMatteMineralColor(Color raw) {
    final hsl = HSLColor.fromColor(raw);
    if (hsl.saturation < 0.08) {
      return hsl
          .withSaturation(0.04)
          .withLightness(hsl.lightness.clamp(0.42, 0.56))
          .toColor();
    }
    return hsl
        .withSaturation((hsl.saturation * 0.72).clamp(0.22, 0.54))
        .withLightness(hsl.lightness.clamp(0.38, 0.54))
        .toColor();
  }

  /// Décoration « Verre mat avec rugosité » réservée exclusivement aux listes
  /// de morceaux (`TrackTile` et concurrents ghost). Au repos : verre sablé
  /// mat neutre ; en lecture : infusé dans la masse avec [accentColor].
  static BoxDecoration matteRoughGlassDecoration({
    double borderRadius = 18,
    bool isActive = false,
    Color? borderColor,
    Color? accentColor,
  }) {
    if (isActive && accentColor != null) {
      final mineral = toMatteMineralColor(accentColor);
      // Masse minérale mate polie : infusion dense dans une base graphite sèche
      // avec une diffusion satinée diagonale discrète (sans reflet plastique ni gel).
      final topLeftMatte =
          Color.lerp(const Color(0xFF1F1F25), mineral, 0.48)!;
      final satinMid = Color.lerp(
        Color.lerp(const Color(0xFF18181D), mineral, 0.39)!,
        Colors.white,
        0.05,
      )!;
      final midBodyMatte =
          Color.lerp(const Color(0xFF121216), mineral, 0.34)!;
      final bottomRightMatte =
          Color.lerp(const Color(0xFF0C0C0F), mineral, 0.27)!;
      final dryRim =
          Color.lerp(const Color(0xFF34343D), mineral, 0.56)!;

      return BoxDecoration(
        gradient: LinearGradient(
          begin: const Alignment(-0.85, -1.0),
          end: const Alignment(0.85, 1.0),
          colors: [
            topLeftMatte.withValues(alpha: 0.95),
            satinMid.withValues(alpha: 0.95),
            midBodyMatte.withValues(alpha: 0.96),
            bottomRightMatte.withValues(alpha: 0.97),
          ],
          stops: const [0.0, 0.32, 0.62, 1.0],
        ),
        image: DecorationImage(
          image: MatteGrainTexture.activeGrain,
          repeat: ImageRepeat.repeat,
          scale: 2.5,
          filterQuality: FilterQuality.none,
        ),
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: borderColor ?? dryRim.withValues(alpha: 0.62),
          width: 1.0,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x8C000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      );
    }

    return BoxDecoration(
      gradient: LinearGradient(
        begin: const Alignment(-0.75, -1.0),
        end: const Alignment(0.75, 1.0),
        colors: isActive
            ? const [
                Color(0xFF202025),
                Color(0xFF16161A),
                Color(0xFF121216),
              ]
            : const [
                Color(0xFF151519),
                Color(0xFF0F0F12),
                Color(0xFF0B0B0E),
              ],
        stops: const [0.0, 0.55, 1.0],
      ),
      image: DecorationImage(
        image: MatteGrainTexture.subtleGrain,
        repeat: ImageRepeat.repeat,
        scale: 2.5,
        filterQuality: FilterQuality.none,
      ),
      borderRadius: BorderRadius.circular(borderRadius),
      border: Border.all(
        color: borderColor ??
            (isActive ? const Color(0x42FFFFFF) : const Color(0x22FFFFFF)),
        width: isActive ? 1.0 : 0.85,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isActive ? 0.5 : 0.35),
          blurRadius: 10,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  /// Décoration « Verre poli transparent » (alignée sur le dock du lecteur en
  /// mode non plein écran : surface lisse sans grain, voile sombre translucide
  /// et reflet spéculaire cristallin).
  static BoxDecoration polishedGlassPill({
    double borderRadius = 999,
    bool isActive = false,
    bool highContrastActive = false,
    Color? borderColor,
  }) {
    if (isActive && highContrastActive) {
      return BoxDecoration(
        color: accentPure,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor ?? accentPure, width: 0.9),
        boxShadow: const [
          BoxShadow(
            color: Color(0x38FFFFFF),
            blurRadius: 14,
            offset: Offset(0, 2),
          ),
        ],
      );
    }

    return BoxDecoration(
      color: const Color(0x2E050507),
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isActive
            ? const [
                Color(0x38FFFFFF),
                Color(0x18FFFFFF),
                Color(0x0CFFFFFF),
                Color(0x20FFFFFF),
              ]
            : const [
                Color(0x24FFFFFF),
                Color(0x0DFFFFFF),
                Color(0x05FFFFFF),
                Color(0x14FFFFFF),
              ],
        stops: const [0.0, 0.28, 0.72, 1.0],
      ),
      borderRadius: BorderRadius.circular(borderRadius),
      border: Border.all(
        color: borderColor ??
            (isActive ? const Color(0x4DFFFFFF) : const Color(0x33FFFFFF)),
        width: isActive ? 1.0 : 0.9,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isActive ? 0.55 : 0.42),
          blurRadius: 16,
          offset: const Offset(0, 5),
        ),
      ],
    );
  }

  /// Décoration carte « Black Card » : verre fumé obsidienne poli et bordure capillaire.
  static BoxDecoration blackCardDecoration({
    double borderRadius = 20,
    bool isActive = false,
    bool elevated = false,
    Color? borderColor,
  }) {
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: elevated
            ? const [Color(0xFF17171B), Color(0xFF09090B), Color(0xFF0E0E11)]
            : isActive
                ? const [Color(0x24FFFFFF), Color(0x0EFFFFFF), Color(0x16FFFFFF)]
                : const [Color(0x16FFFFFF), Color(0x07FFFFFF), Color(0x0BFFFFFF)],
        stops: const [0.0, 0.55, 1.0],
      ),
      borderRadius: BorderRadius.circular(borderRadius),
      border: Border.all(
        color: borderColor ?? (isActive ? borderSpecular : const Color(0x24FFFFFF)),
        width: isActive ? 1.0 : 0.85,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: elevated ? 0.72 : 0.42),
          blurRadius: elevated ? 26 : 16,
          offset: Offset(0, elevated ? 10 : 6),
        ),
      ],
    );
  }

  /// Style de bouton primaire à contraste radical (Blanc pur / Encre noire).
  static ButtonStyle primaryCtaStyle({
    double borderRadius = 14,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 12,
    ),
    Size? minimumSize,
  }) {
    return ElevatedButton.styleFrom(
      backgroundColor: accentPure,
      foregroundColor: inkInverse,
      disabledBackgroundColor: const Color(0x26FFFFFF),
      disabledForegroundColor: textMuted,
      elevation: 0,
      shadowColor: Colors.transparent,
      padding: padding,
      minimumSize: minimumSize,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
      ),
    );
  }

  /// Style de bouton secondaire en verre fumé translucide.
  static ButtonStyle glassOutlinedStyle({
    double borderRadius = 14,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 12,
    ),
    Size? minimumSize,
    Color foregroundColor = textPrimary,
    Color borderColor = borderMedium,
  }) {
    return OutlinedButton.styleFrom(
      backgroundColor: const Color(0x0DFFFFFF),
      foregroundColor: foregroundColor,
      disabledForegroundColor: textMuted,
      side: BorderSide(color: borderColor, width: 0.9),
      padding: padding,
      minimumSize: minimumSize,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
      ),
    );
  }

  /// Style de bouton destructeur (Rouge carmin mat maîtrisé).
  static ButtonStyle destructiveButtonStyle({
    double borderRadius = 12,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 14,
      vertical: 8,
    ),
    bool solid = false,
  }) {
    return ElevatedButton.styleFrom(
      backgroundColor: solid ? accentDestructive : accentDestructiveBg,
      foregroundColor: solid ? textPrimary : accentDestructiveSoft,
      elevation: 0,
      shadowColor: Colors.transparent,
      padding: padding,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        side: BorderSide(
          color: solid ? accentDestructive : accentDestructiveBorder,
          width: 0.9,
        ),
      ),
    );
  }

  static BoxDecoration glassPanel({
    double borderRadius = 16,
    Color? borderColor,
    Color? fillColor,
  }) {
    return BoxDecoration(
      color: fillColor ?? surfaceCard,
      borderRadius: BorderRadius.circular(borderRadius),
      border: Border.all(
        color: borderColor ?? borderLight,
        width: 0.9,
      ),
      boxShadow: const [
        BoxShadow(
          color: Color(0x4D000000),
          blurRadius: 20,
          offset: Offset(0, 10),
        ),
      ],
    );
  }

  static BoxDecoration glassPanelElevated({
    double borderRadius = 24,
    Color? borderColor,
  }) {
    return BoxDecoration(
      color: surfaceElevated,
      borderRadius: BorderRadius.circular(borderRadius),
      border: Border.all(
        color: borderColor ?? borderMedium,
        width: 0.9,
      ),
      boxShadow: const [
        BoxShadow(
          color: Color(0x99000000),
          blurRadius: 30,
          spreadRadius: 1,
          offset: Offset(0, 14),
        ),
      ],
    );
  }

  static ThemeData get darkTheme {
    return ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: background,
      primaryColor: accentPure,
      colorScheme: const ColorScheme.dark(
        primary: accentPure,
        onPrimary: inkInverse,
        secondary: textSilver,
        onSecondary: inkInverse,
        surface: surface,
        onSurface: textPrimary,
        error: accentDestructive,
        onError: textPrimary,
      ),
      textTheme: ThemeData.dark().textTheme.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
      iconTheme: const IconThemeData(
        color: textSecondary,
      ),
      dividerTheme: const DividerThemeData(
        color: borderSubtle,
        thickness: 1,
        space: 1,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: accentPure,
        linearTrackColor: borderSubtle,
        circularTrackColor: borderSubtle,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return inkInverse;
          return textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return accentPure;
          return const Color(0x1FFFFFFF);
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.transparent;
          return borderLight;
        }),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: borderLight, width: 0.9),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surfaceSheet,
        modalBackgroundColor: surfaceSheet,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceToast,
        contentTextStyle: const TextStyle(fontSize: 12, color: textPrimary),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: borderLight, width: 0.8),
        ),
      ),
      useMaterial3: true,
    );
  }
}
