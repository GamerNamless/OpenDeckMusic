import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music/app.dart';
import 'package:opendeck_music/core/di/kernel_provider.dart';
import 'package:opendeck_music/features/player/player_controller.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

Future<String> _loadDesktopProfile(String assetPath) async {
  return File(assetPath).readAsStringSync();
}

void _writeMiniWav(File file) {
  const sr = 44100;
  const count = 4096;
  final dataBytes = count * 2;
  final bytes = ByteData(44 + dataBytes);

  void writeAscii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      bytes.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  bytes.setUint32(4, 36 + dataBytes, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, 1, Endian.little);
  bytes.setUint32(24, sr, Endian.little);
  bytes.setUint32(28, sr * 2, Endian.little);
  bytes.setUint16(32, 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  writeAscii(36, 'data');
  bytes.setUint32(40, dataBytes, Endian.little);

  for (var i = 0; i < count; i++) {
    final s = 0.7 * math.sin(2 * math.pi * 440 * i / sr);
    bytes.setInt16(44 + i * 2, (s * 32767).round(), Endian.little);
  }
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}

void main() {
  group('Stage 4: PlayerController unit tests', () {
    test('plays offline local file first, handles transport, media skip, auto-advance, and Rust FFT',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('opendeck_p4_');
      final wavFile = File('${tempDir.path}${Platform.pathSeparator}offline.wav');
      _writeMiniWav(wavFile);
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final fakePlayer = FakePlayerService();
      final container = ProviderContainer(
        overrides: [
          profileYamlLoaderProvider.overrideWithValue(_loadDesktopProfile),
          tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
          playerServiceOverrideProvider.overrideWithValue(fakePlayer),
        ],
      );
      addTearDown(container.dispose);

      // Boot kernel (mounts dsp:bpm, dsp:visualizer, player:audio_service, sources).
      final runtime = await container.read(kernelProvider.future);
      expect(
        runtime.mountedPluginIds,
        contains(AudioServicePlayerPlugin.pluginId),
      );

      final controller = container.read(playerControllerProvider.notifier);
      final tracks = [
        Track(
          sourceId: 't1',
          source: 'yandex',
          title: 'Offline Track',
          artist: 'Cached Artist',
          durationMs: 200000,
          bpm: 126.0,
          localPath: wavFile.path,
        ),
        Track(
          sourceId: 't2',
          source: 'youtube',
          title: 'Stream Track',
          artist: 'YT Artist',
          durationMs: 180000,
          bpm: 120.0,
          playbackSource: DirectStreamSource(
            Uri.parse('https://example.com/audio.m4a'),
          ),
        ),
        const Track(
          sourceId: 't3',
          source: 'spotify',
          title: 'Connect Track',
          artist: 'SP Artist',
          durationMs: 190000,
          playbackSource: ExternalConnectSource('spotify:track:t3'),
        ),
      ];

      await controller.setQueueAndPlay(tracks);
      await Future<void>.delayed(Duration.zero);

      expect(fakePlayer.playedSources.first, isA<LocalFileSource>());
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
      expect(
        container.read(playerControllerProvider).currentTrack?.title,
        'Offline Track',
      );

      // Compute real Rust FFT bands from the cached WAV file via dsp:visualizer.
      final fftFrame = controller.sampleFftFrame();
      expect(fftFrame.length, 32);
      expect(fftFrame.every((v) => v.isFinite && v >= 0.0 && v <= 1.0), isTrue);
      expect(fftFrame.reduce(math.max), greaterThan(0.2));

      // Pause & resume.
      await controller.togglePlayPause();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(playerControllerProvider).status, PlaybackStatus.paused);

      await controller.togglePlayPause();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);

      // Seek.
      await controller.seek(const Duration(seconds: 42));
      expect(
        container.read(playerControllerProvider).position,
        const Duration(seconds: 42),
      );

      // Lockscreen / notification media button skipNext advances to track 2.
      await fakePlayer.triggerMediaSkipNext();
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(playerControllerProvider).currentTrack?.title,
        'Stream Track',
      );
      expect(fakePlayer.playedSources.last, isA<DirectStreamSource>());

      // Auto-advance on track completion moves to track 3.
      fakePlayer.simulateComplete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        container.read(playerControllerProvider).currentTrack?.title,
        'Connect Track',
      );

      // Stop playback before teardown.
      await fakePlayer.stop();
    });
  });

  group('Stage 4: MiniPlayerBar, FullPlayerScreen & QueueScreen widget tests', () {
    testWidgets('controls update mini-player, full player, FFT widget, and queue',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fakePlayer = FakePlayerService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileYamlLoaderProvider.overrideWithValue(_loadDesktopProfile),
            tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
            playerServiceOverrideProvider.overrideWithValue(fakePlayer),
          ],
          child: const OpenDeckMusicApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Seed active queue through Riverpod container.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(OpenDeckMusicApp)),
      );
      await container.read(playerControllerProvider.notifier).setQueueAndPlay([
        Track(
          sourceId: 'q1',
          source: 'yandex',
          title: 'First Track',
          artist: 'Alpha',
          bpm: 128.0,
          durationMs: 210000,
          playbackSource: DirectStreamSource(
            Uri.parse('https://example.com/1.m4a'),
          ),
        ),
        Track(
          sourceId: 'q2',
          source: 'youtube',
          title: 'Second Track',
          artist: 'Beta',
          bpm: 112.0,
          durationMs: 195000,
          playbackSource: DirectStreamSource(
            Uri.parse('https://example.com/2.m4a'),
          ),
        ),
      ]);
      await tester.pump(const Duration(milliseconds: 50));

      // Mini-player reflects live track metadata.
      expect(
        tester.widget<Text>(find.byKey(const Key('mini-player-title'))).data,
        'First Track',
      );

      // Open Queue tab and verify queue items render.
      await tester.tap(find.text('Очередь'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('queue-item-0')), findsOneWidget);
      expect(find.byKey(const Key('queue-item-1')), findsOneWidget);

      // Skip next via mini-player button -> updates to Second Track.
      await tester.tap(find.byKey(const Key('mini-player-next')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.widget<Text>(find.byKey(const Key('mini-player-title'))).data,
        'Second Track',
      );

      // Open FullPlayerScreen -> verify title, BPM chip, FFT widget, and pause.
      await tester.tap(find.byKey(const Key('mini-player-title')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        tester.widget<Text>(find.byKey(const Key('full-player-title'))).data,
        'Second Track',
      );
      expect(find.text('112 BPM'), findsOneWidget);
      expect(find.byKey(const Key('full-player-fft')), findsOneWidget);

      // Pause stops the 60 FPS timer cleanly.
      await tester.tap(find.byKey(const Key('full-player-play-pause')));
      await tester.pumpAndSettle();
      expect(container.read(playerControllerProvider).isPlaying, isFalse);

      // Cleanly dispose widget tree.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
