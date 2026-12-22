import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_music_source_yandex/music_source_yandex.dart';
import 'package:test/test.dart';

Map<String, dynamic> _validTrackItem(int i) => <String, dynamic>{
  'itemType': 'track',
  'track': <String, dynamic>{
    'id': 'ym_$i',
    'title': 'Track $i',
    'type': 'music',
    'available': true,
    'durationMs': 185000 + i * 1000,
    'artists': [
      {'name': 'Artist $i'},
    ],
    'albums': [
      {'title': 'Album $i', 'coverUri': 'avatars.yandex.net/get-music/cover_$i/%%'},
    ],
  },
};

void main() {
  group('YandexMusicSource _filterAds (24 real-world cases)', () {
    test('keeps all 12 valid music tracks and drops all 12 ad/promo/invalid items',
        () async {
      final rawItems = <Map<String, dynamic>>[
        for (var i = 1; i <= 12; i++) _validTrackItem(i),
        // 12 non-track / ad / promo / malformed TrackWithAds payloads:
        {'itemType': 'ad', 'track': null},
        {'itemType': 'promo', 'track': _validTrackItem(101)['track']},
        {'itemType': 'banner', 'title': 'Плюс на 60 дней'},
        {'itemType': 'podcast', 'track': _validTrackItem(102)['track']},
        {'itemType': 'track', 'track': null},
        {
          'itemType': 'track',
          'advertisement': true,
          'track': _validTrackItem(103)['track'],
        },
        {
          'itemType': 'track',
          'track': <String, dynamic>{
            ...(_validTrackItem(104)['track'] as Map<String, dynamic>),
            'advertisement': true,
          },
        },
        {
          'itemType': 'track',
          'track': <String, dynamic>{
            ...(_validTrackItem(105)['track'] as Map<String, dynamic>),
            'adParams': {'campaignId': 'promo-99'},
          },
        },
        {
          'itemType': 'track',
          'track': <String, dynamic>{
            ...(_validTrackItem(106)['track'] as Map<String, dynamic>),
            'type': 'podcast-episode',
          },
        },
        {
          'itemType': 'track',
          'track': <String, dynamic>{
            ...(_validTrackItem(107)['track'] as Map<String, dynamic>),
            'available': false,
          },
        },
        {
          'itemType': 'track',
          'track': <String, dynamic>{
            ...(_validTrackItem(108)['track'] as Map<String, dynamic>),
            'durationMs': 9000, // 9s ad jingle
          },
        },
        {
          'itemType': 'track',
          'track': <String, dynamic>{
            ...(_validTrackItem(109)['track'] as Map<String, dynamic>),
            'artists': const <dynamic>[],
          },
        },
      ];

      final source = YandexMusicSource(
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
        equals([for (var i = 1; i <= 12; i++) 'ym_$i']),
      );
      expect(
        filtered.first.coverUrl,
        'https://avatars.yandex.net/get-music/cover_1/400x400',
      );
    });

    test('respects YAML config filterAds: false and disposes cleanly', () async {
      final vault = InMemoryTokenVault();
      await vault.saveSession(
        'yandex',
        const AuthSession(accessToken: 'test-token', accountId: '42'),
      );

      String? capturedAuthHeader;
      String? capturedLikeEndpoint;
      final mockClient = MockClient((request) async {
        capturedAuthHeader = request.headers['Authorization'];
        if (request.url.path.contains('/rotor/station/')) {
          return http.Response(
            jsonEncode({
              'result': {
                'sequence': [
                  {
                    'itemType': 'track',
                    'advertisement': true,
                    'track': _validTrackItem(55)['track'],
                  },
                ],
              },
            }),
            200,
          );
        }
        if (request.url.path.contains('/likes/tracks/add-multiple')) {
          capturedLikeEndpoint = request.url.path;
          return http.Response(jsonEncode({'result': {'revision': 2}}), 200);
        }
        return http.Response('{}', 404);
      });

      final manager = PluginManager();
      manager.rootContext.provide<TokenVault>(TokenVault.serviceName, vault);
      await manager.mount(
        YandexMusicSourcePlugin(httpClient: mockClient),
        config: const <String, Object?>{'filterAds': false},
      );

      final source = manager.rootContext.get<MusicSource>(
        YandexMusicSourcePlugin.serviceName,
      );
      expect(source.filterAdsEnabled, isFalse);

      final wave = await source.getRecommendations().toList();
      expect(wave.length, 1);
      expect(wave.first.sourceId, 'ym_55');
      expect(capturedAuthHeader, 'OAuth test-token');

      await source.toggleLike('ym_55', liked: true);
      expect(capturedLikeEndpoint, '/users/42/likes/tracks/add-multiple');

      await manager.unmount(YandexMusicSourcePlugin.pluginId);
      expect(
        manager.rootContext.has(YandexMusicSourcePlugin.serviceName),
        isFalse,
      );
      await manager.disposeAll();
    });

    test('resolves real 2-step Yandex download-info JSON & XML with MD5 signature and client header',
        () async {
      final vault = InMemoryTokenVault();
      await vault.saveSession(
        'yandex',
        const AuthSession(accessToken: 'y0_valid_token', accountId: '101'),
      );

      String? clientHeader;
      var callCount = 0;
      final mockClient = MockClient((request) async {
        clientHeader = request.headers['X-Yandex-Music-Client'];
        if (request.url.path == '/tracks/999/download-info') {
          return http.Response(
            jsonEncode({
              'result': [
                {
                  'codec': 'mp3',
                  'bitrateInKbps': 192,
                  'preview': true,
                  'direct': false,
                  'downloadInfoUrl':
                      'https://storage.mds.yandex.net/download-info/999/preview',
                },
                {
                  'codec': 'mp3',
                  'bitrateInKbps': 320,
                  'preview': false,
                  'direct': false,
                  'downloadInfoUrl':
                      'https://storage.mds.yandex.net/download-info/999/full',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'storage.mds.yandex.net') {
          callCount++;
          if (callCount == 1) {
            return http.Response(
              jsonEncode({
                'host': 's100.storage.yandex.net',
                'path': '/get-mp3/abc/999.mp3',
                'ts': '00060a1b',
                's': 'salt123',
              }),
              200,
            );
          }
          return http.Response(
            '<download-info><host>s200.storage.yandex.net</host>'
                '<path>/get-mp3/xyz/999.mp3</path><ts>00060a1c</ts>'
                '<s>salt456</s></download-info>',
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final source = YandexMusicSource(
        httpClient: mockClient,
        tokenVault: vault,
      );

      final first = await source.resolvePlayback('999');
      expect(clientHeader, contains('YandexMusicAndroid'));
      expect(first, isA<DirectStreamSource>());
      final firstUri = (first as DirectStreamSource).url;
      expect(firstUri.host, 's100.storage.yandex.net');
      expect(firstUri.path, startsWith('/get-mp3/'));
      expect(firstUri.path, endsWith('/00060a1b/get-mp3/abc/999.mp3'));

      final second = await source.resolvePlayback('999');
      expect(second, isA<DirectStreamSource>());
      expect((second as DirectStreamSource).url.host, 's200.storage.yandex.net');
    });

    test('rejects invalid token on HTTP 401 instead of marking service connected',
        () async {
      final vault = InMemoryTokenVault();
      final mockClient = MockClient((_) async => http.Response('Unauthorized', 401));
      final source = YandexMusicSource(
        httpClient: mockClient,
        tokenVault: vault,
      );

      await expectLater(
        () => source.authenticate(_FakePresenter('OAuth bad_token_123')),
        throwsStateError,
      );
      expect(await source.isAuthenticated(), isFalse);
    });

    test('streams ALL 220 liked tracks in chunks and hydrates stub tracks inside large playlists',
        () async {
      final vault = InMemoryTokenVault();
      await vault.saveSession(
        'yandex',
        const AuthSession(accessToken: 'y0_valid', accountId: '777'),
      );

      var trackBatchCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/users/777/likes/tracks') {
          return http.Response(
            jsonEncode({
              'result': {
                'library': {
                  'tracks': [
                    for (var i = 1; i <= 220; i++)
                      {'id': 'like_$i', 'albumId': 'alb_$i'},
                  ],
                },
              },
            }),
            200,
          );
        }
        if (request.url.path == '/tracks') {
          trackBatchCalls++;
          final rawIds = (request.bodyFields['track-ids'] ?? '').split(',');
          return http.Response(
            jsonEncode({
              'result': [
                for (final compound in rawIds)
                  {
                    'id': compound.split(':').first,
                    'title': 'Hydrated ${compound.split(':').first}',
                    'artists': [
                      {'name': 'Artist'},
                    ],
                  },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/users/777/playlists/3') {
          return http.Response(
            jsonEncode({
              'result': {
                'title': 'Huge Playlist',
                'tracks': [
                  // First 2 items have full metadata; remaining 180 are stubs!
                  {
                    'id': 'p_1',
                    'track': {
                      'id': 'p_1',
                      'title': 'Full Track 1',
                      'artists': [
                        {'name': 'Band'},
                      ],
                    },
                  },
                  {
                    'id': 'p_2',
                    'track': {
                      'id': 'p_2',
                      'title': 'Full Track 2',
                      'artists': [
                        {'name': 'Band'},
                      ],
                    },
                  },
                  for (var i = 3; i <= 182; i++)
                    {'id': 'p_$i', 'albumId': 'a_$i'},
                ],
              },
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final source = YandexMusicSource(httpClient: mockClient, tokenVault: vault);
      final liked = await source.getLiked().toList();
      expect(liked.length, 220);
      expect(trackBatchCalls, 2); // 150 + 70

      final playlist = await source.getPlaylist('3');
      expect(playlist.tracks.length, 182);
      expect(playlist.tracks.first.title, 'Full Track 1');
      expect(playlist.tracks.last.title, 'Hydrated p_182');
    });

    test('resolves api.music.yandex.net/file-info descriptor URLs and creates cloud playlists',
        () async {
      final vault = InMemoryTokenVault();
      await vault.saveSession(
        'yandex',
        const AuthSession(accessToken: 'y0_valid', accountId: '777'),
      );

      final mockClient = MockClient((request) async {
        if (request.url.path == '/tracks/555/download-info') {
          return http.Response(
            jsonEncode({
              'result': [
                {
                  'codec': 'mp3',
                  'bitrateInKbps': 320,
                  'preview': false,
                  'direct': false,
                  'downloadInfoUrl':
                      'https://api.music.yandex.net/file-info/555/signed?ts=123',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/file-info/555/signed') {
          // Verify query string was NOT mutated!
          expect(request.url.queryParameters['ts'], '123');
          expect(request.url.queryParameters.containsKey('format'), isFalse);
          return http.Response(
            '<?xml version="1.0" encoding="utf-8"?>'
                '<download-info><host>s42.storage.yandex.net</host>'
                '<path>/get-mp3/track555.mp3</path><ts>00060a20</ts>'
                '<s>secret_salt</s></download-info>',
            200,
          );
        }
        if (request.url.path == '/users/777/playlists/create') {
          return http.Response(
            jsonEncode({
              'result': {'kind': 1005, 'title': request.bodyFields['title']},
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 404);
      });

      final source = YandexMusicSource(httpClient: mockClient, tokenVault: vault);
      final playback = await source.resolvePlayback('555');
      expect(playback, isA<DirectStreamSource>());
      final uri = (playback as DirectStreamSource).url;
      expect(uri.host, 's42.storage.yandex.net');
      expect(uri.path, startsWith('/get-mp3/'));
      expect(uri.path, endsWith('/00060a20/get-mp3/track555.mp3'));

      final created = await source.createPlaylist('Мой стрим-микс');
      expect(created.id, '1005');
      expect(created.name, 'Мой стрим-микс');
    });
  });
}

class _FakePresenter implements AuthPresenter {
  _FakePresenter(this.token);
  final String token;

  @override
  Future<AuthResult?> presentAuth(AuthRequest request) async =>
      AuthResult(manualToken: token);
}
