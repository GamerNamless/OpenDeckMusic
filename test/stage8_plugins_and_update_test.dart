import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music/core/update/system_update_plugin.dart';
import 'package:opendeck_music/core/update/update_checker.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_dsp_bpm/dsp_bpm.dart';
import 'package:opendeck_plugin_dsp_visualizer/dsp_visualizer.dart';
import 'package:opendeck_plugin_exporter_zip/exporter_zip.dart';
import 'package:opendeck_plugin_integration_lastfm/integration_lastfm.dart';
import 'package:opendeck_plugin_integration_streamer_overlay/integration_streamer_overlay.dart';
import 'package:opendeck_plugin_music_source_local/music_source_local.dart';
import 'package:opendeck_plugin_music_source_spotify/music_source_spotify.dart';
import 'package:opendeck_plugin_music_source_yandex/music_source_yandex.dart';
import 'package:opendeck_plugin_music_source_youtube/music_source_youtube.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';
import 'package:opendeck_plugin_stub/plugin_stub.dart';
import 'package:opendeck_plugin_ui_theme_dark/ui_theme_dark.dart';

void main() {
  group('Stage 8: 100% strict YAML profile mount (mobile + desktop)', () {
    PluginRegistry buildFullRegistry(FakePlayerService fakePlayer) {
      return PluginRegistry()
        ..register(StubProbePlugin.pluginId, StubProbePlugin.new)
        ..register(YandexMusicSourcePlugin.pluginId, YandexMusicSourcePlugin.new)
        ..register(
          YouTubeMusicSourcePlugin.pluginId,
          YouTubeMusicSourcePlugin.new,
        )
        ..register(
          SpotifyMusicSourcePlugin.pluginId,
          SpotifyMusicSourcePlugin.new,
        )
        ..register(
          LocalFilesMusicSourcePlugin.pluginId,
          LocalFilesMusicSourcePlugin.new,
        )
        ..register(DspBpmPlugin.pluginId, DspBpmPlugin.new)
        ..register(DspVisualizerPlugin.pluginId, DspVisualizerPlugin.new)
        ..register(
          AudioServicePlayerPlugin.pluginId,
          () => AudioServicePlayerPlugin(serviceOverride: fakePlayer),
        )
        ..register(UiThemeDarkPlugin.pluginId, UiThemeDarkPlugin.new)
        ..register(ZipExporterPlugin.pluginId, ZipExporterPlugin.new)
        ..register(LastFmScrobblerPlugin.pluginId, LastFmScrobblerPlugin.new)
        ..register(StreamerOverlayPlugin.pluginId, StreamerOverlayPlugin.new)
        ..register(SystemUpdatePlugin.pluginId, SystemUpdatePlugin.new);
    }

    test('mounts EVERY plugin in profile.mobile.yaml and profile.desktop.yaml with strict: true',
        () async {
      for (final fileName in const [
        'profiles/profile.mobile.yaml',
        'profiles/profile.desktop.yaml',
      ]) {
        final yaml = File(fileName).readAsStringSync();
        final profile = ProfileLoader.parseYaml(yaml);
        final fakePlayer = FakePlayerService();
        final manager = PluginManager();
        manager.rootContext.provide<TokenVault>(
          TokenVault.serviceName,
          InMemoryTokenVault(),
        );

        final report = await manager.mountProfile(
          profile,
          buildFullRegistry(fakePlayer),
          strict: true,
        );

        expect(report.skippedIds, isEmpty, reason: 'No skipped plugins in $fileName');
        expect(report.mountedIds.length, profile.plugins.length);

        final theme = manager.rootContext.get<UiThemeService>(
          UiThemeService.serviceName,
        );
        expect(theme.buildTheme(AppThemeMode.amoled).scaffoldBackgroundColor,
            const Color(0xFF000000));

        await manager.disposeAll();
        expect(fakePlayer.isDisposed, isTrue);
      }
    });
  });

  group('Stage 8: LastFmScrobblerPlugin reactive injectScoped', () {
    test('scrobbles once at >=50% playback and detaches cleanly on unmount',
        () async {
      var remoteCalls = 0;
      final mockHttp = MockClient((request) async {
        remoteCalls++;
        expect(request.bodyFields['method'], 'track.scrobble');
        expect(request.bodyFields['api_sig'], isNotEmpty);
        return http.Response('{}', 200);
      });

      final fakePlayer = FakePlayerService();
      final manager = PluginManager();
      await manager.mount(
        AudioServicePlayerPlugin(serviceOverride: fakePlayer),
      );
      await manager.mount(
        LastFmScrobblerPlugin(httpClient: mockHttp),
        config: const <String, Object?>{
          'apiKey': 'k1',
          'apiSecret': 's1',
          'sessionKey': 'sk1',
        },
      );

      final scrobbler = manager.rootContext.get<LastFmScrobblerService>(
        LastFmScrobblerService.serviceName,
      );

      const track = Track(
        sourceId: 'tr1',
        source: 'yandex',
        title: 'Digital Love',
        artist: 'Daft Punk',
        durationMs: 200000,
      );

      await fakePlayer.playTrack(
        track,
        DirectStreamSource(Uri.parse('https://example.com/1.m4a')),
      );
      fakePlayer.emitPosition(const Duration(seconds: 40)); // 20% -> no scrobble
      await Future<void>.delayed(Duration.zero);
      expect(scrobbler.history, isEmpty);

      fakePlayer.emitPosition(const Duration(seconds: 105)); // 52.5% -> scrobble!
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(scrobbler.history.length, 1);
      expect(scrobbler.history.single.submittedRemotely, isTrue);
      expect(remoteCalls, 1);

      // Subsequent position updates must NOT double-scrobble the same track.
      fakePlayer.emitPosition(const Duration(seconds: 150));
      await Future<void>.delayed(Duration.zero);
      expect(scrobbler.history.length, 1);

      // Unmount plugin -> subscription detaches cleanly.
      await manager.unmount(LastFmScrobblerPlugin.pluginId);
      expect(
        manager.rootContext.has(LastFmScrobblerService.serviceName),
        isFalse,
      );
      await manager.disposeAll();
    });
  });

  group('Stage 8: UpdateChecker (GitHub Releases API + offline fallback)', () {
    test('detects newer semver release and picks platform-specific artifact',
        () async {
      final releasePayload = jsonEncode({
        'tag_name': 'v1.2.0',
        'html_url': 'https://github.com/opendeck-music/opendeck-music/releases/tag/v1.2.0',
        'body': 'Improved DSP BPM accuracy',
        'assets': [
          {
            'name': 'OpenDeckMusic-1.2.0.apk',
            'browser_download_url': 'https://example.com/OpenDeckMusic-1.2.0.apk',
          },
          {
            'name': 'OpenDeckMusic-1.2.0-windows-x64.msix',
            'browser_download_url':
                'https://example.com/OpenDeckMusic-1.2.0-windows-x64.msix',
          },
          {
            'name': 'OpenDeckMusic-1.2.0.AppImage',
            'browser_download_url':
                'https://example.com/OpenDeckMusic-1.2.0.AppImage',
          },
        ],
      });

      final androidChecker = UpdateChecker(
        repositorySlug: 'opendeck-music/opendeck-music',
        currentVersion: const AppVersion(major: 1, minor: 0, patch: 0, buildNumber: 1),
        platformOverride: TargetPlatform.android,
        httpClient: MockClient((_) async => http.Response(releasePayload, 200)),
      );
      final androidRes = await androidChecker.checkForUpdates();
      expect(androidRes.status, UpdateStatus.updateAvailable);
      expect(androidRes.latestVersion.toString(), '1.2.0');
      expect(androidRes.downloadUrl.toString(), endsWith('.apk'));

      final windowsChecker = UpdateChecker(
        repositorySlug: 'opendeck-music/opendeck-music',
        currentVersion: const AppVersion(major: 1, minor: 0, patch: 0, buildNumber: 1),
        platformOverride: TargetPlatform.windows,
        httpClient: MockClient((_) async => http.Response(releasePayload, 200)),
      );
      final winRes = await windowsChecker.checkForUpdates();
      expect(winRes.status, UpdateStatus.updateAvailable);
      expect(winRes.downloadUrl.toString(), endsWith('.msix'));

      final iosChecker = UpdateChecker(
        repositorySlug: 'opendeck-music/opendeck-music',
        currentVersion: const AppVersion(major: 1, minor: 0, patch: 0),
        platformOverride: TargetPlatform.iOS,
        iosAppStoreUrl: Uri.parse('https://apps.apple.com/app/opendeck-music'),
        httpClient: MockClient((_) async => http.Response(releasePayload, 200)),
      );
      final iosRes = await iosChecker.checkForUpdates();
      expect(iosRes.status, UpdateStatus.updateAvailable);
      expect(iosRes.downloadUrl.toString(), contains('apps.apple.com'));
    });

    test('reports upToDate when already on latest and falls back gracefully on timeout/offline',
        () async {
      final upToDateChecker = UpdateChecker(
        repositorySlug: 'opendeck-music/opendeck-music',
        currentVersion: const AppVersion(major: 1, minor: 2, patch: 0),
        httpClient: MockClient(
          (_) async => http.Response(jsonEncode({'tag_name': 'v1.2.0'}), 200),
        ),
      );
      expect(
        (await upToDateChecker.checkForUpdates()).status,
        UpdateStatus.upToDate,
      );

      final timeoutChecker = UpdateChecker(
        repositorySlug: 'opendeck-music/opendeck-music',
        currentVersion: const AppVersion(major: 1, minor: 0, patch: 0),
        timeout: const Duration(milliseconds: 20),
        httpClient: MockClient((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return http.Response('{}', 200);
        }),
      );
      final offlineRes = await timeoutChecker.checkForUpdates();
      expect(offlineRes.status, UpdateStatus.offline);
    });

    test('SystemUpdatePlugin mounts on Kernel, detects updates, and cleans up LIFO', () async {
      final mockClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'tag_name': 'v99.0.0',
            'html_url': 'https://github.com/GamerNamless/OpenDeckMusic/releases/tag/v99.0.0',
            'assets': [
              {
                'name': 'OpenDeckMusic-99.0.0-Android.apk',
                'browser_download_url': 'https://example.com/app.apk',
              },
            ],
          }),
          200,
        ),
      );
      final manager = PluginManager();
      UpdateCheckResult? emittedUpdate;
      manager.rootContext.listen('system:update:available', (payload) {
        if (payload is UpdateCheckResult) emittedUpdate = payload;
      });

      await manager.mount(
        SystemUpdatePlugin(httpClient: mockClient),
        config: const <String, Object?>{
          'autoCheckOnStart': true,
          'checkIntervalHours': 6,
        },
      );
      final service = manager.rootContext.get<SystemUpdateService>(
        SystemUpdatePlugin.serviceName,
      );
      expect(service.checkIntervalHours, 6);

      final result = await service.checkForUpdates(manual: true);
      expect(result.status, UpdateStatus.updateAvailable);
      expect(emittedUpdate?.latestVersion.toString(), '99.0.0');
      expect(service.state.value.hasUpdate, isTrue);

      await manager.unmount(SystemUpdatePlugin.pluginId);
      expect(manager.rootContext.has(SystemUpdatePlugin.serviceName), isFalse);
      await manager.disposeAll();
    });
  });
}
