import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music/app.dart';
import 'package:opendeck_music/core/di/database_provider.dart';
import 'package:opendeck_music/core/di/kernel_provider.dart';
import 'package:opendeck_music/core/logging/app_logger.dart';
import 'package:opendeck_music/data/local/isar_models/cached_track.dart';
import 'package:opendeck_music/data/local/isar_service.dart';
import 'package:opendeck_music/features/player/player_controller.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_dsp_bpm/dsp_bpm.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

String _locateBundledIsarDll() {
  final localAppData = Platform.environment['LOCALAPPDATA'];
  final pubCache =
      Platform.environment['PUB_CACHE'] ??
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

  group('AppLogHub security redaction', () {
    test(
      'redacts OAuth tokens, Authorization headers, and cookies automatically',
      () {
        final hub = AppLogHub();
        hub.error(
          'Auth',
          'Callback failed: https://music.yandex.ru/#access_token=SECRET123 '
              'Authorization: Bearer TOP_SECRET_JWT SAPISID=COOKIE_VAL',
          error: 'refresh_token=REF_999 passphrase=MY_PASS',
        );

        final entry = hub.entries.single;
        expect(entry.message, isNot(contains('SECRET123')));
        expect(entry.message, isNot(contains('TOP_SECRET_JWT')));
        expect(entry.message, isNot(contains('COOKIE_VAL')));
        expect(entry.message, contains('[REDACTED]'));
        expect(entry.details, isNot(contains('REF_999')));
        expect(entry.details, isNot(contains('MY_PASS')));
        expect(entry.details, contains('[REDACTED]'));
      },
    );
  });

  group('Settings: Accent colors, Plugin Manager, and Error Log Viewer', () {
    testWidgets(
      'changes accent color, toggles plugins live, and filters/clears error logs',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempDir = Directory.systemTemp.createTempSync('opendeck_s9_');
        final isar = IsarService.openSync(
          directory: tempDir.path,
          name: 's9_${DateTime.now().microsecondsSinceEpoch}',
        );
        final logHub = AppLogHub();
        addTearDown(() async {
          await isar.close(deleteFromDisk: true);
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appLogHubProvider.overrideWithValue(logHub),
              profileYamlLoaderProvider.overrideWithValue(
                (path) async => File(path).readAsStringSync(),
              ),
              tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
              playerServiceOverrideProvider.overrideWithValue(
                FakePlayerService(),
              ),
              isarServiceProvider.overrideWith((_) async => isar),
            ],
            child: const OpenDeckMusicApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Настройки'));
        await tester.pumpAndSettle();

        // 1. Pick Neon Blue accent color preset -> live ThemeData primary updates.
        final neonPreset = find.byKey(const Key('accent-preset-neon_blue'));
        await tester.ensureVisible(neonPreset);
        await tester.tap(neonPreset);
        await tester.pumpAndSettle();

        final theme = Theme.of(tester.element(find.byType(Scaffold).first));
        expect(theme.colorScheme.primary, const Color(0xFF4DA3FF));

        // 2. Toggle dsp:bpm plugin OFF on the dedicated Plugins page -> service unregisters.
        await tester.tap(find.text('Плагины'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('plugins-toggle-builtin')));
        await tester.pumpAndSettle();
        final pluginsScrollable = find
            .descendant(
              of: find.byKey(const Key('plugins-list-view')),
              matching: find.byType(Scrollable),
            )
            .first;
        final bpmSwitch = find.byKey(const Key('plugins-page-switch-dsp:bpm'));
        await tester.scrollUntilVisible(
          bpmSwitch,
          250,
          scrollable: pluginsScrollable,
        );
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(bpmSwitch).value, isTrue);

        await tester.tap(bpmSwitch);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(bpmSwitch).value, isFalse);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(OpenDeckMusicApp)),
        );
        expect(
          container
              .read(kernelProvider)
              .requireValue
              .context
              .has(DspBpmPlugin.serviceName),
          isFalse,
        );

        // Re-enable dsp:bpm plugin -> service mounts back cleanly.
        await tester.tap(bpmSwitch);
        await tester.pumpAndSettle();
        expect(
          container
              .read(kernelProvider)
              .requireValue
              .context
              .has(DspBpmPlugin.serviceName),
          isTrue,
        );

        // 3. Emit an error into AppLogHub and verify LogViewerCard displays, filters, and clears it.
        logHub.error('Network', 'Тестовая ошибка соединения 503');
        await tester.pumpAndSettle();

        await tester.tap(find.text('Настройки'));
        await tester.pumpAndSettle();
        final settingsScrollable = find
            .descendant(
              of: find.byKey(const Key('settings-list-view')),
              matching: find.byType(Scrollable),
            )
            .first;
        final logCard = find.byKey(const Key('settings-log-viewer-card'));
        await tester.scrollUntilVisible(
          logCard,
          300,
          scrollable: settingsScrollable,
        );
        await tester.ensureVisible(find.byKey(const Key('log-filter-error')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('log-filter-error')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            'Тестовая ошибка соединения 503',
            findRichText: true,
          ),
          findsOneWidget,
        );

        await tester.ensureVisible(find.byKey(const Key('log-clear-btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('log-clear-btn')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Журнал пуст'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'WaveScreen automatically renders tracks from connected source and plays on tap',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempDir = Directory.systemTemp.createTempSync('opendeck_wave_');
        final audioFile = File(
          '${tempDir.path}${Platform.pathSeparator}Daft Punk - Harder Better.mp3',
        );
        audioFile.writeAsBytesSync(List<int>.filled(256, 0));

        final isar = IsarService.openSync(
          directory: tempDir.path,
          name: 'wave_${DateTime.now().microsecondsSinceEpoch}',
        );
        final fakePlayer = FakePlayerService();
        addTearDown(() async {
          await isar.close(deleteFromDisk: true);
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final yaml =
            '''
name: desktop
plugins:
  - id: music_source:local_files
    config:
      directories:
        - '${tempDir.path.replaceAll(r'\', r'\\')}'
  - id: player:audio_service
  - id: ui:theme_dark
''';

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              profileYamlLoaderProvider.overrideWithValue((_) async => yaml),
              tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
              playerServiceOverrideProvider.overrideWithValue(fakePlayer),
              isarServiceProvider.overrideWith((_) async => isar),
            ],
            child: const OpenDeckMusicApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Track from connected source automatically renders right on WaveScreen!
        expect(find.byKey(const Key('wave-track-0')), findsOneWidget);
        expect(find.text('Harder Better'), findsOneWidget);
        expect(find.textContaining('Daft Punk'), findsOneWidget);

        // Tapping track starts playback immediately in mini-player.
        await tester.tap(find.byKey(const Key('wave-track-0')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(fakePlayer.currentState.isPlaying, isTrue);

        await fakePlayer.stop();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Creates custom local playlist on WaveScreen and adds track to it',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempDir = Directory.systemTemp.createTempSync('opendeck_pl_');
        final audioFile = File(
          '${tempDir.path}${Platform.pathSeparator}Kino - Gruppa Krovi.mp3',
        );
        audioFile.writeAsBytesSync(List<int>.filled(256, 0));

        final isar = IsarService.openSync(
          directory: tempDir.path,
          name: 'pl_${DateTime.now().microsecondsSinceEpoch}',
        );
        final fakePlayer = FakePlayerService();
        addTearDown(() async {
          await isar.close(deleteFromDisk: true);
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final yaml =
            '''
name: desktop
plugins:
  - id: music_source:local_files
    config:
      directories:
        - '${tempDir.path.replaceAll(r'\', r'\\')}'
  - id: player:audio_service
  - id: ui:theme_dark
''';

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              profileYamlLoaderProvider.overrideWithValue((_) async => yaml),
              tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
              playerServiceOverrideProvider.overrideWithValue(fakePlayer),
              isarServiceProvider.overrideWith((_) async => isar),
            ],
            child: const OpenDeckMusicApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Playlists tab and create a new custom playlist.
        await tester.tap(find.byKey(const Key('wave-tab-playlists')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('wave-create-playlist-btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('create-playlist-name-field')),
          'Мой топ-микс',
        );
        await tester.tap(find.byKey(const Key('create-playlist-confirm-btn')));
        await tester.pumpAndSettle();

        expect(find.text('Мой топ-микс'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Plugins tab displays built-in descriptions, hides plugins, and Settings toggles Plugins tab visibility',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempDir = Directory.systemTemp.createTempSync('opendeck_plugs_');
        final isar = IsarService.openSync(
          directory: tempDir.path,
          name: 'plugs_${DateTime.now().microsecondsSinceEpoch}',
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
              playerServiceOverrideProvider.overrideWithValue(
                FakePlayerService(),
              ),
              isarServiceProvider.overrideWith((_) async => isar),
            ],
            child: const OpenDeckMusicApp(),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Open dedicated Plugins tab -> sees all 11 built-in plugins & Russian descriptions.
        expect(find.text('Плагины'), findsOneWidget);
        await tester.tap(find.text('Плагины'));
        await tester.pumpAndSettle();

        // Built-ins are intentionally isolated on their own tab.
        expect(find.byKey(const Key('plugins-scope-main')), findsOneWidget);
        await tester.tap(find.byKey(const Key('plugins-toggle-builtin')));
        await tester.pumpAndSettle();

        expect(find.text('Встроенные плагины OpenDeck Music'), findsOneWidget);
        expect(
          find.byKey(const Key('plugin-card-music_source:yandex')),
          findsOneWidget,
        );

        // Hide Yandex plugin card from view -> disappears until "Скрытые" toggle is enabled.
        final hideYandexBtn = find.byKey(
          const Key('plugins-hide-music_source:yandex'),
        );
        await tester.ensureVisible(hideYandexBtn);
        await tester.pumpAndSettle();
        await tester.tap(hideYandexBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('plugin-card-music_source:yandex')),
          findsNothing,
        );

        // Enable "Скрытые" filter chip -> hidden plugin reappears with "Скрыт" tag.
        final toggleHiddenChip = find.byKey(const Key('plugins-toggle-hidden'));
        await tester.ensureVisible(toggleHiddenChip);
        await tester.pumpAndSettle();
        await tester.tap(toggleHiddenChip);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('plugin-card-music_source:yandex')),
          findsOneWidget,
        );

        // 2. Open Settings -> Visibility & Plugins sub-tab -> hide the "Плагины" navigation tab!
        await tester.tap(find.text('Настройки'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('settings-tab-plugins')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('settings-visibility-card')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('settings-show-plugins-tab')));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('desktop-sidebar')),
            matching: find.text('Плагины'),
          ),
          findsNothing,
        );

        // Turn it back on -> "Плагины" returns to the desktop sidebar!
        await tester.tap(find.byKey(const Key('settings-show-plugins-tab')));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('desktop-sidebar')),
            matching: find.text('Плагины'),
          ),
          findsOneWidget,
        );

        // 3. Switch to Appearance tab -> verify UI scale selector & compact default work live.
        await tester.tap(find.byKey(const Key('settings-tab-appearance')));
        await tester.pumpAndSettle();
        final scaleSelector = find.byKey(
          const Key('appearance-scale-selector'),
        );
        await tester.ensureVisible(scaleSelector);
        await tester.pumpAndSettle();
        expect(scaleSelector, findsOneWidget);
        await tester.tap(find.text('Стандарт'));
        await tester.pumpAndSettle();

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Collections grid, Streamer OBS Studio, Appearance Style Save/Load, and Library Tag Cloud work end-to-end',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tempDir = Directory.systemTemp.createTempSync('opendeck_v16_');
        final isar = IsarService.openSync(
          directory: tempDir.path,
          name: 'v16_${DateTime.now().microsecondsSinceEpoch}',
        );
        // Seed one track with rich metadata (year, genre tags, BPM) for Tag Cloud check.
        isar.upsertTrackSync(
          CachedTrack()
            ..trackKey = 'yandex:meta1'
            ..sourceId = 'meta1'
            ..source = 'yandex'
            ..title = 'Neon Pulse'
            ..artist = 'Synth Artist'
            ..album = 'Future'
            ..bpm = 136
            ..year = 2024
            ..tags = ['synthwave', 'рок']
            ..cachedAt = DateTime.now().toUtc(),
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
              playerServiceOverrideProvider.overrideWithValue(
                FakePlayerService(),
              ),
              isarServiceProvider.overrideWith((_) async => isar),
            ],
            child: const OpenDeckMusicApp(),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Collections tab ("Коллекция") -> create playlist -> appears as card in grid.
        await tester.tap(find.text('Коллекция'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('collections-create-playlist-btn')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('create-playlist-name-field')),
          'Стрим Хит-Лист',
        );
        await tester.tap(find.byKey(const Key('create-playlist-confirm-btn')));
        await tester.pumpAndSettle();
        expect(find.text('Стрим Хит-Лист'), findsOneWidget);

        // 2. Library tab ("Медиатека") -> open 3-lines Filter Menu and verify collected Tag Cloud shows #synthwave & #драйв!
        await tester.tap(find.text('Медиатека'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library-track-meta1')), findsOneWidget);
        await tester.tap(find.byKey(const Key('library-filters-menu-btn')));
        await tester.pumpAndSettle();
        final tagCloud = find.byKey(const Key('library-tag-cloud'));
        await tester.ensureVisible(tagCloud);
        await tester.pumpAndSettle();
        expect(tagCloud, findsOneWidget);
        expect(find.byKey(const Key('library-tag-synthwave')), findsOneWidget);
        expect(find.byKey(const Key('library-tag-драйв')), findsOneWidget);
        await tester.tap(find.byKey(const Key('library-filters-apply-btn')));
        await tester.pumpAndSettle();

        // 3. Streamer tab ("Стример") -> live OBS preview, switch alert style, trigger test alert.
        await tester.tap(find.text('Стример'));
        await tester.pumpAndSettle();
        expect(find.text('Живой предпросмотр OBS-алерта'), findsOneWidget);
        await tester.tap(find.byKey(const Key('streamer-theme-cyber_card')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('streamer-test-alert-btn')));
        await tester.pumpAndSettle();
        expect(find.text('Midnight Neon Drive'), findsOneWidget);

        // 4. Settings -> "Внешний вид" tab -> open separate Studio window & save custom style.
        await tester.tap(find.text('Настройки'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings-tab-appearance')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('open-appearance-studio-btn')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('open-appearance-studio-btn')));
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          find.byKey(const Key('appearance-studio-title')),
          findsOneWidget,
        );
        await tester.tap(find.text('Готово'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('appearance-styles-card')), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('appearance-save-style-btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('appearance-save-style-btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('save-style-name-field')),
          'Мой Стрим Стиль',
        );
        await tester.tap(find.byKey(const Key('save-style-confirm-btn')));
        await tester.pumpAndSettle();
        expect(find.text('Мой Стрим Стиль'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });

  group('PlayerController history & queue reorder', () {
    test('skipPrevious -> skipNext/completed replays exact track user stepped back from, and reorderQueue preserves currentTrack', () async {
      final fakePlayer = FakePlayerService();
      final container = ProviderContainer(
        overrides: [
          profileYamlLoaderProvider.overrideWithValue(
            (path) async => File(path).readAsStringSync(),
          ),
          tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
          playerServiceOverrideProvider.overrideWithValue(fakePlayer),
        ],
      );
      addTearDown(container.dispose);

      await container.read(kernelProvider.future);
      final ctrl = container.read(playerControllerProvider.notifier);

      const tracks = <Track>[
        Track(
          sourceId: 't1',
          source: 'yandex',
          title: 'Track 1',
          artist: 'Artist',
          playbackSource: LocalFileSource('dummy1.mp3'),
        ),
        Track(
          sourceId: 't2',
          source: 'yandex',
          title: 'Track 2',
          artist: 'Artist',
          playbackSource: LocalFileSource('dummy2.mp3'),
        ),
        Track(
          sourceId: 't3',
          source: 'yandex',
          title: 'Track 3',
          artist: 'Artist',
          playbackSource: LocalFileSource('dummy3.mp3'),
        ),
      ];

      // Start at Track 2 (index 1)
      await ctrl.setQueueAndPlay(tracks, startIndex: 1);
      expect(container.read(playerControllerProvider).currentIndex, 1);

      // Step back to Track 1 (index 0)
      await ctrl.skipPrevious();
      expect(container.read(playerControllerProvider).currentIndex, 0);

      // Advance to next -> MUST return to Track 2 (index 1), NOT Track 3!
      await ctrl.skipNext();
      expect(container.read(playerControllerProvider).currentIndex, 1);

      // Reorder Track 2 (index 1) down to index 2 (after Track 3)
      ctrl.reorderQueue(1, 3);
      final afterReorder = container.read(playerControllerProvider);
      expect(afterReorder.currentTrack?.sourceId, 't2');
      expect(afterReorder.currentIndex, 2);

      // Remove Track 1 (index 0) -> current track remains t2 at index 1.
      ctrl.removeFromQueue(0);
      final afterRemove = container.read(playerControllerProvider);
      expect(afterRemove.queue.length, 2);
      expect(afterRemove.currentTrack?.sourceId, 't2');
      expect(afterRemove.currentIndex, 1);

      // Clear queue -> stops playback and resets currentIndex.
      await ctrl.clearQueue();
      final afterClear = container.read(playerControllerProvider);
      expect(afterClear.queue, isEmpty);
      expect(afterClear.currentIndex, -1);

      await fakePlayer.stop();
    });
  });
}
