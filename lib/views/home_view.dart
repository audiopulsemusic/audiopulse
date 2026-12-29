import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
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
import '../widgets/glass_surface.dart';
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
  Map<String, String> _cachedArtistAvatars = const {};
  bool _artistAvatarsLoaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadArtistAvatars());
  }

  Future<void> _loadArtistAvatars() async {
    final avatars = await DatabaseService.instance.getAllArtistAvatars();
    if (!mounted) return;
    setState(() {
      _cachedArtistAvatars = avatars;
      _artistAvatarsLoaded = true;
    });
  }

  String _lookupCachedAvatar(String artistName, String trackAvatarUrl) {
    if (trackAvatarUrl.isNotEmpty) return trackAvatarUrl;
    final lower = artistName.trim().toLowerCase();
    final direct = _cachedArtistAvatars[lower];
    if (direct != null && direct.isNotEmpty) return direct;
    final normalized = FuzzyMatcher.normalize(artistName);
    return _cachedArtistAvatars[normalized] ?? '';
  }

  void _recordResolvedAvatar(String artistName, String avatarUrl) {
    if (avatarUrl.isEmpty) return;
    final next = Map<String, String>.from(_cachedArtistAvatars);
    next[artistName.trim().toLowerCase()] = avatarUrl;
    final normalized = FuzzyMatcher.normalize(artistName);
    if (normalized.isNotEmpty) next[normalized] = avatarUrl;
    _cachedArtistAvatars = next;
  }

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
                subtitle: kIsWeb
                    ? 'Vos musiques, artistes et albums sauvegardés.'
                    : 'Vos musiques, artistes et albums sauvegardés et hors-ligne.',
                trailing: Text(
                  '${allTracks.length} titres',
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppTheme.textSilver,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              GlassSurface(
                borderRadius: 999,
                blurSigma: 16,
                color: const Color(0x2E050507),
                borderColor: const Color(0x38FFFFFF),
                borderWidth: 0.9,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x88000000),
                    blurRadius: 16,
                    offset: Offset(0, 6),
                  ),
                ],
                child: TextField(
                  onChanged: (val) => setState(() => _searchQuery = val),
                  onSubmitted: (val) {
                    final q = val.trim();
                    if (q.isNotEmpty && filteredTracks.isEmpty) {
                      context.read<AudioProvider>().navigateToSearchWithQuery(q);
                    }
                  },
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Rechercher dans votre bibliothèque...',
                    hintStyle: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textMuted,
                    ),
                    prefixIcon: const Icon(
                      LucideIcons.search,
                      size: 16,
                      color: AppTheme.textSilver,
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
                                  color: AppTheme.textPrimary,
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
                  const SizedBox(width: 8),
                  _buildCircularGlassActionButton(
                    icon: LucideIcons.shuffle,
                    tooltip: 'Lecture aléatoire',
                    isActive: false,
                    enabled: filteredTracks.isNotEmpty,
                    onTap: () {
                      context.read<AudioProvider>().playShuffledAfterCurrent(
                        filteredTracks,
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                  _buildCircularGlassActionButton(
                    icon: LucideIcons.play,
                    tooltip: 'Tout lire',
                    isActive: true,
                    enabled: filteredTracks.isNotEmpty,
                    onTap: () {
                      context.read<AudioProvider>().playTrack(
                        filteredTracks.first,
                        filteredTracks,
                      );
                    },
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
                          : AppTheme.textSilver,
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
                        style: AppTheme.primaryCtaStyle(
                          borderRadius: 14,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 11,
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
                    color: AppTheme.textPrimary,
                  ),
                  label: Text(
                    'Rechercher "$_searchQuery" dans le catalogue en ligne',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                    backgroundColor: const Color(0x14FFFFFF),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AppTheme.borderMedium, width: 0.8),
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
        child: GlassSurface(
          borderRadius: 999,
          blurSigma: 16,
          color: isSelected ? const Color(0x28FFFFFF) : const Color(0x2E050507),
          borderColor:
              isSelected ? const Color(0x5CFFFFFF) : const Color(0x38FFFFFF),
          borderWidth: isSelected ? 1.0 : 0.9,
          boxShadow: const [
            BoxShadow(
              color: Color(0x88000000),
              blurRadius: 16,
              offset: Offset(0, 6),
            ),
          ],
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 13,
                color: isSelected ? AppTheme.textPrimary : AppTheme.textSilver,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected ? AppTheme.textPrimary : AppTheme.textSilver,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCircularGlassActionButton({
    required IconData icon,
    required String tooltip,
    required bool isActive,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.38,
        child: SizedBox(
          width: 38,
          height: 38,
          child: GlassSurface(
            borderRadius: 999,
            blurSigma: 16,
            color: isActive ? const Color(0x28FFFFFF) : const Color(0x2E050507),
            borderColor:
                isActive ? const Color(0x5CFFFFFF) : const Color(0x38FFFFFF),
            borderWidth: isActive ? 1.0 : 0.9,
            boxShadow: const [
              BoxShadow(
                color: Color(0x88000000),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ],
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              child: InkWell(
                onTap: enabled ? onTap : null,
                customBorder: const CircleBorder(),
                child: Center(
                  child: Icon(
                    icon,
                    size: 15,
                    color: isActive ? AppTheme.textPrimary : AppTheme.textSilver,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTracksSlivers(List<Track> tracks) {
    return [
      _buildSectionHeader(
        '${tracks.length} ${tracks.length > 1 ? "titres" : "titre"}',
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
      ),
      SliverFixedExtentList(
        itemExtent: 76.0,
        delegate: SliverChildBuilderDelegate(
          (context, itemIndex) {
            final artistName = sortedArtistNames[itemIndex];
            final group = artistGroups[artistName]!;
            final resolvedAvatarUrl =
                _lookupCachedAvatar(artistName, group.avatarUrl);

            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                decoration: AppTheme.polishedGlassPill(
                  borderRadius: 16,
                  borderColor: AppTheme.borderLight,
                ),
                child: InkWell(
                  onTap: () {
                    context.read<AudioProvider>().selectArtistAndNavigate(
                      Artist(
                        id: group.artistId.isNotEmpty
                            ? group.artistId
                            : 'lib_artist_${artistName.toLowerCase()}',
                        name: artistName,
                        avatarUrl: resolvedAvatarUrl,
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
                          initialAvatarUrl: resolvedAvatarUrl,
                          avatarsLoaded: _artistAvatarsLoaded,
                          onAvatarResolved: (url) =>
                              _recordResolvedAvatar(artistName, url),
                          size: 44,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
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
              ),
            );
          },
          childCount: sortedArtistNames.length,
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
          color: isCurrent ? AppTheme.surfaceActive : AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isCurrent ? AppTheme.borderSpecular : AppTheme.borderLight,
            width: isCurrent ? 1.1 : 0.8,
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
                  backgroundColor: AppTheme.accentPure,
                  child: Icon(
                    LucideIcons.volume_2,
                    size: 12,
                    color: AppTheme.inkInverse,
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
  final bool avatarsLoaded;
  final ValueChanged<String> onAvatarResolved;
  final double size;

  const _ArtistAvatarWidget({
    super.key,
    required this.artistName,
    required this.artistId,
    required this.initialAvatarUrl,
    required this.avatarsLoaded,
    required this.onAvatarResolved,
    this.size = 44,
  });

  @override
  State<_ArtistAvatarWidget> createState() => _ArtistAvatarWidgetState();
}

class _ArtistAvatarWidgetState extends State<_ArtistAvatarWidget> {
  static final Set<String> _inFlightArtistLookups = <String>{};
  static final Set<String> _missedArtistLookups = <String>{};
  static const int _maxConcurrentLookups = 2;
  String _avatarUrl = '';

  @override
  void initState() {
    super.initState();
    _avatarUrl = widget.initialAvatarUrl;
    _maybeFetchMissingAvatar();
  }

  @override
  void didUpdateWidget(_ArtistAvatarWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.artistName != oldWidget.artistName) {
      _avatarUrl = widget.initialAvatarUrl;
      _maybeFetchMissingAvatar();
    } else if (widget.initialAvatarUrl.isNotEmpty &&
        widget.initialAvatarUrl != _avatarUrl) {
      _avatarUrl = widget.initialAvatarUrl;
    } else if (_avatarUrl.isEmpty &&
        widget.avatarsLoaded &&
        !oldWidget.avatarsLoaded) {
      _maybeFetchMissingAvatar();
    }
  }

  Future<void> _maybeFetchMissingAvatar() async {
    if (_avatarUrl.isNotEmpty || !widget.avatarsLoaded) return;
    final currentArtist = widget.artistName.trim();
    if (currentArtist.isEmpty || currentArtist == 'Artiste Inconnu') return;

    final lookupKey = currentArtist.toLowerCase();
    // Évite toute tempête CPU/réseau/parsing JSON pendant un scroll rapide
    if (_missedArtistLookups.contains(lookupKey) ||
        _inFlightArtistLookups.contains(lookupKey) ||
        _inFlightArtistLookups.length >= _maxConcurrentLookups) {
      return;
    }

    _inFlightArtistLookups.add(lookupKey);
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
        widget.onAvatarResolved(details.logoUrl);
        if (mounted && widget.artistName.trim() == currentArtist) {
          setState(() => _avatarUrl = details.logoUrl);
        }
      } else {
        _missedArtistLookups.add(lookupKey);
      }
    } catch (_) {
      _missedArtistLookups.add(lookupKey);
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
      decoration: BoxDecoration(
        color: const Color(0x16FFFFFF),
        shape: BoxShape.circle,
        border: Border.all(color: AppTheme.borderLight, width: 0.8),
      ),
      child: Icon(
        LucideIcons.user,
        size: widget.size * 0.45,
        color: AppTheme.textSilver,
      ),
    );
  }
}
