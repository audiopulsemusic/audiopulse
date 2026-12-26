import 'package:flutter/material.dart';
import '../models/album.dart';
import '../theme/app_theme.dart';
import 'app_network_image.dart';

/// Carrousel horizontal unifié pour afficher albums, singles et playlists d'un artiste.
class AlbumHorizontalCarousel extends StatelessWidget {
  final List<Album> items;
  final ValueChanged<Album> onAlbumTap;

  const AlbumHorizontalCarousel({
    super.key,
    required this.items,
    required this.onAlbumTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 145,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, idx) {
          final album = items[idx];
          return InkWell(
            onTap: () => onAlbumTap(album),
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              width: 110,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppTheme.borderSubtle,
                            width: 0.8,
                          ),
                        ),
                        child: AppNetworkImage(
                          imageUrl: album.coverUrl,
                          width: 110,
                          height: 110,
                          borderRadius: 14,
                        ),
                      ),
                      if (album.tracksCount > 1)
                        Positioned(
                          bottom: 5,
                          right: 5,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xCC000000),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: AppTheme.borderLight,
                                width: 0.6,
                              ),
                            ),
                            child: Text(
                              '${album.tracksCount} pistes',
                              style: const TextStyle(
                                fontSize: 8,
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    album.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
