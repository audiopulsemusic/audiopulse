import 'package:flutter/material.dart';

class AppTheme {
  static const Color background = Color(0xFF000000);
  static const Color surface = Color(0xFF000000);
  static const Color surfaceCard = Color(0x800E121B);
  static const Color surfaceElevated = Color(0xFF131826);
  static const Color surfaceSheet = Color(0xFF0B0F19);
  static const Color surfaceInput = Color(0xCC0E121B);
  static const Color surfaceToast = Color(0xFF1E293B);

  static const Color primaryPink = Color(0xFFEC4899);
  static const Color accentPurple = Color(0xFF8B5CF6);
  static const Color accentEmerald = Color(0xFF10B981);
  static const Color accentCyan = Color(0xFF06B6D4);
  static const Color accentBlue = Color(0xFF3B82F6);
  static const Color accentAmber = Color(0xFFF59E0B);
  static const Color accentRed = Color(0xFFEF4444);

  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF64748B);
  static const Color borderLight = Color(0x1AFFFFFF);
  static const Color borderMedium = Color(0x33FFFFFF);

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
          style: const TextStyle(fontSize: 12, color: Colors.white),
        ),
        backgroundColor: surfaceToast,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  static Color parseHexColor(String hexString, {Color fallback = primaryPink}) {
    try {
      final buffer = StringBuffer();
      if (hexString.length == 6 || hexString.length == 7) buffer.write('ff');
      buffer.write(hexString.replaceFirst('#', ''));
      return Color(int.parse(buffer.toString(), radix: 16));
    } catch (_) {
      return fallback;
    }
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
        width: 1,
      ),
      boxShadow: const [
        BoxShadow(
          color: Color(0x40000000),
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
        width: 1,
      ),
      boxShadow: const [
        BoxShadow(
          color: Color(0x80000000),
          blurRadius: 30,
          spreadRadius: 2,
          offset: Offset(0, 15),
        ),
      ],
    );
  }

  static ThemeData get darkTheme {
    return ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: background,
      primaryColor: primaryPink,
      colorScheme: const ColorScheme.dark(
        primary: primaryPink,
        secondary: accentPurple,
        surface: surface,
        onSurface: textPrimary,
      ),
      textTheme: ThemeData.dark().textTheme.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
      iconTheme: const IconThemeData(
        color: textSecondary,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceToast,
        contentTextStyle: const TextStyle(fontSize: 12, color: Colors.white),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      useMaterial3: true,
    );
  }
}
