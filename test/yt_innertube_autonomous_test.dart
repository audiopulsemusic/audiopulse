import 'dart:convert';
import 'dart:io';

import 'package:audiopulse_flutter/services/fetch/innertube/yt_innertube.dart';
import 'package:audiopulse_flutter/services/fetch/yt_stream_resolver.dart';
import 'package:audiopulse_flutter/services/network/network_exception.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('YtJsonParsers — Player Manifest & Sécurité OWASP', () {
    test('extrait flux muxé (itag 18) et audio purs (itag 140/251), ignore vidéo muette et URLs non-YouTube', () {
      final payload = <String, dynamic>{
        'playabilityStatus': {'status': 'OK'},
        'streamingData': {
          'formats': [
            {
              'itag': 18,
              'url':
                  'https://rr1---sn-25ge7nsk.googlevideo.com/videoplayback?itag=18&ratebypass=yes',
              'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
              'bitrate': 520000,
              'contentLength': '12500000',
            },
          ],
          'adaptiveFormats': [
            // Audio pur M4A avec taille uniquement dans clen= de l'URL
            {
              'itag': 140,
              'url':
                  'https://rr2---sn-25ge7nsk.googlevideo.com/videoplayback?itag=140&clen=3456789',
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 130400,
            },
            // Audio pur Opus haute qualité
            {
              'itag': 251,
              'url':
                  'https://rr3---sn-25ge7nsk.googlevideo.com/videoplayback?itag=251',
              'mimeType': 'audio/webm; codecs="opus"',
              'bitrate': 162000,
              'contentLength': '4100000',
            },
            // Piste vidéo adaptative muette -> doit être ignorée
            {
              'itag': 137,
              'url':
                  'https://rr3---sn-25ge7nsk.googlevideo.com/videoplayback?itag=137',
              'mimeType': 'video/mp4; codecs="avc1.640028"',
              'bitrate': 2500000,
              'contentLength': '45000000',
            },
            // Tentative SSRF vers hôte externe / IP privée -> doit être rejetée
            {
              'itag': 139,
              'url': 'https://192.168.1.10/malicious.m4a?clen=50000',
              'mimeType': 'audio/mp4; codecs="mp4a.40.5"',
              'bitrate': 48000,
              'contentLength': '50000',
            },
            {
              'itag': 250,
              'url': 'https://evil.example.com/stream.webm',
              'mimeType': 'audio/webm; codecs="opus"',
              'bitrate': 70000,
              'contentLength': '90000',
            },
          ],
        },
      };

      final parsed = YtJsonParsers.parsePlayerResponse(
        payload,
        clientId: 'android_sdkless',
      );

      expect(parsed.playabilityStatus, 'OK');
      expect(parsed.manifest.streams.length, 3);
      expect(parsed.manifest.muxed.map((s) => s.tag).toList(), [18]);
      expect(
        parsed.manifest.audioOnly.map((s) => s.tag).toList(),
        [140, 251],
      );

      final m4a = parsed.manifest.audioOnly.firstWhere((s) => s.tag == 140);
      expect(m4a.totalBytes, 3456789);
      expect(m4a.container, YtStreamContainer.mp4);
      expect(m4a.trueAudioBitrateKbps, 130);

      final muxed18 = parsed.manifest.muxed.first;
      expect(muxed18.hasRateBypass, isTrue);
      expect(muxed18.trueAudioBitrateKbps, 96);

      final bestAudio = parsed.manifest.audioOnly.withHighestBitrate();
      expect(bestAudio.tag, 251);
      expect(bestAudio.container, YtStreamContainer.webm);
    });

    test('retourne un manifeste vide avec la raison si playabilityStatus != OK', () {
      final parsed = YtJsonParsers.parsePlayerResponse({
        'playabilityStatus': {
          'status': 'LOGIN_REQUIRED',
          'reason': 'Sign in to confirm you’re not a bot',
        },
      });

      expect(parsed.manifest.isEmpty, isTrue);
      expect(parsed.playabilityStatus, 'LOGIN_REQUIRED');
      expect(parsed.reason, contains('not a bot'));
    });
  });

  group('YtJsonParsers — Search & Browse résilients (anciens + nouveaux schémas)', () {
    test('parseSearchVideos extrait les vidéos quelle que soit la profondeur JSON', () {
      final json = <String, dynamic>{
        'contents': {
          'twoColumnSearchResultsRenderer': {
            'primaryContents': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'itemSectionRenderer': {
                      'contents': [
                        {
                          'videoRenderer': {
                            'videoId': 'bKRCnm0T5ok',
                            'title': {
                              'runs': [
                                {'text': 'Daft Punk - Veridis Quo'}
                              ]
                            },
                            'ownerText': {
                              'runs': [
                                {
                                  'text': 'Daft Punk - Topic',
                                  'navigationEndpoint': {
                                    'browseEndpoint': {
                                      'browseId': 'UC_daft_punk_123456'
                                    }
                                  }
                                }
                              ]
                            },
                            'lengthText': {'simpleText': '5:45'},
                            'viewCountText': {'simpleText': '14,250,000 views'},
                          }
                        }
                      ]
                    }
                  }
                ]
              }
            }
          }
        }
      };

      final videos = YtJsonParsers.parseSearchVideos(json);
      expect(videos.length, 1);
      expect(videos.first.id, 'bKRCnm0T5ok');
      expect(videos.first.title, 'Daft Punk - Veridis Quo');
      expect(videos.first.author, 'Daft Punk - Topic');
      expect(videos.first.channelId, 'UC_daft_punk_123456');
      expect(videos.first.durationSeconds, 345);
      expect(videos.first.viewCount, 14250000);
      expect(
        videos.first.thumbnailUrl,
        'https://i.ytimg.com/vi/bKRCnm0T5ok/hqdefault.jpg',
      );
    });

    test('parseSearchPlaylists supporte à la fois playlistRenderer et lockupViewModel', () {
      final json = <String, dynamic>{
        'contents': [
          {
            'playlistRenderer': {
              'playlistId': 'PL_classic_01',
              'title': {'simpleText': 'Discovery (Official Album)'},
              'videoCount': '14',
              'thumbnails': [
                {
                  'thumbnails': [
                    {
                      'url': 'https://i.ytimg.com/vi/abc12345678/hqdefault.jpg',
                      'width': 480
                    }
                  ]
                }
              ],
            }
          },
          {
            'lockupViewModel': {
              'contentId': 'OLAK5uy_modern_02',
              'contentType': 'LOCKUP_CONTENT_TYPE_PLAYLIST',
              'metadata': {
                'lockupMetadataViewModel': {
                  'title': {'content': 'Random Access Memories'}
                }
              },
              'contentImage': {
                'collectionThumbnailViewModel': {
                  'primaryThumbnail': {
                    'thumbnailViewModel': {
                      'image': {
                        'sources': [
                          {
                            'url':
                                'https://i.ytimg.com/vi/def12345678/hqdefault.jpg',
                            'width': 720
                          }
                        ]
                      },
                      'overlays': [
                        {
                          'thumbnailOverlayBadgeViewModel': {
                            'thumbnailBadges': [
                              {
                                'thumbnailBadgeViewModel': {'text': '13 videos'}
                              }
                            ]
                          }
                        }
                      ]
                    }
                  }
                }
              }
            }
          },
        ],
      };

      final playlists = YtJsonParsers.parseSearchPlaylists(json);
      expect(playlists.length, 2);
      expect(playlists[0].id, 'PL_classic_01');
      expect(playlists[0].videoCount, 14);
      expect(playlists[1].id, 'OLAK5uy_modern_02');
      expect(playlists[1].title, 'Random Access Memories');
      expect(playlists[1].videoCount, 13);
    });

    test('parseSearchChannels & parseChannelBrowse supportent protocol-relative URLs et pageHeaderViewModel', () {
      final searchJson = <String, dynamic>{
        'contents': [
          {
            'channelRenderer': {
              'channelId': 'UC_artist_channel_99',
              'title': {'simpleText': 'The Weeknd'},
              'thumbnail': {
                'thumbnails': [
                  {
                    'url': '//yt3.ggpht.com/avatar_hd.jpg',
                    'width': 800,
                  }
                ]
              },
            }
          }
        ]
      };

      final channels = YtJsonParsers.parseSearchChannels(searchJson);
      expect(channels.length, 1);
      expect(channels.first.id, 'UC_artist_channel_99');
      expect(channels.first.logoUrl, 'https://yt3.ggpht.com/avatar_hd.jpg');

      final browseJson = <String, dynamic>{
        'header': {
          'pageHeaderRenderer': {
            'content': {
              'pageHeaderViewModel': {
                'title': {
                  'dynamicTextViewModel': {
                    'text': {'content': 'The Weeknd'}
                  }
                },
                'image': {
                  'decoratedAvatarViewModel': {
                    'avatar': {
                      'avatarViewModel': {
                        'image': {
                          'sources': [
                            {
                              'url': 'https://yt3.ggpht.com/logo_1080.jpg',
                              'width': 1080
                            }
                          ]
                        }
                      }
                    }
                  }
                },
                'banner': {
                  'imageBannerViewModel': {
                    'image': {
                      'sources': [
                        {
                          'url': 'https://yt3.googleusercontent.com/banner_2560.jpg',
                          'width': 2560
                        }
                      ]
                    }
                  }
                }
              }
            }
          }
        }
      };

      final channel = YtJsonParsers.parseChannelBrowse(
        browseJson,
        channelId: 'UC_artist_channel_99',
      );
      expect(channel, isNotNull);
      expect(channel!.title, 'The Weeknd');
      expect(channel.logoUrl, 'https://yt3.ggpht.com/logo_1080.jpg');
      expect(
        channel.bannerUrl,
        'https://yt3.googleusercontent.com/banner_2560.jpg',
      );
    });

    test('parsePlaylistBrowse supporte playlistVideoRenderer classique et lockupViewModel 2026 + continuationItemViewModel', () {
      final browseJson = <String, dynamic>{
        'metadata': {
          'playlistMetadataRenderer': {'title': 'Discovery'}
        },
        'contents': [
          {
            'playlistVideoRenderer': {
              'videoId': 'bKRCnm0T5ok',
              'title': {'simpleText': 'Veridis Quo'},
              'shortBylineText': {
                'runs': [
                  {
                    'text': 'Daft Punk',
                    'navigationEndpoint': {
                      'browseEndpoint': {'browseId': 'UC_kRDKYrUlrbtrSiyu5Tflg'}
                    }
                  }
                ]
              },
              'lengthText': {'simpleText': '5:45'},
            }
          },
          {
            'lockupViewModel': {
              'contentId': 'FGBhQbmPwH8',
              'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
              'contentImage': {
                'thumbnailViewModel': {
                  'overlays': [
                    {
                      'thumbnailBottomOverlayViewModel': {
                        'badges': [
                          {
                            'thumbnailBadgeViewModel': {'text': '5:22'}
                          }
                        ]
                      }
                    }
                  ]
                }
              },
              'metadata': {
                'lockupMetadataViewModel': {
                  'title': {'content': 'Daft Punk - One More Time'},
                  'image': {
                    'rendererContext': {
                      'browseEndpoint': {'browseId': 'UC_kRDKYrUlrbtrSiyu5Tflg'}
                    }
                  },
                  'metadata': {
                    'contentMetadataViewModel': {
                      'metadataRows': [
                        {
                          'metadataParts': [
                            {
                              'text': {'content': 'Daft Punk'}
                            }
                          ]
                        }
                      ]
                    }
                  }
                }
              }
            }
          },
          {
            'continuationItemViewModel': {
              'continuationCommand': {
                'innertubeCommand': {
                  'continuationCommand': {'token': 'NEXT_PAGE_TOKEN_2026'}
                }
              }
            }
          }
        ]
      };

      final parsed = YtJsonParsers.parsePlaylistBrowse(
        browseJson,
        playlistId: 'PLSdoVPM5WnndLX6Ngmb8wktMF61dJirKl',
      );
      expect(parsed.playlist.title, 'Discovery');
      expect(parsed.playlist.videos.length, 2);
      expect(parsed.playlist.videos[0].id, 'bKRCnm0T5ok');
      expect(parsed.playlist.videos[0].durationSeconds, 345);
      expect(parsed.playlist.videos[1].id, 'FGBhQbmPwH8');
      expect(parsed.playlist.videos[1].title, 'Daft Punk - One More Time');
      expect(parsed.playlist.videos[1].author, 'Daft Punk');
      expect(parsed.playlist.videos[1].channelId, 'UC_kRDKYrUlrbtrSiyu5Tflg');
      expect(parsed.playlist.videos[1].durationSeconds, 322);
      expect(parsed.continuationToken, 'NEXT_PAGE_TOKEN_2026');
    });
  });

  group('YtClientHealthTracker & YtInnertubeClient — Auto-guérison (Circuit-Breaker)', () {
    test('bascule automatiquement sur android_vr quand android_sdkless subit des 403 et le met en quarantaine', () async {
      var now = DateTime.utc(2026, 12, 18, 14, 0);
      final tracker = YtClientHealthTracker(
        failureThreshold: 2,
        cooldownDuration: const Duration(hours: 6),
        clock: () => now,
      );

      int sdklessCalls = 0;
      int vrCalls = 0;

      final mockHttp = MockClient((request) async {
        // Sonde CDN Range: bytes=0-0
        if (request.method == 'GET' &&
            request.url.host.endsWith('.googlevideo.com')) {
          final fromClient = request.url.queryParameters['c'] ?? '';
          if (fromClient == 'ANDROID_SDKLESS') {
            return http.Response('Forbidden', 403);
          }
          return http.Response.bytes([0], 206);
        }

        // Endpoint InnerTube /youtubei/v1/player
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final clientName =
            ((body['context'] as Map)['client'] as Map)['clientName'] as String;

        if (clientName == 'ANDROID') {
          sdklessCalls++;
          return http.Response(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'itag': 140,
                    'url':
                        'https://rr1---sn.googlevideo.com/videoplayback?itag=140&c=ANDROID_SDKLESS',
                    'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                    'bitrate': 128000,
                    'contentLength': '3000000',
                  }
                ]
              }
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (clientName == 'ANDROID_VR') {
          vrCalls++;
          return http.Response(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'itag': 251,
                    'url':
                        'https://rr1---sn.googlevideo.com/videoplayback?itag=251&c=ANDROID_VR',
                    'mimeType': 'audio/webm; codecs="opus"',
                    'bitrate': 160000,
                    'contentLength': '3800000',
                  }
                ]
              }
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response('Not Found', 404);
      });

      final client = YtInnertubeClient(
        httpClient: mockHttp,
        healthTracker: tracker,
        hostResolver: (_) async => [InternetAddress('142.250.74.206')],
      );

      final profiles = [
        YtClientProfiles.androidSdkless,
        YtClientProfiles.androidVr,
      ];

      // Appel 1 : android_sdkless reçoit un 403 CDN -> fallback transparent sur android_vr
      final m1 = await client.getStreamManifest(
        'bKRCnm0T5ok',
        profiles: profiles,
      );
      expect(m1.audioOnly.first.clientId, 'android_vr');
      expect(sdklessCalls, 1);
      expect(vrCalls, 1);
      expect(tracker.isInCooldown('android_sdkless'), isFalse);

      // Appel 2 : android_vr a 0 échec vs 1 échec pour android_sdkless -> android_vr est déjà préféré !
      // Forçons un test explicite sur android_sdkless seul pour atteindre le seuil de quarantaine (2 échecs).
      await expectLater(
        () => client.getStreamManifest(
          'bKRCnm0T5ok',
          profiles: [YtClientProfiles.androidSdkless],
        ),
        throwsA(isA<NetworkException>()),
      );
      expect(tracker.isInCooldown('android_sdkless'), isTrue);

      // Appel 3 : tant que la quarantaine (6h) est active, android_sdkless est relégué derrière android_vr
      // -> 0 requête gaspillée sur android_sdkless !
      final sdklessBefore = sdklessCalls;
      final m3 = await client.getStreamManifest(
        'bKRCnm0T5ok',
        profiles: profiles,
      );
      expect(m3.audioOnly.first.tag, 251);
      expect(sdklessCalls, sdklessBefore);

      // Après expiration des 6h de cooldown, android_sdkless sort de quarantaine
      now = now.add(const Duration(hours: 7));
      expect(tracker.isInCooldown('android_sdkless'), isFalse);
    });

    test('openByteStream bloque toute redirection vers une IP privée / hors CDN YouTube (anti-SSRF)', () async {
      final mockHttp = MockClient((request) async {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://127.0.0.1/secret'},
        );
      });

      final client = YtInnertubeClient(
        httpClient: mockHttp,
        hostResolver: (_) async => [InternetAddress('142.250.74.206')],
      );

      final streamInfo = YtStreamInfo(
        tag: 140,
        url: Uri.parse('https://rr1---sn.googlevideo.com/videoplayback?itag=140'),
        container: YtStreamContainer.mp4,
        totalBytes: 1000,
        bitrateBps: 128000,
        isAudioOnly: true,
      );

      await expectLater(
        client.openByteStream(streamInfo, start: 0, endExclusive: 512).toList(),
        throwsA(isA<SecurityValidationException>()),
      );
    });

    test('isole le visitorData par profil (WEB vs VISIONOS), rejette les flux bridés à 1 Mio et purge la quarantaine legacy v1', () async {
      // Simule un téléphone Android ayant mis visionos en quarantaine sous l'ancienne clé v1
      SharedPreferences.setMockInitialValues({
        'yt_innertube_client_health_v1': jsonEncode({
          'visionos': {
            'failures': 5,
            'cooldownUntilMs': DateTime.now().add(const Duration(hours: 5)).millisecondsSinceEpoch,
          },
        }),
      });

      final tracker = YtClientHealthTracker();
      await tracker.hydrate();
      expect(tracker.isInCooldown('visionos'), isFalse);

      String? playerReceivedVisitor;
      String? probedRangeHeader;

      final mockHttp = MockClient((request) async {
        // 1. Recherche WEB renvoie un visitorData WEB incompatible avec VISIONOS
        if (request.url.path.endsWith('/search')) {
          return http.Response(
            jsonEncode({
              'responseContext': {'visitorData': 'CgtXRUJfUE9JU09ORURfVklTSVRPUg%3D%3D'},
              'contents': const [],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        // 2. Endpoint guide appelé avec le contexte VISIONOS renvoie un jeton VISIONOS sain
        if (request.url.path.endsWith('/guide')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final clientName =
              ((body['context'] as Map)['client'] as Map)['clientName'] as String;
          expect(clientName, 'VISIONOS');
          return http.Response(
            jsonEncode({
              'responseContext': {'visitorData': 'CgtWSVNJT05PU19DTEVBTl9UT0tFTg%3D%3D'},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        // 3. Endpoint player : android_sdkless bridé à 1 Mio, visionos complet
        if (request.url.path.endsWith('/player')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final clientMap = (body['context'] as Map)['client'] as Map;
          final clientName = clientMap['clientName'] as String;

          if (clientName == 'ANDROID') {
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 251,
                      'url': 'https://rr1---sn.googlevideo.com/videoplayback?itag=251&c=ANDROID',
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 160000,
                      'contentLength': '5000000',
                    }
                  ]
                }
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          if (clientName == 'VISIONOS') {
            playerReceivedVisitor = clientMap['visitorData'] as String?;
            if (playerReceivedVisitor == 'CgtXRUJfUE9JU09ORURfVklTSVRPUg%3D%3D') {
              return http.Response('{"error":{"code":400,"status":"FAILED_PRECONDITION"}}', 400);
            }
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 251,
                      'url': 'https://rr1---sn.googlevideo.com/videoplayback?itag=251&c=VISIONOS',
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 160000,
                      'contentLength': '5000000',
                    }
                  ]
                }
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
        }

        // 4. Sonde CDN : reproduit fidèlement le piège YouTube 2026 où un client ANDROID
        // répond 206 sur 1 octet (`bytes=1048576-1048576`) mais 403 sur une plage > 1 Mio.
        if (request.method == 'GET' && request.url.host.endsWith('.googlevideo.com')) {
          final range = request.headers['Range'] ?? '';
          probedRangeHeader = range;
          if (request.url.queryParameters['c'] == 'ANDROID') {
            if (range == 'bytes=1048576-1048576') {
              return http.Response.bytes([0], 206);
            }
            return http.Response('Forbidden past 1 MiB', 403);
          }
          return http.Response.bytes([0x1A, 0x45, 0xDF, 0xA3], 206);
        }

        return http.Response('Not Found', 404);
      });

      final client = YtInnertubeClient(
        httpClient: mockHttp,
        healthTracker: tracker,
        hostResolver: (_) async => [InternetAddress('142.250.74.206')],
      );

      // Une recherche WEB préalable ne doit jamais contaminer le visitorData de VISIONOS
      await client.searchVideos('Daft Punk');

      // Même si androidSdkless est testé avant visionOs, la sonde > 1 Mio (0-1310719)
      // détecte immédiatement son blocage 403 et bascule sur visionOs.
      final manifest = await client.getStreamManifest(
        'TCd6PfxOy0Y',
        profiles: [YtClientProfiles.androidSdkless, YtClientProfiles.visionOs],
      );

      expect(playerReceivedVisitor, 'CgtWSVNJT05PU19DTEVBTl9UT0tFTg%3D%3D');
      expect(probedRangeHeader, 'bytes=0-1310719');
      expect(manifest.audioOnly.single.clientId, 'visionos');
    });

    test('openByteStream reprend exactement au curseur après une coupure réseau mobile transitoire', () async {
      int attemptsOnSecondChunk = 0;
      final requestedRanges = <String>[];

      final mockHttp = MockClient((request) async {
        final range = request.headers['Range']!;
        requestedRanges.add(range);
        if (range == 'bytes=256-511' && attemptsOnSecondChunk == 0) {
          attemptsOnSecondChunk++;
          throw const SocketException('Connection reset by peer', osError: OSError('ECONNRESET', 54));
        }
        final parts = range.replaceFirst('bytes=', '').split('-');
        final start = int.parse(parts[0]);
        final end = int.parse(parts[1]);
        return http.Response.bytes(
          List<int>.generate(end - start + 1, (i) => (start + i) & 0xFF),
          206,
        );
      });

      final client = YtInnertubeClient(
        httpClient: mockHttp,
        hostResolver: (_) async => [InternetAddress('142.250.74.206')],
        retryInterval: const Duration(milliseconds: 5),
      );

      final streamInfo = YtStreamInfo(
        tag: 251,
        url: Uri.parse('https://rr1---sn.googlevideo.com/videoplayback?itag=251&c=VISIONOS'),
        container: YtStreamContainer.webm,
        totalBytes: 600,
        bitrateBps: 160000,
        isAudioOnly: true,
        clientId: 'visionos',
      );

      final collected = <int>[];
      await for (final chunk in client.openByteStream(streamInfo, maxChunkBytes: 256)) {
        collected.addAll(chunk);
      }

      expect(collected.length, 600);
      expect(collected, List<int>.generate(600, (i) => i & 0xFF));
      expect(requestedRanges, [
        'bytes=0-255',
        'bytes=256-511', // échoue (SocketException)
        'bytes=256-511', // reprend sans repartir de 0 !
        'bytes=512-599',
      ]);
    });

    test('YouTubeAudioSource (streaming direct) réessaie et reprend à l\'octet exact après coupure réseau', () async {
      var transientFailed = false;
      final requestedRanges = <String>[];

      final mockHttp = MockClient((request) async {
        final range = request.headers['Range']!;
        requestedRanges.add(range);
        if (!transientFailed) {
          transientFailed = true;
          throw const SocketException('Temporary mobile drop', osError: OSError('ENETUNREACH', 51));
        }
        return http.Response.bytes(
          List<int>.generate(128, (i) => i),
          206,
        );
      });

      final streamInfo = YtStreamInfo(
        tag: 140,
        url: Uri.parse('https://rr1---sn.googlevideo.com/videoplayback?itag=140'),
        container: YtStreamContainer.mp4,
        totalBytes: 128,
        bitrateBps: 128000,
        isAudioOnly: true,
      );

      final source = YouTubeAudioSource(
        streamInfo: streamInfo,
        httpClient: mockHttp,
        retryInterval: const Duration(milliseconds: 5),
      );

      final response = await source.request(0, 128);
      final bytes = <int>[];
      await for (final chunk in response.stream) {
        bytes.addAll(chunk);
      }

      expect(bytes, List<int>.generate(128, (i) => i));
      expect(requestedRanges, ['bytes=0-127', 'bytes=0-127']);
    });
  });
}
