import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_music_source_youtube/music_source_youtube.dart';
import 'package:test/test.dart';

Map<String, dynamic> _validYtItem(int i) => <String, dynamic>{
  'videoId': 'yt_vid_$i',
  'title': 'Song Title $i',
  'videoType': i.isEven ? 'MUSIC_VIDEO_TYPE_ATV' : 'MUSIC_VIDEO_TYPE_OMV',
  'artists': [
    {'name': 'Band $i'},
  ],
  'album': {'name': 'LP $i'},
  'durationSeconds': 210 + i,
  'audioOnlyAvailability': 'FEATURE_AVAILABILITY_ALLOWED',
  'streamingData': {'adaptiveFormats': [{'url': 'https://example.com/$i'}]},
};

void main() {
  group('YouTubeMusicSource _filterAds (24 real-world cases)', () {
    test('keeps 12 valid tracks and filters 12 podcast/UGC/promo/short/unplayable items',
        () async {
      final rawItems = <Map<String, dynamic>>[
        for (var i = 1; i <= 12; i++) _validYtItem(i),
        // 12 filtered items matching every rule in Section 4.3:
        {..._validYtItem(101), 'videoType': 'PODCAST_EPISODE'},
        {..._validYtItem(102), 'videoType': 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE'},
        {..._validYtItem(103), 'videoType': 'UGC'},
        {..._validYtItem(104), 'videoType': 'MUSIC_VIDEO_TYPE_UGC'},
        {..._validYtItem(105), 'title': 'Реклама нового тарифа'},
        {..._validYtItem(106), 'title': 'Специальное Промо недели'},
        {..._validYtItem(107), 'title': 'Sponsored Playlist Spotlight'},
        {..._validYtItem(108), 'title': 'Ad: Try Premium Free'},
        {..._validYtItem(109), 'durationSeconds': 18}, // < 30s
        {..._validYtItem(110), 'artists': const <dynamic>[]}, // no artist
        {..._validYtItem(111), 'album': null}, // no album
        {
          ..._validYtItem(112),
          'audioOnlyAvailability': 'FEATURE_AVAILABILITY_UNSUPPORTED',
        },
        {..._validYtItem(113), 'streamingData': const <String, dynamic>{}},
      ];

      final source = YouTubeMusicSource(
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        tokenVault: InMemoryTokenVault(),
        filterAdsEnabled: true,
      );

      final filtered = await source
          .filterRawRecommendations(Stream.fromIterable(rawItems))
          .toList();

      expect(filtered.length, 12);
      expect(
        filtered.map((t) => t.sourceId),
        equals([for (var i = 1; i <= 12; i++) 'yt_vid_$i']),
      );
    });

    test('filterAds: false bypasses heuristic filtering', () async {
      final source = YouTubeMusicSource(
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        tokenVault: InMemoryTokenVault(),
        filterAdsEnabled: false,
      );

      final result = await source
          .filterRawRecommendations(
            Stream.fromIterable([
              {..._validYtItem(200), 'title': 'Sponsored Test', 'durationSeconds': 12},
            ]),
          )
          .toList();
      expect(result.length, 1);
      expect(result.first.sourceId, 'yt_vid_200');
    });

    test('computes real SAPISIDHASH, parses real InnerTube renderers, and falls back to IOS player URL',
        () async {
      final hash = YouTubeMusicSource.buildSapisidHash(
        'SID=abc; SAPISID=my_sapisid_value; HSID=xyz',
        timestampSeconds: 1700000000,
      );
      expect(hash, startsWith('SAPISIDHASH 1700000000_'));
      expect(hash!.split('_').last.length, 40);

      final vault = InMemoryTokenVault();
      await vault.saveSession(
        'youtube',
        const AuthSession(
          accessToken: '',
          cookies: 'SAPISID=my_sapisid_value; SID=abc',
        ),
      );

      String? capturedAuth;
      var playerCalls = 0;
      final mockClient = MockClient((request) async {
        capturedAuth = request.headers['Authorization'];
        if (request.url.path.endsWith('/browse')) {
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
                                'musicShelfRenderer': {
                                  'contents': [
                                    {
                                      'musicResponsiveListItemRenderer': {
                                        'playlistItemData': {'videoId': 'real_yt_1'},
                                        'flexColumns': [
                                          {
                                            'musicResponsiveListItemFlexColumnRenderer': {
                                              'text': {
                                                'runs': [
                                                  {'text': 'Midnight City'},
                                                ],
                                              },
                                            },
                                          },
                                          {
                                            'musicResponsiveListItemFlexColumnRenderer': {
                                              'text': {
                                                'runs': [
                                                  {
                                                    'text': 'M83',
                                                    'navigationEndpoint': {
                                                      'browseEndpoint': {
                                                        'browseId': 'UC_m83',
                                                      },
                                                    },
                                                  },
                                                  {'text': ' • '},
                                                  {
                                                    'text': 'Hurry Up',
                                                    'navigationEndpoint': {
                                                      'browseEndpoint': {
                                                        'browseId': 'MPREb_album1',
                                                      },
                                                    },
                                                  },
                                                  {'text': ' • '},
                                                  {'text': '4:03'},
                                                ],
                                              },
                                            },
                                          },
                                        ],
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
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path.endsWith('/player')) {
          playerCalls++;
          if (playerCalls == 1) {
            // WEB_REMIX returns obfuscated signatureCipher without direct url
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'mimeType': 'audio/mp4',
                      'bitrate': 128000,
                      'signatureCipher': 's=abc&url=https://blocked',
                    },
                  ],
                },
              }),
              200,
            );
          }
          // IOS client fallback returns direct playable audio URL
          return http.Response(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'mimeType': 'audio/mp4',
                    'bitrate': 160000,
                    'url': 'https://rr1.googlevideo.com/videoplayback?id=real_yt_1',
                  },
                ],
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final source = YouTubeMusicSource(httpClient: mockClient, tokenVault: vault);
      final tracks = await source.getRecommendations().toList();
      expect(capturedAuth, startsWith('SAPISIDHASH '));
      expect(tracks.length, 1);
      expect(tracks.first.sourceId, 'real_yt_1');
      expect(tracks.first.title, 'Midnight City');
      expect(tracks.first.artist, 'M83');
      expect(tracks.first.album, 'Hurry Up');

      final playback = await source.resolvePlayback('real_yt_1');
      expect(playback, isA<DirectStreamSource>());
      expect(
        (playback as DirectStreamSource).url.toString(),
        contains('googlevideo.com'),
      );
      expect(playerCalls, 2);
    });

    test('loads user playlists from FEmusic_liked_playlists + FEmusic_library_landing and keeps playlist tracks without album column',
        () async {
      final vault = InMemoryTokenVault();
      await vault.saveSession(
        'youtube',
        const AuthSession(
          accessToken: '',
          cookies: 'SAPISID=test_sapisid; SID=abc',
        ),
      );

      final seenBrowseIds = <String>[];
      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/browse')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final browseId = body['browseId'] as String? ?? '';
          seenBrowseIds.add(browseId);

          if (browseId == 'FEmusic_liked_playlists') {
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
                                  'gridRenderer': {
                                    'items': [
                                      {
                                        'musicTwoRowItemRenderer': {
                                          'title': {
                                            'runs': [{'text': 'Night Drive'}],
                                          },
                                          'navigationEndpoint': {
                                            'browseEndpoint': {
                                              'browseId': 'VLPL123456',
                                            },
                                          },
                                          'thumbnailRenderer': {
                                            'musicThumbnailRenderer': {
                                              'thumbnail': {
                                                'thumbnails': [
                                                  {'url': 'https://img.yt/pl1.jpg'},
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

          if (browseId == 'FEmusic_library_landing') {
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
                                  'musicShelfRenderer': {
                                    'contents': [
                                      {
                                        'musicResponsiveListItemRenderer': {
                                          'navigationEndpoint': {
                                            'browseEndpoint': {
                                              'browseId': 'VLPL999888',
                                            },
                                          },
                                          'flexColumns': [
                                            {
                                              'musicResponsiveListItemFlexColumnRenderer': {
                                                'text': {
                                                  'runs': [{'text': 'Gym Phonk'}],
                                                },
                                              },
                                            },
                                          ],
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

          if (browseId == 'VLPL123456') {
            return http.Response(
              jsonEncode({
                'header': {
                  'musicDetailHeaderRenderer': {
                    'title': {
                      'runs': [{'text': 'Night Drive'}],
                    },
                  },
                },
                'contents': {
                  'twoColumnBrowseResultsRenderer': {
                    'secondaryContents': {
                      'sectionListRenderer': {
                        'contents': [
                          {
                            'musicPlaylistShelfRenderer': {
                              'contents': [
                                {
                                  'musicResponsiveListItemRenderer': {
                                    'playlistItemData': {'videoId': 'no_album_vid_1'},
                                    'flexColumns': [
                                      {
                                        'musicResponsiveListItemFlexColumnRenderer': {
                                          'text': {
                                            'runs': [{'text': 'Baldini Remix'}],
                                          },
                                        },
                                      },
                                      {
                                        'musicResponsiveListItemFlexColumnRenderer': {
                                          'text': {
                                            'runs': [{'text': 'THE Music KING'}],
                                          },
                                        },
                                      },
                                    ],
                                    'fixedColumns': [
                                      {
                                        'musicResponsiveListItemFixedColumnRenderer': {
                                          'text': {
                                            'runs': [{'text': '3:15'}],
                                          },
                                        },
                                      },
                                    ],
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
              }),
              200,
            );
          }
        }
        return http.Response('{}', 200);
      });

      final source = YouTubeMusicSource(
        httpClient: mockClient,
        tokenVault: vault,
        filterAdsEnabled: true,
      );

      final playlists = await source.getUserPlaylists();
      expect(seenBrowseIds, containsAll(['FEmusic_liked_playlists', 'FEmusic_library_landing']));
      expect(playlists.map((p) => p.id), containsAll(['VLPL123456', 'VLPL999888']));
      expect(playlists.map((p) => p.name), containsAll(['Night Drive', 'Gym Phonk']));

      final pl = await source.getPlaylist('VLPL123456');
      expect(pl.name, 'Night Drive');
      expect(pl.tracks.length, 1);
      expect(pl.tracks.first.sourceId, 'no_album_vid_1');
      expect(pl.tracks.first.title, 'Baldini Remix');
      expect(pl.tracks.first.artist, 'THE Music KING');
    });
  });
}
