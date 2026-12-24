import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendeck_music/core/di/kernel_provider.dart';
import 'package:opendeck_music/core/logging/app_logger.dart';
import 'package:opendeck_music/features/player/playback_session.dart';
import 'package:opendeck_music/features/player/player_controller.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

const _tracks = <Track>[
  Track(
    sourceId: 'session-1',
    source: 'yandex',
    title: 'Первый',
    artist: 'Артист',
    durationMs: 181000,
    playbackSource: LocalFileSource('restored-1.mp3'),
  ),
  Track(
    sourceId: 'session-2',
    source: 'youtube',
    title: 'Второй',
    artist: 'Артист',
    durationMs: 203000,
    playbackSource: LocalFileSource('restored-2.mp3'),
  ),
  Track(
    sourceId: 'session-3',
    source: 'spotify',
    title: 'Третий',
    artist: 'Артист',
    durationMs: 217000,
    playbackSource: LocalFileSource('restored-3.mp3'),
  ),
];

ProviderContainer _createContainer({
  required FakePlayerService player,
  required PlaybackSessionStore store,
}) {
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

Future<void> _flushMicrotasks() =>
    Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  group('PlaybackSession parsing', () {
    test('skips corrupt tracks and normalizes out-of-range values', () {
      final session = PlaybackSession.tryParse(<String, dynamic>{
        'queue': <dynamic>[
          <String, dynamic>{'sourceId': 42},
          _tracks[0].toJson(),
          _tracks[0].toJson(),
          _tracks[1].toJson(),
        ],
        'currentIndex': 99,
        'volume': -2,
        'speed': 9,
        'shuffleEnabled': true,
        'repeatMode': 'unknown',
      });

      expect(session, isNotNull);
      expect(session!.queue.map((track) => track.title), ['Первый', 'Второй']);
      expect(session.currentIndex, 1);
      expect(session.volume, 0.0);
      expect(session.isMuted, isTrue);
      expect(session.speed, 2.0);
      expect(session.isShuffleEnabled, isTrue);
      expect(session.repeatMode, PlaybackRepeatMode.off);
    });

    test('returns null for empty, malformed or missing queues', () {
      expect(PlaybackSession.tryParse(null), isNull);
      expect(PlaybackSession.tryParse('not a map'), isNull);
      expect(PlaybackSession.tryParse(<String, dynamic>{}), isNull);
      expect(
        PlaybackSession.tryParse(<String, dynamic>{'queue': 'oops'}),
        isNull,
      );
      expect(
        PlaybackSession.tryParse(<String, dynamic>{
          'queue': <dynamic>[
            <String, dynamic>{'sourceId': 'broken'},
          ],
        }),
        isNull,
      );
    });
  });

  group('FilePlaybackSessionStore', () {
    late Directory tempDir;
    late FilePlaybackSessionStore store;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('opendeck_session_');
      store = FilePlaybackSessionStore(
        File('${tempDir.path}${Platform.pathSeparator}session.json'),
      );
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test(
      'round-trips queue/preferences without persisting stream URLs',
      () async {
        const session = PlaybackSession(
          queue: _tracks,
          currentIndex: 2,
          volume: 0.35,
          speed: 1.25,
          isShuffleEnabled: true,
          repeatMode: PlaybackRepeatMode.all,
        );

        await store.save(session);
        await store.flush();

        final raw = await store.file.readAsString();
        expect(raw, isNot(contains('restored-1.mp3')));
        expect(raw, isNot(contains('playbackSource')));
        expect(jsonDecode(raw)['version'], PlaybackSession.formatVersion);

        final restored = await store.load();
        expect(restored, isNotNull);
        expect(restored!.queue.length, 3);
        expect(restored.currentIndex, 2);
        expect(restored.volume, 0.35);
        expect(restored.speed, 1.25);
        expect(restored.isShuffleEnabled, isTrue);
        expect(restored.repeatMode, PlaybackRepeatMode.all);
        // Ephemeral playback URLs are intentionally re-resolved after restart.
        expect(restored.queue.first.playbackSource, isNull);
      },
    );

    test(
      'keeps the newest value when writes overlap and tolerates corruption',
      () async {
        final older = PlaybackSession(
          queue: _tracks.take(1).toList(),
          currentIndex: 0,
        );
        final newer = PlaybackSession(
          queue: _tracks.skip(1).toList(),
          currentIndex: 1,
        );

        final first = store.save(older);
        final second = store.save(newer);
        await Future.wait([first, second]);
      await store.flush();

      final loaded = await store.load();
      expect(loaded!.queue.map((track) => track.title), ['Второй', 'Третий']);
      expect(loaded.queue[loaded.currentIndex].title, 'Третий');
      expect(loaded.currentIndex, 1);

        await store.file.writeAsString('{broken json');
        expect(await store.load(), isNull);
      },
    );
  });

  group('PlayerController session persistence', () {
    test(
      'restores queue, current track and preferences without autoplaying',
      () async {
        final player = FakePlayerService();
        final store = MemoryPlaybackSessionStore()
          ..session = const PlaybackSession(
            queue: _tracks,
            currentIndex: 1,
            volume: 0.4,
            speed: 1.25,
            isShuffleEnabled: true,
            repeatMode: PlaybackRepeatMode.all,
          );
        final container = _createContainer(player: player, store: store);
        addTearDown(container.dispose);

        container.read(playerControllerProvider);
        await container.read(kernelProvider.future);
        await _flushMicrotasks();

        final restored = container.read(playerControllerProvider);
        expect(restored.queue.map((track) => track.title), [
          'Первый',
          'Второй',
          'Третий',
        ]);
        expect(restored.currentIndex, 1);
        expect(restored.currentTrack?.title, 'Второй');
        expect(restored.duration, const Duration(milliseconds: 203000));
        expect(restored.volume, 0.4);
        expect(restored.speed, 1.25);
        expect(restored.isShuffleEnabled, isTrue);
        expect(restored.repeatMode, PlaybackRepeatMode.all);
        expect(restored.isPlaying, isFalse);
        expect(player.playedSources, isEmpty);

        // First press on Play lazily resolves and starts the restored track.
        await container
            .read(playerControllerProvider.notifier)
            .togglePlayPause();
        await _flushMicrotasks();
        expect(player.playedSources.single, isA<LocalFileSource>());
        expect(
          (player.playedSources.single as LocalFileSource).filePath,
          'restored-2.mp3',
        );
        expect(container.read(playerControllerProvider).isPlaying, isTrue);
        expect(container.read(playerControllerProvider).currentIndex, 1);
      },
    );

    test('persists queue edits, track switch and player preferences', () async {
      final player = FakePlayerService();
      final store = MemoryPlaybackSessionStore();
      final container = _createContainer(player: player, store: store);
      addTearDown(container.dispose);

      await container.read(kernelProvider.future);
      final controller = container.read(playerControllerProvider.notifier);
      await _flushMicrotasks();

      await controller.setQueueAndPlay(_tracks, startIndex: 1);
      await _flushMicrotasks();
      expect(store.session?.queue.length, 3);
      expect(store.session?.currentIndex, 1);

      controller.reorderQueue(1, 0, adjustForRemoval: false);
      await controller.skipNext();
      await controller.setVolume(0.3);
      await controller.setSpeed(1.5);
      controller.toggleShuffle();
      controller.cycleRepeatMode();
      await _flushMicrotasks();

      final saved = store.session!;
      expect(saved.queue.map((track) => track.title), [
        'Второй',
        'Первый',
        'Третий',
      ]);
      expect(saved.currentIndex, 1);
      expect(saved.volume, 0.3);
      expect(saved.speed, 1.5);
      expect(saved.isShuffleEnabled, isTrue);
      expect(saved.repeatMode, PlaybackRepeatMode.all);
      await player.stop();
    });

    test('queue survives kernel hot-updates and plugin toggles', () async {
      final player = FakePlayerService();
      final container = _createContainer(
        player: player,
        store: MemoryPlaybackSessionStore(),
      );
      addTearDown(container.dispose);

      await container.read(kernelProvider.future);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.setQueueAndPlay(_tracks, startIndex: 2);
      await _flushMicrotasks();

      await container.read(kernelProvider.notifier).toggleStubPlugin();
      await _flushMicrotasks();
      await container.read(kernelProvider.notifier).toggleStubPlugin();
      await _flushMicrotasks();

      final state = container.read(playerControllerProvider);
      expect(state.queue.length, 3);
      expect(state.currentTrack?.title, 'Третий');
      expect(state.currentIndex, 2);
      expect(state.isPlaying, isTrue);
      await player.stop();
    });

    test(
      'new mix replaces an out-of-range index and clears navigation history',
      () async {
        final player = FakePlayerService();
        final container = _createContainer(
          player: player,
          store: MemoryPlaybackSessionStore(),
        );
        addTearDown(container.dispose);

        final runtime = await container.read(kernelProvider.future);
        final source = _FakeRecommendationSource([
          const Track(
            sourceId: 'mix-1',
            source: 'session_fake',
            title: 'Свежий микс',
            artist: 'Артист',
            playbackSource: LocalFileSource('mix-1.mp3'),
          ),
        ]);
        runtime.context.provide<MusicSource>(
          'music_source:session_fake',
          source,
        );

        final controller = container.read(playerControllerProvider.notifier);
        await controller.setQueueAndPlay(_tracks, startIndex: 2);
        await _flushMicrotasks();
        expect(container.read(playerControllerProvider).currentIndex, 2);

        await controller.loadInfiniteMix(count: 1);
        await _flushMicrotasks();

        final state = container.read(playerControllerProvider);
        expect(state.queue.single.title, 'Свежий микс');
        expect(state.currentIndex, 0);
        expect(state.currentTrack?.title, 'Свежий микс');
        await player.stop();
      },
    );

    test('logs a playback error exactly once', () async {
      final player = FakePlayerService();
      final container = _createContainer(
        player: player,
        store: MemoryPlaybackSessionStore(),
      );
      addTearDown(container.dispose);

      await container.read(kernelProvider.future);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.setQueueAndPlay(_tracks, startIndex: 0);
      await _flushMicrotasks();

      final uniqueMessage =
          'session-test-error-${DateTime.now().microsecondsSinceEpoch}';
      player.simulateError(uniqueMessage);
      await _flushMicrotasks();
      player.simulateError(uniqueMessage);
      await _flushMicrotasks();

      final logged = AppLogHub.instance.entries
          .where((entry) => entry.message.contains(uniqueMessage))
          .toList();
      expect(logged, hasLength(1));
      expect(logged.single.level, AppLogLevel.error);
      await player.stop();
    });
  });
}

class _FakeRecommendationSource implements MusicSource {
  _FakeRecommendationSource(this.tracks);

  final List<Track> tracks;

  @override
  String get id => 'session_fake';

  @override
  String get displayName => 'Session fake';

  @override
  Set<PluginCapability> get capabilities => {
    PluginCapability.recommendations,
    PluginCapability.directStream,
    PluginCapability.search,
  };

  @override
  bool get filterAdsEnabled => true;

  @override
  Future<bool> isAuthenticated() async => true;

  @override
  Stream<Track> getRecommendations() => Stream<Track>.fromIterable(tracks);

  @override
  Future<List<Track>> search(String query) async => tracks;

  @override
  Future<PlaybackSource> resolvePlayback(String trackId) async =>
      LocalFileSource('$trackId.mp3');

  @override
  Future<void> authenticate(AuthPresenter presenter) async {}

  @override
  Future<void> logout() async {}

  @override
  Stream<Track> getLiked() => const Stream<Track>.empty();

  @override
  Future<List<Playlist>> getUserPlaylists() async => const [];

  @override
  Future<Playlist> getPlaylist(String id) async =>
      Playlist(id: id, source: 'session_fake', name: id);

  @override
  Future<Track> getTrack(String id) async =>
      tracks.firstWhere((track) => track.sourceId == id);

  @override
  Future<void> toggleLike(String trackId, {required bool liked}) async {}
}
