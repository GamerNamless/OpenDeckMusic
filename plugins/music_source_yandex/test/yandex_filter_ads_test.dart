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
  });
}
