import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_music_source_spotify/music_source_spotify.dart';
import 'package:test/test.dart';

Map<String, dynamic> _validSpotifyTrack(int i, {String? previewUrl}) =>
    <String, dynamic>{
      'id': 'sp_$i',
      'name': 'Spotify Track $i',
      'type': 'track',
      'is_playable': true,
      'is_local': false,
      'duration_ms': 195000 + i * 500,
      'preview_url': previewUrl,
      'artists': [
        {'name': 'Spotify Artist $i'},
      ],
      'album': {
        'name': 'Spotify Album $i',
        'images': [
          {'url': 'https://i.scdn.co/image/$i'},
        ],
      },
    };

void main() {
  group('SpotifyMusicSource _filterAds & DRM-compliant PlaybackSource (24 cases)',
      () {
    test('keeps 12 valid tracks and drops 12 ad/episode/unplayable/restricted items',
        () async {
      final rawItems = <Map<String, dynamic>>[
        for (var i = 1; i <= 12; i++)
          _validSpotifyTrack(
            i,
            previewUrl: i.isEven ? 'https://p.scdn.co/mp3-preview/$i' : null,
          ),
        // 12 filtered items:
        {..._validSpotifyTrack(101), 'type': 'ad'},
        {..._validSpotifyTrack(102), 'type': 'episode'},
        {..._validSpotifyTrack(103), 'type': 'audiobook'},
        {..._validSpotifyTrack(104), 'type': 'show'},
        {..._validSpotifyTrack(105), 'type': null},
        {..._validSpotifyTrack(106), 'is_playable': false},
        {
          ..._validSpotifyTrack(107),
          'restrictions': {'reason': 'market'},
        },
        {
          ..._validSpotifyTrack(108),
          'restrictions': {'reason': 'explicit'},
        },
        {..._validSpotifyTrack(109), 'is_local': true},
        {..._validSpotifyTrack(110), 'artists': const <dynamic>[]},
        {..._validSpotifyTrack(111), 'name': ''},
        {..._validSpotifyTrack(112), 'id': ''},
      ];

      final source = SpotifyMusicSource(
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
        equals([for (var i = 1; i <= 12; i++) 'sp_$i']),
      );

      // Verify ToS/DRM compliance: never DirectStreamSource; either Preview or Connect.
      expect(filtered[0].playbackSource, isA<ExternalConnectSource>());
      expect(filtered[1].playbackSource, isA<PreviewStreamSource>());
      expect(
        source.capabilities.contains(PluginCapability.directStream),
        isFalse,
      );
    });

    test('cascades recommendations via /me/top/tracks and auto-refreshes expired token on HTTP 401',
        () async {
      final vault = InMemoryTokenVault();
      await vault.saveSession(
        'spotify',
        const AuthSession(
          accessToken: 'expired_tok',
          refreshToken: 'valid_refresh_tok',
        ),
      );

      var refreshed = false;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/token') {
          refreshed = true;
          return http.Response(
            jsonEncode({
              'access_token': 'fresh_tok',
              'expires_in': 3600,
            }),
            200,
          );
        }
        if (request.headers['Authorization'] == 'Bearer expired_tok') {
          return http.Response('Unauthorized', 401);
        }
        if (request.url.path == '/v1/me/top/tracks') {
          return http.Response(
            jsonEncode({
              'items': [
                _validSpotifyTrack(1, previewUrl: 'https://p.scdn.co/prev/1'),
                _validSpotifyTrack(2, previewUrl: 'https://p.scdn.co/prev/2'),
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final source = SpotifyMusicSource(httpClient: mockClient, tokenVault: vault);
      final tracks = await source.getRecommendations().toList();
      expect(refreshed, isTrue);
      expect(tracks.length, 2);
      expect(tracks.first.title, 'Spotify Track 1');
      expect((await vault.readSession('spotify'))?.accessToken, 'fresh_tok');
    });

    test('paginates ALL liked tracks and playlist tracks across next URLs without 50/100 cap',
        () async {
      final vault = InMemoryTokenVault();
      await vault.saveSession('spotify', const AuthSession(accessToken: 'tok'));

      final mockClient = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('/me/tracks') && !url.contains('offset=50')) {
          return http.Response(
            jsonEncode({
              'items': [
                for (var i = 1; i <= 50; i++) {'track': _validSpotifyTrack(i)},
              ],
              'next': 'https://api.spotify.com/v1/me/tracks?offset=50&limit=50',
            }),
            200,
          );
        }
        if (url.contains('/me/tracks') && url.contains('offset=50')) {
          return http.Response(
            jsonEncode({
              'items': [
                for (var i = 51; i <= 85; i++) {'track': _validSpotifyTrack(i)},
              ],
              'next': null,
            }),
            200,
          );
        }
        if (request.url.path == '/v1/playlists/pl1') {
          return http.Response(
            jsonEncode({
              'name': 'Big Spotify Playlist',
              'tracks': {
                'items': [
                  for (var i = 1; i <= 100; i++) {'track': _validSpotifyTrack(i)},
                ],
                'next': 'https://api.spotify.com/v1/playlists/pl1/tracks?offset=100',
              },
            }),
            200,
          );
        }
        if (request.url.path == '/v1/playlists/pl1/tracks') {
          return http.Response(
            jsonEncode({
              'items': [
                for (var i = 101; i <= 140; i++)
                  {'track': _validSpotifyTrack(i)},
              ],
              'next': null,
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final source = SpotifyMusicSource(httpClient: mockClient, tokenVault: vault);
      final liked = await source.getLiked().toList();
      expect(liked.length, 85);

      final pl = await source.getPlaylist('pl1');
      expect(pl.tracks.length, 140);
    });

    test('imports Free Spotify public playlist URLs via embed __NEXT_DATA__ without Premium or OAuth',
        () async {
      final vault = InMemoryTokenVault();
      await vault.saveSession(
        'spotify',
        const AuthSession(
          accessToken: SpotifyMusicSource.publicLinksToken,
          cookies: 'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M',
        ),
      );

      final embedHtml =
          '<html><head></head><body><script id="__NEXT_DATA__" type="application/json">'
          '${jsonEncode({
            'props': {
              'pageProps': {
                'state': {
                  'data': {
                    'entity': {
                      'name': 'Today Top Hits Free',
                      'coverArt': {
                        'sources': [
                          {'url': 'https://i.scdn.co/image/cover1'},
                        ],
                      },
                      'trackList': [
                        {
                          'uri': 'spotify:track:freeTrack1',
                          'title': 'Blinding Lights',
                          'subtitle': 'The Weeknd',
                          'duration': 200040,
                          'audioPreview': {
                            'url': 'https://p.scdn.co/mp3-preview/free1',
                          },
                        },
                        {
                          'uri': 'spotify:track:freeTrack2',
                          'title': 'Starboy',
                          'subtitle': 'The Weeknd, Daft Punk',
                          'duration': 230453,
                        },
                      ],
                    },
                  },
                },
              },
            },
          })}'
          '</script></body></html>';

      final mockClient = MockClient((request) async {
        if (request.url.toString().contains('/embed/playlist/37i9dQZF1DXcBWIGoYBM5M')) {
          return http.Response(embedHtml, 200);
        }
        return http.Response('Not found', 404);
      });

      final source = SpotifyMusicSource(httpClient: mockClient, tokenVault: vault);
      expect(await source.isAuthenticated(), isTrue);

      final playlists = await source.getUserPlaylists();
      expect(playlists.length, 1);
      expect(playlists.first.name, 'Today Top Hits Free');
      expect(playlists.first.tracks.length, 2);
      expect(playlists.first.tracks.first.title, 'Blinding Lights');
      expect(playlists.first.tracks.first.playbackSource, isA<PreviewStreamSource>());
      expect(playlists.first.tracks.last.playbackSource, isA<ExternalConnectSource>());
    });

    test('exchanges Free Spotify sp_dc cookie into web_player access token on 401 refresh',
        () async {
      final vault = InMemoryTokenVault();
      await vault.saveSession(
        'spotify',
        const AuthSession(
          accessToken: 'stale_web_tok',
          cookies: 'sp_dc=AQFreeCookieValue123',
        ),
      );

      var exchanged = false;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/get_access_token') {
          exchanged = true;
          expect(request.headers['Cookie'], contains('sp_dc=AQFreeCookieValue123'));
          return http.Response(
            jsonEncode({
              'accessToken': 'fresh_free_web_tok',
              'accessTokenExpirationTimestampMs':
                  DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final source = SpotifyMusicSource(httpClient: mockClient, tokenVault: vault);
      final ok = await source.refreshAccessToken();
      expect(ok, isTrue);
      expect(exchanged, isTrue);
      final updated = await vault.readSession('spotify');
      expect(updated?.accessToken, 'fresh_free_web_tok');
    });
  });
}
