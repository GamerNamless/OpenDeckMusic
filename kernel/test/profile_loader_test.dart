import 'dart:io';

import 'package:opendeck_kernel/kernel.dart';
import 'package:test/test.dart';

void main() {
  group('ProfileLoader', () {
    test('parses repository mobile and desktop YAML profiles', () {
      String readProfile(String name) {
        final direct = File('profiles/$name');
        if (direct.existsSync()) return direct.readAsStringSync();
        return File('../profiles/$name').readAsStringSync();
      }

      final mobileYaml = readProfile('profile.mobile.yaml');
      final desktopYaml = readProfile('profile.desktop.yaml');

      final mobile = ProfileLoader.parseYaml(mobileYaml);
      final desktop = ProfileLoader.parseYaml(desktopYaml);

      expect(mobile.name, 'mobile');
      expect(
        mobile.plugins.map((e) => e.id),
        containsAll([
          'dev:stub_probe',
          'music_source:yandex',
          'music_source:spotify',
          'music_source:youtube_music',
          'dsp:bpm',
          'dsp:visualizer',
          'player:audio_service',
          'ui:theme_dark',
          'exporter:zip',
        ]),
      );

      final yandex = mobile.plugins.firstWhere(
        (e) => e.id == 'music_source:yandex',
      );
      expect(yandex.config['filterAds'], isTrue);

      expect(desktop.name, 'desktop');
      expect(
        desktop.plugins.map((e) => e.id),
        containsAll(['music_source:local_files', 'integration:lastfm_scrobbler']),
      );
    });

    test('rejects duplicate plugin ids and malformed schemas', () {
      expect(
        () => ProfileLoader.parseYaml('''
plugins:
  - id: music_source:yandex
  - id: music_source:yandex
'''),
        throwsA(isA<ProfileFormatException>()),
      );

      expect(
        () => ProfileLoader.parseYaml('name: missing-plugins'),
        throwsA(isA<ProfileFormatException>()),
      );

      expect(
        () => ProfileLoader.parseYaml('''
plugins:
  - id: music_source:yandex
    enabled: "yes"
'''),
        throwsA(isA<ProfileFormatException>()),
      );

      expect(
        () => ProfileLoader.parseYaml('''
plugins:
  - id: music_source:yandex
    config: [1, 2, 3]
'''),
        throwsA(isA<ProfileFormatException>()),
      );
    });
  });
}
