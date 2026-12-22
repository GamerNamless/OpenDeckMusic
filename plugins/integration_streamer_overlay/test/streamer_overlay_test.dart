import 'dart:convert';
import 'dart:io';

import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_integration_streamer_overlay/integration_streamer_overlay.dart';
import 'package:test/test.dart';

void main() {
  test('StreamerOverlayPlugin serves OBS overlay HTML, JSON API, and releases port on dispose', () async {
    final manager = PluginManager();
    await manager.mount(
      StreamerOverlayPlugin(),
      config: const <String, Object?>{'port': 0, 'autoStart': true},
    );

    final service = manager.rootContext.get<StreamerOverlayService>(
      StreamerOverlayService.serviceName,
    );
    expect(service.currentState.isRunning, isTrue);
    final boundPort = service.currentState.boundPort!;
    expect(boundPort, greaterThan(0));

    service.updatePlayback(
      track: const Track(
        sourceId: 'tr1',
        source: 'yandex',
        title: 'Батарейка',
        artist: 'Жуки',
        album: 'Батарейка',
        bpm: 118,
        year: 1999,
        tags: ['рок', 'классика'],
      ),
      isPlaying: true,
      position: const Duration(seconds: 42),
      duration: const Duration(minutes: 3, seconds: 27),
    );

    final client = HttpClient();
    try {
      final htmlReq = await client.get('127.0.0.1', boundPort, '/overlay');
      final htmlRes = await htmlReq.close();
      expect(htmlRes.statusCode, HttpStatus.ok);
      final htmlBody = await htmlRes.transform(utf8.decoder).join();
      expect(htmlBody, contains('OpenDeck Music'));
      expect(htmlBody, contains('EventSource'));

      final apiReq = await client.get('127.0.0.1', boundPort, '/api/now-playing');
      final apiRes = await apiReq.close();
      expect(apiRes.statusCode, HttpStatus.ok);
      final jsonMap =
          jsonDecode(await apiRes.transform(utf8.decoder).join()) as Map<String, dynamic>;
      final track = jsonMap['track'] as Map<String, dynamic>;
      expect(track['title'], 'Батарейка');
      expect(track['artist'], 'Жуки');
      expect(track['sourceLabel'], 'Яндекс.Музыка');
      expect(track['year'], 1999);
    } finally {
      client.close(force: true);
    }

    // Unmount -> LIFO effect cleanly closes server & removes service!
    await manager.unmount(StreamerOverlayPlugin.pluginId);
    expect(
      manager.rootContext.tryGet<StreamerOverlayService>(
        StreamerOverlayService.serviceName,
      ),
      isNull,
    );
    expect(service.currentState.isRunning, isFalse);
  });
}
