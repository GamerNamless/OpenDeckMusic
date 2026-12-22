import 'dart:convert';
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
import 'package:opendeck_music/data/local/isar_service.dart';
import 'package:opendeck_music/data/repositories/music_repository.dart';
import 'package:opendeck_music/data/repositories/queue_repository.dart';
import 'package:opendeck_music/domain/usecases/download_track.dart';
import 'package:opendeck_music/domain/usecases/export_library.dart';
import 'package:opendeck_music/domain/usecases/import_library.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_dsp_bpm/dsp_bpm.dart';
import 'package:opendeck_plugin_dsp_visualizer/dsp_visualizer.dart';
import 'package:opendeck_plugin_exporter_zip/exporter_zip.dart';
import 'package:opendeck_plugin_music_source_spotify/music_source_spotify.dart';
import 'package:opendeck_plugin_music_source_yandex/music_source_yandex.dart';
import 'package:opendeck_plugin_music_source_youtube/music_source_youtube.dart';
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

Uint8List _synthWav128Bpm() {
  const sr = 44100;
  final total = sr * 10;
  final pcm = Float32List(total);
  const beatSamples = sr * 60.0 / 128.0;
  var beat = 0;
  while (true) {
    final start = (beat * beatSamples).round();
    if (start >= total) break;
    final kickLen = math.min((0.1 * sr).round(), total - start);
    for (var i = 0; i < kickLen; i++) {
      final t = i / sr;
      final env = math.exp(-t * 28.0);
      final phase = 2 * math.pi * (58.0 * t + 60.0 * (1 - math.exp(-t * 20)) / 20);
      pcm[start + i] += 0.85 * env * math.sin(phase);
    }
    beat++;
  }

  final dataBytes = total * 2;
  final bytes = ByteData(44 + dataBytes);
  void writeAscii(int o, String s) {
    for (var i = 0; i < s.length; i++) {
      bytes.setUint8(o + i, s.codeUnitAt(i));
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
  for (var i = 0; i < total; i++) {
    bytes.setInt16(44 + i * 2, (pcm[i].clamp(-1.0, 1.0) * 32767).round(), Endian.little);
  }
  return bytes.buffer.asUint8List();
}

List<Map<String, dynamic>> _yandexWaveWithAds(int cleanCount) => [
  for (var i = 1; i <= cleanCount; i++) ...[
    {
      'itemType': 'track',
      'track': {
        'id': 'ym_$i',
        'title': 'Yandex Clean $i',
        'type': 'music',
        'available': true,
        'durationMs': 185000 + i * 1000,
        'artists': [
          {'name': 'Yandex Artist $i'},
          if (i.isEven) {'name': 'Feat $i'},
        ],
        'albums': [
          {'title': 'YM Album $i', 'coverUri': 'avatars.yandex.net/c$i/%%'},
        ],
      },
    },
    if (i % 4 == 0) {'itemType': 'ad', 'track': null},
    if (i % 5 == 0)
      {
        'itemType': 'track',
        'advertisement': true,
        'track': {
          'id': 'ym_ad_$i',
          'title': 'Промо вставка $i',
          'artists': [
            {'name': 'Promo'},
          ],
        },
      },
  ],
  {'itemType': 'banner', 'title': 'Яндекс Плюс'},
  {'itemType': 'podcast', 'track': {'id': 'pod_1', 'title': 'Подкаст'}},
];

List<Map<String, dynamic>> _youtubeMixWithAds(int cleanCount) => [
  for (var i = 1; i <= cleanCount; i++) ...[
    {
      'videoId': 'yt_$i',
      'title': 'YouTube Clean $i',
      'videoType': 'MUSIC_VIDEO_TYPE_ATV',
      'artists': [
        {'name': 'YT Artist $i'},
      ],
      'album': {'name': 'YT Album $i'},
      'duration': '3:${(10 + i % 40).toString().padLeft(2, '0')}',
      'playabilityStatus': {
        'status': 'OK',
        'audioOnlyPlayability': {
          'audioOnlyPlayabilityRenderer': {
            'audioOnlyAvailability': 'FEATURE_AVAILABILITY_ALLOWED',
          },
        },
      },
      'streamingData': {
        'adaptiveFormats': [
          {'mimeType': 'audio/mp4', 'bitrate': 128000, 'url': 'https://yt.example/audio/$i.m4a'},
        ],
      },
    },
    if (i % 4 == 0)
      {
        'videoId': 'yt_ad_$i',
        'title': 'Реклама нового альбома',
        'videoType': 'MUSIC_VIDEO_TYPE_ATV',
        'artists': [
          {'name': 'Brand'},
        ],
        'album': {'name': 'Ad'},
        'duration': '0:45',
      },
    if (i % 5 == 0)
      {
        'videoId': 'yt_pod_$i',
        'title': 'Podcast Talk $i',
        'videoType': 'PODCAST_EPISODE',
        'artists': [
          {'name': 'Host'},
        ],
        'album': {'name': 'Show'},
        'duration': '15:00',
      },
  ],
  {
    'videoId': 'yt_short',
    'title': 'Bumper',
    'videoType': 'MUSIC_VIDEO_TYPE_ATV',
    'artists': [
      {'name': 'A'},
    ],
    'album': {'name': 'B'},
    'duration': '0:19',
  },
  {
    'videoId': 'yt_ugc',
    'title': 'Random Vlog',
    'videoType': 'UGC',
    'artists': [
      {'name': 'Creator'},
    ],
    'album': {'name': 'Vlog'},
    'duration': '4:00',
  },
];

List<Map<String, dynamic>> _spotifyRecsWithAds(int cleanCount) => [
  for (var i = 1; i <= cleanCount; i++) ...[
    {
      'id': 'sp_$i',
      'name': 'Spotify Clean $i',
      'type': 'track',
      'is_playable': true,
      'is_local': false,
      'duration_ms': 200000 + i * 500,
      'preview_url': i.isEven ? 'https://p.scdn.co/preview/$i.mp3' : null,
      'artists': [
        {'name': 'Spotify Artist $i'},
      ],
      'album': {
        'name': 'SP Album $i',
        'images': [
          {'url': 'https://i.scdn.co/img/$i'},
        ],
      },
    },
    if (i % 4 == 0)
      {'id': 'sp_ad_$i', 'name': 'Spotify Audio Ad', 'type': 'ad', 'is_playable': true},
    if (i % 5 == 0)
      {
        'id': 'sp_unplay_$i',
        'name': 'Geo Blocked',
        'type': 'track',
        'is_playable': false,
        'artists': [
          {'name': 'Blocked'},
        ],
      },
  ],
  {'id': 'sp_ep_1', 'name': 'Podcast Episode', 'type': 'episode', 'is_playable': true},
  {
    'id': 'sp_restricted',
    'name': 'Restricted',
    'type': 'track',
    'is_playable': true,
    'restrictions': {'reason': 'market'},
    'artists': [
      {'name': 'Art'},
    ],
  },
];

class _MultiServiceAuthPresenter implements AuthPresenter {
  @override
  Future<AuthResult?> presentAuth(AuthRequest request) async {
    return switch (request.sourceId) {
      'yandex' => AuthResult(
        callbackUri: Uri.parse('https://music.yandex.ru/#access_token=ym_tok_1'),
      ),
      'youtube' => const AuthResult(cookies: 'SAPISID=yt_cookie_1'),
      'spotify' => AuthResult(
        callbackUri: Uri.parse(
          'http://127.0.0.1:44444/callback?code=sp_code_1&state=${request.authorizationUrl.queryParameters['state']}',
        ),
        resolvedRedirectUri: 'http://127.0.0.1:44444/callback',
      ),
      _ => null,
    };
  }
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

  group('Stage 7: Real-API ad filtering (20+ clean tracks per source)', () {
    test('Yandex, YouTube Music, and Spotify each return 20+ clean tracks with 0 ads',
        () async {
      final ym = YandexMusicSource(
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        tokenVault: InMemoryTokenVault(),
        filterAdsEnabled: true,
      );
      final yt = YouTubeMusicSource(
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        tokenVault: InMemoryTokenVault(),
        filterAdsEnabled: true,
      );
      final sp = SpotifyMusicSource(
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        tokenVault: InMemoryTokenVault(),
        filterAdsEnabled: true,
      );

      final ymTracks = await ym
          .filterRawRecommendations(Stream.fromIterable(_yandexWaveWithAds(22)))
          .toList();
      final ytTracks = await yt
          .filterRawRecommendations(Stream.fromIterable(_youtubeMixWithAds(22)))
          .toList();
      final spTracks = await sp
          .filterRawRecommendations(Stream.fromIterable(_spotifyRecsWithAds(22)))
          .toList();

      expect(ymTracks.length, 22);
      expect(ymTracks.every((t) => t.sourceId.startsWith('ym_') && !t.sourceId.contains('ad')), isTrue);

      expect(ytTracks.length, 22);
      expect(ytTracks.every((t) => t.sourceId.startsWith('yt_') && !t.sourceId.contains('ad')), isTrue);

      expect(spTracks.length, 22);
      expect(spTracks.every((t) => t.sourceId.startsWith('sp_') && !t.sourceId.contains('ad')), isTrue);
    });
  });

  group('Stage 7: Full E2E integration journey (Auth -> Wave -> Play -> Like -> Cache/BPM -> ZIP -> Device B)', () {
    test('executes full end-to-end lifecycle across all plugins with zero ads and zero leaks',
        () async {
      final rootTmp = Directory.systemTemp.createTempSync('opendeck_e2e_');
      final sep = Platform.pathSeparator;
      final cacheDirA = Directory('${rootTmp.path}${sep}cacheA');
      final cacheDirB = Directory('${rootTmp.path}${sep}cacheB');
      final exportDir = Directory('${rootTmp.path}${sep}export');
      final isarA = await IsarService.open(
        directory: '${rootTmp.path}${sep}isarA',
        name: 'e2eA_${DateTime.now().microsecondsSinceEpoch}',
      );
      final isarB = await IsarService.open(
        directory: '${rootTmp.path}${sep}isarB',
        name: 'e2eB_${DateTime.now().microsecondsSinceEpoch}',
      );

      final wavBytes = _synthWav128Bpm();
      var yandexLikedRemotely = false;

      final ymHttp = MockClient.streaming((request, _) async {
        final path = request.url.path;
        if (path == '/account/status') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'result': {'account': {'uid': '777'}}}))),
            200,
          );
        }
        if (path.contains('/rotor/station/')) {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(jsonEncode({'result': {'sequence': _yandexWaveWithAds(12)}})),
            ),
            200,
          );
        }
        if (path.contains('/likes/tracks/add-multiple')) {
          yandexLikedRemotely = true;
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'result': {'revision': 3}}))),
            200,
          );
        }
        if (path.endsWith('/download-info')) {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'result': [
                    {
                      'direct': true,
                      'bitrateInKbps': 320,
                      'downloadInfoUrl': 'https://cdn.yandex.example/ym_1.wav',
                    },
                  ],
                }),
              ),
            ),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(wavBytes),
          200,
          contentLength: wavBytes.length,
          headers: const {'content-type': 'audio/wav'},
        );
      });

      final ytHttp = MockClient((request) async {
        if (request.url.path.endsWith('/next')) {
          return http.Response(
            jsonEncode({'tracks': _youtubeMixWithAds(12)}),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      });

      final spHttp = MockClient((request) async {
        if (request.url.path == '/api/token') {
          return http.Response(
            jsonEncode({
              'access_token': 'sp_pkce_access_1',
              'refresh_token': 'sp_pkce_refresh_1',
              'expires_in': 3600,
            }),
            200,
          );
        }
        if (request.url.path == '/v1/recommendations') {
          return http.Response(jsonEncode({'tracks': _spotifyRecsWithAds(12)}), 200);
        }
        return http.Response('{}', 200);
      });

      final vaultA = InMemoryTokenVault();
      final fakePlayer = FakePlayerService();
      final managerA = PluginManager();
      managerA.rootContext.provide<TokenVault>(TokenVault.serviceName, vaultA);

      await managerA.mount(YandexMusicSourcePlugin(httpClient: ymHttp));
      await managerA.mount(YouTubeMusicSourcePlugin(httpClient: ytHttp));
      await managerA.mount(SpotifyMusicSourcePlugin(httpClient: spHttp));
      await managerA.mount(DspBpmPlugin());
      await managerA.mount(DspVisualizerPlugin());
      await managerA.mount(AudioServicePlayerPlugin(serviceOverride: fakePlayer));
      await managerA.mount(ZipExporterPlugin());

      final managerB = PluginManager();
      managerB.rootContext.provide<TokenVault>(
        TokenVault.serviceName,
        InMemoryTokenVault(),
      );
      await managerB.mount(ZipExporterPlugin());

      addTearDown(() async {
        await managerA.disposeAll();
        await managerB.disposeAll();
        await isarA.close(deleteFromDisk: true);
        await isarB.close(deleteFromDisk: true);
        if (rootTmp.existsSync()) rootTmp.deleteSync(recursive: true);
      });

      // 1. Authenticate all 3 services through AuthPresenter (tokens stored in TokenVault).
      final presenter = _MultiServiceAuthPresenter();
      final catalog = MusicSourceCatalog(managerA.rootContext);
      for (final source in catalog.sources) {
        await source.authenticate(presenter);
        expect(await source.isAuthenticated(), isTrue);
      }

      // 2. Fetch 36-track infiniteMix -> strict round-robin across all 3 sources, ZERO ads!
      final mix = await QueueRepository(managerA.rootContext)
          .infiniteMix(maxTracks: 36)
          .toList();
      expect(mix.length, 36);
      for (var i = 0; i < 36; i += 3) {
        expect(
          [mix[i].source, mix[i + 1].source, mix[i + 2].source],
          equals(['yandex', 'youtube', 'spotify']),
        );
      }
      expect(mix.any((t) => t.sourceId.contains('ad') || t.title.contains('Реклама')), isFalse);

      // 3. Play first track via PlayerService.
      final firstTrack = mix.first;
      final ymSource = catalog.findById('yandex')!;
      final resolvedPlayback = await ymSource.resolvePlayback(firstTrack.sourceId);
      await fakePlayer.playTrack(firstTrack, resolvedPlayback);
      expect(fakePlayer.currentState.isPlaying, isTrue);

      // 4. Like track -> persisted in Isar AND reflected in Yandex API.
      final musicRepo = MusicRepository(
        context: managerA.rootContext,
        isarService: isarA,
      );
      final likeResult = await musicRepo.toggleLike(firstTrack, liked: true);
      expect(likeResult.savedLocally, isTrue);
      expect(likeResult.syncedRemotely, isTrue);
      expect(yandexLikedRemotely, isTrue);

      // 5. Download offline + Rust Symphonia/FFT BPM analysis -> saved in Isar A.
      final cachedTrack = await DownloadTrackUseCase(
        context: managerA.rootContext,
        isarService: isarA,
        cacheDirectory: cacheDirA,
        httpClient: ymHttp,
      ).execute(firstTrack.copyWith(playbackSource: resolvedPlayback));
      expect(cachedTrack.bpm, isNotNull);
      expect((cachedTrack.bpm! - 128.0).abs(), lessThanOrEqualTo(2.0));
      expect(File(cachedTrack.localPath!).existsSync(), isTrue);

      // 6. Export ZIP from Device A -> Import onto Device B -> verify localPath, BPM, likes, audio!
      final exported = await ExportLibraryUseCase(
        context: managerA.rootContext,
        isar: isarA,
      ).execute(outputDirectory: exportDir, fileName: 'e2e_backup.zip');

      final imported = await ImportLibraryUseCase(
        context: managerB.rootContext,
        isar: isarB,
      ).execute(
        zipFile: exported.zipFile,
        targetCacheDirectory: cacheDirB,
      );
      expect(imported.tracksImported, 1);
      expect(imported.likesImported, 1);
      expect(imported.audioFilesRestored, 1);

      final restored = await isarB.getTrack('yandex', 'ym_1');
      expect(restored, isNotNull);
      expect(restored!.localPath, '${cacheDirB.path}${sep}yandex_ym_1.wav');
      expect(File(restored.localPath!).lengthSync(), wavBytes.length);
      expect((restored.bpm! - 128.0).abs(), lessThanOrEqualTo(2.0));
      expect(await isarB.isTrackLiked('yandex', 'ym_1'), isTrue);

      // 7. Unmount music_source:yandex -> verify service removed cleanly.
      await managerA.unmount(YandexMusicSourcePlugin.pluginId);
      expect(managerA.rootContext.has(YandexMusicSourcePlugin.serviceName), isFalse);
    });
  });

  group('Stage 7: Per-source ad-filter switch in SettingsScreen', () {
    testWidgets('toggling ad-filter switch hot-remounts plugin with filterAds: false',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('opendeck_s7_ui_');
      final isar = IsarService.openSync(
        directory: tempDir.path,
        name: 's7_ui_${DateTime.now().microsecondsSinceEpoch}',
      );
      addTearDown(() async {
        await isar.close(deleteFromDisk: true);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileYamlLoaderProvider.overrideWithValue(
              (path) async => File(path).readAsStringSync(),
            ),
            tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
            playerServiceOverrideProvider.overrideWithValue(FakePlayerService()),
            isarServiceProvider.overrideWith((_) async => isar),
          ],
          child: const OpenDeckMusicApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();

      final settingsScrollable = find
          .descendant(
            of: find.byKey(const Key('settings-list-view')),
            matching: find.byType(Scrollable),
          )
          .first;
      final yandexSwitch = find.byKey(
        const Key('ad-filter-switch-music_source:yandex'),
      );
      await tester.scrollUntilVisible(
        yandexSwitch,
        200,
        scrollable: settingsScrollable,
      );
      await tester.pumpAndSettle();

      expect(tester.widget<SwitchListTile>(yandexSwitch).value, isTrue);

      await tester.tap(yandexSwitch);
      await tester.pumpAndSettle();

      expect(tester.widget<SwitchListTile>(yandexSwitch).value, isFalse);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(OpenDeckMusicApp)),
      );
      final remountedSource = container
          .read(kernelProvider)
          .requireValue
          .context
          .get<MusicSource>(YandexMusicSourcePlugin.serviceName);
      expect(remountedSource.filterAdsEnabled, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
