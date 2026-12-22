import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../providers/audio_provider.dart';
import '../models/track.dart';
import '../models/album.dart';
import '../models/app_view.dart';
import '../models/artist.dart';
import '../theme/app_theme.dart';
import '../widgets/album_playlist_stage.dart';
import '../widgets/app_network_image.dart';
import '../widgets/track_tile.dart';
import '../widgets/view_hero_banner.dart';
import '../services/database_service.dart';
import '../services/audio_fetch_service.dart';
import '../services/fuzzy_matcher.dart';
import '../services/local_artwork_service.dart';

class _LibraryAlbumItem {
  final String id;
  final String title;
  final String artist;
  final String artistId;
  final String coverUrl;
  final String ambientColor;
  final String genre;
  final List<Track> tracks;

  _LibraryAlbumItem({
    required this.id,
    required this.title,
    required this.artist,
    this.artistId = '',
    required this.coverUrl,
    required this.ambientColor,
    required this.genre,
    required this.tracks,
  });

  Album toAlbum() => Album(
    id: id,
    title: title,
    artist: artist,
    artistId: artistId.isNotEmpty
        ? artistId
        : (tracks.firstOrNull?.artistId ?? ''),
    coverUrl: coverUrl,
    releaseYear: tracks.firstOrNull?.releaseYear ?? DateTime.now().year,
    tracksCount: tracks.length,
    genre: genre,
    ambientColor: ambientColor,
    tracks: tracks,
  );
}

class HomeView extends StatefulWidget {
  const HomeView({super.key});

  static int _librarySortBucket(String normalized) {
    if (normalized.isEmpty) return 3;
    final code = normalized.codeUnitAt(0);
    if (code >= 0x61 && code <= 0x7A) return 0; // a-z
    if (code >= 0x30 && code <= 0x39) return 1; // 0-9
    return 2; // #, ', (, etc.
  }

  /// Trie la bibliothèque dans l'ordre : Lettres (A..Z) -> Chiffres (0..9) -> Symboles (#, ', ...).
  @visibleForTesting
  static int compareLibraryLabels(String a, String b) {
    final normA = FuzzyMatcher.stripAccents(a.trim());
    final normB = FuzzyMatcher.stripAccents(b.trim());
    final bucketA = _librarySortBucket(normA);
    final bucketB = _librarySortBucket(normB);
    if (bucketA != bucketB) return bucketA.compareTo(bucketB);
    final cmp = normA.compareTo(normB);
    if (cmp != 0) return cmp;
    return a.toLowerCase().compareTo(b.toLowerCase());
  }

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  String _searchQuery = '';
  String _activeFilter = 'tracks'; // 'tracks', 'artists', 'albums'

  List<Track>? _lastAllTracks;
  String _lastComputedQuery = '';
  List<Track> _cachedFilteredTracks = const [];
  Map<String, ({String artistId, String avatarUrl, List<Track> tracks})>
      _cachedArtistGroups = const {};
  List<String> _cachedSortedArtistNames = const [];
  List<_LibraryAlbumItem> _cachedSortedAlbums = const [];

  void _ensureDerivedLibraryLists(List<Track> allTracks) {
    if (identical(allTracks, _lastAllTracks) &&
        _searchQuery == _lastComputedQuery) {
      return;
    }
    _lastAllTracks = allTracks;
    _lastComputedQuery = _searchQuery;

    final q = _searchQuery.toLowerCase().trim();
    final filteredTracks =
        allTracks.where((t) {
          return q.isEmpty ||
              t.title.toLowerCase().contains(q) ||
              t.artist.toLowerCase().contains(q) ||
              t.album.toLowerCase().contains(q);
        }).toList()..sort(
          (a, b) => HomeView.compareLibraryLabels(a.title, b.title),
        );

    final Map<String, ({String artistId, String avatarUrl, List<Track> tracks})>
    artistGroups = {};
    for (final t in filteredTracks) {
      final name = t.artist.trim().isNotEmpty
          ? t.artist.trim()
          : 'Artiste Inconnu';
      final avatar = t.artistAvatarUrl;
      if (!artistGroups.containsKey(name)) {
        artistGroups[name] = (
          artistId: t.artistId.trim(),
          avatarUrl: avatar,
          tracks: [t],
        );
      } else {
        artistGroups[name]!.tracks.add(t);
        if (artistGroups[name]!.avatarUrl.isEmpty && avatar.isNotEmpty) {
          artistGroups[name] = (
            artistId: artistGroups[name]!.artistId.isNotEmpty
                ? artistGroups[name]!.artistId
                : t.artistId.trim(),
            avatarUrl: avatar,
            tracks: artistGroups[name]!.tracks,
          );
        }
      }
    }
    final sortedArtistNames = artistGroups.keys.toList()
      ..sort(HomeView.compareLibraryLabels);

    final Map<String, _LibraryAlbumItem> albumGroups = {};
    for (final track in filteredTracks) {
      final isSingle =
          track.album.isEmpty ||
          track.album == 'Single' ||
          track.album == 'Streaming Web' ||
          track.album == 'Hi-Fi Audio';

      final groupKey = isSingle
          ? 'single_${track.id}'
          : '${track.artist.toLowerCase().trim()}___${track.album.toLowerCase().trim()}';
      final groupTitle = isSingle ? track.title : track.album;

      if (!albumGroups.containsKey(groupKey)) {
        albumGroups[groupKey] = _LibraryAlbumItem(
          id: track.albumId.isNotEmpty ? track.albumId : groupKey,
          title: groupTitle,
          artist: track.artist,
          artistId: track.artistId,
          coverUrl: track.effectiveCoverUrl,
          ambientColor: track.ambientColor,
          genre: isSingle ? 'Single' : 'Album',
          tracks: [track],
        );
      } else {
        final existingGroup = albumGroups[groupKey]!;
        existingGroup.tracks.add(track);
        if (!existingGroup.coverUrl.startsWith('/') &&
            track.localCoverPath != null &&
            track.localCoverPath!.isNotEmpty) {
          albumGroups[groupKey] = _LibraryAlbumItem(
            id: existingGroup.id,
            title: existingGroup.title,
            artist: existingGroup.artist,
            artistId: existingGroup.artistId,
            coverUrl: track.localCoverPath!,
            ambientColor: existingGroup.ambientColor,
            genre: existingGroup.genre,
            tracks: existingGroup.tracks,
          );
        }
      }
    }
    final sortedAlbums = albumGroups.values.toList()
      ..sort((a, b) => HomeView.compareLibraryLabels(a.title, b.title));

    _cachedFilteredTracks = filteredTracks;
    _cachedArtistGroups = artistGroups;
    _cachedSortedArtistNames = sortedArtistNames;
    _cachedSortedAlbums = sortedAlbums;
  }

  void _showAlbumBottomSheet(BuildContext context, _LibraryAlbumItem item) {
    AlbumPlaylistStage.showAsBottomSheet(
      context,
      localTracks: item.tracks,
      title: item.title,
      artist: item.artist,
      coverUrl: item.coverUrl,
      genre: item.genre,
      ambientColor: AppTheme.parseHexColor(item.ambientColor),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allTracks = context.select<AudioProvider, List<Track>>(
      (a) => a.allTracks,
    );

    _ensureDerivedLibraryLists(allTracks);
    final filteredTracks = _cachedFilteredTracks;
    final artistGroups = _cachedArtistGroups;
    final sortedArtistNames = _cachedSortedArtistNames;
    final sortedAlbums = _cachedSortedAlbums;

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 14)),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ViewHeroBanner(
                tagIcon: LucideIcons.library,
                tagLabel: 'BIBLIOTHÈQUE UNIFIÉE',
                title: 'Bibliothèque',
                subtitle: 'Vos musiques, artistes et albums sauvegardés et hors-ligne.',
                accentColor: AppTheme.accentEmerald,
                secondaryColor: AppTheme.accentCyan,
                trailing: Text(
                  '${allTracks.length} titres',
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppTheme.textSecondary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                decoration: BoxDecoration(
                  color: AppTheme.surfaceInput,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0x26FFFFFF)),
                ),
                child: TextField(
                  onChanged: (val) => setState(() => _searchQuery = val),
                  onSubmitted: (val) {
                    final q = val.trim();
                    if (q.isNotEmpty && filteredTracks.isEmpty) {
                      context.read<AudioProvider>().navigateToSearchWithQuery(q);
                    }
                  },
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 13, color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Rechercher dans votre bibliothèque...',
                    hintStyle: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textMuted,
                    ),
                    prefixIcon: const Icon(
                      LucideIcons.search,
                      size: 16,
                      color: AppTheme.accentEmerald,
                    ),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                onPressed: () {
                                  context.read<AudioProvider>().navigateToSearchWithQuery(_searchQuery);
                                },
                                tooltip: 'Rechercher dans le catalogue en ligne',
                                icon: const Icon(
                                  LucideIcons.globe,
                                  size: 16,
                                  color: AppTheme.primaryPink,
                                ),
                              ),
                              IconButton(
                                onPressed: () => setState(() => _searchQuery = ''),
                                tooltip: 'Effacer',
                                icon: const Icon(
                                  LucideIcons.x,
                                  size: 15,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                            ],
                          )
                        : null,
                    filled: false,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    border: InputBorder.none,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  _buildFilterChip(
                    label: 'Morceaux (${filteredTracks.length})',
                    icon: LucideIcons.eighth_notes,
                    keyName: 'tracks',
                  ),
                  const SizedBox(width: 8),
                  _buildFilterChip(
                    label: 'Artistes (${sortedArtistNames.length})',
                    icon: LucideIcons.user,
                    keyName: 'artists',
                  ),
                  const SizedBox(width: 8),
                  _buildFilterChip(
                    label: 'Albums (${sortedAlbums.length})',
                    icon: LucideIcons.disc,
                    keyName: 'albums',
                  ),
                ],
              ),
              const SizedBox(height: 18),
            ],
          ),
        ),
        if (filteredTracks.isEmpty)
          SliverToBoxAdapter(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              decoration: BoxDecoration(
                color: AppTheme.surfaceCard,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppTheme.borderLight),
              ),
              child: Center(
                child: Column(
                  children: [
                    Icon(
                      _searchQuery.isEmpty ? LucideIcons.eighth_note : LucideIcons.search_x,
                      size: 36,
                      color: _searchQuery.isEmpty
                          ? AppTheme.textMuted.withValues(alpha: 0.5)
                          : AppTheme.primaryPink.withValues(alpha: 0.8),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _searchQuery.isEmpty
                          ? 'Votre bibliothèque est vide pour le moment.'
                          : 'Ce morceau n\'existe pas dans votre base locale.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: _searchQuery.isEmpty ? FontWeight.normal : FontWeight.w600,
                        color: _searchQuery.isEmpty ? AppTheme.textMuted : Colors.white,
                      ),
                    ),
                    if (_searchQuery.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Rechercher "$_searchQuery" sur le catalogue en ligne pour l\'écouter ou l\'ajouter.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        onPressed: () {
                          context.read<AudioProvider>().navigateToSearchWithQuery(_searchQuery);
                        },
                        icon: const Icon(LucideIcons.search, size: 14),
                        label: Text(
                          'Rechercher "$_searchQuery" en ligne',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryPink,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          )
        else if (_activeFilter == 'tracks')
          ..._buildTracksSlivers(filteredTracks)
        else if (_activeFilter == 'artists')
          ..._buildArtistsSlivers(
            sortedArtistNames,
            artistGroups,
            filteredTracks,
          )
        else if (_activeFilter == 'albums')
          ..._buildAlbumsSlivers(sortedAlbums, filteredTracks),

        if (_searchQuery.isNotEmpty && filteredTracks.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: TextButton.icon(
                  onPressed: () {
                    context.read<AudioProvider>().navigateToSearchWithQuery(_searchQuery);
                  },
                  icon: const Icon(
                    LucideIcons.search,
                    size: 14,
                    color: AppTheme.primaryPink,
                  ),
                  label: Text(
                    'Rechercher "$_searchQuery" dans le catalogue en ligne',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryPink,
                    ),
                  ),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    backgroundColor: const Color(0x1AEC4899),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: Color(0x33EC4899)),
                    ),
                  ),
                ),
              ),
            ),
          ),

        SliverToBoxAdapter(
          child: SizedBox(
            height: AppTheme.bottomDockClearance(
              context,
              hasTrack: context.select<AudioProvider, bool>(
                (a) => a.currentTrack != null,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFilterChip({
    required String label,
    required IconData icon,
    required String keyName,
  }) {
    final isSelected = _activeFilter == keyName;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _activeFilter = keyName),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          decoration: BoxDecoration(
            color: isSelected
                ? const Color(0x3310B981)
                : const Color(0x1AFFFFFF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected
                  ? AppTheme.accentEmerald
                  : const Color(0x22FFFFFF),
              width: isSelected ? 1.2 : 0.8,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 13,
                color: isSelected ? AppTheme.accentEmerald : AppTheme.textMuted,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                    color: isSelected ? Colors.white : AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title, List<Track> tracksToPlay) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            Row(
              children: [
                IconButton(
                  onPressed: () {
                    if (tracksToPlay.isNotEmpty) {
                      context.read<AudioProvider>().playShuffledAfterCurrent(
                        tracksToPlay,
                      );
                    }
                  },
                  icon: const Icon(
                    LucideIcons.shuffle,
                    size: 16,
                    color: AppTheme.accentEmerald,
                  ),
                  tooltip: 'Lecture aléatoire',
                ),
                IconButton(
                  onPressed: () {
                    if (tracksToPlay.isNotEmpty) {
                      context.read<AudioProvider>().playTrack(
                        tracksToPlay.first,
                        tracksToPlay,
                      );
                    }
                  },
                  icon: const Icon(
                    LucideIcons.play,
                    size: 16,
                    color: AppTheme.primaryPink,
                  ),
                  tooltip: 'Tout lire',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildTracksSlivers(List<Track> tracks) {
    return [
      _buildSectionHeader(
        '${tracks.length} ${tracks.length > 1 ? "titres" : "titre"}',
        tracks,
      ),
      SliverList(
        delegate: SliverChildBuilderDelegate((context, idx) {
          if (idx.isOdd) return const SizedBox(height: 8);
          final trackIndex = idx ~/ 2;
          final track = tracks[trackIndex];
          return TrackTile(
            track: track,
            playlistContext: tracks,
            showDownloadButton: true,
          );
        }, childCount: tracks.isNotEmpty ? tracks.length * 2 - 1 : 0),
      ),
    ];
  }

  List<Widget> _buildArtistsSlivers(
    List<String> sortedArtistNames,
    Map<String, ({String artistId, String avatarUrl, List<Track> tracks})>
    artistGroups,
    List<Track> allFilteredTracks,
  ) {
    return [
      _buildSectionHeader(
        '${sortedArtistNames.length} ${sortedArtistNames.length > 1 ? "artistes" : "artiste"}',
        allFilteredTracks,
      ),
      SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, idx) {
            if (idx.isOdd) return const SizedBox(height: 10);
            final itemIndex = idx ~/ 2;
            final artistName = sortedArtistNames[itemIndex];
            final group = artistGroups[artistName]!;

            return Container(
              decoration: BoxDecoration(
                color: const Color(0x660E121B),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0x1FFFFFFF)),
              ),
              child: InkWell(
                onTap: () {
                  context.read<AudioProvider>().selectArtistAndNavigate(
                    Artist(
                      id: group.artistId.isNotEmpty
                          ? group.artistId
                          : 'lib_artist_${artistName.toLowerCase()}',
                      name: artistName,
                      avatarUrl: group.avatarUrl,
                      bannerUrl: '',
                      bio: '',
                      isFollowing: false,
                      tracks: group.tracks,
                    ),
                    libraryOnly: true,
                    returnView: AppView.home,
                  );
                },
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      _ArtistAvatarWidget(
                        key: ValueKey(
                          'lib_artist_${artistName.toLowerCase()}',
                        ),
                        artistName: artistName,
                        artistId: group.artistId,
                        initialAvatarUrl: group.avatarUrl,
                        size: 44,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              artistName,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${group.tracks.length} ${group.tracks.length > 1 ? "titres" : "titre"}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        LucideIcons.chevron_right,
                        size: 16,
                        color: AppTheme.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
          childCount: sortedArtistNames.isNotEmpty
              ? sortedArtistNames.length * 2 - 1
              : 0,
        ),
      ),
    ];
  }

  List<Widget> _buildAlbumsSlivers(
    List<_LibraryAlbumItem> sortedAlbums,
    List<Track> allFilteredTracks,
  ) {
    return [
      _buildSectionHeader(
        '${sortedAlbums.length} ${sortedAlbums.length > 1 ? "albums" : "album"}',
        allFilteredTracks,
      ),
      SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 1.0,
        ),
        delegate: SliverChildBuilderDelegate((context, idx) {
          final collection = sortedAlbums[idx];
          return _LibraryAlbumTile(
            collection: collection,
            onOpenBottomSheet: () => _showAlbumBottomSheet(context, collection),
          );
        }, childCount: sortedAlbums.length),
      ),
    ];
  }
}

class _LibraryAlbumTile extends StatelessWidget {
  final _LibraryAlbumItem collection;
  final VoidCallback onOpenBottomSheet;

  const _LibraryAlbumTile({
    required this.collection,
    required this.onOpenBottomSheet,
  });

  @override
  Widget build(BuildContext context) {
    final isCurrent = context.select<AudioProvider, bool>(
      (a) => collection.tracks.any((t) => t.id == a.currentTrack?.id),
    );
    final isPlaying = context.select<AudioProvider, bool>(
      (a) => isCurrent && a.isPlaying,
    );

    return InkWell(
      onTap: () {
        if (collection.tracks.length > 1) {
          onOpenBottomSheet();
        } else if (collection.tracks.isNotEmpty) {
          final audio = context.read<AudioProvider>();
          audio.playTrack(collection.tracks.first, audio.allTracks);
        }
      },
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          color: isCurrent ? const Color(0x33EC4899) : const Color(0x800E121B),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isCurrent
                ? AppTheme.primaryPink.withValues(alpha: 0.6)
                : const Color(0x1AFFFFFF),
          ),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AppNetworkImage(
                  imageUrl: collection.coverUrl,
                  fit: BoxFit.cover,
                  borderRadius: 16,
                ),
              ),
            ),
            Positioned.fill(
              child: Container(
                decoration: const BoxDecoration(
                  borderRadius: BorderRadius.all(Radius.circular(16)),
                  gradient: LinearGradient(
                    colors: [Colors.transparent, Color(0xCC000000)],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 8,
              left: 8,
              right: 8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    collection.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    '${collection.artist} • ${collection.tracks.length} ${collection.tracks.length > 1 ? "titres" : "titre"}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            if (isPlaying)
              const Positioned(
                top: 8,
                right: 8,
                child: CircleAvatar(
                  radius: 12,
                  backgroundColor: AppTheme.primaryPink,
                  child: Icon(
                    LucideIcons.volume_2,
                    size: 12,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ArtistAvatarWidget extends StatefulWidget {
  final String artistName;
  final String artistId;
  final String initialAvatarUrl;
  final double size;

  const _ArtistAvatarWidget({
    super.key,
    required this.artistName,
    required this.artistId,
    required this.initialAvatarUrl,
    this.size = 44,
  });

  @override
  State<_ArtistAvatarWidget> createState() => _ArtistAvatarWidgetState();
}

class _ArtistAvatarWidgetState extends State<_ArtistAvatarWidget> {
  static final Set<String> _inFlightArtistLookups = <String>{};
  String _avatarUrl = '';

  @override
  void initState() {
    super.initState();
    _avatarUrl = widget.initialAvatarUrl;
    _resolveAvatar();
  }

  @override
  void didUpdateWidget(_ArtistAvatarWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.artistName != oldWidget.artistName) {
      _avatarUrl = widget.initialAvatarUrl;
      _resolveAvatar();
    } else if (widget.initialAvatarUrl.isNotEmpty &&
        widget.initialAvatarUrl != _avatarUrl) {
      _avatarUrl = widget.initialAvatarUrl;
    } else if (_avatarUrl.isEmpty) {
      _resolveAvatar();
    }
  }

  Future<void> _resolveAvatar() async {
    final currentArtist = widget.artistName.trim();
    if (currentArtist.isEmpty) return;

    // 1. Check local SQLite artists table
    final existing = await DatabaseService.instance.findArtistByName(
      currentArtist,
    );
    if (existing != null && existing.avatarUrl.isNotEmpty) {
      // S'assure que l'avatar et la bannière déjà indexés sont bien persistés sur disque
      if (LocalArtworkService.instance.resolveLocalFileSync(existing.avatarUrl) == null) {
        unawaited(LocalArtworkService.instance.downloadArtwork(existing.avatarUrl));
      }
      if (existing.bannerUrl.isNotEmpty &&
          LocalArtworkService.instance.resolveLocalFileSync(existing.bannerUrl) == null) {
        unawaited(LocalArtworkService.instance.downloadArtwork(existing.bannerUrl));
      }
      if (mounted && widget.artistName.trim() == currentArtist) {
        setState(() => _avatarUrl = existing.avatarUrl);
      }
      return;
    }

    // 2. Fallback: si l'artiste d'un morceau téléchargé n'a pas encore d'avatar en base,
    // on le récupère une seule fois en arrière-plan, on met en cache local l'image
    // et la bannière, puis on persiste dans SQLite.
    final lookupKey = currentArtist.toLowerCase();
    if (!_inFlightArtistLookups.add(lookupKey)) return;
    try {
      final details = await AudioFetchService.instance.getArtistChannelDetails(
        currentArtist,
      );
      if (details != null && details.logoUrl.isNotEmpty) {
        unawaited(LocalArtworkService.instance.downloadArtwork(details.logoUrl));
        if (details.bannerUrl.isNotEmpty) {
          unawaited(LocalArtworkService.instance.downloadArtwork(details.bannerUrl));
        }
        await DatabaseService.instance.saveArtistIndex(
          currentArtist,
          avatarUrl: details.logoUrl,
          bannerUrl: details.bannerUrl,
        );
        if (mounted && widget.artistName.trim() == currentArtist) {
          setState(() => _avatarUrl = details.logoUrl);
        }
      }
    } catch (_) {
    } finally {
      _inFlightArtistLookups.remove(lookupKey);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_avatarUrl.isNotEmpty) {
      return AppNetworkImage(
        imageUrl: _avatarUrl,
        width: widget.size,
        height: widget.size,
        borderRadius: widget.size / 2,
      );
    }

    return Container(
      width: widget.size,
      height: widget.size,
      decoration: const BoxDecoration(
        color: Color(0x33EC4899),
        shape: BoxShape.circle,
      ),
      child: Icon(
        LucideIcons.user,
        size: widget.size * 0.45,
        color: AppTheme.primaryPink,
      ),
    );
  }
}
