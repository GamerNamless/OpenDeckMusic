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
  });
}
