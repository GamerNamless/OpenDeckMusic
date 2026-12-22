import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music/data/local/isar_models/cached_track.dart';
import 'package:opendeck_music/data/local/isar_models/playlist_record.dart';
import 'package:opendeck_music/data/local/isar_service.dart';
import 'package:opendeck_music/domain/usecases/export_library.dart';
import 'package:opendeck_music/domain/usecases/import_library.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_exporter_zip/exporter_zip.dart';
import 'package:opendeck_plugin_music_source_spotify/music_source_spotify.dart';
import 'package:opendeck_plugin_music_source_yandex/music_source_yandex.dart';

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

  group('Stage 6: ZIP library export/import round-trip & security', () {
    test('exports JSON + audio cache (no Isar binaries, no tokens by default), imports on Device B with rewritten localPath and zero duplicates',
        () async {
      final rootTmp = Directory.systemTemp.createTempSync('opendeck_s6_rt_');
      final sep = Platform.pathSeparator;
      final cacheDirA = Directory('${rootTmp.path}${sep}deviceA_cache')..createSync();
      final cacheDirB = Directory('${rootTmp.path}${sep}deviceB_cache')..createSync();
      final exportDir = Directory('${rootTmp.path}${sep}exports')..createSync();

      final isarA = await IsarService.open(
        directory: '${rootTmp.path}${sep}isarA',
        name: 'devA_${DateTime.now().microsecondsSinceEpoch}',
      );
      final isarB = await IsarService.open(
        directory: '${rootTmp.path}${sep}isarB',
        name: 'devB_${DateTime.now().microsecondsSinceEpoch}',
      );

      final vaultA = InMemoryTokenVault();
      final vaultB = InMemoryTokenVault();
      await vaultA.saveSession(
        'yandex',
        const AuthSession(accessToken: 'SUPER_SECRET_YANDEX_TOKEN'),
      );

      final managerA = PluginManager();
      managerA.rootContext.provide<TokenVault>(TokenVault.serviceName, vaultA);
      await managerA.mount(ZipExporterPlugin());
      await managerA.mount(YandexMusicSourcePlugin());
      await managerA.mount(SpotifyMusicSourcePlugin());

      final managerB = PluginManager();
      managerB.rootContext.provide<TokenVault>(TokenVault.serviceName, vaultB);
      await managerB.mount(ZipExporterPlugin());

      addTearDown(() async {
        await managerA.disposeAll();
        await managerB.disposeAll();
        await isarA.close(deleteFromDisk: true);
        await isarB.close(deleteFromDisk: true);
        if (rootTmp.existsSync()) rootTmp.deleteSync(recursive: true);
      });

      // Seed Device A with 2 cached audio files + 1 metadata-only track, 1 playlist, 2 likes.
      final audio1 = File('${cacheDirA.path}${sep}yandex_12345.m4a')
        ..writeAsBytesSync([1, 2, 3, 4, 5, 6, 7, 8]);
      final audio2 = File('${cacheDirA.path}${sep}spotify_67890.mp3')
        ..writeAsBytesSync([9, 8, 7, 6, 5, 4, 3, 2]);

      await isarA.upsertTracks([
        CachedTrack.fromEntity(
          Track(
            sourceId: '12345',
            source: 'yandex',
            title: 'Sunset Wave',
            artist: 'Synth',
            bpm: 118.5,
            localPath: audio1.path,
          ),
        ),
        CachedTrack.fromEntity(
          Track(
            sourceId: '67890',
            source: 'spotify',
            title: 'Club Pulse',
            artist: 'Metro',
            bpm: 128.0,
            localPath: audio2.path,
          ),
        ),
        CachedTrack.fromEntity(
          const Track(
            sourceId: '99999',
            source: 'youtube',
            title: 'Cloud Only',
            artist: 'Air',
            bpm: 95.0,
          ),
        ),
      ]);
      await isarA.upsertPlaylist(
        PlaylistRecord()
          ..playlistKey = 'yandex:pl_1'
          ..sourceId = 'pl_1'
          ..source = 'yandex'
          ..name = 'Roadtrip'
          ..trackKeys = ['yandex:12345', 'spotify:67890']
          ..updatedAt = DateTime.now().toUtc(),
      );
      await isarA.upsertLike(source: 'yandex', sourceId: '12345', liked: true);
      await isarA.upsertLike(source: 'spotify', sourceId: '67890', liked: true);

      // Export on Device A (default: includeEncryptedTokens = false).
      final exportResult = await ExportLibraryUseCase(
        context: managerA.rootContext,
        isar: isarA,
      ).execute(outputDirectory: exportDir, fileName: 'music_backup_test.zip');

      expect(exportResult.zipFile.existsSync(), isTrue);
      expect(exportResult.tracksCount, 3);
      expect(exportResult.playlistsCount, 1);
      expect(exportResult.likesCount, 2);
      expect(exportResult.audioFilesCount, 2);
      expect(exportResult.includedEncryptedTokens, isFalse);

      // Inspect raw ZIP entries directly to guarantee exact Section 4.6 format.
      final archive = ZipDecoder().decodeBytes(
        exportResult.zipFile.readAsBytesSync(),
      );
      final entryNames = archive.files.map((f) => f.name).toSet();
      expect(
        entryNames,
        containsAll([
          'manifest.json',
          'tracks.json',
          'playlists.json',
          'likes.json',
          'cache/yandex_12345.m4a',
          'cache/spotify_67890.mp3',
        ]),
      );
      expect(entryNames.contains('tokens.enc.json'), isFalse);
      expect(entryNames.any((name) => name.endsWith('.isar')), isFalse);

      // Import onto brand-new Device B.
      final importUseCase = ImportLibraryUseCase(
        context: managerB.rootContext,
        isar: isarB,
      );
      final summary = await importUseCase.execute(
        zipFile: exportResult.zipFile,
        targetCacheDirectory: cacheDirB,
      );

      expect(summary.tracksImported, 3);
      expect(summary.playlistsImported, 1);
      expect(summary.likesImported, 2);
      expect(summary.audioFilesRestored, 2);
      expect(summary.tokensRestored, 0);

      // Verify Device B localPath was rewritten and audio bytes match identically.
      final restoredTrack = await isarB.getTrack('yandex', '12345');
      expect(restoredTrack, isNotNull);
      expect(
        restoredTrack!.localPath,
        '${cacheDirB.path}${sep}yandex_12345.m4a',
      );
      expect(
        File(restoredTrack.localPath!).readAsBytesSync(),
        equals([1, 2, 3, 4, 5, 6, 7, 8]),
      );
      expect(await isarB.isTrackLiked('yandex', '12345'), isTrue);
      expect((await isarB.getPlaylists()).single.name, 'Roadtrip');
      expect(await vaultB.readSession('yandex'), isNull);

      // Idempotence: importing the exact same ZIP a second time creates ZERO duplicates.
      await importUseCase.execute(
        zipFile: exportResult.zipFile,
        targetCacheDirectory: cacheDirB,
      );
      expect((await isarB.getAllTracks()).length, 3);
      expect((await isarB.getPlaylists()).length, 1);
      expect((await isarB.getLikes()).length, 2);
    });

    test('opt-in encrypted tokens never store plaintext and reject wrong passphrases',
        () async {
      final rootTmp = Directory.systemTemp.createTempSync('opendeck_s6_enc_');
      final sep = Platform.pathSeparator;
      final isarA = await IsarService.open(
        directory: '${rootTmp.path}${sep}isarA',
        name: 'encA_${DateTime.now().microsecondsSinceEpoch}',
      );
      final isarB = await IsarService.open(
        directory: '${rootTmp.path}${sep}isarB',
        name: 'encB_${DateTime.now().microsecondsSinceEpoch}',
      );

      final vaultA = InMemoryTokenVault();
      final vaultB = InMemoryTokenVault();
      await vaultA.saveSession(
        'yandex',
        const AuthSession(accessToken: 'TOP_SECRET_OAUTH_TOKEN_XYZ', accountId: '9001'),
      );

      final managerA = PluginManager();
      managerA.rootContext.provide<TokenVault>(TokenVault.serviceName, vaultA);
      await managerA.mount(ZipExporterPlugin());
      await managerA.mount(YandexMusicSourcePlugin());

      final managerB = PluginManager();
      managerB.rootContext.provide<TokenVault>(TokenVault.serviceName, vaultB);
      await managerB.mount(ZipExporterPlugin());

      addTearDown(() async {
        await managerA.disposeAll();
        await managerB.disposeAll();
        await isarA.close(deleteFromDisk: true);
        await isarB.close(deleteFromDisk: true);
        if (rootTmp.existsSync()) rootTmp.deleteSync(recursive: true);
      });

      final exported = await ExportLibraryUseCase(
        context: managerA.rootContext,
        isar: isarA,
      ).execute(
        outputDirectory: rootTmp,
        includeEncryptedTokens: true,
        passphrase: 'correct-horse-battery-staple',
        fileName: 'encrypted_backup.zip',
      );

      expect(exported.includedEncryptedTokens, isTrue);

      // Plaintext token MUST NOT appear anywhere inside the ZIP or tokens.enc.json!
      final archive = ZipDecoder().decodeBytes(exported.zipFile.readAsBytesSync());
      final tokensEntry = archive.files.firstWhere((f) => f.name == 'tokens.enc.json');
      final rawTokensJson = utf8.decode(tokensEntry.content as List<int>);
      expect(rawTokensJson.contains('TOP_SECRET_OAUTH_TOKEN_XYZ'), isFalse);

      final importUseCase = ImportLibraryUseCase(
        context: managerB.rootContext,
        isar: isarB,
      );

      // Wrong passphrase must fail HMAC verification before decrypting.
      await expectLater(
        importUseCase.execute(
          zipFile: exported.zipFile,
          targetCacheDirectory: Directory('${rootTmp.path}${sep}cacheB'),
          passphrase: 'wrong-password',
        ),
        throwsA(isA<FormatException>()),
      );
      expect(await vaultB.readSession('yandex'), isNull);

      // Correct passphrase restores the OAuth session cleanly into Device B vault.
      final summary = await importUseCase.execute(
        zipFile: exported.zipFile,
        targetCacheDirectory: Directory('${rootTmp.path}${sep}cacheB'),
        passphrase: 'correct-horse-battery-staple',
      );
      expect(summary.tokensRestored, 1);
      final restoredSession = await vaultB.readSession('yandex');
      expect(restoredSession?.accessToken, 'TOP_SECRET_OAUTH_TOKEN_XYZ');
      expect(restoredSession?.accountId, '9001');
    });

    test('blocks Zip-Slip path traversal attacks during ZIP import', () async {
      final rootTmp = Directory.systemTemp.createTempSync('opendeck_s6_slip_');
      addTearDown(() => rootTmp.deleteSync(recursive: true));

      final maliciousArchive = Archive()
        ..addFile(ArchiveFile('manifest.json', 2, utf8.encode('{}')))
        ..addFile(
          ArchiveFile(
            'cache/../../escaped.txt',
            4,
            utf8.encode('evil'),
          ),
        );
      final zipFile = File('${rootTmp.path}${Platform.pathSeparator}evil.zip')
        ..writeAsBytesSync(ZipEncoder().encode(maliciousArchive));

      final exporter = ZipExporterService();
      await expectLater(
        exporter.importZip(
          zipFile: zipFile,
          targetCacheDir: Directory('${rootTmp.path}${Platform.pathSeparator}safe'),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(File('${rootTmp.path}${Platform.pathSeparator}escaped.txt').existsSync(), isFalse);
    });
  });
}
