import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendeck_music/core/audio/equalizer_plugin.dart';
import 'package:opendeck_music/core/lyrics/lyrics_plugin.dart';
import 'package:opendeck_music/core/system/backup_scheduler_plugin.dart';
import 'package:opendeck_music/core/system/cache_manager_plugin.dart';
import 'package:opendeck_music/core/system/listening_stats_plugin.dart';
import 'package:opendeck_music/core/system/network_proxy_plugin.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_exporter_zip/exporter_zip.dart';

void main() {
  group('v1.9.0 system:cache_manager safety guarantees', () {
    test('safe cleanup deletes temp/updates/logs but NEVER deletes offline audio tracks or outside folders', () async {
      final root = Directory.systemTemp.createTempSync('opendeck_cache_safe_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      final tempDir = Directory('${root.path}${Platform.pathSeparator}temp')
        ..createSync();
      final cacheDir = Directory('${root.path}${Platform.pathSeparator}cache')
        ..createSync();
      final supportDir = Directory('${root.path}${Platform.pathSeparator}support')
        ..createSync();
      final userMusicDir = Directory('${root.path}${Platform.pathSeparator}UserMusic')
        ..createSync();

      final stalePart = File(
        '${tempDir.path}${Platform.pathSeparator}opendeck_updates${Platform.pathSeparator}old.apk.part',
      )
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(400, 1));
      final oldLog = File(
        '${supportDir.path}${Platform.pathSeparator}logs${Platform.pathSeparator}old.log',
      )
        ..createSync(recursive: true)
        ..writeAsStringSync('log data');
      final protectedTrack = File(
        '${cacheDir.path}${Platform.pathSeparator}yandex_liked.mp3',
      )..writeAsBytesSync(List<int>.filled(500, 2));
      final unprotectedTrack = File(
        '${cacheDir.path}${Platform.pathSeparator}yandex_cached.mp3',
      )..writeAsBytesSync(List<int>.filled(600, 3));
      final userOwnedFile = File(
        '${userMusicDir.path}${Platform.pathSeparator}my_song.mp3',
      )..writeAsBytesSync(List<int>.filled(700, 4));

      final removedAudio = <String>{};
      final manager = CacheManagerService(
        autoCleanTempOnStart: false,
        maxUnprotectedAudioMb: 0,
        clearFlutterImageCache: false,
        tempDirProvider: () async => tempDir,
        audioCacheDirProvider: () async => cacheDir,
        supportDirProvider: () async => supportDir,
        protectedPathsProvider: (_) async => <String>{protectedTrack.path},
        onAudioCacheFilesRemoved: (paths) async => removedAudio.addAll(paths),
      );

      final summary = await manager.scan();
      expect(summary.buckets[CacheBucketKind.tempAndUpdates]!.fileCount, 1);
      expect(summary.buckets[CacheBucketKind.logsAndReports]!.fileCount, 1);
      expect(summary.protectedAudioCount, 1);
      expect(summary.unprotectedAudioCount, 1);

      // 1. Safe cleanup MUST leave all audio files intact.
      await manager.cleanSafeOnly();
      expect(stalePart.existsSync(), isFalse);
      expect(oldLog.existsSync(), isFalse);
      expect(protectedTrack.existsSync(), isTrue);
      expect(unprotectedTrack.existsSync(), isTrue);
      expect(userOwnedFile.existsSync(), isTrue);
      expect(removedAudio, isEmpty);

      // 2. Attempting to clean offlineAudio WITHOUT allowDeleteUnprotectedAudio MUST skip audio!
      await manager.clean(
        buckets: const <CacheBucketKind>{CacheBucketKind.offlineAudio},
        allowDeleteUnprotectedAudio: false,
      );
      expect(unprotectedTrack.existsSync(), isTrue);
      expect(protectedTrack.existsSync(), isTrue);

      // 3. Explicit unlock deletes ONLY unprotected file inside cacheDir and protects liked + user folder!
      final res = await manager.clean(
        buckets: const <CacheBucketKind>{CacheBucketKind.offlineAudio},
        allowDeleteUnprotectedAudio: true,
      );
      expect(res.removedFiles, 1);
      expect(res.skippedProtectedFiles, 1);
      expect(unprotectedTrack.existsSync(), isFalse);
      expect(protectedTrack.existsSync(), isTrue);
      expect(userOwnedFile.existsSync(), isTrue);
      expect(removedAudio.length, 1);

      // Strict path boundary guard check.
      expect(
        CacheManagerService.isStrictlyInside(userOwnedFile.path, cacheDir.path),
        isFalse,
      );
      expect(
        CacheManagerService.isStrictlyInside(protectedTrack.path, cacheDir.path),
        isTrue,
      );
      await manager.dispose();
    });
  });

  group('v1.9.0 system:backup_scheduler, stats, equalizer, lyrics, network & zip settings sync', () {
    test('BackupSchedulerService writes JSON snapshot and rotates old copies', () async {
      final dir = Directory.systemTemp.createTempSync('opendeck_bak_sched_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      final service = BackupSchedulerService(
        enabled: true,
        intervalDays: 1,
        keepCopies: 2,
        backupDirProvider: () async => dir,
        snapshotBuilder: () async => <String, Object?>{'hello': 'world'},
      );

      final f1 = await service.createSnapshotNow();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final f2 = await service.createSnapshotNow();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final f3 = await service.createSnapshotNow();

      expect(f1, isNotNull);
      expect(f2, isNotNull);
      expect(f3, isNotNull);
      final remaining = dir.listSync().whereType<File>().toList();
      expect(remaining.length, 2);
      expect(jsonDecode(f3!.readAsStringSync()), <String, dynamic>{'hello': 'world'});
      await service.dispose();
    });

    test('ListeningStatsService records plays, deduplicates within 60s, and clears', () async {
      final dir = Directory.systemTemp.createTempSync('opendeck_stats_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final store = File('${dir.path}${Platform.pathSeparator}stats.json');
      final service = ListeningStatsService(storageFileProvider: () async => store);

      const track = Track(
        sourceId: 't1',
        source: 'yandex',
        title: 'Midnight',
        artist: 'Daft Punk',
      );
      await service.recordPlay(track, listenedSeconds: 120);
      await service.recordPlay(track, listenedSeconds: 30); // deduped!
      expect(service.state.value.totalPlays, 1);
      expect(service.state.value.topArtists.first.key, 'Daft Punk');
      expect(store.existsSync(), isTrue);

      await service.clear();
      expect(service.state.value.totalPlays, 0);
      await service.dispose();
    });

    test('EqualizerState builds valid libmpv filter chain and round-trips JSON', () {
      const flat = EqualizerState();
      expect(flat.toMpvFilterChain(), isEmpty);

      final eq = EqualizerState(
        enabled: true,
        presetId: 'rock',
        bandGainsDb: EqPreset.presets.firstWhere((p) => p.id == 'rock').gains,
        preampDb: -1.5,
        normalizeLoudness: true,
      );
      final chain = eq.toMpvFilterChain();
      expect(chain, contains('volume=-1.5dB'));
      expect(chain, contains('equalizer=f=31:width_type=o:w=1.0:g=4.0'));
      expect(chain, contains('dynaudnorm='));

      final decoded = EqualizerState.fromJson(
        jsonDecode(jsonEncode(eq.toJson())) as Map<String, dynamic>,
      );
      expect(decoded.enabled, isTrue);
      expect(decoded.normalizeLoudness, isTrue);
      expect(decoded.preampDb, -1.5);
    });

    test('parseLrc parses synced timestamps and activeIndexAt tracks position', () {
      final parsed = parseLrc('''
[00:05.50] First line
[00:12.00] Second line
[00:20.250] Third line
''');
      expect(parsed.length, 3);
      expect(parsed[0].text, 'First line');
      expect(parsed[0].timestamp, const Duration(seconds: 5, milliseconds: 500));

      final res = LyricsResult(lines: parsed, sourceLabel: 'test', isSynced: true);
      expect(res.activeIndexAt(const Duration(seconds: 13)), 1);
      expect(res.activeIndexAt(const Duration(seconds: 21)), 2);
    });

    test('NetworkPolicyService exposes proxy config cleanly', () async {
      final svc = NetworkPolicyService(
        proxyUrl: 'http://127.0.0.1:7890',
        dataSaver: true,
        retryAttempts: 4,
      );
      expect(svc.state.value.hasProxy, isTrue);
      expect(svc.state.value.dataSaver, isTrue);
      final client = svc.createHttpClient();
      client.close(force: true);
      await svc.dispose();
    });

    test('ZipExporterService round-trips settings.json cleanly', () async {
      final dir = Directory.systemTemp.createTempSync('opendeck_zip_settings_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final cacheDir = Directory('${dir.path}${Platform.pathSeparator}cache');
      final exporter = ZipExporterService();
      final zip = await exporter.exportZip(
        outputDir: dir,
        payload: const LibraryBackupPayload(
          services: <String>['music_source:yandex'],
          tracks: <Map<String, dynamic>>[],
          playlists: <Map<String, dynamic>>[],
          likes: <Map<String, dynamic>>[],
          settings: <String, dynamic>{
            'appearance': <String, dynamic>{'cardRadius': 20.0},
            'customStyles': <Map<String, dynamic>>[],
          },
        ),
      );
      final bundle = await exporter.importZip(
        zipFile: zip,
        targetCacheDir: cacheDir,
      );
      expect(bundle.manifest['includeSettings'], isTrue);
      expect(bundle.settings?['appearance'], <String, dynamic>{'cardRadius': 20.0});
    });

    test('LyricsService caches synced lyrics on disk and avoids repeat network calls', () async {
      final cacheDir = Directory.systemTemp.createTempSync('opendeck_lyrics_cache_');
      addTearDown(() {
        if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
      });
      var calls = 0;
      final svc1 = LyricsService(
        cacheDirProvider: () async => cacheDir,
        httpClient: MockClient((_) async {
          calls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'syncedLyrics': '[00:01.00] Hello world\n[00:04.00] Second line',
            }),
            200,
          );
        }),
      );
      const track = Track(
        sourceId: 'ly1',
        source: 'yandex',
        title: 'Hello',
        artist: 'Tester',
      );
      final r1 = await svc1.loadLyrics(track);
      expect(r1?.isSynced, isTrue);
      expect(calls, 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Fresh LyricsService instance MUST load offline from disk without hitting HTTP.
      final svc2 = LyricsService(
        cacheDirProvider: () async => cacheDir,
        httpClient: MockClient((_) async {
          calls++;
          return http.Response('{}', 500);
        }),
      );
      final r2 = await svc2.loadLyrics(track);
      expect(r2?.lines.length, 2);
      expect(calls, 1);
    });

    test('CacheManagerService skips opendeck_updates when update download is active', () async {
      final root = Directory.systemTemp.createTempSync('opendeck_cache_upd_guard_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final tempDir = Directory('${root.path}${Platform.pathSeparator}temp')
        ..createSync();
      final activePart = File(
        '${tempDir.path}${Platform.pathSeparator}opendeck_updates${Platform.pathSeparator}1.9.1.apk.part',
      )
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(256, 7));

      final mgr = CacheManagerService(
        autoCleanTempOnStart: false,
        maxUnprotectedAudioMb: 0,
        clearFlutterImageCache: false,
        tempDirProvider: () async => tempDir,
        isUpdateBusy: () => true,
      );
      await mgr.cleanSafeOnly();
      expect(activePart.existsSync(), isTrue);
      await mgr.dispose();
    });
  });
}
