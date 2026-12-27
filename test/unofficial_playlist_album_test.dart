import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:audiopulse_flutter/models/album.dart';
import 'package:audiopulse_flutter/models/artist.dart';
import 'package:audiopulse_flutter/models/collection_type.dart';
import 'package:audiopulse_flutter/models/track.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/services/database_service.dart';
import 'package:audiopulse_flutter/services/fetch/innertube/yt_innertube.dart';
import 'package:audiopulse_flutter/services/fetch/yt_music_innertube_service.dart';
import 'package:audiopulse_flutter/services/fetch/yt_search_service.dart';
import 'package:audiopulse_flutter/services/fetch/yt_utils.dart';
import 'package:audiopulse_flutter/widgets/unofficial_album_picker_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await DatabaseService.instance.database;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (MethodCall methodCall) async {
        if (methodCall.method == 'init') {
          return {'id': 'test_player_unofficial_album'};
        }
        return <String, dynamic>{};
      },
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await DatabaseService.instance.clearAllData();
  });

  group('YtUtils.parseUnofficialTrackTitle', () {
    test('extracts artist and title with standard and typographic dashes', () {
      final standard = YtUtils.parseUnofficialTrackTitle(
        'Chris Brown - War For You',
        'Unofficial Mixtapes Hub',
      );
      expect(standard.artist, 'Chris Brown');
      expect(standard.title, 'War For You');
      expect(standard.extractedFromTitle, isTrue);

      final enDash = YtUtils.parseUnofficialTrackTitle(
        'Chris Brown – War For You (Audio)',
        'Unofficial Mixtapes Hub',
      );
      expect(enDash.artist, 'Chris Brown');
      expect(enDash.title, 'War For You (Audio)');
      expect(enDash.extractedFromTitle, isTrue);

      final emDash = YtUtils.parseUnofficialTrackTitle(
        'Chris Brown — War For You',
        'Unofficial Mixtapes Hub',
      );
      expect(emDash.artist, 'Chris Brown');
      expect(emDash.title, 'War For You');
      expect(emDash.extractedFromTitle, isTrue);
    });

    test('marks extractedFromTitle false when title has no artist prefix', () {
      final plain = YtUtils.parseUnofficialTrackTitle(
        'War For You',
        'Chris Brown - Topic',
      );
      expect(plain.artist, 'Chris Brown');
      expect(plain.title, 'War For You');
      expect(plain.extractedFromTitle, isFalse);
    });
  });

  group('YtJsonParsers.parseChannelPlaylistsBrowse', () {
    test('keeps created playlists and ignores saved/liked/mix playlists', () {
      const channelId = 'UCunofficialUploader01';
      final json = <String, dynamic>{
        'contents': {
          'twoColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'selected': true,
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'itemSectionRenderer': {
                            'contents': [
                              {
                                'shelfRenderer': {
                                  'title': {'simpleText': 'Created playlists'},
                                  'content': {
                                    'gridRenderer': {
                                      'items': [
                                        {
                                          'lockupViewModel': {
                                            'contentType': 'LOCKUP_CONTENT_TYPE_PLAYLIST',
                                            'contentId': 'PL_xfiles_mixtape',
                                            'contentImage': {
                                              'collectionThumbnailViewModel': {
                                                'primaryThumbnail': {
                                                  'thumbnailViewModel': {
                                                    'image': {
                                                      'sources': [
                                                        {'url': 'https://i.ytimg.com/vi/02eB9CgGyJ0/hqdefault.jpg', 'width': 480},
                                                      ],
                                                    },
                                                    'overlays': [
                                                      {
                                                        'thumbnailOverlayBadgeViewModel': {
                                                          'thumbnailBadges': [
                                                            {
                                                              'thumbnailBadgeViewModel': {
                                                                'text': '6 videos',
                                                              },
                                                            },
                                                          ],
                                                        },
                                                      },
                                                    ],
                                                  },
                                                },
                                              },
                                            },
                                            'metadata': {
                                              'lockupMetadataViewModel': {
                                                'title': {'content': 'Chris Brown - X Files'},
                                              },
                                            },
                                          },
                                        },
                                        {
                                          'gridPlaylistRenderer': {
                                            'playlistId': 'PL_other_mix',
                                            'title': {
                                              'runs': [
                                                {'text': 'Chris Brown Unreleased'},
                                              ],
                                            },
                                            'videoCountText': {
                                              'runs': [
                                                {'text': '12 videos'},
                                              ],
                                            },
                                          },
                                        },
                                        {
                                          'gridPlaylistRenderer': {
                                            'playlistId': 'RDm3S5Cl278Hw',
                                            'title': {'simpleText': 'Mix - War For You'},
                                          },
                                        },
                                      ],
                                    },
                                  },
                                },
                              },
                              {
                                'shelfRenderer': {
                                  'title': {'simpleText': 'Saved playlists'},
                                  'content': {
                                    'gridRenderer': {
                                      'items': [
                                        {
                                          'gridPlaylistRenderer': {
                                            'playlistId': 'PL_saved_from_other',
                                            'title': {'simpleText': 'Saved Album'},
                                          },
                                        },
                                      ],
                                    },
                                  },
                                },
                              },
                            ],
                          },
                        },
                      ],
                    },
                  },
                },
              },
            ],
          },
        },
      };

      final parsed = YtJsonParsers.parseChannelPlaylistsBrowse(
        json,
        channelId: channelId,
      );

      expect(parsed.map((p) => p.id).toList(), [
        'PL_xfiles_mixtape',
        'PL_other_mix',
      ]);
      expect(parsed.first.title, 'Chris Brown - X Files');
      expect(parsed.first.videoCount, 6);
      expect(parsed[1].videoCount, 12);
    });
  });

  group('YtSearchService unofficial track resolution', () {
    MockClient buildMockClient({
      required List<Map<String, dynamic>> channelPlaylists,
      required Map<String, List<Map<String, String>>> playlistVideosById,
      String officialArtistId = 'UC_chris_brown_official',
      String uploaderChannelId = 'UC_unofficial_channel_123',
    }) {
      return MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final url = request.url.toString();

        // 1. YouTube Music artist search
        if (url.contains('music.youtube.com/youtubei/v1/search')) {
          return http.Response(
            jsonEncode({
              'contents': {
                'tabbedSearchResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'sectionListRenderer': {
                            'contents': [
                              {
                                'musicShelfRenderer': {
                                  'contents': [
                                    {
                                      'musicResponsiveListItemRenderer': {
                                        'flexColumns': [
                                          {
                                            'musicResponsiveListItemFlexColumnRenderer': {
                                              'text': {
                                                'runs': [
                                                  {'text': 'Chris Brown'},
                                                ],
                                              },
                                            },
                                          },
                                          {
                                            'musicResponsiveListItemFlexColumnRenderer': {
                                              'text': {
                                                'runs': [
                                                  {'text': 'Artist'},
                                                ],
                                              },
                                            },
                                          },
                                        ],
                                        'navigationEndpoint': {
                                          'browseEndpoint': {
                                            'browseId': officialArtistId,
                                          },
                                        },
                                        'thumbnail': {
                                          'musicThumbnailRenderer': {
                                            'thumbnail': {
                                              'thumbnails': [
                                                {'url': 'https://lh3.googleusercontent.com/cb=w200-h200'},
                                              ],
                                            },
                                          },
                                        },
                                      },
                                    },
                                  ],
                                },
                              },
                            ],
                          },
                        },
                      },
                    },
                  ],
                },
              },
            }),
            200,
          );
        }

        // 2. YouTube player fallback for uploader channelId
        if (url.contains('youtube.com/youtubei/v1/player')) {
          return http.Response(
            jsonEncode({
              'videoDetails': {
                'videoId': body['videoId'],
                'channelId': uploaderChannelId,
              },
            }),
            200,
          );
        }

        // 3. YouTube Web browse: channel playlists tab or individual playlist
        if (url.contains('youtube.com/youtubei/v1/browse')) {
          final browseId = (body['browseId'] as String?) ?? '';
          if (browseId == uploaderChannelId) {
            return http.Response(
              jsonEncode({
                'contents': {
                  'twoColumnBrowseResultsRenderer': {
                    'tabs': [
                      {
                        'tabRenderer': {
                          'selected': true,
                          'content': {
                            'sectionListRenderer': {
                              'contents': [
                                {
                                  'itemSectionRenderer': {
                                    'contents': [
                                      {
                                        'shelfRenderer': {
                                          'title': {'simpleText': 'Created playlists'},
                                          'content': {
                                            'gridRenderer': {
                                              'items': channelPlaylists,
                                            },
                                          },
                                        },
                                      },
                                    ],
                                  },
                                },
                              ],
                            },
                          },
                        },
                      },
                    ],
                  },
                },
              }),
              200,
            );
          }

          if (browseId.startsWith('VLPL')) {
            final plId = browseId.substring(2);
            final vids = playlistVideosById[plId] ?? const [];
            return http.Response(
              jsonEncode({
                'metadata': {
                  'playlistMetadataRenderer': {
                    'title': plId == 'PL_xfiles_mixtape'
                        ? 'Chris Brown - X Files'
                        : 'Chris Brown - Rarities',
                  },
                },
                'contents': {
                  'twoColumnBrowseResultsRenderer': {
                    'tabs': [
                      {
                        'tabRenderer': {
                          'content': {
                            'sectionListRenderer': {
                              'contents': [
                                {
                                  'itemSectionRenderer': {
                                    'contents': [
                                      {
                                        'playlistVideoListRenderer': {
                                          'contents': vids.map((v) {
                                            return {
                                              'playlistVideoRenderer': {
                                                'videoId': v['id'],
                                                'title': {'simpleText': v['title']},
                                                'shortBylineText': {
                                                  'runs': [
                                                    {
                                                      'text': 'Unofficial Uploader',
                                                      'navigationEndpoint': {
                                                        'browseEndpoint': {
                                                          'browseId': uploaderChannelId,
                                                        },
                                                      },
                                                    },
                                                  ],
                                                },
                                                'lengthSeconds': '215',
                                              },
                                            };
                                          }).toList(),
                                        },
                                      },
                                    ],
                                  },
                                },
                              ],
                            },
                          },
                        },
                      },
                    ],
                  },
                },
              }),
              200,
            );
          }
        }

        return http.Response('{}', 404);
      });
    }

    test('promotes single matching channel playlist into official artist album', () async {
      final mockClient = buildMockClient(
        channelPlaylists: [
          {
            'gridPlaylistRenderer': {
              'playlistId': 'PL_xfiles_mixtape',
              'title': {'simpleText': 'Chris Brown - X Files'},
              'videoCountText': {'simpleText': '2 videos'},
            },
          },
          {
            'gridPlaylistRenderer': {
              'playlistId': 'PL_unrelated_list',
              'title': {'simpleText': 'Other Artist Mix'},
              'videoCountText': {'simpleText': '3 videos'},
            },
          },
        ],
        playlistVideosById: {
          'PL_xfiles_mixtape': [
            {'id': '02eB9CgGyJ0', 'title': 'Chris Brown - War For You'},
            {'id': 'vidWait0001', 'title': 'Chris Brown - Waiting'},
          ],
          'PL_unrelated_list': [
            {'id': 'otherVid1111', 'title': 'Someone - Else'},
          ],
        },
      );

      final service = YtSearchService(
        httpClient: mockClient,
        ytInnertubeClient: YtInnertubeClient(httpClient: mockClient),
      );

      final track = Track(
        id: '02eB9CgGyJ0',
        title: 'War For You',
        artist: 'Chris Brown',
        artistId: '',
        uploaderChannelId: 'UC_unofficial_channel_123',
        album: 'Streaming Web',
        duration: 215,
        coverUrl: 'https://i.ytimg.com/vi/02eB9CgGyJ0/hqdefault.jpg',
        audioUrl: 'yt://02eB9CgGyJ0',
        source: 'youtube',
      );

      final res = await service.resolveUnofficialTrackToOfficialArtistAndAlbums(track);
      expect(res, isNotNull);
      expect(res!.officialArtist.name, 'Chris Brown');
      expect(res.officialArtist.id, 'UC_chris_brown_official');
      expect(res.candidateAlbums, hasLength(1));

      final promoted = res.candidateAlbums.first;
      expect(promoted.id, 'PL_xfiles_mixtape');
      expect(promoted.title, 'X Files');
      expect(promoted.artist, 'Chris Brown');
      expect(promoted.artistId, 'UC_chris_brown_official');
      expect(promoted.collectionType, CollectionType.album);
      expect(promoted.tracksCount, 2);
      expect(promoted.tracks.map((t) => t.title).toList(), [
        'War For You',
        'Waiting',
      ]);
      expect(
        promoted.tracks.every((t) => t.artistId == 'UC_chris_brown_official'),
        isTrue,
      );

      // Opening the promoted album via fetchAlbumDetailsAndTracks uses official artist metadata
      final details = await service.fetchAlbumDetailsAndTracks(
        Track(
          id: promoted.id,
          title: promoted.title,
          artist: promoted.artist,
          artistId: promoted.artistId,
          album: promoted.title,
          albumId: promoted.id,
          duration: 180,
          coverUrl: promoted.coverUrl,
          genre: promoted.genre,
          source: 'youtube',
        ),
      );
      expect(details.tracks, hasLength(2));
      expect(details.tracks.first.title, 'War For You');
      expect(details.tracks.first.artist, 'Chris Brown');
      expect(details.tracks.first.artistId, 'UC_chris_brown_official');
    });

    test('returns all matching playlists when multiple channel playlists contain the track', () async {
      final mockClient = buildMockClient(
        channelPlaylists: [
          {
            'gridPlaylistRenderer': {
              'playlistId': 'PL_xfiles_mixtape',
              'title': {'simpleText': 'Chris Brown - X Files'},
              'videoCountText': {'simpleText': '2 videos'},
            },
          },
          {
            'gridPlaylistRenderer': {
              'playlistId': 'PL_rarities_tape',
              'title': {'simpleText': 'Chris Brown - Rarities'},
              'videoCountText': {'simpleText': '2 videos'},
            },
          },
        ],
        playlistVideosById: {
          'PL_xfiles_mixtape': [
            {'id': '02eB9CgGyJ0', 'title': 'Chris Brown - War For You'},
          ],
          'PL_rarities_tape': [
            {'id': '02eB9CgGyJ0', 'title': 'Chris Brown - War For You'},
          ],
        },
      );

      final service = YtSearchService(
        httpClient: mockClient,
        ytInnertubeClient: YtInnertubeClient(httpClient: mockClient),
      );

      final track = Track(
        id: '02eB9CgGyJ0',
        title: 'War For You',
        artist: 'Chris Brown',
        uploaderChannelId: 'UC_unofficial_channel_123',
        album: 'Streaming Web',
        duration: 215,
        coverUrl: 'https://i.ytimg.com/vi/02eB9CgGyJ0/hqdefault.jpg',
        source: 'youtube',
      );

      final res = await service.resolveUnofficialTrackToOfficialArtistAndAlbums(track);
      expect(res, isNotNull);
      expect(res!.candidateAlbums.map((a) => a.id).toSet(), {
        'PL_xfiles_mixtape',
        'PL_rarities_tape',
      });
    });

    test('skips playlist promotion when video belongs to the official artist channel', () async {
      final mockClient = buildMockClient(
        channelPlaylists: const [],
        playlistVideosById: const {},
        officialArtistId: 'UC_chris_brown_official',
        uploaderChannelId: 'UC_chris_brown_official',
      );

      final service = YtSearchService(
        httpClient: mockClient,
        ytInnertubeClient: YtInnertubeClient(httpClient: mockClient),
      );

      final track = Track(
        id: '02eB9CgGyJ0',
        title: 'War For You',
        artist: 'Chris Brown',
        uploaderChannelId: 'UC_chris_brown_official',
        album: 'Streaming Web',
        duration: 215,
        coverUrl: 'https://i.ytimg.com/vi/02eB9CgGyJ0/hqdefault.jpg',
        source: 'youtube',
      );

      final res = await service.resolveUnofficialTrackToOfficialArtistAndAlbums(track);
      expect(res, isNull);
    });
  });

  group('YtMusicInnertubeService local promoted albums merge', () {
    test('includes promoted PL album in official artist releases while excluding standard playlists', () async {
      await DatabaseService.instance.insertOrUpdateAlbum(
        Album(
          id: 'PL_xfiles_mixtape',
          title: 'X Files',
          artist: 'Chris Brown',
          artistId: 'UC_chris_brown_official',
          coverUrl: 'https://i.ytimg.com/vi/02eB9CgGyJ0/hqdefault.jpg',
          releaseYear: 2013,
          tracksCount: 5,
          genre: 'Album',
          collectionType: CollectionType.album,
          ambientColor: '#8B5CF6',
        ),
      );
      await DatabaseService.instance.insertOrUpdateAlbum(
        Album(
          id: 'PL_regular_playlist',
          title: 'Chris Brown Best Mix',
          artist: 'Chris Brown',
          artistId: 'UC_chris_brown_official',
          coverUrl: 'https://i.ytimg.com/vi/02eB9CgGyJ0/hqdefault.jpg',
          releaseYear: 2024,
          tracksCount: 15,
          genre: 'Playlist',
          collectionType: CollectionType.playlist,
          ambientColor: '#8B5CF6',
        ),
      );

      final mockHttp = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('/youtubei/v1/browse')) {
          return http.Response(
            jsonEncode({
              'contents': {
                'singleColumnBrowseResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'sectionListRenderer': {
                            'contents': [
                              {
                                'musicCarouselShelfRenderer': {
                                  'header': {
                                    'musicCarouselShelfBasicHeaderRenderer': {
                                      'title': {
                                        'runs': [
                                          {'text': 'Albums'},
                                        ],
                                      },
                                    },
                                  },
                                  'contents': [
                                    {
                                      'musicTwoRowItemRenderer': {
                                        'title': {
                                          'runs': [
                                            {'text': 'X (Deluxe)'},
                                          ],
                                        },
                                        'subtitle': {
                                          'runs': [
                                            {'text': 'Album'},
                                            {'text': '2014'},
                                          ],
                                        },
                                        'navigationEndpoint': {
                                          'browseEndpoint': {
                                            'browseId': 'MPREb_official_x',
                                          },
                                        },
                                        'thumbnailRenderer': {
                                          'musicThumbnailRenderer': {
                                            'thumbnail': {
                                              'thumbnails': [
                                                {'url': 'https://lh3.googleusercontent.com/x=w600-h600'},
                                              ],
                                            },
                                          },
                                        },
                                      },
                                    },
                                  ],
                                },
                              },
                            ],
                          },
                        },
                      },
                    },
                  ],
                },
              },
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final innertube = YtMusicInnertubeService(
        httpClient: BrowserHttpClient(inner: mockHttp),
      );

      final discography = await innertube.getArtistReleasesAndPlaylists(
        'Chris Brown',
        artistId: 'UC_chris_brown_official',
      );

      expect(
        discography.releases.map((a) => a.id).toSet(),
        {'MPREb_official_x', 'PL_xfiles_mixtape'},
      );
      expect(
        discography.releases.any((a) => a.id == 'PL_regular_playlist'),
        isFalse,
      );
    });
  });

  group('AudioProvider & UnofficialAlbumPickerSheet orchestration', () {
    test('automatically persists single promoted album to SQLite and updates track', () async {
      final provider = AudioProvider();
      addTearDown(provider.dispose);

      final officialArtist = Artist(
        id: 'UC_chris_brown_official',
        name: 'Chris Brown',
        avatarUrl: 'https://lh3.googleusercontent.com/cb=w400-h400',
        bannerUrl: '',
      );
      final promotedAlbum = Album(
        id: 'PL_xfiles_mixtape',
        title: 'X Files',
        artist: 'Chris Brown',
        artistId: 'UC_chris_brown_official',
        coverUrl: 'https://i.ytimg.com/vi/02eB9CgGyJ0/hqdefault.jpg',
        releaseYear: 2013,
        tracksCount: 5,
        genre: 'Album',
        collectionType: CollectionType.album,
        ambientColor: '#8B5CF6',
      );

      provider.debugUnofficialResolutionOverride = (_) async => (
            officialArtist: officialArtist,
            uploaderChannelId: 'UC_unofficial_channel_123',
            candidateAlbums: [promotedAlbum],
          );

      final unofficialTrack = Track(
        id: '02eB9CgGyJ0',
        title: 'War For You',
        artist: 'Chris Brown',
        uploaderChannelId: 'UC_unofficial_channel_123',
        album: 'Streaming Web',
        duration: 215,
        coverUrl: 'https://i.ytimg.com/vi/02eB9CgGyJ0/hqdefault.jpg',
        audioUrl: 'yt://02eB9CgGyJ0',
        source: 'youtube',
      );

      final resolved = await provider.resolveUnofficialTrackContext(unofficialTrack);

      expect(resolved.artist, 'Chris Brown');
      expect(resolved.artistId, 'UC_chris_brown_official');
      expect(resolved.album, 'X Files');
      expect(resolved.albumId, 'PL_xfiles_mixtape');

      final storedAlbum = await DatabaseService.instance.getAlbum('PL_xfiles_mixtape');
      expect(storedAlbum, isNotNull);
      expect(storedAlbum!.artistId, 'UC_chris_brown_official');
      expect(storedAlbum.collectionType, CollectionType.album);
    });

    testWidgets('prompts user with UnofficialAlbumPickerSheet when multiple playlists match', (tester) async {
      final provider = AudioProvider();
      addTearDown(provider.dispose);
      provider.isUnofficialAlbumPickerAttached = true;

      final officialArtist = Artist(
        id: 'UC_chris_brown_official',
        name: 'Chris Brown',
        avatarUrl: 'https://lh3.googleusercontent.com/cb=w400-h400',
        bannerUrl: '',
      );
      final album1 = Album(
        id: 'PL_xfiles_mixtape',
        title: 'X Files',
        artist: 'Chris Brown',
        artistId: 'UC_chris_brown_official',
        coverUrl: '',
        releaseYear: 2013,
        tracksCount: 5,
        genre: 'Album',
        collectionType: CollectionType.album,
        ambientColor: '#8B5CF6',
      );
      final album2 = Album(
        id: 'PL_rarities_tape',
        title: 'Rarities',
        artist: 'Chris Brown',
        artistId: 'UC_chris_brown_official',
        coverUrl: '',
        releaseYear: 2015,
        tracksCount: 8,
        genre: 'Album',
        collectionType: CollectionType.album,
        ambientColor: '#EC4899',
      );

      provider.debugUnofficialResolutionOverride = (_) async => (
            officialArtist: officialArtist,
            uploaderChannelId: 'UC_unofficial_channel_123',
            candidateAlbums: [album1, album2],
          );

      final track = Track(
        id: '02eB9CgGyJ0',
        title: 'War For You',
        artist: 'Chris Brown',
        uploaderChannelId: 'UC_unofficial_channel_123',
        album: 'Streaming Web',
        duration: 215,
        coverUrl: '',
        audioUrl: 'yt://02eB9CgGyJ0',
        source: 'youtube',
      );

      late BuildContext rootContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                rootContext = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      provider.unofficialAlbumSelectionNotifier.addListener(() {
        final req = provider.unofficialAlbumSelectionNotifier.value;
        if (req != null && !req.isCompleted) {
          UnofficialAlbumPickerSheet.show(rootContext, req);
        }
      });

      final future = provider.resolveUnofficialTrackContext(track);
      await tester.pumpAndSettle();

      expect(find.text('X Files'), findsOneWidget);
      expect(find.text('Rarities'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('unofficial_album_candidate_2')));
      await tester.pumpAndSettle();

      final resolved = await tester.runAsync(() => future);
      expect(resolved, isNotNull);
      expect(resolved!.albumId, 'PL_rarities_tape');
      expect(resolved.album, 'Rarities');

      final stored = await tester.runAsync(
        () => DatabaseService.instance.getAlbum('PL_rarities_tape'),
      );
      expect(stored, isNotNull);
      expect(
        await tester.runAsync(
          () => DatabaseService.instance.getAlbum('PL_xfiles_mixtape'),
        ),
        isNull,
      );
    });

    testWidgets('keep-single button cancels promotion and leaves track without promoted album', (tester) async {
      final request = UnofficialAlbumPickerRequest(
        track: Track(
          id: '02eB9CgGyJ0',
          title: 'War For You',
          artist: 'Chris Brown',
          coverUrl: '',
          duration: 215,
          source: 'youtube',
        ),
        officialArtist: Artist(
          id: 'UC_chris_brown_official',
          name: 'Chris Brown',
          avatarUrl: '',
          bannerUrl: '',
        ),
        candidates: [
          Album(
            id: 'PL_xfiles_mixtape',
            title: 'X Files',
            artist: 'Chris Brown',
            artistId: 'UC_chris_brown_official',
            coverUrl: '',
            releaseYear: 2013,
            tracksCount: 5,
            genre: 'Album',
            ambientColor: '#8B5CF6',
          ),
          Album(
            id: 'PL_rarities_tape',
            title: 'Rarities',
            artist: 'Chris Brown',
            artistId: 'UC_chris_brown_official',
            coverUrl: '',
            releaseYear: 2015,
            tracksCount: 8,
            genre: 'Album',
            ambientColor: '#EC4899',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => UnofficialAlbumPickerSheet.show(context, request),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('unofficial_album_keep_single')));
      await tester.pumpAndSettle();

      expect(await request.future, isNull);
    });
  });
}
