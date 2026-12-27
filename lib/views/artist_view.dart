import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../providers/audio_provider.dart';
import '../models/app_view.dart';
import '../models/artist.dart';
import '../models/album.dart';
import '../models/track.dart';
import '../services/audio_fetch_service.dart';
import '../services/database_service.dart';
import '../services/network/cancel_token.dart';
import '../theme/app_theme.dart';
import '../widgets/album_horizontal_carousel.dart';
import '../widgets/album_playlist_stage.dart';
import '../widgets/app_network_image.dart';
import '../widgets/track_tile.dart';

class ArtistView extends StatefulWidget {
  const ArtistView({super.key});

  @override
  State<ArtistView> createState() => _ArtistViewState();
}

class _ArtistViewState extends State<ArtistView> {
  Future<({String title, String logoUrl, String bannerUrl})?>? _detailsFuture;
  Future<({List<Album> releases, List<Album> playlists})>? _discographyFuture;
  Future<List<Track>>? _onlineTracksFuture;
  CancelToken? _requestToken;
  String? _loadedArtistKey;
  bool _showAllPopular = false;

  @override
  void dispose() {
    _requestToken?.cancel();
    _requestToken = null;
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final audio = context.read<AudioProvider>();
    if (_loadedArtistKey != null && audio.activeAppView != AppView.artist) {
      return;
    }
    final artist = audio.selectedArtist;
    final isLibraryOnly = audio.isArtistLibraryOnly;
    final artistKey = artist == null ? null : '${artist.id}|$isLibraryOnly';
    if (artist != null && artistKey != _loadedArtistKey) {
      _loadedArtistKey = artistKey;
      _showAllPopular = false;
      _loadArtistData(artist, isLibraryOnly: isLibraryOnly);
    }
  }

  void _loadArtistData(Artist artist, {required bool isLibraryOnly}) {
    _requestToken?.cancel();
    final token = CancelToken();
    _requestToken = token;

    if (isLibraryOnly) {
      _discographyFuture = null;
      _onlineTracksFuture = null;
      _detailsFuture = _loadLocalArtistDetails(artist);
      return;
    }

    _discographyFuture = AudioFetchService.instance
        .getArtistReleasesAndPlaylists(
          artist.name,
          artistId: artist.id,
          includePlaylists: false,
          cancelToken: token,
        )
        .catchError((_) => (releases: <Album>[], playlists: <Album>[]));

    // Réutilise en 0 requête supplémentaire l'avatar/bannière déjà extraits par
    // le /browse de la discographie (au lieu de lancer un second pipeline parallèle).
    _detailsFuture = _discographyFuture!
        .then((_) => token.isCancelled
            ? null
            : AudioFetchService.instance.getArtistChannelDetails(
                artist.name,
                artistId: artist.id,
                cancelToken: token,
              ))
        .catchError((_) => null);

    _onlineTracksFuture = artist.tracks.isEmpty
        ? AudioFetchService.instance
            .searchInnerTubeMusicTracks(artist.name, limit: 5, cancelToken: token)
            .catchError((_) => <Track>[])
        : null;

    // Indexer immédiatement l'artiste et ses sorties en base SQLite
    // uniquement si l'utilisateur est toujours sur la page artiste.
    _discographyFuture!.then((data) {
      if (token.isCancelled || !mounted) return;
      if (data.releases.isNotEmpty) {
        unawaited(DatabaseService.instance.saveAlbumsIndex(data.releases));
      }
      _detailsFuture?.then((details) {
        if (token.isCancelled || !mounted) return;
        unawaited(DatabaseService.instance.saveArtistIndex(
          artist.name,
          artistId: artist.id,
          topicChannelId: artist.topicChannelId,
          avatarUrl: details?.logoUrl ?? artist.avatarUrl,
        ));
      });
    });
  }

  Future<({String title, String logoUrl, String bannerUrl})?> _loadLocalArtistDetails(
    Artist artist,
  ) async {
    final cached = await DatabaseService.instance.findArtistByName(artist.name);
    var logoUrl = cached?.avatarUrl.isNotEmpty == true
        ? cached!.avatarUrl
        : artist.avatarUrl;
    final bannerUrl = cached?.bannerUrl.isNotEmpty == true
        ? cached!.bannerUrl
        : artist.bannerUrl;

    if (logoUrl.isEmpty) {
      for (final track in artist.tracks) {
        if (track.artistAvatarUrl.isNotEmpty) {
          logoUrl = track.artistAvatarUrl;
          break;
        }
      }
    }

    return (
      title: artist.name,
      logoUrl: logoUrl,
      bannerUrl: bannerUrl,
    );
  }

  List<Track> _resolveLibraryTracks(Artist artist, List<Track> allTracks) {
    final targetName = artist.name.trim().toLowerCase();
    final hasRealId =
        artist.id.trim().isNotEmpty && !artist.id.startsWith('lib_artist_');
    final matched = allTracks.where((t) {
      final tName = t.artist.trim().toLowerCase();
      if (targetName == 'artiste inconnu') {
        return tName.isEmpty || tName == 'artiste inconnu';
      }
      if (tName == targetName) return true;
      return hasRealId && t.artistId.trim() == artist.id.trim();
    }).toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

    if (matched.isNotEmpty) return matched;
    return List<Track>.from(artist.tracks);
  }

  Future<void> _playArtistShuffle(
    AudioProvider audio,
    Artist artist,
    List<Track> baseTracks,
    List<Album> releases, {
    required bool isLibraryOnly,
  }) async {
    final List<Track> allPlayableTracks = List<Track>.from(baseTracks);

    if (!isLibraryOnly && allPlayableTracks.isEmpty && releases.isNotEmpty) {
      try {
        final albumData = await AudioFetchService.instance.fetchAlbumDetailsAndTracks(
          Track(
            id: releases.first.id,
            title: releases.first.title,
            artist: artist.name,
            album: releases.first.title,
            duration: 120,
            coverUrl: releases.first.coverUrl,
            audioUrl: 'yt://${releases.first.id}',
            genre: 'Album',
          ),
        );
        allPlayableTracks.addAll(albumData.tracks);
      } catch (_) {}
    }

    if (allPlayableTracks.isNotEmpty) {
      await audio.playShuffledAfterCurrent(allPlayableTracks);
      if (mounted) {
        AppTheme.showToast(
          context,
          'Lecture aléatoire : ${artist.name} (${allPlayableTracks.length} titres)',
        );
      }
    }
  }

  void _showAlbumTracksBottomSheet(BuildContext context, Album album) {
    final matchTrack = Track(
      id: album.id,
      title: album.title,
      artist: album.artist,
      artistId: album.artistId,
      album: album.title,
      albumId: album.id,
      duration: 180,
      coverUrl: album.coverUrl,
      audioUrl: 'yt://${album.id}',
      genre: album.genre.isNotEmpty ? album.genre : 'Album',
      ambientColor: album.ambientColor,
    );

    AlbumPlaylistStage.showAsBottomSheet(
      context,
      matchTrack: matchTrack,
      title: album.title,
      artist: album.artist,
      coverUrl: album.coverUrl,
      genre: album.genre,
      ambientColor: AppTheme.parseHexColor(album.ambientColor),
    );
  }

  @override
  Widget build(BuildContext context) {
    final artist = context.select<AudioProvider, Artist?>((a) => a.selectedArtist);
    if (artist == null) {
      return const Center(child: Text('Aucun artiste sélectionné.', style: TextStyle(color: Colors.white)));
    }

    final isLibraryOnly =
        context.select<AudioProvider, bool>((a) => a.isArtistLibraryOnly);
    final returnView =
        context.select<AudioProvider, AppView>((a) => a.artistReturnView);
    final hasTrack = context.select<AudioProvider, bool>((a) => a.currentTrack != null);
    final allTracks = isLibraryOnly
        ? context.select<AudioProvider, List<Track>>((a) => a.allTracks)
        : const <Track>[];
    final libraryTracks = isLibraryOnly
        ? _resolveLibraryTracks(artist, allTracks)
        : const <Track>[];
    final backLabel = returnView == AppView.home
        ? 'Retour à la bibliothèque'
        : 'Retour à la recherche';

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 14)),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Bouton Retour
              InkWell(
            onTap: () => context.read<AudioProvider>().setActiveView(returnView),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(LucideIcons.arrow_left, color: Colors.white, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    backLabel,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 10),

          // Hero Banner Redesignée
          FutureBuilder<({String title, String logoUrl, String bannerUrl})?>(
            future: _detailsFuture,
            builder: (context, snapshot) {
              final details = snapshot.data;
              final avatarUrl = details?.logoUrl.isNotEmpty == true
                  ? details!.logoUrl
                  : artist.avatarUrl;
              final bannerUrl = details?.bannerUrl.isNotEmpty == true
                  ? details!.bannerUrl
                  : avatarUrl;
              final displayName = details?.title.isNotEmpty == true
                  ? details!.title
                  : artist.name;

              return Container(
                height: 200,
                width: double.infinity,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: AppTheme.borderLight, width: 0.9),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x99000000),
                      blurRadius: 24,
                      offset: Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Stack(
                    children: [
                      // Image d'arrière-plan
                      Positioned.fill(
                        child: bannerUrl.isNotEmpty
                            ? AppNetworkImage(
                                imageUrl: bannerUrl,
                                fit: BoxFit.cover,
                                borderRadius: 24,
                              )
                            : Container(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [Color(0xFF1A1A1E), Color(0xFF060607)],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                ),
                              ),
                      ),

                      // Overlay sombre avec dégradé noir pur
                      Positioned.fill(
                        child: Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Color(0xF5000000),
                                Color(0x8C000000),
                                Color(0x26000000),
                              ],
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              stops: [0.0, 0.58, 1.0],
                            ),
                          ),
                        ),
                      ),

                      // Contenu de la bannière : Avatar + Nom + Bouton Play
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: 16,
                        child: Row(
                          children: [
                            // Avatar
                            avatarUrl.isNotEmpty
                                ? Container(
                                    width: 56,
                                    height: 56,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(color: AppTheme.borderMedium, width: 1.5),
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(28),
                                      child: AppNetworkImage(
                                        imageUrl: avatarUrl,
                                        width: 56,
                                        height: 56,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  )
                                : Container(
                                    width: 56,
                                    height: 56,
                                    decoration: BoxDecoration(
                                      color: const Color(0x1CFFFFFF),
                                      shape: BoxShape.circle,
                                      border: Border.all(color: AppTheme.borderMedium, width: 1.0),
                                    ),
                                    child: const Icon(LucideIcons.user, size: 28, color: AppTheme.textSilver),
                                  ),

                            const SizedBox(width: 14),

                            // Nom de l'artiste + Badge vérifié (sans "Artiste Officiel")
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      displayName,
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.white,
                                        letterSpacing: -0.5,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  const Icon(LucideIcons.badge_check, size: 18, color: AppTheme.textPrimary),
                                ],
                              ),
                            ),

                            const SizedBox(width: 10),

                            // Bouton Play / Lecture Aléatoire (Blanc pur / Encre noire)
                            FutureBuilder<({List<Album> releases, List<Album> playlists})>(
                              future: _discographyFuture,
                              builder: (context, discSnap) {
                                final releases = discSnap.data?.releases ?? [];
                                final baseTracks =
                                    isLibraryOnly ? libraryTracks : artist.tracks;
                                return GestureDetector(
                                  onTap: () => _playArtistShuffle(
                                    context.read<AudioProvider>(),
                                    artist,
                                    baseTracks,
                                    releases,
                                    isLibraryOnly: isLibraryOnly,
                                  ),
                                  child: Container(
                                    width: 46,
                                    height: 46,
                                    decoration: const BoxDecoration(
                                      color: AppTheme.accentPure,
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: Color(0x40FFFFFF),
                                          blurRadius: 14,
                                          offset: Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: const Icon(
                                      LucideIcons.play,
                                      color: AppTheme.inkInverse,
                                      size: 20,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

              const SizedBox(height: 22),
            ],
          ),
        ),

        // 1. Liste des Morceaux (Lazy Slivers — zéro shrinkWrap)
        if (isLibraryOnly)
          ..._buildTracksSlivers(
            title: 'MORCEAUX (${libraryTracks.length})',
            tracks: libraryTracks,
            showAll: true,
          )
        else ...[
          if (artist.tracks.isNotEmpty)
            ..._buildTracksSlivers(
              title: 'MORCEAUX POPULAIRES (${artist.tracks.length})',
              tracks: artist.tracks,
              showAll: _showAllPopular,
              showToggle: artist.tracks.length > 3,
            )
          else if (_onlineTracksFuture != null)
            SliverToBoxAdapter(
              child: FutureBuilder<List<Track>>(
                future: _onlineTracksFuture,
                builder: (context, tracksSnap) {
                  final fetched = tracksSnap.data ?? const <Track>[];
                  if (fetched.isEmpty) return const SizedBox.shrink();
                  return _buildTracksSection(
                    title: 'MORCEAUX POPULAIRES (${fetched.length})',
                    tracks: fetched,
                    showAll: _showAllPopular,
                    showToggle: fetched.length > 3,
                  );
                },
              ),
            ),

          // 2. Discographie Complète (Albums, Singles et Playlists) — Recherche uniquement
          SliverToBoxAdapter(
            child: FutureBuilder<({List<Album> releases, List<Album> playlists})>(
              future: _discographyFuture,
              builder: (context, discSnapshot) {
                if (discSnapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 40),
                      child: CircularProgressIndicator(
                        color: AppTheme.accentPure,
                        strokeWidth: 2,
                      ),
                    ),
                  );
                }

                final allReleases =
                    YtMusicInnertubeService.preferDeluxeExtendedAlbums(
                  discSnapshot.data?.releases ?? [],
                );

                final albums = allReleases.where((a) => a.tracksCount > 1 && a.genre != 'Single').toList();
                final singles = allReleases.where((a) => a.tracksCount <= 1 || a.genre == 'Single').toList();

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 2a. Sorties & Albums Officiels (> 1 piste)
                    if (albums.isNotEmpty) ...[
                      _buildSectionHeader(
                        icon: LucideIcons.disc,
                        iconColor: AppTheme.textSilver,
                        title: 'SORTIES & ALBUMS OFFICIELS (${albums.length})',
                      ),
                      const SizedBox(height: 8),
                      _buildHorizontalCarousel(albums),
                      const SizedBox(height: 20),
                    ],

                    // 2b. Singles & Titres (1 piste)
                    if (singles.isNotEmpty) ...[
                      _buildSectionHeader(
                        icon: LucideIcons.disc_3,
                        iconColor: AppTheme.textSilver,
                        title: 'SINGLES (${singles.length})',
                      ),
                      const SizedBox(height: 8),
                      _buildHorizontalCarousel(singles),
                      const SizedBox(height: 20),
                    ],
                  ],
                );
              },
            ),
          ),
        ],

        SliverToBoxAdapter(
          child: SizedBox(
            height: AppTheme.bottomDockClearance(context, hasTrack: hasTrack),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildTracksSlivers({
    required String title,
    required List<Track> tracks,
    required bool showAll,
    bool showToggle = false,
  }) {
    final visibleCount =
        showAll ? tracks.length : (tracks.length > 3 ? 3 : tracks.length);
    return [
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionHeader(
              icon: LucideIcons.eighth_notes,
              iconColor: AppTheme.textSilver,
              title: title,
              trailing: showToggle
                  ? GestureDetector(
                      onTap: () =>
                          setState(() => _showAllPopular = !_showAllPopular),
                      child: Text(
                        _showAllPopular ? 'Réduire' : 'Voir tout',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    )
                  : null,
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
      if (tracks.isEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Aucun morceau sauvegardé pour cet artiste.',
              style: TextStyle(fontSize: 13, color: AppTheme.textMuted),
            ),
          ),
        )
      else
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, idx) {
              if (idx.isOdd) return const SizedBox(height: 8);
              final track = tracks[idx ~/ 2];
              return TrackTile(
                track: track,
                playlistContext: tracks,
                showDownloadButton: true,
              );
            },
            childCount: visibleCount > 0 ? visibleCount * 2 - 1 : 0,
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 22)),
    ];
  }

  Widget _buildTracksSection({
    required String title,
    required List<Track> tracks,
    required bool showAll,
    bool showToggle = false,
  }) {
    final visibleCount =
        showAll ? tracks.length : (tracks.length > 3 ? 3 : tracks.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          icon: LucideIcons.eighth_notes,
          iconColor: AppTheme.textSilver,
          title: title,
          trailing: showToggle
              ? GestureDetector(
                  onTap: () => setState(() => _showAllPopular = !_showAllPopular),
                  child: Text(
                    _showAllPopular ? 'Réduire' : 'Voir tout',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                )
              : null,
        ),
        const SizedBox(height: 10),
        if (tracks.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Aucun morceau sauvegardé pour cet artiste.',
              style: TextStyle(fontSize: 13, color: AppTheme.textMuted),
            ),
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: visibleCount,
            separatorBuilder: (context, index) => const SizedBox(height: 8),
            itemBuilder: (context, idx) {
              final track = tracks[idx];
              return TrackTile(
                track: track,
                playlistContext: tracks,
                showDownloadButton: true,
              );
            },
          ),
        const SizedBox(height: 22),
      ],
    );
  }

  Widget _buildSectionHeader({
    required IconData icon,
    required Color iconColor,
    required String title,
    Widget? trailing,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Row(
            children: [
              Icon(icon, size: 16, color: iconColor),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (trailing != null) const SizedBox(width: 8),
        ?trailing,
      ],
    );
  }

  Widget _buildHorizontalCarousel(List<Album> items) {
    return AlbumHorizontalCarousel(
      items: items,
      onAlbumTap: (album) => _showAlbumTracksBottomSheet(context, album),
    );
  }
}
