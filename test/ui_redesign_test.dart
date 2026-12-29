import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music/app.dart';
import 'package:opendeck_music/core/di/database_provider.dart';
import 'package:opendeck_music/core/di/kernel_provider.dart';
import 'package:opendeck_music/core/theme/app_theme.dart';
import 'package:opendeck_music/data/local/isar_service.dart';
import 'package:opendeck_music/features/player/player_controller.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

Future<String> _loadProfile(String path) async => File(path).readAsStringSync();

void main() {
  setUpAll(() async {
    if (Platform.isWindows) {
      final local = Platform.environment['LOCALAPPDATA']!;
      final hosted = Directory('$local\\Pub\\Cache\\hosted\\pub.dev');
      Directory? lib;
      for (final dir in hosted.listSync().whereType<Directory>()) {
        if (dir.path.contains('isar_community_flutter_libs')) lib = dir;
      }
      await Isar.initializeIsarCore(
        libraries: {Abi.windowsX64: '${lib!.path}\\windows\\libisar.dll'},
      );
    }
  });

  test(
    'new appearance options round-trip through JSON and have built-in styles',
    () {
      const defaults = AppearanceSettings();
      expect(defaults.accentColor, const Color(0xFF8B5CF6));
      expect(defaults.secondaryColor, const Color(0xFF06B6D4));
      expect(defaults.backgroundStyle, AppBackgroundStyle.mesh);
      expect(defaults.surfaceStyle, AppSurfaceStyle.glass);

      final settings = AppearanceSettings.fromJson(
        jsonDecode(
          jsonEncode(
            const AppearanceSettings(
              backgroundStyle: AppBackgroundStyle.mesh,
              surfaceStyle: AppSurfaceStyle.outline,
              miniPlayerStyle: MiniPlayerStyle.docked,
              playerLayoutStyle: PlayerLayoutStyle.split,
            ).toJson(),
          ),
        ) as Map<String, dynamic>,
      );

      expect(settings.backgroundStyle, AppBackgroundStyle.mesh);
      expect(settings.surfaceStyle, AppSurfaceStyle.outline);
      expect(settings.miniPlayerStyle, MiniPlayerStyle.docked);
      expect(settings.playerLayoutStyle, PlayerLayoutStyle.split);
      expect(AccentPreset.presets.length, greaterThanOrEqualTo(11));
      expect(SavedUiStyle.builtIns.length, greaterThanOrEqualTo(9));
      expect(
        SavedUiStyle.builtIns.any((style) => style.name == 'Океанское стекло'),
        isTrue,
      );
      expect(
        SavedUiStyle.builtIns.any(
          (style) => style.name == 'Apple & Samsung Glass',
        ),
        isTrue,
      );
    },
  );

  testWidgets('appearance studio layout controls update live on a phone', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final temp = Directory.systemTemp.createTempSync('opendeck_ui_custom_');
    final isar = IsarService.openSync(
      directory: temp.path,
      name: 'custom_${DateTime.now().microsecondsSinceEpoch}',
    );
    addTearDown(() async {
      await isar.close(deleteFromDisk: true);
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileYamlLoaderProvider.overrideWithValue(_loadProfile),
          tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
          playerServiceOverrideProvider.overrideWithValue(FakePlayerService()),
          isarServiceProvider.overrideWith((_) async => isar),
        ],
        child: const OpenDeckMusicApp(),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(OpenDeckMusicApp)),
    );
    container.read(appearanceProvider.notifier).resetDefaults();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-tab-appearance')));
    await tester.pumpAndSettle();

    final settingsScrollable = find
        .descendant(
          of: find.byKey(const Key('settings-list-view')),
          matching: find.byType(Scrollable),
        )
        .first;
    final tuning = find.byKey(const Key('appearance-interface-tuning'));
    await tester.scrollUntilVisible(
      tuning,
      350,
      scrollable: settingsScrollable,
    );
    await tester.pumpAndSettle();
    expect(tuning, findsOneWidget);

    Future<void> tapOption(String key) async {
      final target = find.byKey(Key(key));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tapOption('appearance-bg-mesh');
    await tapOption('appearance-surface-outline');
    await tapOption('appearance-mini-docked');
    await tapOption('appearance-player-layout-split');

    final settings = container.read(appearanceProvider);
    expect(settings.backgroundStyle, AppBackgroundStyle.mesh);
    expect(settings.surfaceStyle, AppSurfaceStyle.outline);
    expect(settings.miniPlayerStyle, MiniPlayerStyle.docked);
    expect(settings.playerLayoutStyle, PlayerLayoutStyle.split);

    // Restore defaults so persisted UI preferences do not leak into other tests.
    container.read(appearanceProvider.notifier).resetDefaults();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('full player switches between split and compact layouts', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final temp = Directory.systemTemp.createTempSync('opendeck_ui_player_');
    final isar = IsarService.openSync(
      directory: temp.path,
      name: 'layout_${DateTime.now().microsecondsSinceEpoch}',
    );
    addTearDown(() async {
      await isar.close(deleteFromDisk: true);
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });
    final player = FakePlayerService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileYamlLoaderProvider.overrideWithValue(_loadProfile),
          tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
          playerServiceOverrideProvider.overrideWithValue(player),
          isarServiceProvider.overrideWith((_) async => isar),
        ],
        child: const OpenDeckMusicApp(),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(OpenDeckMusicApp)),
    );
    container.read(appearanceProvider.notifier).resetDefaults();
    await tester.pumpAndSettle();
    await container.read(playerControllerProvider.notifier).setQueueAndPlay([
      const Track(
        sourceId: 'ui-1',
        source: 'yandex',
        title: 'Wide Layout Track',
        artist: 'OpenDeck',
        durationMs: 180000,
        playbackSource: LocalFileSource('wide.mp3'),
      ),
    ]);
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const Key('desktop-sidebar')), findsOneWidget);
    expect(find.byKey(const Key('wave-hero-card')), findsOneWidget);

    await tester.tap(find.byKey(const Key('mini-player-bar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('full-player-wide-layout')), findsOneWidget);
    expect(find.byKey(const Key('full-player-compact-layout')), findsNothing);

    container
        .read(appearanceProvider.notifier)
        .setPlayerLayoutStyle(PlayerLayoutStyle.compact);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('full-player-compact-layout')), findsOneWidget);
    expect(find.byKey(const Key('full-player-wide-layout')), findsNothing);

    container.read(appearanceProvider.notifier).resetDefaults();
    await player.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
