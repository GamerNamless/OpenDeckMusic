import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:isar_community/isar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music/app.dart';
import 'package:opendeck_music/core/di/database_provider.dart';
import 'package:opendeck_music/core/di/kernel_provider.dart';
import 'package:opendeck_music/data/local/isar_models/cached_track.dart';
import 'package:opendeck_music/data/local/isar_service.dart';
import 'package:opendeck_music/domain/usecases/download_track.dart';
import 'package:opendeck_music/features/player/player_controller.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_dsp_bpm/dsp_bpm.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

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

Uint8List _buildWavBytes({required double bpm, int sampleRate = 44100}) {
  final total = (sampleRate * 10.0).round();
  final samples = Float32List(total);
  final beatSamples = sampleRate * 60.0 / bpm;

  var beat = 0;
  while (true) {
    final start = (beat * beatSamples).round();
    if (start >= total) break;
    final kickLen = math.min((0.10 * sampleRate).round(), total - start);
    for (var i = 0; i < kickLen; i++) {
      final t = i / sampleRate;
      final env = math.exp(-t * 28.0);
      final phase =
          2 * math.pi * (55.0 * t + 65.0 * (1 - math.exp(-t * 20.0)) / 20.0);
      samples[start + i] += 0.85 * env * math.sin(phase);
    }
    beat++;
  }

  final dataBytes = total * 2;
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
  bytes.setUint32(24, sampleRate, Endian.little);
  bytes.setUint32(28, sampleRate * 2, Endian.little);
  bytes.setUint16(32, 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  writeAscii(36, 'data');
  bytes.setUint32(40, dataBytes, Endian.little);

  for (var i = 0; i < total; i++) {
    final clamped = samples[i].clamp(-1.0, 1.0);
    bytes.setInt16(44 + i * 2, (clamped * 32767).round(), Endian.little);
  }
  return bytes.buffer.asUint8List();
}

Future<String> _loadDesktopProfile(String assetPath) async =>
    File(assetPath).readAsStringSync();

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

  group('Stage 5: Offline caching + Rust BPM + Isar + Airplane-mode playback', () {
    test('downloads stream to cacheDir/<source>_<sourceId>.wav, computes Rust BPM +-2, persists to Isar, and plays offline',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('opendeck_s5_');
      final cacheDir = Directory('${tempDir.path}${Platform.pathSeparator}cache');
      final isarDir = Directory('${tempDir.path}${Platform.pathSeparator}isar');
      final isar = await IsarService.open(
        directory: isarDir.path,
        name: 's5_${DateTime.now().microsecondsSinceEpoch}',
      );
      final manager = PluginManager();
      addTearDown(() async {
        await manager.disposeAll();
        await isar.close(deleteFromDisk: true);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      await manager.mount(DspBpmPlugin());

      final wavBytes = _buildWavBytes(bpm: 126.0);
      final mockHttp = MockClient.streaming((request, bodyStream) async {
        return http.StreamedResponse(
          Stream<List<int>>.fromIterable([
            wavBytes.sublist(0, wavBytes.length ~/ 2),
            wavBytes.sublist(wavBytes.length ~/ 2),
          ]),
          200,
          contentLength: wavBytes.length,
          headers: const {'content-type': 'audio/wav'},
        );
      });

      final useCase = DownloadTrackUseCase(
        context: manager.rootContext,
        isarService: isar,
        cacheDirectory: cacheDir,
        httpClient: mockHttp,
      );

      final track = Track(
        sourceId: 'track_42',
        source: 'yandex',
        title: 'Offline Techno',
        artist: 'Neon Pulse',
        playbackSource: DirectStreamSource(
          Uri.parse('https://cdn.example.com/stream/42'),
        ),
      );

      final seenStages = <DownloadStage>[];
      final cached = await useCase.execute(
        track,
        onProgress: (p) => seenStages.add(p.stage),
      );

      // Verify exact cache naming convention and atomic cleanup (no .part leftover).
      final expectedPath =
          '${cacheDir.path}${Platform.pathSeparator}yandex_track_42.wav';
      expect(cached.localPath, expectedPath);
      expect(File(expectedPath).existsSync(), isTrue);
      expect(File('$expectedPath.part').existsSync(), isFalse);
      expect(
        seenStages,
        containsAllInOrder([
          DownloadStage.resolving,
          DownloadStage.downloading,
          DownloadStage.analyzingBpm,
          DownloadStage.saving,
          DownloadStage.completed,
        ]),
      );

      // Verify Rust Symphonia + RustFFT detected 126 BPM within +-2 BPM.
      expect(cached.bpm, isNotNull);
      expect((cached.bpm! - 126.0).abs(), lessThanOrEqualTo(2.0));

      // Verify Isar persistence and indexed BPM filter.
      final stored = await isar.getTrack('yandex', 'track_42');
      expect(stored, isNotNull);
      expect(stored!.localPath, expectedPath);
      expect(stored.bpm, cached.bpm);
      expect((await isar.filterByBpm(120, 132)).length, 1);
      expect((await isar.filterByBpm(140, 180)), isEmpty);

      // Airplane-mode playback test: even with NO network/authenticated sources,
      // PlayerController plays cached track via LocalFileSource!
      final fakePlayer = FakePlayerService();
      final container = ProviderContainer(
        overrides: [
          profileYamlLoaderProvider.overrideWithValue(_loadDesktopProfile),
          tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
          playerServiceOverrideProvider.overrideWithValue(fakePlayer),
          isarServiceProvider.overrideWith((_) async => isar),
          cacheDirectoryProvider.overrideWith((_) async => cacheDir),
        ],
      );
      addTearDown(container.dispose);

      await container.read(kernelProvider.future);
      await container
          .read(playerControllerProvider.notifier)
          .setQueueAndPlay([stored.toEntity()]);
      await Future<void>.delayed(Duration.zero);

      expect(fakePlayer.playedSources.single, isA<LocalFileSource>());
      expect(
        (fakePlayer.playedSources.single as LocalFileSource).filePath,
        expectedPath,
      );
      await fakePlayer.stop();
    });
  });

  group('Stage 5: LibraryScreen BPM filter & search widget tests', () {
    testWidgets('displays cached tracks with BPM chips and filters via BPM RangeSlider & search',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('opendeck_lib_ui_');
      final isar = IsarService.openSync(
        directory: tempDir.path,
        name: 'lib_ui_${DateTime.now().microsecondsSinceEpoch}',
      );
      addTearDown(() async {
        await isar.close(deleteFromDisk: true);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      isar.upsertTracksSync([
        CachedTrack.fromEntity(
          const Track(
            sourceId: 'slow',
            source: 'yandex',
            title: 'Ambient Rain',
            artist: 'Calm',
            bpm: 75.0,
          ),
        ),
        CachedTrack.fromEntity(
          const Track(
            sourceId: 'mid',
            source: 'youtube',
            title: 'Midnight House',
            artist: 'Clubber',
            bpm: 122.0,
          ),
        ),
        CachedTrack.fromEntity(
          const Track(
            sourceId: 'fast',
            source: 'spotify',
            title: 'Liquid DnB',
            artist: 'Velocity',
            bpm: 174.0,
          ),
        ),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileYamlLoaderProvider.overrideWithValue(_loadDesktopProfile),
            tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
            playerServiceOverrideProvider.overrideWithValue(FakePlayerService()),
            isarServiceProvider.overrideWith((_) async => isar),
          ],
          child: const OpenDeckMusicApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Медиатека'));
      await tester.pumpAndSettle();

      // All 3 tracks visible initially.
      expect(find.byKey(const Key('library-track-slow')), findsOneWidget);
      expect(find.byKey(const Key('library-track-mid')), findsOneWidget);
      expect(find.byKey(const Key('library-track-fast')), findsOneWidget);
      expect(find.text('122 BPM'), findsOneWidget);

      // Open 3-lines Filter Menu -> enable BPM filter (default range 90–130 BPM) -> only 122 BPM remains!
      await tester.tap(find.byKey(const Key('library-filters-menu-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library-bpm-switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library-filters-apply-btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('library-track-mid')), findsOneWidget);
      expect(find.byKey(const Key('library-track-slow')), findsNothing);
      expect(find.byKey(const Key('library-track-fast')), findsNothing);

      // Disable BPM filter via 3-lines Filter Menu and verify text search.
      await tester.tap(find.byKey(const Key('library-filters-menu-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library-bpm-switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library-filters-apply-btn')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('library-search-field')), 'Liquid');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('library-track-fast')), findsOneWidget);
      expect(find.byKey(const Key('library-track-mid')), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
