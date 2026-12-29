import 'package:flutter_test/flutter_test.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music/core/audio/equalizer_plugin.dart';
import 'package:opendeck_music/core/system/discord_rpc_plugin.dart';
import 'package:opendeck_music/core/system/global_hotkeys_plugin.dart';
import 'package:opendeck_music/features/collections/radio_stream_dialog.dart';

void main() {
  group('v2.0.0 release features', () {
    test('parseStreamPlaylistContent handles direct URL, M3U, and PLS ordering', () {
      final direct = parseStreamPlaylistContent(
        'https://stream.example.com/live.mp3',
        fallbackName: 'Direct Station',
      );
      expect(direct, hasLength(1));
      expect(direct.single.title, 'Direct Station');
      expect(direct.single.source, 'radio');

      final m3u = parseStreamPlaylistContent(
        '#EXTM3U\n#EXTINF:-1,Synthwave FM\nhttps://radio.example.com/synth.ogg\n',
        fallbackName: 'Fallback',
      );
      expect(m3u, hasLength(1));
      expect(m3u.single.title, 'Synthwave FM');

      final pls = parseStreamPlaylistContent(
        '[playlist]\nFile1=https://radio.example.com/jazz.mp3\nTitle1=Jazz Lounge\nNumberOfEntries=1\n',
        fallbackName: 'Fallback',
      );
      expect(pls, hasLength(1));
      expect(pls.single.title, 'Jazz Lounge');
    });

    test('EqualizerState round-trips crossfadeSeconds within 0..10', () {
      const initial = EqualizerState(
        enabled: true,
        presetId: 'bass',
        preampDb: 2.0,
        crossfadeSeconds: 6,
      );
      final restored = EqualizerState.fromJson(initial.toJson());
      expect(restored.crossfadeSeconds, 6);
      expect(restored.presetId, 'bass');
      expect(restored.enabled, isTrue);
    });

    test('GlobalHotkeysPlugin invokes callback on mount and disables on dispose', () async {
      final events = <bool>[];
      final manager = PluginManager();
      await manager.mount(
        GlobalHotkeysPlugin(onToggle: events.add),
        config: const <String, Object?>{'enabled': true},
      );
      expect(events, [true]);
      await manager.disposeAll();
      expect(events, [true, false]);
    });

    test('DiscordRpcPlugin stays safely disconnected when applicationId is empty', () async {
      final manager = PluginManager();
      await manager.mount(
        DiscordRpcPlugin(),
        config: const <String, Object?>{'applicationId': ''},
      );
      final service = manager.rootContext.get<DiscordRpcService>(
        DiscordRpcService.serviceName,
      );
      await service.updatePresence(
        title: 'Test Track',
        artist: 'Artist',
        isPlaying: true,
        durationMs: 180000,
      );
      expect(service.isConnected, isFalse);
      await manager.disposeAll();
    });
  });
}
