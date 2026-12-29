import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music/core/audio/equalizer_plugin.dart';
import 'package:opendeck_music/core/lyrics/lyrics_plugin.dart';
import 'package:opendeck_music/core/system/listening_stats_plugin.dart';
import 'package:opendeck_music/core/system/network_proxy_plugin.dart';
import 'package:opendeck_music/core/theme/app_theme.dart';
import 'package:opendeck_music/core/update/update_checker.dart';
import 'package:opendeck_music/data/local/isar_models/cached_track.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_music_source_local/music_source_local.dart';
import 'package:opendeck_plugin_music_source_spotify/music_source_spotify.dart';

void main() {
  group('v2.0.1 bugfix audit regressions', () {
    test('EffectScope.createChild on disposed scope returns an already-disposed child without LateInitializationError', () async {
      final parent = EffectScope(debugName: 'parent');
      final child = parent.createChild(debugName: 'child');
      expect(parent.activeCount, 1);
      await child.dispose();
      expect(parent.activeCount, 0);

      await parent.dispose();
      final lateChild = parent.createChild(debugName: 'after-dispose');
      expect(lateChild.isDisposed, isTrue);
    });

    test('CachedTrack persists and restores DirectStreamSource via streamUrl and JSON', () {
      final track = Track(
        sourceId: 'radio_01',
        source: 'radio',
        title: 'Synth FM',
        artist: 'Live Stream',
        playbackSource: DirectStreamSource(
          Uri.parse('https://stream.example.com/synth.mp3'),
        ),
      );

      final cached = CachedTrack.fromEntity(track);
      expect(cached.streamUrl, 'https://stream.example.com/synth.mp3');

      final roundTrippedJson = CachedTrack.fromJson(cached.toJson());
      expect(roundTrippedJson.streamUrl, 'https://stream.example.com/synth.mp3');

      final entity = roundTrippedJson.toEntity();
      expect(entity.playbackSource, isA<DirectStreamSource>());
      expect(
        (entity.playbackSource as DirectStreamSource).url.toString(),
        'https://stream.example.com/synth.mp3',
      );
    });

    test('UpdateChecker selects exact OS asset without darwin/win substring collision', () async {
      final releasePayload = jsonEncode(<String, Object?>{
        'tag_name': 'v2.9.0',
        'html_url': 'https://github.com/GamerNamless/OpenDeckMusic/releases/tag/v2.9.0',
        'body': 'Release notes',
        'assets': <Map<String, Object?>>[
          <String, Object?>{
            'name': 'OpenDeckMusic-v2.9.0-darwin-universal.zip',
            'browser_download_url': 'https://example.com/darwin.zip',
            'size': 123456,
          },
          <String, Object?>{
            'name': 'OpenDeckMusic-v2.9.0-Windows-x64-Portable.zip',
            'browser_download_url': 'https://example.com/windows.zip',
            'size': 654321,
          },
          <String, Object?>{
            'name': 'OpenDeckMusic-v2.9.0-Android.apk',
            'browser_download_url': 'https://example.com/android.apk',
            'size': 333333,
          },
        ],
      });

      final client = MockClient((_) async => http.Response(releasePayload, 200));

      final winChecker = UpdateChecker(
        repositorySlug: 'GamerNamless/OpenDeckMusic',
        currentVersion: const AppVersion(major: 2, minor: 0, patch: 0),
        httpClient: client,
        platformOverride: TargetPlatform.windows,
      );
      final winRes = await winChecker.checkForUpdates();
      expect(winRes.status, UpdateStatus.updateAvailable);
      expect(winRes.assetName, 'OpenDeckMusic-v2.9.0-Windows-x64-Portable.zip');

      final macChecker = UpdateChecker(
        repositorySlug: 'GamerNamless/OpenDeckMusic',
        currentVersion: const AppVersion(major: 2, minor: 0, patch: 0),
        httpClient: client,
        platformOverride: TargetPlatform.macOS,
      );
      final macRes = await macChecker.checkForUpdates();
      expect(macRes.assetName, 'OpenDeckMusic-v2.9.0-darwin-universal.zip');

      // When only darwin.zip exists, Windows must NOT pick it in fallback pass.
      final darwinOnlyClient = MockClient(
        (_) async => http.Response(
          jsonEncode(<String, Object?>{
            'tag_name': 'v2.9.0',
            'html_url': 'https://example.com/rel',
            'assets': <Map<String, Object?>>[
              <String, Object?>{
                'name': 'OpenDeckMusic-v2.9.0-darwin.zip',
                'browser_download_url': 'https://example.com/darwin.zip',
              },
            ],
          }),
          200,
        ),
      );
      final winNoAsset = await UpdateChecker(
        repositorySlug: 'GamerNamless/OpenDeckMusic',
        currentVersion: const AppVersion(major: 2, minor: 0, patch: 0),
        httpClient: darwinOnlyClient,
        platformOverride: TargetPlatform.windows,
      ).checkForUpdates();
      expect(winNoAsset.assetName, isNull);
    });

    test('NetworkPolicyService.parseProxyEndpoint normalizes scheme, credentials, IPv6, and rejects malformed values', () {
      final basic = NetworkPolicyService.parseProxyEndpoint('127.0.0.1:7890');
      expect(basic?.host, '127.0.0.1');
      expect(basic?.port, 7890);
      expect(basic?.username, isNull);

      final upper = NetworkPolicyService.parseProxyEndpoint(
        'HTTP://alice:s%3Aecret@proxy.local:3128/',
      );
      expect(upper?.host, 'proxy.local');
      expect(upper?.port, 3128);
      expect(upper?.username, 'alice');
      expect(upper?.password, 's:ecret');

      final ipv6 = NetworkPolicyService.parseProxyEndpoint('http://[::1]:8888');
      expect(ipv6?.host, '::1');
      expect(ipv6?.port, 8888);

      expect(NetworkPolicyService.parseProxyEndpoint(''), isNull);
      expect(NetworkPolicyService.parseProxyEndpoint('socks5://127.0.0.1:1080'), isNull);
      expect(NetworkPolicyService.parseProxyEndpoint('http://:8080'), isNull);
    });

    test('ListeningStatsService deduplicates playSessionId and accumulates listening seconds accurately', () async {
      final tempDir = Directory.systemTemp.createTempSync('opendeck_stats_t_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final file = File('${tempDir.path}${Platform.pathSeparator}stats.json');
      final svc = ListeningStatsService(storageFileProvider: () async => file);
      addTearDown(svc.dispose);

      const track = Track(
        sourceId: 't1',
        source: 'local',
        title: 'Neon Drive',
        artist: 'OpenDeck',
      );

      await svc.recordPlay(track, listenedSeconds: 10, playSessionId: 42);
      await svc.recordPlay(track, listenedSeconds: 10, playSessionId: 42);
      expect(svc.state.value.totalPlays, 1);
      expect(svc.state.value.totalSeconds, 10);

      await svc.addListeningSeconds(15);
      expect(svc.state.value.totalPlays, 1);
      expect(svc.state.value.totalSeconds, 25);

      await svc.recordPlay(track, listenedSeconds: 5, playSessionId: 43);
      expect(svc.state.value.totalPlays, 2);
      expect(svc.state.value.totalSeconds, 30);
    });

    test('LyricsService decodes UTF-8 Cyrillic, returns -1 before first timestamp, and never negative-caches 5xx', () async {
      const synced = LyricsResult(
        isSynced: true,
        sourceLabel: 'test',
        lines: <LyricLine>[
          LyricLine(timestamp: Duration(seconds: 12), text: 'Первая строка'),
          LyricLine(timestamp: Duration(seconds: 25), text: 'Вторая строка'),
        ],
      );
      expect(synced.activeIndexAt(const Duration(seconds: 5)), -1);
      expect(synced.activeIndexAt(const Duration(seconds: 12)), 0);
      expect(synced.activeIndexAt(const Duration(seconds: 30)), 1);

      final tempDir = Directory.systemTemp.createTempSync('opendeck_lrc_t_');
      addTearDown(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        if (calls == 1) {
          return http.Response('Service Unavailable', 503);
        }
        final bodyBytes = utf8.encode(
          jsonEncode(<String, Object?>{
            'syncedLyrics': '[00:05.00] Привет, OpenDeck!',
          }),
        );
        return http.Response.bytes(
          bodyBytes,
          200,
          headers: const <String, String>{
            'content-type': 'application/json',
          },
        );
      });

      final service = LyricsService(
        httpClient: client,
        cacheDirProvider: () async => tempDir,
      );
      const track = Track(
        sourceId: 'ru1',
        source: 'yandex',
        title: 'Неон',
        artist: 'Тест',
      );

      final first = await service.loadLyrics(track);
      expect(first, isNull);
      expect(calls, 1);

      final second = await service.loadLyrics(track);
      expect(second, isNotNull);
      expect(second!.lines.first.text, 'Привет, OpenDeck!');
      expect(calls, 2);
    });

    test('EqualizerState.toMpvFilterChain builds valid lavfi filter graph', () {
      const flat = EqualizerState();
      expect(flat.toMpvFilterChain(), '');

      const boosted = EqualizerState(
        enabled: true,
        preampDb: -2.0,
        bandGainsDb: <double>[5.0, 0, 0, 0, 0, 0, 0, 0, 0, 3.0],
        normalizeLoudness: true,
      );
      expect(
        boosted.toMpvFilterChain(),
        'lavfi=[volume=volume=-2.0dB,'
        'equalizer=f=31:width_type=o:w=1.0:g=5.0,'
        'equalizer=f=16000:width_type=o:w=1.0:g=3.0,'
        'dynaudnorm=f=150:g=15:p=0.92]',
      );
    });

    test('LocalFilesMusicSource scans filenames containing literal % characters safely', () async {
      final tempDir = Directory.systemTemp.createTempSync('opendeck_local_pct_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final audioFile = File(
        '${tempDir.path}${Platform.pathSeparator}Artist - 100% Pure Track.mp3',
      );
      audioFile.writeAsBytesSync(List<int>.filled(1024, 0xFF));

      final source = LocalFilesMusicSource(directories: <String>[tempDir.path]);
      final tracks = await source.getRecommendations().toList();
      expect(tracks, hasLength(1));
      expect(tracks.first.artist, 'Artist');
      expect(tracks.first.title, '100% Pure Track');
    });

    test('SpotifyMusicSource.isAuthenticated returns true for expired token with refreshToken or sp_dc cookie', () async {
      final vault = InMemoryTokenVault();
      final source = SpotifyMusicSource(
        tokenVault: vault,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );

      await vault.saveSession(
        SpotifyMusicSource.sourceKey,
        AuthSession(
          accessToken: 'expired-token',
          refreshToken: 'valid-refresh',
          expiresAt: DateTime.now().subtract(const Duration(hours: 2)),
        ),
      );
      expect(await source.isAuthenticated(), isTrue);

      await vault.saveSession(
        SpotifyMusicSource.sourceKey,
        AuthSession(
          accessToken: 'expired-token',
          cookies: 'sp_dc=some_cookie_value',
          expiresAt: DateTime.now().subtract(const Duration(hours: 2)),
        ),
      );
      expect(await source.isAuthenticated(), isTrue);
    });

    test('AppearanceSettings.fromJson preserves AppThemeMode.amoled', () {
      const amoled = AppearanceSettings(mode: AppThemeMode.amoled);
      final restored = AppearanceSettings.fromJson(amoled.toJson());
      expect(restored.mode, AppThemeMode.amoled);
    });
  });
}
