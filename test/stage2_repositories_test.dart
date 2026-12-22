import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music/data/local/isar_models/cached_track.dart';
import 'package:opendeck_music/data/local/isar_models/playlist_record.dart';
import 'package:opendeck_music/data/local/isar_service.dart';
import 'package:opendeck_music/data/repositories/music_repository.dart';
import 'package:opendeck_music/data/repositories/queue_repository.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

class _FakeMusicSource implements MusicSource {
  _FakeMusicSource({
    required this.id,
    required this.displayName,
    required this.tracks,
    this.authenticated = true,
    this.failSearch = false,
    this.failRecommendations = false,
    this.failToggleLike = false,
  });

  @override
  final String id;
  @override
  final String displayName;
  final List<Track> tracks;
  final bool authenticated;
  final bool failSearch;
  final bool failRecommendations;
  final bool failToggleLike;

  final List<(String trackId, bool liked)> likeCalls = [];

  @override
  Set<PluginCapability> get capabilities => const {
    PluginCapability.recommendations,
    PluginCapability.likes,
    PluginCapability.search,
  };

  @override
  bool get filterAdsEnabled => true;

  @override
  Future<bool> isAuthenticated() async => authenticated;

  @override
  Future<void> authenticate(AuthPresenter presenter) async {}

  @override
  Future<void> logout() async {}

  @override
  Stream<Track> getRecommendations() async* {
    if (failRecommendations) {
      throw StateError('Simulated recommendation stream failure');
    }
    for (final track in tracks) {
      yield track;
    }
  }

  @override
  Stream<Track> getLiked() async* {}

  @override
  Future<List<Playlist>> getUserPlaylists() async => const [];

  @override
  Future<Playlist> getPlaylist(String id) async =>
      Playlist(id: id, source: this.id, name: id);

  @override
  Future<List<Track>> search(String query) async {
    if (failSearch) throw StateError('Simulated search failure');
    return tracks
        .where((t) => t.title.toLowerCase().contains(query.toLowerCase()))
        .toList();
  }

  @override
  Future<Track> getTrack(String trackId) async =>
      tracks.firstWhere((t) => t.sourceId == trackId);

  @override
  Future<void> toggleLike(String trackId, {required bool liked}) async {
    if (failToggleLike) throw StateError('Simulated remote like failure');
    likeCalls.add((trackId, liked));
  }

  @override
  Future<PlaybackSource> resolvePlayback(String trackId) async =>
      const UnavailablePlaybackSource('fake');
}

class _FakeSourcePlugin implements Plugin {
  _FakeSourcePlugin(this.source);

  final MusicSource source;

  @override
  String get id => 'music_source:${source.id}';

  @override
  String get version => '0.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    ctx.provide<MusicSource>('music_source:${source.id}', source);
  }

  @override
  Future<void> dispose() async {}
}

String _locateBundledIsarDll() {
  final localAppData = Platform.environment['LOCALAPPDATA'];
  final pubCache = Platform.environment['PUB_CACHE'] ??
      (localAppData != null ? '$localAppData\\Pub\\Cache' : '');
  final hostedDir = Directory('$pubCache\\hosted\\pub.dev');
  if (hostedDir.existsSync()) {
    for (final entry in hostedDir.listSync().whereType<Directory>()) {
      if (entry.path.contains('isar_community_flutter_libs')) {
        final dll = File('${entry.path}\\windows\\libisar.dll');
        if (dll.existsSync()) return dll.path;
      }
    }
  }
  throw StateError('Could not find libisar.dll in pub cache: $pubCache');
}

void main() {
  setUpAll(() async {
    if (Platform.isWindows) {
      await Isar.initializeIsarCore(
        libraries: {Abi.windowsX64: _locateBundledIsarDll()},
      );
    } else {
      await Isar.initializeIsarCore(download: true);
    }
  });

  group('IsarService (real native Isar)', () {
    late Directory tempDir;
    late IsarService isarService;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('opendeck_isar_test_');
      isarService = await IsarService.open(
        directory: tempDir.path,
        name: 'test_${DateTime.now().microsecondsSinceEpoch}',
      );
    });

    tearDown(() async {
      await isarService.close(deleteFromDisk: true);
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('upserts without duplicates, filters bpmBetween(90, 130), and round-trips JSON with rewritten localPath',
        () async {
      final t1 = CachedTrack.fromEntity(
        const Track(
          sourceId: '1',
          source: 'yandex',
          title: 'Chill Beat',
          artist: 'LoFi',
          bpm: 85.0,
          localPath: '/old_device/cache/yandex_1.m4a',
        ),
      );
      final t2 = CachedTrack.fromEntity(
        const Track(
          sourceId: '2',
          source: 'youtube',
          title: 'House Groove',
          artist: 'DJ Pulse',
          bpm: 124.0,
          localPath: '/old_device/cache/youtube_2.m4a',
        ),
      );
      final t3 = CachedTrack.fromEntity(
        const Track(
          sourceId: '3',
          source: 'spotify',
          title: 'DnB Rush',
          artist: 'Breaker',
          bpm: 174.0,
        ),
      );

      await isarService.upsertTracks([t1, t2, t3]);
      // Re-upserting same (source, sourceId) must replace without duplicating.
      await isarService.upsertTrack(
        CachedTrack.fromEntity(
          const Track(
            sourceId: '2',
            source: 'youtube',
            title: 'House Groove (Remaster)',
            artist: 'DJ Pulse',
            bpm: 125.0,
            localPath: '/old_device/cache/youtube_2.m4a',
          ),
        ),
      );

      final all = await isarService.getAllTracks();
      expect(all.length, 3);

      final midTempo = await isarService.filterByBpm(90.0, 130.0);
      expect(midTempo.length, 1);
      expect(midTempo.first.title, 'House Groove (Remaster)');

      await isarService.upsertLike(source: 'yandex', sourceId: '1', liked: true);
      await isarService.upsertPlaylist(
        PlaylistRecord()
          ..playlistKey = 'yandex:pl_1'
          ..sourceId = 'pl_1'
          ..source = 'yandex'
          ..name = 'Favorites'
          ..trackKeys = ['yandex:1', 'youtube:2']
          ..updatedAt = DateTime.now().toUtc(),
      );

      final exportedTracks = await isarService.exportTracksJson();
      final exportedPlaylists = await isarService.exportPlaylistsJson();
      final exportedLikes = await isarService.exportLikesJson();

      // Import into a brand-new Isar database on a "second device" with newCacheDir.
      final tempDir2 = Directory.systemTemp.createTempSync('opendeck_isar_dev2_');
      final isar2 = await IsarService.open(
        directory: tempDir2.path,
        name: 'device2_${DateTime.now().microsecondsSinceEpoch}',
      );
      addTearDown(() async {
        await isar2.close(deleteFromDisk: true);
        if (tempDir2.existsSync()) tempDir2.deleteSync(recursive: true);
      });

      await isar2.importJsonBundle(
        tracks: exportedTracks,
        playlists: exportedPlaylists,
        likes: exportedLikes,
        newCacheDir: 'C:\\new_device\\cache',
      );

      final importedTrack = await isar2.getTrack('youtube', '2');
      expect(importedTrack, isNotNull);
      expect(
        importedTrack!.localPath,
        'C:\\new_device\\cache${Platform.pathSeparator}youtube_2.m4a',
      );
      expect((await isar2.getPlaylists()).length, 1);
      expect(await isar2.isTrackLiked('yandex', '1'), isTrue);
    });
  });

  group('QueueRepository.infiniteMix & MusicRepository', () {
    late Directory tempDir;
    late IsarService isarService;
    late PluginManager manager;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('opendeck_repo_test_');
      isarService = await IsarService.open(
        directory: tempDir.path,
        name: 'repo_${DateTime.now().microsecondsSinceEpoch}',
      );
      manager = PluginManager();
    });

    tearDown(() async {
      await manager.disposeAll();
      await isarService.close(deleteFromDisk: true);
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    List<Track> makeTracks(String source, int count) => [
      for (var i = 1; i <= count; i++)
        Track(
          sourceId: '${source}_$i',
          source: source,
          title: '$source Song $i',
          artist: 'Artist $i',
        ),
    ];

    test('infiniteMix alternates 36 tracks across 3 sources in balanced round-robin and supports hot-plugging a 4th source',
        () async {
      final yandex = _FakeMusicSource(
        id: 'yandex',
        displayName: 'Yandex',
        tracks: makeTracks('yandex', 12),
      );
      final youtube = _FakeMusicSource(
        id: 'youtube',
        displayName: 'YouTube',
        tracks: makeTracks('youtube', 12),
      );
      final spotify = _FakeMusicSource(
        id: 'spotify',
        displayName: 'Spotify',
        tracks: makeTracks('spotify', 12),
      );

      await manager.mount(_FakeSourcePlugin(yandex));
      await manager.mount(_FakeSourcePlugin(youtube));
      await manager.mount(_FakeSourcePlugin(spotify));

      final queueRepo = QueueRepository(manager.rootContext);
      final mix = await queueRepo.infiniteMix(maxTracks: 36).toList();

      expect(mix.length, 36);
      // Every triplet must contain all 3 sources in strict round-robin order.
      for (var i = 0; i < 36; i += 3) {
        expect(
          [mix[i].source, mix[i + 1].source, mix[i + 2].source],
          equals(['yandex', 'youtube', 'spotify']),
        );
      }

      // Section 2.5 modularity proof: mount a 4th plugin (Deezer) without
      // touching kernel, repositories, or UI -> immediately joins infiniteMix!
      final deezer = _FakeMusicSource(
        id: 'deezer',
        displayName: 'Deezer',
        tracks: makeTracks('deezer', 4),
      );
      await manager.mount(_FakeSourcePlugin(deezer));

      final mixWithDeezer = await queueRepo.infiniteMix(maxTracks: 8).toList();
      expect(
        mixWithDeezer.sublist(0, 4).map((t) => t.source),
        equals(['yandex', 'youtube', 'spotify', 'deezer']),
      );

      // Verify unauthenticated and failing recommendation sources are isolated.
      final unauth = _FakeMusicSource(
        id: 'unauth',
        displayName: 'Unauth',
        tracks: makeTracks('unauth', 4),
        authenticated: false,
      );
      final crashing = _FakeMusicSource(
        id: 'crashing',
        displayName: 'Crashing',
        tracks: const [],
        failRecommendations: true,
      );
      await manager.mount(_FakeSourcePlugin(unauth));
      await manager.mount(_FakeSourcePlugin(crashing));

      final resilientMix = await queueRepo.infiniteMix(maxTracks: 8).toList();
      expect(resilientMix.length, 8);
      expect(resilientMix.any((t) => t.source == 'unauth'), isFalse);
      expect(resilientMix.any((t) => t.source == 'crashing'), isFalse);
    });

    test('MusicRepository isolates broken source errors and duplicates likes in Isar + remote source',
        () async {
      final yandex = _FakeMusicSource(
        id: 'yandex',
        displayName: 'Yandex',
        tracks: makeTracks('yandex', 3),
      );
      final brokenYoutube = _FakeMusicSource(
        id: 'youtube',
        displayName: 'YouTube',
        tracks: makeTracks('youtube', 3),
        failSearch: true,
        failToggleLike: true,
      );

      await manager.mount(_FakeSourcePlugin(yandex));
      await manager.mount(_FakeSourcePlugin(brokenYoutube));

      final repo = MusicRepository(
        context: manager.rootContext,
        isarService: isarService,
      );

      // Search survives broken YouTube source and still returns Yandex matches.
      final results = await repo.searchAll('Song 1');
      expect(results.length, 1);
      expect(results.first.source, 'yandex');

      // Like on healthy source saves to Isar AND dispatches remotely.
      final okResult = await repo.toggleLike(results.first, liked: true);
      expect(okResult.savedLocally, isTrue);
      expect(okResult.syncedRemotely, isTrue);
      expect(yandex.likeCalls, equals([('yandex_1', true)]));
      expect(await isarService.isTrackLiked('yandex', 'yandex_1'), isTrue);

      // Like on broken source STILL persists locally in Isar (offline-first).
      final offlineResult = await repo.toggleLike(
        brokenYoutube.tracks.first,
        liked: true,
      );
      expect(offlineResult.savedLocally, isTrue);
      expect(offlineResult.syncedRemotely, isFalse);
      expect(offlineResult.remoteError, isNotNull);
      expect(await isarService.isTrackLiked('youtube', 'youtube_1'), isTrue);
    });
  });
}
