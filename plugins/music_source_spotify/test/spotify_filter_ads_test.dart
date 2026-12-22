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
  });
}
