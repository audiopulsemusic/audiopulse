import 'package:flutter/material.dart';
import '../models/album.dart';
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
                      AppNetworkImage(
                        imageUrl: album.coverUrl,
                        width: 110,
                        height: 110,
                        borderRadius: 14,
                      ),
                      if (album.tracksCount > 1)
                        Positioned(
                          bottom: 4,
                          right: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.75),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${album.tracksCount} pistes',
                              style: const TextStyle(
                                fontSize: 8,
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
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
