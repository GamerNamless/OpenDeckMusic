import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendeck_music/core/di/kernel_provider.dart';
import 'package:opendeck_music/features/player/playback_session.dart';
import 'package:opendeck_music/features/player/player_controller.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

const _queue = <Track>[
  Track(
    sourceId: 'notif-1',
    source: 'yandex',
    title: 'Первый',
    artist: 'Артист',
    durationMs: 180000,
    playbackSource: LocalFileSource('notif-1.mp3'),
  ),
  Track(
    sourceId: 'notif-2',
    source: 'youtube',
    title: 'Второй',
    artist: 'Артист',
    durationMs: 200000,
    playbackSource: LocalFileSource('notif-2.mp3'),
  ),
];

ProviderContainer _container(
  FakePlayerService player,
  PlaybackSessionStore store,
) {
  return ProviderContainer(
    overrides: [
      profileYamlLoaderProvider.overrideWithValue(
        (path) async => File(path).readAsStringSync(),
      ),
      tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
      playerServiceOverrideProvider.overrideWithValue(player),
      playbackSessionStoreProvider.overrideWithValue(store),
    ],
  );
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  group('Android media notification controls', () {
    test('shuffle and repeat notification actions drive PlayerController and sync back', () async {
      final player = FakePlayerService();
      final container = _container(player, MemoryPlaybackSessionStore());
      addTearDown(container.dispose);

      await container.read(kernelProvider.future);
      final controller = container.read(playerControllerProvider.notifier);
      await _settle();
      await controller.setQueueAndPlay(_queue);
      await _settle();

      expect(player.notificationShuffleEnabled, isFalse);
      expect(player.notificationRepeatMode, MediaControlRepeatMode.off);

      await player.triggerNotificationShuffle();
      expect(container.read(playerControllerProvider).isShuffleEnabled, isTrue);
      expect(player.notificationShuffleEnabled, isTrue);
      await player.triggerNotificationShuffle();
      expect(
        container.read(playerControllerProvider).isShuffleEnabled,
        isFalse,
      );
      expect(player.notificationShuffleEnabled, isFalse);

      await player.triggerNotificationCycleRepeat();
      expect(
        container.read(playerControllerProvider).repeatMode,
        PlaybackRepeatMode.all,
      );
      expect(player.notificationRepeatMode, MediaControlRepeatMode.all);

      await player.triggerNotificationCycleRepeat();
      expect(
        container.read(playerControllerProvider).repeatMode,
        PlaybackRepeatMode.one,
      );
      expect(player.notificationRepeatMode, MediaControlRepeatMode.one);

      await player.triggerNotificationCycleRepeat();
      expect(
        container.read(playerControllerProvider).repeatMode,
        PlaybackRepeatMode.off,
      );
      expect(player.notificationRepeatMode, MediaControlRepeatMode.off);
      await player.stop();
    });

    test(
      'restored shuffle/repeat is mirrored to the notification immediately',
      () async {
        final player = FakePlayerService();
        final store = MemoryPlaybackSessionStore()
          ..session = const PlaybackSession(
            queue: _queue,
            currentIndex: 1,
            isShuffleEnabled: true,
            repeatMode: PlaybackRepeatMode.one,
          );
        final container = _container(player, store);
        addTearDown(container.dispose);

        container.read(playerControllerProvider);
        await container.read(kernelProvider.future);
        await _settle();

        expect(
          container.read(playerControllerProvider).isShuffleEnabled,
          isTrue,
        );
        expect(
          container.read(playerControllerProvider).repeatMode,
          PlaybackRepeatMode.one,
        );
        expect(player.notificationShuffleEnabled, isTrue);
        expect(player.notificationRepeatMode, MediaControlRepeatMode.one);
      },
    );
  });
}
