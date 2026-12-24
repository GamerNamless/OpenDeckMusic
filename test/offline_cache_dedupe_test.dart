import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:isar_community/isar.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music/data/local/isar_models/cached_track.dart';
import 'package:opendeck_music/data/local/isar_service.dart';
import 'package:opendeck_music/domain/audio/offline_cache_policy.dart';
import 'package:opendeck_music/domain/usecases/download_track.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

void main() {
  setUpAll(() async {
    if (Platform.isWindows) {
      final local = Platform.environment['LOCALAPPDATA']!;
      final hosted = Directory('$local\\Pub\\Cache\\hosted\\pub.dev');
      Directory? lib;
      for (final d in hosted.listSync().whereType<Directory>()) {
        if (d.path.contains('isar_community_flutter_libs')) lib = d;
      }
      await Isar.initializeIsarCore(
        libraries: {Abi.windowsX64: '${lib!.path}\\windows\\libisar.dll'},
      );
    }
  });

  test('offline policy rejects HTML, JSON, tiny and missing files only', () {
    final dir = Directory.systemTemp.createTempSync('opendeck_offline_policy_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final valid = File('${dir.path}/valid.mp3')
      ..writeAsBytesSync([0x49, 0x44, 0x33, ...List<int>.filled(200, 7)]);
    final html = File('${dir.path}/error.mp3')
      ..writeAsStringSync('<html>${'x' * 200}</html>');
    final json = File('${dir.path}/api.json')
      ..writeAsStringSync('{"error":"login required"}${' ' * 200}');
    final tiny = File('${dir.path}/tiny.mp3')..writeAsBytesSync([1, 2, 3]);

    expect(OfflineCachePolicy.isValidAudioFile(valid.path), isTrue);
    expect(OfflineCachePolicy.isValidAudioFile(html.path), isFalse);
    expect(OfflineCachePolicy.isValidAudioFile(json.path), isFalse);
    expect(OfflineCachePolicy.isValidAudioFile(tiny.path), isFalse);
    expect(
      OfflineCachePolicy.isValidAudioFile('${dir.path}/missing.mp3'),
      isFalse,
    );
    expect(OfflineCachePolicy.isValidAudioFile(null), isFalse);
  });

  test(
    'downloading the same track twice uses the cache and makes one request',
    () async {
      final temp = Directory.systemTemp.createTempSync('opendeck_dedupe_');
      final cache = Directory('${temp.path}/cache');
      final isar = await IsarService.open(
        directory: '${temp.path}/isar',
        name: 'dedupe_${DateTime.now().microsecondsSinceEpoch}',
      );
      final manager = PluginManager();
      addTearDown(() async {
        await manager.disposeAll();
        await isar.close(deleteFromDisk: true);
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });

      final audioBytes = <int>[
        0x52,
        0x49,
        0x46,
        0x46,
        ...List<int>.filled(2048, 9),
      ];
      var requests = 0;
      final client = MockClient.streaming((request, body) async {
        requests++;
        return http.StreamedResponse(
          Stream<List<int>>.value(audioBytes),
          200,
          contentLength: audioBytes.length,
          headers: const {'content-type': 'audio/wav'},
        );
      });
      final useCase = DownloadTrackUseCase(
        context: manager.rootContext,
        isarService: isar,
        cacheDirectory: cache,
        httpClient: client,
      );
      final track = Track(
        sourceId: 'same-song',
        source: 'yandex',
        title: 'Only Once',
        artist: 'Cache Guard',
        durationMs: 180000,
        playbackSource: DirectStreamSource(
          Uri.parse('https://cdn.example.com/track.wav'),
        ),
      );

      final first = await useCase.execute(track);
      expect(requests, 1);
      expect(OfflineCachePolicy.isValidAudioFile(first.localPath), isTrue);

      // The UI gets a fresh Track object without localPath after each refresh.
      // The use case itself must still detect the Isar record + real file.
      final stages = <DownloadStage>[];
      final second = await useCase.execute(
        track,
        onProgress: (progress) => stages.add(progress.stage),
      );
      expect(requests, 1, reason: 'existing download must not hit the network');
      expect(second.localPath, first.localPath);
      expect(second.playbackSource, isA<LocalFileSource>());
      expect(stages, [DownloadStage.resolving, DownloadStage.completed]);

      final third = await useCase.execute(track);
      expect(requests, 1);
      expect(third.localPath, first.localPath);
    },
  );

  test(
    'stale offline metadata is cleared and corrupt file is re-downloaded',
    () async {
      final temp = Directory.systemTemp.createTempSync('opendeck_repair_');
      final cache = Directory('${temp.path}/cache')
        ..createSync(recursive: true);
      final isar = await IsarService.open(
        directory: '${temp.path}/isar',
        name: 'repair_${DateTime.now().microsecondsSinceEpoch}',
      );
      final manager = PluginManager();
      addTearDown(() async {
        await manager.disposeAll();
        await isar.close(deleteFromDisk: true);
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });
    final corruptPath =
        '${cache.path}${Platform.pathSeparator}yandex_broken.wav';
      File(corruptPath).writeAsStringSync('<html>${'error ' * 80}</html>');
      isar.upsertTrackSync(
        CachedTrack.fromEntity(
          Track(
            sourceId: 'broken',
            source: 'yandex',
            title: 'Broken Cache',
            artist: 'Old Build',
            localPath: corruptPath,
          ),
        ),
      );
      final audioBytes = <int>[
        0x52,
        0x49,
        0x46,
        0x46,
        ...List<int>.filled(512, 3),
      ];
      var requests = 0;
      final useCase = DownloadTrackUseCase(
        context: manager.rootContext,
        isarService: isar,
        cacheDirectory: cache,
        httpClient: MockClient.streaming((request, body) async {
          requests++;
          return http.StreamedResponse(
            Stream<List<int>>.value(audioBytes),
            200,
            contentLength: audioBytes.length,
            headers: const {'content-type': 'audio/wav'},
          );
        }),
      );
      final freshTrack = Track(
        sourceId: 'broken',
        source: 'yandex',
        title: 'Broken Cache',
        artist: 'Old Build',
        playbackSource: DirectStreamSource(
          Uri.parse('https://cdn.example.com/broken.wav'),
        ),
      );

      final repaired = await useCase.execute(freshTrack);
      expect(requests, 1);
      expect(repaired.localPath, corruptPath);
      expect(OfflineCachePolicy.isValidAudioFile(repaired.localPath), isTrue);
      final stored = await isar.getTrack('yandex', 'broken');
      expect(stored!.localPath, corruptPath);
      expect(
        File(corruptPath).readAsStringSync().startsWith('<html>'),
        isFalse,
      );
    },
  );
}
