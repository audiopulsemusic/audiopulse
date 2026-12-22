import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../services/local_artwork_service.dart';

class AppNetworkImage extends StatelessWidget {
  final String imageUrl;
  final double? width;
  final double? height;
  final double borderRadius;
  final BoxFit fit;
  final Widget? fallbackIcon;

  const AppNetworkImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.borderRadius = 8.0,
    this.fit = BoxFit.cover,
    this.fallbackIcon,
  });

  Widget _buildFallback() {
    return Container(
      width: width,
      height: height,
      color: const Color(0xFF131720), // Fond très sombre pour le côté fantôme
      child: Center(
        child: fallbackIcon ??
            const Icon(
              LucideIcons.eighth_notes,
              color: Color(0x40FFFFFF), // Blanc très transparent (mode fantôme)
              size: 24,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cleanUrl = imageUrl.trim();

    if (cleanUrl.isEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: _buildFallback(),
      );
    }

    // Détermination d'UNE seule dimension de cache mémoire pour préserver le ratio
    // naturel de l'image : passer à la fois cacheWidth ET cacheHeight force
    // ResizeImage à étirer/écraser les pochettes non carrées (16:9, 4:3, portrait)
    // avant que BoxFit.cover puisse effectuer un zoom/recadrage centré.
    final int? calculatedCacheHeight =
        height != null ? (height! * 2.0).round().clamp(64, 1024) : null;
    final int? calculatedCacheWidth = (calculatedCacheHeight == null && width != null)
        ? (width! * 2.0).round().clamp(64, 1024)
        : null;

    // 1. Priorité absolue au fichier local sur disque (chemin direct ou URL déjà mise en cache local)
    final localFile = LocalArtworkService.instance.resolveLocalFileSync(cleanUrl);
    if (localFile != null) {
      final isLocalYoutubeLetterboxed = fit == BoxFit.cover &&
          LocalArtworkService.isYoutubeLetterboxed(cleanUrl, localPath: localFile.path);
      Widget localWidget = Image.file(
        localFile,
        width: width,
        height: height,
        fit: fit,
        cacheWidth: calculatedCacheWidth,
        cacheHeight: calculatedCacheHeight,
        errorBuilder: (_, _, _) => _buildFallback(),
      );
      if (isLocalYoutubeLetterboxed) {
        localWidget = Transform.scale(
          scale: 1.334,
          child: localWidget,
        );
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: localWidget,
      );
    }

    // Si un chemin de fichier local est introuvable sur disque, afficher directement le fallback
    if (cleanUrl.startsWith('/') || cleanUrl.startsWith('file://')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: _buildFallback(),
      );
    }

    // 2. Normalisation réseau des URLs Google User Content / YouTube vers un ratio 1:1 HD carré
    final effectiveUrl = LocalArtworkService.normalizeArtworkUrl(cleanUrl);
    final isYoutubeLetterboxed = fit == BoxFit.cover &&
        LocalArtworkService.isYoutubeLetterboxed(effectiveUrl);

    Widget imageWidget = Image.network(
      effectiveUrl,
      width: width,
      height: height,
      fit: fit,
      cacheWidth: calculatedCacheWidth,
      cacheHeight: calculatedCacheHeight,
      errorBuilder: (context, error, stackTrace) => _buildFallback(),
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        return Container(
          width: width,
          height: height,
          color: const Color(0xFF0F172A),
        );
      },
    );

    // Zoom 1.334x centré pour éliminer les bandes noires horizontales et obtenir un carré 1:1 parfait
    if (isYoutubeLetterboxed) {
      imageWidget = Transform.scale(
        scale: 1.334,
        child: imageWidget,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: imageWidget,
    );
  }
}
