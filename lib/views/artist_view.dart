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
  String? _loadedArtistKey;
  bool _showAllPopular = false;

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
    if (isLibraryOnly) {
      _discographyFuture = null;
      _onlineTracksFuture = null;
      _detailsFuture = _loadLocalArtistDetails(artist);
      return;
    }

    _detailsFuture = AudioFetchService.instance
        .getArtistChannelDetails(artist.name, artistId: artist.id)
        .catchError((_) => null);

    _discographyFuture = AudioFetchService.instance
        .getArtistReleasesAndPlaylists(artist.name, artistId: artist.id)
        .catchError((_) => (releases: <Album>[], playlists: <Album>[]));

    _onlineTracksFuture = artist.tracks.isEmpty
        ? AudioFetchService.instance
            .searchInnerTubeMusicTracks(artist.name, limit: 5)
            .catchError((_) => <Track>[])
        : null;

    // Indexer immédiatement l'artiste et sa discographie complète en base SQLite
    _discographyFuture!.then((data) {
      if (data.releases.isNotEmpty) {
        unawaited(DatabaseService.instance.saveAlbumsIndex(data.releases));
      }
      if (data.playlists.isNotEmpty) {
        unawaited(DatabaseService.instance.saveAlbumsIndex(data.playlists));
      }
      _detailsFuture?.then((details) {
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
      final shuffled = List<Track>.from(allPlayableTracks)..shuffle();
      audio.playTrack(shuffled.first, shuffled);
      if (mounted) {
        AppTheme.showToast(
          context,
          'Lecture aléatoire : ${artist.name} (${shuffled.length} titres)',
        );
      }
    }
  }

  void _showAlbumTracksBottomSheet(BuildContext context, Album album) {
    final matchTrack = Track(
      id: album.id,
      title: album.title,
      artist: album.artist,
      album: album.title,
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

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.only(
        top: 14,
        bottom: AppTheme.bottomDockClearance(context, hasTrack: hasTrack),
      ),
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
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.primaryPink.withValues(alpha: 0.15),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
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
                                    colors: [Color(0xFF1E1B4B), Color(0xFF0F172A)],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                ),
                              ),
                      ),

                      // Overlay sombre avec dégradé
                      Positioned.fill(
                        child: Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Color(0xFA05070B),
                                Color(0x9905070B),
                                Color(0x33000000),
                              ],
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              stops: [0.0, 0.6, 1.0],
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
                                      border: Border.all(color: Colors.white24, width: 2),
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
                                      color: AppTheme.primaryPink.withValues(alpha: 0.2),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(LucideIcons.user, size: 28, color: AppTheme.primaryPink),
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
                                  const Icon(LucideIcons.badge_check, size: 18, color: AppTheme.primaryPink),
                                ],
                              ),
                            ),

                            const SizedBox(width: 10),

                            // Bouton Play / Lecture Aléatoire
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
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        colors: [AppTheme.primaryPink, AppTheme.accentPurple],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      ),
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppTheme.primaryPink.withValues(alpha: 0.5),
                                          blurRadius: 12,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: const Icon(
                                      LucideIcons.play,
                                      color: Colors.white,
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

          // 1. Liste des Morceaux (Toujours en première position)
          if (isLibraryOnly) ...[
            _buildTracksSection(
              title: 'MORCEAUX (${libraryTracks.length})',
              tracks: libraryTracks,
              showAll: true,
            ),
          ] else ...[
            if (artist.tracks.isNotEmpty)
              _buildTracksSection(
                title: 'MORCEAUX POPULAIRES (${artist.tracks.length})',
                tracks: artist.tracks,
                showAll: _showAllPopular,
                showToggle: artist.tracks.length > 3,
              )
            else if (_onlineTracksFuture != null)
              FutureBuilder<List<Track>>(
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

            // 2. Discographie Complète (Albums, Singles et Playlists) — Recherche uniquement
            FutureBuilder<({List<Album> releases, List<Album> playlists})>(
              future: _discographyFuture,
              builder: (context, discSnapshot) {
                if (discSnapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 40),
                      child: CircularProgressIndicator(color: AppTheme.primaryPink),
                    ),
                  );
                }

                final allReleases = discSnapshot.data?.releases ?? [];
                final playlists = discSnapshot.data?.playlists ?? [];

                final albums = allReleases.where((a) => a.tracksCount > 1 && a.genre != 'Single').toList();
                final singles = allReleases.where((a) => a.tracksCount <= 1 || a.genre == 'Single').toList();

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 2a. Sorties & Albums Officiels (> 1 piste)
                    if (albums.isNotEmpty) ...[
                      _buildSectionHeader(
                        icon: LucideIcons.disc,
                        iconColor: AppTheme.accentPurple,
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
                        iconColor: const Color(0xFF06B6D4),
                        title: 'SINGLES (${singles.length})',
                      ),
                      const SizedBox(height: 8),
                      _buildHorizontalCarousel(singles),
                      const SizedBox(height: 20),
                    ],

                    // 2c. Playlists Officielles
                    if (playlists.isNotEmpty) ...[
                      _buildSectionHeader(
                        icon: LucideIcons.list_music,
                        iconColor: AppTheme.primaryPink,
                        title: 'PLAYLISTS OFFICIELLES (${playlists.length})',
                      ),
                      const SizedBox(height: 8),
                      _buildHorizontalCarousel(playlists),
                      const SizedBox(height: 20),
                    ],
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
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
          icon: LucideIcons.music,
          iconColor: AppTheme.primaryPink,
          title: title,
          trailing: showToggle
              ? GestureDetector(
                  onTap: () => setState(() => _showAllPopular = !_showAllPopular),
                  child: Text(
                    _showAllPopular ? 'Réduire' : 'Voir tout',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryPink,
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
