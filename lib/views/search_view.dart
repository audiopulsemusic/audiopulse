import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../providers/audio_provider.dart';
import '../providers/search_controller.dart';
import '../models/track.dart';
import '../models/album.dart';
import '../models/search_engine_response.dart';
import '../services/audio_fetch_service.dart';
import '../services/database_service.dart';
import '../services/network/cancel_token.dart';
import '../theme/app_theme.dart';
import '../widgets/app_network_image.dart';
import '../widgets/album_playlist_stage.dart';
import '../widgets/glass_surface.dart';
import 'search/search_skeletons.dart';
import 'search/artist_group_widgets.dart';
import '../widgets/track_tile.dart';
import '../widgets/view_hero_banner.dart';

class SearchView extends StatefulWidget {
  const SearchView({super.key});

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  String _lastSubmittedQuery = '';
  List<Track> _onlineResults = [];
  SearchEngineResponse? _searchResults;
  bool _isSearchingOnline = false;
  int _searchGeneration = 0; // MED-10: monotonic token to drop stale async responses
  CancelToken? _targetArtistToken;
  bool _wasSearchTabActive = true;

  List<String> _recentSearches = [];
  AudioProvider? _audioProvider;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final audio = context.read<AudioProvider>();
    if (_audioProvider != audio) {
      _audioProvider?.pendingSearchQuery.removeListener(_onPendingSearchQuery);
      _audioProvider?.removeListener(_onAudioViewChanged);
      _audioProvider = audio;
      _audioProvider?.pendingSearchQuery.addListener(_onPendingSearchQuery);
      _audioProvider?.addListener(_onAudioViewChanged);
      _wasSearchTabActive = audio.activeView == 'search';
    }
  }

  void _onAudioViewChanged() {
    final audio = _audioProvider;
    if (!mounted || audio == null) return;
    final isActive = audio.activeView == 'search';
    if (_wasSearchTabActive && !isActive) {
      _cancelPendingTargetRequests();
    }
    _wasSearchTabActive = isActive;
  }

  void _cancelPendingTargetRequests() {
    _searchGeneration++;
    _targetArtistToken?.cancel();
    _targetArtistToken = null;
    if (_isSearchingOnline || _isResolvingTarget) {
      setState(() {
        _isSearchingOnline = false;
        _isResolvingTarget = false;
      });
    }
  }

  void _onPendingSearchQuery() {
    if (!mounted) return;
    final audio = _audioProvider;
    if (audio == null) return;
    final pending = audio.pendingSearchQuery.value;
    if (pending != null && pending.trim().isNotEmpty) {
      audio.pendingSearchQuery.value = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _selectSuggestion(pending.trim());
      });
    }
  }

  Future<void> _loadSearchHistory() async {
    try {
      final history = await DatabaseService.instance.getSearchHistory(limit: 8);
      if (mounted) {
        setState(() {
          _recentSearches = history;
        });
      }
    } catch (_) {}
  }

  Future<void> _removeSearchHistory(String query) async {
    try {
      await DatabaseService.instance.removeSearchHistory(query);
      await _loadSearchHistory();
    } catch (_) {}
  }

  Future<void> _clearSearchHistory() async {
    try {
      await DatabaseService.instance.clearSearchHistory();
      if (mounted) {
        setState(() {
          _recentSearches = [];
        });
      }
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _loadSearchHistory();
    DatabaseService.instance.searchHistoryGeneration.addListener(_loadSearchHistory);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final audio = context.read<AudioProvider>();
      final pending = audio.pendingSearchQuery.value;
      if (pending != null && pending.trim().isNotEmpty) {
        audio.pendingSearchQuery.value = null;
        _selectSuggestion(pending.trim());
        return;
      }
      final persisted = audio.searchController;
      if (persisted.query.isEmpty || persisted.results.isEmpty) return;
      final Map<String, Track> uniqueMap = {};
      for (final artist in persisted.results.artists) {
        final key = artist.name.trim().toLowerCase();
        if (key.isEmpty || uniqueMap.containsKey(key)) continue;
        final matchingTrack = persisted.results.tracks.where((t) {
          final aLower = t.artist.trim().toLowerCase();
          return aLower == key || (artist.id.isNotEmpty && t.artistId == artist.id);
        }).firstOrNull;
        uniqueMap[key] = matchingTrack != null
            ? (artist.avatarUrl.isNotEmpty && matchingTrack.artistAvatarUrl.isEmpty
                ? matchingTrack.copyWith(artistAvatarUrl: artist.avatarUrl)
                : matchingTrack)
            : Track(
                id: 'artist_candidate_${artist.id.isNotEmpty ? artist.id : key}',
                title: artist.bio.isNotEmpty ? artist.bio : 'Artiste Officiel',
                artist: artist.name,
                artistId: artist.id,
                album: 'Artiste Officiel',
                duration: 0,
                coverUrl: artist.avatarUrl,
                audioUrl: '',
                artistAvatarUrl: artist.avatarUrl,
                source: 'music',
              );
      }
      for (final track in persisted.results.tracks) {
        final key = track.artist.trim().toLowerCase();
        if (key.isNotEmpty && !uniqueMap.containsKey(key)) {
          uniqueMap[key] = track;
        }
      }
      final candidates = uniqueMap.values.toList();
      final targetedArtist = persisted.selectedArtistTrack?.artist.trim().toLowerCase() ?? '';
      final artistTracks = persisted.results.tracks.where(
        (t) => targetedArtist.isNotEmpty && (
               t.artist.trim().toLowerCase() == targetedArtist ||
               targetedArtist.contains(t.artist.toLowerCase()) ||
               t.artist.toLowerCase().contains(targetedArtist))
      ).take(3).toList();
      final displayed = artistTracks.isNotEmpty
          ? artistTracks
          : [...artistTracks, ...persisted.results.tracks.where((t) => !artistTracks.contains(t)).take(3 - artistTracks.length)];

      setState(() {
        _searchController.text = persisted.query;
        _lastSubmittedQuery = persisted.query.trim();
        _searchController.selection = TextSelection.fromPosition(
          TextPosition(offset: persisted.query.length),
        );
        _searchResults = persisted.results;
        _onlineResults = displayed.isNotEmpty ? displayed : persisted.results.tracks.take(3).toList();
        _uniqueCandidateArtists = candidates;
        _showArtistSelector = candidates.length > 1;
        _isSearchingOnline = persisted.status == SearchStatus.loading;
        _targetedTrack = persisted.selectedArtistTrack;
        _artistReleases = persisted.artistReleases;
        _artistPlaylists = persisted.artistPlaylists;
        _artistAvatarUrl = persisted.artistAvatarUrl;
        _matchedReleaseAlbum = persisted.matchedAlbum;
        _matchedPlaylist = _artistPlaylists.firstOrNull;
      });
    });
  }

  void _onSearchFocusChanged() {
    if (_searchFocusNode.hasFocus || !mounted) return;
    // Sur iOS/iPadOS Safari PWA, fermer le clavier via "OK" ou le bouton clavier
    // retire le focus sans toujours émettre `onSubmitted`. On lance alors la recherche
    // si le texte saisi n'a pas encore été soumis.
    final q = _searchController.text.trim();
    if (q.isNotEmpty && q != _lastSubmittedQuery && !_isSearchingOnline) {
      _performSearch(q, unfocus: false);
    }
  }

  @override
  void dispose() {
    _targetArtistToken?.cancel();
    _targetArtistToken = null;
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    DatabaseService.instance.searchHistoryGeneration.removeListener(_loadSearchHistory);
    _audioProvider?.pendingSearchQuery.removeListener(_onPendingSearchQuery);
    _audioProvider?.removeListener(_onAudioViewChanged);
    _searchController.dispose();
    super.dispose();
  }

  // Purely updates the clear button state on typing.
  // Search is strictly launched only upon keyboard submission (Enter key).
  void _onQueryChanged(String query) {
    final rawQuery = query.trim();

    if (rawQuery.isEmpty) {
      _lastSubmittedQuery = '';
      _targetArtistToken?.cancel();
      _targetArtistToken = null;
      _searchGeneration++;
      _audioProvider?.searchController.cancelActiveSearch();
      setState(() {
        _onlineResults = [];
        _searchResults = null;
        _isSearchingOnline = false;
        _uniqueCandidateArtists = [];
        _showArtistSelector = false;
        _artistAvatarUrl = '';
        _matchedReleaseAlbum = null;
        _matchedPlaylist = null;
        _artistReleases = [];
        _artistPlaylists = [];
        _targetedTrack = null;
      });
      _loadSearchHistory();
      return;
    }

    setState(() {});
  }

  void _selectSuggestion(String suggestion) {
    _searchController.text = suggestion;
    _searchController.selection = TextSelection.fromPosition(
      TextPosition(offset: suggestion.length),
    );
    _performSearch(suggestion, unfocus: true);
  }

  Album? _matchedReleaseAlbum;
  Album? _matchedPlaylist;
  String _artistAvatarUrl = '';
  List<Track> _uniqueCandidateArtists = [];
  Track? _targetedTrack;
  bool _showArtistSelector = false;
  bool _isResolvingTarget = false;
  bool _isResolvingAlbums = false;
  List<Album> _artistReleases = [];
  List<Album> _artistPlaylists = [];

  Future<void> _targetArtist(Track track, {SearchEngineResponse? allResults, List<Track>? localResults, int? generation}) async {
    if (generation != null && generation != _searchGeneration) return;
    _targetArtistToken?.cancel();
    final targetToken = CancelToken();
    _targetArtistToken = targetToken;

    final searchRes = allResults ?? _searchResults;
    final allTracks = localResults ?? searchRes?.tracks ?? _onlineResults;
    final targetedArtistName = track.artist.trim().toLowerCase();

    // 1. Filter up to 3 tracks for this specific targeted artist, excluding youtube tracks which have their own card
    final mainTracks = allTracks.where((t) => t.source != 'youtube' && !t.id.startsWith('artist_candidate_')).toList();
    var artistTracks = mainTracks.where(
      (t) => t.artist.trim().toLowerCase() == targetedArtistName ||
             (track.artistId.isNotEmpty && t.artistId == track.artistId) ||
             t.artist.toLowerCase().contains(targetedArtistName) ||
             targetedArtistName.contains(t.artist.toLowerCase())
    ).take(3).toList();

    // Si l'utilisateur clique sur un artiste issu de la recherche d'artistes en parallèle dont les morceaux
    // ne sont pas encore dans la liste locale, on récupère ses 3 top titres sur YouTube Music.
    if (artistTracks.isEmpty && localResults == null && track.artist.trim().isNotEmpty) {
      try {
        final fetchedTracks = await AudioFetchService.instance.searchInnerTubeMusicTracks(
          track.artist.trim(),
          limit: 3,
          cancelToken: targetToken,
        );
        if (targetToken.isCancelled || !mounted) return;
        if (fetchedTracks.isNotEmpty) {
          artistTracks = fetchedTracks.map((t) {
            return t.copyWith(
              artistId: t.artistId.isNotEmpty ? t.artistId : track.artistId,
              artistAvatarUrl: track.artistAvatarUrl.isNotEmpty ? track.artistAvatarUrl : t.artistAvatarUrl,
              source: 'music',
            );
          }).toList();
        }
      } catch (_) {}
    }

    final List<Track> displayedTracks;
    if (artistTracks.isNotEmpty || localResults != null) {
      displayedTracks = artistTracks.isNotEmpty ? artistTracks : mainTracks.take(3).toList();
    } else {
      final remaining = mainTracks.where((t) => !artistTracks.contains(t)).take(3 - artistTracks.length);
      displayedTracks = [...artistTracks, ...remaining];
    }

    // Direct album from track metadata (no heavy discography fetch during track search)
    Album? directAlbum;
    if (track.album.isNotEmpty &&
        track.album != 'Single' &&
        track.album != 'Single Web' &&
        track.album != 'Streaming Web' &&
        track.album != 'Master Hi-Fi • 320k eq') {
      directAlbum = Album(
        id: track.albumId.isNotEmpty ? track.albumId : 'album_${track.id}',
        title: track.album,
        artist: track.artist,
        artistId: track.artistId,
        coverUrl: track.coverUrl,
        releaseYear: track.releaseYear > 0 ? track.releaseYear : DateTime.now().year,
        tracksCount: 1,
        genre: track.genre.isNotEmpty ? track.genre : 'Album',
        ambientColor: track.ambientColor,
      );
      unawaited(DatabaseService.instance.saveAlbumsIndex([directAlbum]));
    }

    // Check if artist avatar is already present in search results
    String initialAvatar = '';
    if (searchRes != null) {
      final matchingArtist = searchRes.artists.where((a) =>
        a.name.toLowerCase() == track.artist.toLowerCase() ||
        (track.artistId.isNotEmpty && a.id == track.artistId)
      ).firstOrNull;
      if (matchingArtist != null && matchingArtist.avatarUrl.isNotEmpty) {
        initialAvatar = matchingArtist.avatarUrl;
      }
    }

    if (mounted && (generation == null || generation == _searchGeneration)) {
      setState(() {
        _targetedTrack = track;
        _onlineResults = displayedTracks;
        _isResolvingTarget = initialAvatar.isEmpty;
        _isResolvingAlbums = false; // Fast! No heavy discography resolution during track search
        _artistAvatarUrl = initialAvatar;
        _matchedReleaseAlbum = directAlbum;
        _matchedPlaylist = null;
        _artistReleases = directAlbum != null ? [directAlbum] : [];
        _artistPlaylists = [];
      });
      context.read<AudioProvider>().searchController.setArtistContext(
        track: track,
        releases: _artistReleases,
        playlists: const [],
        avatarUrl: _artistAvatarUrl,
        matchedAlbum: _matchedReleaseAlbum,
      );
    }

    // Note sobriété : on ne pré-résout plus le flux `/player` + sonde CDN ici
    // juste pour afficher un badge kbps avant clic sur Play. Le débit réel est
    // mesuré et sauvegardé automatiquement à la première écoute ou au téléchargement.

    // Resolve & persist artist avatar immediately in SQLite
    try {
      if (targetToken.isCancelled) return;
      if (initialAvatar.isNotEmpty) {
        unawaited(DatabaseService.instance.saveArtistIndex(
          track.artist,
          artistId: track.artistId,
          avatarUrl: initialAvatar,
        ));
      } else {
        final cached = await DatabaseService.instance.findArtistByName(track.artist);
        if (targetToken.isCancelled) return;
        if (cached != null && cached.avatarUrl.isNotEmpty) {
          if (mounted && (generation == null || generation == _searchGeneration)) {
            setState(() {
              _artistAvatarUrl = cached.avatarUrl;
              _isResolvingTarget = false;
            });
            context.read<AudioProvider>().searchController.setArtistContext(
              track: track,
              releases: _artistReleases,
              playlists: const [],
              avatarUrl: _artistAvatarUrl,
              matchedAlbum: _matchedReleaseAlbum,
            );
          }
          return;
        }

        final details = await AudioFetchService.instance.getArtistChannelDetails(
          track.artist,
          artistId: track.artistId,
          cancelToken: targetToken,
        );
        if (targetToken.isCancelled) return;
        if (details != null && details.logoUrl.isNotEmpty) {
          if (mounted && (generation == null || generation == _searchGeneration)) {
            setState(() {
              _artistAvatarUrl = details.logoUrl;
              _isResolvingTarget = false;
            });
            context.read<AudioProvider>().searchController.setArtistContext(
              track: track,
              releases: _artistReleases,
              playlists: const [],
              avatarUrl: _artistAvatarUrl,
              matchedAlbum: _matchedReleaseAlbum,
            );
          }
          await DatabaseService.instance.saveArtistIndex(
            track.artist,
            artistId: track.artistId,
            avatarUrl: details.logoUrl,
          );
        } else {
          if (mounted && (generation == null || generation == _searchGeneration)) {
            setState(() {
              _isResolvingTarget = false;
            });
          }
        }
      }
    } catch (_) {
      if (mounted && (generation == null || generation == _searchGeneration)) {
        setState(() {
          _isResolvingTarget = false;
        });
      }
    }
  }

  Future<void> _performSearch(String query, {bool unfocus = false}) async {
    final rawQuery = query.trim();
    if (rawQuery.isEmpty) return;
    _lastSubmittedQuery = rawQuery;
    _targetArtistToken?.cancel();
    _targetArtistToken = null;
    final searchGen = ++_searchGeneration;

    if (unfocus) {
      FocusScope.of(context).unfocus();
    }

    if (!mounted || searchGen != _searchGeneration) return;

    // Affiche immédiatement l'état de chargement avant tout accès SQLite/IndexedDB
    setState(() {
      _isSearchingOnline = true;
      _isResolvingTarget = true;
      _isResolvingAlbums = false;
      _artistAvatarUrl = '';
      _targetedTrack = null;
      _matchedReleaseAlbum = null;
      _matchedPlaylist = null;
      _artistReleases = [];
      _artistPlaylists = [];
    });

    // 1. Sauvegarder dans l'historique de recherche SQLite (non bloquant)
    unawaited(
      DatabaseService.instance
          .addSearchHistory(rawQuery)
          .then((_) => _loadSearchHistory())
          .catchError((_) {}),
    );

    // 2. Recherche locale instantanée (protégée par timeout pour ne jamais bloquer le réseau)
    List<Track> localMatches = const [];
    try {
      localMatches = await DatabaseService.instance
          .searchLocalTracks(rawQuery, limit: 5)
          .timeout(const Duration(milliseconds: 1500));
    } catch (_) {
      localMatches = const [];
    }
    if (!mounted || searchGen != _searchGeneration) return;

    if (localMatches.isNotEmpty) {
      setState(() {
        _isResolvingTarget = false;
        _onlineResults = localMatches.take(3).toList();
      });
      _targetArtist(localMatches.first, localResults: localMatches, generation: searchGen);
    } else {
      setState(() {
        _onlineResults = [];
      });
    }

    try {
      // ⚡ Étape 3 : Morceaux en ligne (1 InnerTube + 2 YouTube)
      final results = await context.read<AudioProvider>().searchCatalogOnline(rawQuery);
      if (!mounted || searchGen != _searchGeneration) return;
      if (results.isEmpty &&
          context.read<AudioProvider>().searchController.status == SearchStatus.idle) {
        setState(() {
          _isSearchingOnline = false;
          _isResolvingTarget = false;
        });
        return;
      }

      // Fusion intelligente sans doublons : en ligne en priorité, complété par local
      final List<Track> combinedTracks = List.from(results.tracks);
      final Set<String> seenIds = combinedTracks.map((t) => t.id).toSet();
      for (final lt in localMatches) {
        if (!seenIds.contains(lt.id) && combinedTracks.length < 5) {
          seenIds.add(lt.id);
          combinedTracks.add(lt);
        }
      }

      final mergedResults = SearchEngineResponse(
        bestMatch: results.bestMatch,
        artists: results.artists,
        albums: results.albums,
        playlists: results.playlists,
        tracks: combinedTracks,
      );

      // Fusionner les artistes issus de la recherche parallèle d'artistes + ceux des morceaux
      final Map<String, Track> uniqueMap = {};
      for (final artist in mergedResults.artists) {
        final key = artist.name.trim().toLowerCase();
        if (key.isEmpty || uniqueMap.containsKey(key)) continue;
        final matchingTrack = mergedResults.tracks.where((t) {
          final aLower = t.artist.trim().toLowerCase();
          return aLower == key || (artist.id.isNotEmpty && t.artistId == artist.id);
        }).firstOrNull;
        uniqueMap[key] = matchingTrack != null
            ? (artist.avatarUrl.isNotEmpty && matchingTrack.artistAvatarUrl.isEmpty
                ? matchingTrack.copyWith(artistAvatarUrl: artist.avatarUrl)
                : matchingTrack)
            : Track(
                id: 'artist_candidate_${artist.id.isNotEmpty ? artist.id : key}',
                title: artist.bio.isNotEmpty ? artist.bio : 'Artiste Officiel',
                artist: artist.name,
                artistId: artist.id,
                album: 'Artiste Officiel',
                duration: 0,
                coverUrl: artist.avatarUrl,
                audioUrl: '',
                artistAvatarUrl: artist.avatarUrl,
                source: 'music',
              );
      }
      for (final track in mergedResults.tracks) {
        final key = track.artist.trim().toLowerCase();
        if (key.isNotEmpty && !uniqueMap.containsKey(key)) {
          uniqueMap[key] = track;
        }
      }
      final uniqueList = uniqueMap.values.toList();

      if (mounted && searchGen == _searchGeneration) {
        setState(() {
          _searchResults = mergedResults;
          _isSearchingOnline = false;
          _uniqueCandidateArtists = uniqueList;
          _showArtistSelector = uniqueList.length > 1;
        });
      }

      if (uniqueList.isNotEmpty) {
        // Étapes 2 & 3 lancées pour l'artiste principal
        _targetArtist(uniqueList.first, allResults: mergedResults, generation: searchGen);
      } else {
        if (mounted && searchGen == _searchGeneration) {
          setState(() {
            _onlineResults = [];
            _matchedReleaseAlbum = null;
            _matchedPlaylist = null;
            _artistAvatarUrl = '';
            _showArtistSelector = false;
            _isResolvingTarget = false;
            _isResolvingAlbums = false;
          });
        }
      }
    } catch (e) {
      if (mounted && searchGen == _searchGeneration) {
        setState(() {
          _isSearchingOnline = false;
          _isResolvingTarget = false;
          _isResolvingAlbums = false;
        });
      }
    }
  }

  // Explicit search triggered by Enter key on keyboard
  Future<void> _submitSearch([String? customQuery]) async {
    if (customQuery != null) {
      _selectSuggestion(customQuery);
    } else {
      _performSearch(_searchController.text, unfocus: true);
    }
  }

  void _showAlbumTracksBottomSheet(BuildContext context, Album album) {
    // Identifier le vrai morceau associé pour déclencher la même résolution que le plein écran
    final matchTrack = _targetedTrack ??
        _onlineResults.where((t) =>
            t.album.toLowerCase() == album.title.toLowerCase() ||
            t.artist.toLowerCase() == album.artist.toLowerCase()
        ).firstOrNull ??
        Track(
          id: album.id.startsWith('album_') ? album.id.replaceFirst('album_', '') : album.id,
          title: album.title,
          artist: album.artist,
          album: album.title,
          duration: 180,
          coverUrl: album.coverUrl,
          audioUrl: 'yt://${album.id}',
          genre: album.genre.isNotEmpty ? album.genre : 'Album',
          ambientColor: album.ambientColor,
        );

    // Utilise exactement le même composant et le même code que le plein écran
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
    final hasTrack = context.select<AudioProvider, bool>(
      (a) => a.currentTrack != null,
    );

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.only(
        top: 14,
        bottom: AppTheme.bottomDockClearance(context, hasTrack: hasTrack),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Banner Section
          const ViewHeroBanner(
            tagIcon: LucideIcons.search,
            tagLabel: 'MOTEUR DE RECHERCHE UNIFIÉ',
            title: 'Recherche Musicale',
            subtitle: 'Explorez des millions de morceaux, discographies complètes et artistes.',
            trailing: Text(
              'En ligne & Stream',
              style: TextStyle(
                fontSize: 10,
                color: AppTheme.textSilver,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),

          const SizedBox(height: 16),

          // Search Input Bar (Verre poli GlassSurface)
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
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: IconButton(
                    onPressed: () => _submitSearch(),
                    tooltip: 'Rechercher',
                    icon: const Icon(LucideIcons.search, color: AppTheme.textPrimary, size: 19),
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    onChanged: _onQueryChanged,
                    onSubmitted: (q) => _submitSearch(q),
                    onEditingComplete: () => _submitSearch(),
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(fontSize: 13, color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Titre, artiste...',
                      hintStyle: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                      suffixIcon: _isSearchingOnline
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppTheme.accentPure,
                                ),
                              ),
                            )
                          : (_searchController.text.isNotEmpty
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      onPressed: () {
                                        _searchController.clear();
                                        _lastSubmittedQuery = '';
                                        setState(() {
                                          _onlineResults = [];
                                          _searchResults = null;
                                          _isSearchingOnline = false;
                                          _artistAvatarUrl = '';
                                          _targetedTrack = null;
                                          _matchedReleaseAlbum = null;
                                          _matchedPlaylist = null;
                                          _artistReleases = [];
                                          _artistPlaylists = [];
                                          _uniqueCandidateArtists = [];
                                          _showArtistSelector = false;
                                        });
                                      },
                                      tooltip: 'Effacer',
                                      icon: const Icon(LucideIcons.x, size: 16, color: AppTheme.textMuted),
                                    ),
                                    IconButton(
                                      onPressed: () => _submitSearch(),
                                      tooltip: 'Lancer la recherche',
                                      icon: const Icon(LucideIcons.arrow_right, size: 17, color: AppTheme.textPrimary),
                                    ),
                                  ],
                                )
                              : null),
                      filled: false,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
                      border: InputBorder.none,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          if (_isSearchingOnline && _onlineResults.isEmpty)
            _buildSkeletonSearchResults()
          else if (_onlineResults.isEmpty && _searchController.text.trim().isEmpty) ...[
            if (_recentSearches.isNotEmpty) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'RECHERCHES RÉCENTES',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textMuted,
                      letterSpacing: 1.1,
                    ),
                  ),
                  InkWell(
                    onTap: _clearSearchHistory,
                    borderRadius: BorderRadius.circular(8),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Text(
                        'Tout effacer',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSilver,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _recentSearches.map((query) {
                  return Container(
                    decoration: AppTheme.polishedGlassPill(),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: () => _submitSearch(query),
                          borderRadius: const BorderRadius.horizontal(left: Radius.circular(999)),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 7.5, 5, 7.5),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(LucideIcons.clock, size: 12, color: AppTheme.textSilver),
                                const SizedBox(width: 6),
                                Text(
                                  query,
                                  style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () => _removeSearchHistory(query),
                          borderRadius: const BorderRadius.horizontal(right: Radius.circular(999)),
                          child: const Padding(
                            padding: EdgeInsets.fromLTRB(4, 7.5, 10, 7.5),
                            child: Icon(LucideIcons.x, size: 12, color: AppTheme.textMuted),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ] else ...[
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(40),
                  child: Column(
                    children: [
                      Icon(LucideIcons.search, size: 40, color: Color(0x33FFFFFF)),
                      SizedBox(height: 12),
                      Text(
                        'Recherchez un morceau, un artiste ou un album',
                        style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600),
                        textAlign: TextAlign.center,
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Validez avec la touche Entrée de votre clavier',
                        style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ] else if (_onlineResults.isEmpty && (_searchResults == null || _searchResults!.tracks.where((t) => t.source == 'youtube').isEmpty))
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  children: [
                    const Icon(LucideIcons.search_x, size: 36, color: AppTheme.textMuted),
                    const SizedBox(height: 10),
                    const Text(
                      'Appuyez sur la touche Rechercher de votre clavier',
                      style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Recherche pour "${_searchController.text.trim()}"',
                      style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            // Candidate artists selector (affiché uniquement en cas d'artistes concurrents dans le top 2)
            _buildCandidateArtistSelector(),

            // Tracks list grouped by targeted artist (⚡ Morceaux affichés immédiatement, discographie résolue en arrière-plan)
            if (_onlineResults.isNotEmpty)
              _buildGroupedTracksList(
                _onlineResults,
                searchQuery: _searchController.text.trim(),
                matchedAlbum: _matchedReleaseAlbum,
                matchedPlaylist: _matchedPlaylist,
                artistAvatarUrl: _artistAvatarUrl,
                artistReleases: _artistReleases,
                artistPlaylists: _artistPlaylists,
                isResolvingTarget: _isResolvingTarget,
                isResolvingAlbums: _isResolvingAlbums,
              ),

            // Youtube Results Card
            if (_searchResults != null && _searchResults!.tracks.where((t) => t.source == 'youtube').isNotEmpty)
              _buildYoutubeResultsCard(
                _searchResults!.tracks.where((t) => t.source == 'youtube').take(5).toList(),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildCandidateArtistSelector() {
    if (!_showArtistSelector || _uniqueCandidateArtists.length <= 1) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'CHOISIR UN ARTISTE / CHAÎNE',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: AppTheme.textSilver,
            letterSpacing: 1.3,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 68,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _uniqueCandidateArtists.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, idx) {
              final track = _uniqueCandidateArtists[idx];
              final isSelected = _targetedTrack?.artist.trim().toLowerCase() == track.artist.trim().toLowerCase();

              return InkWell(
                onTap: () => _targetArtist(track, generation: _searchGeneration),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  width: 220,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isSelected ? AppTheme.surfaceActive : AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected ? AppTheme.borderSpecular : AppTheme.borderSubtle,
                      width: isSelected ? 1.2 : 0.8,
                    ),
                  ),
                  child: Row(
                    children: [
                      AppNetworkImage(
                        imageUrl: track.artistAvatarUrl.isNotEmpty ? track.artistAvatarUrl : track.coverUrl,
                        width: 44,
                        height: 44,
                        borderRadius: 22,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: isSelected ? Colors.white : AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                color: isSelected ? AppTheme.textSilver : AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isSelected)
                        const Padding(
                          padding: EdgeInsets.only(left: 4),
                          child: Icon(LucideIcons.badge_check, size: 16, color: AppTheme.textPrimary),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 18),
      ],
    );
  }

  Widget _buildSkeletonSearchResults() {
    return SearchSkeletons.buildSkeletonSearchResults();
  }

  Widget _buildGroupedTracksList(
    List<Track> tracks, {
    String searchQuery = '',
    Album? matchedAlbum,
    Album? matchedPlaylist,
    String artistAvatarUrl = '',
    List<Album> artistReleases = const [],
    List<Album> artistPlaylists = const [],
    bool isResolvingTarget = false,
    bool isResolvingAlbums = false,
    bool initialShowPlaylists = false,
  }) {
    final Map<String, ({String artistName, String artistId, List<Track> tracks})> grouped = {};
    for (final track in tracks) {
      final rawArtist = track.artist.trim().isNotEmpty ? track.artist.trim() : 'Artiste Inconnu';
      final groupKey = track.artistId.trim().isNotEmpty
          ? track.artistId.trim()
          : rawArtist.toLowerCase();

      if (!grouped.containsKey(groupKey)) {
        grouped[groupKey] = (
          artistName: rawArtist,
          artistId: track.artistId.trim(),
          tracks: [track],
        );
      } else {
        grouped[groupKey]!.tracks.add(track);
      }
    }

    final displayGroups = grouped.values.take(1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: displayGroups.map((group) {
        return ArtistGroupBlock(
          artistName: group.artistName,
          artistId: group.artistId,
          tracks: group.tracks,
          searchQuery: searchQuery,
          matchedAlbum: matchedAlbum,
          matchedPlaylist: matchedPlaylist,
          artistAvatarUrl: artistAvatarUrl,
          artistReleases: artistReleases,
          artistPlaylists: artistPlaylists,
          isResolvingTarget: isResolvingTarget,
          isResolvingAlbums: isResolvingAlbums,
          initialShowPlaylists: initialShowPlaylists,
          onAlbumTap: (album) => _showAlbumTracksBottomSheet(context, album),
        );
      }).toList(),
    );
  }

  Widget _buildYoutubeResultsCard(List<Track> ytTracks) {
    if (ytTracks.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 24),
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.blackCardDecoration(
        borderRadius: 20,
        elevated: true,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0x1CFFFFFF),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.borderMedium, width: 0.7),
                ),
                child: const Icon(LucideIcons.play, size: 10, color: AppTheme.textPrimary),
              ),
              const SizedBox(width: 8),
              const Text(
                'RÉSULTATS YOUTUBE',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textSilver,
                  letterSpacing: 1.25,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: ytTracks.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, idx) {
              final track = ytTracks[idx];
              return TrackTile(
                track: track,
                playlistContext: ytTracks,
                showDownloadButton: true,
              );
            },
          ),
        ],
      ),
    );
  }
}
