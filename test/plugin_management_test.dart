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
import 'package:opendeck_music/data/local/isar_service.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

Future<String> _loadProfile(String path) async => File(path).readAsStringSync();

ProviderContainer _container({
  required File preferences,
  required FakePlayerService player,
}) {
  return ProviderContainer(
    overrides: [
      profileYamlLoaderProvider.overrideWithValue(_loadProfile),
      tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
      playerServiceOverrideProvider.overrideWithValue(player),
      pluginPreferencesFileProvider.overrideWith((ref) async => preferences),
    ],
  );
}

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

  test(
    'autostart switch persists and skips the plugin only on next launch',
    () async {
      final temp = Directory.systemTemp.createTempSync('opendeck_plugins_');
      addTearDown(() {
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });
      final prefs = File('${temp.path}/prefs.json');
      final firstPlayer = FakePlayerService();
      final first = _container(preferences: prefs, player: firstPlayer);
      final firstRuntime = await first.read(kernelProvider.future);
      final before = firstRuntime.plugins.firstWhere(
        (plugin) => plugin.id == 'music_source:yandex',
      );
      expect(before.autostart, isTrue);
      expect(before.isMounted, isTrue);

      await first
          .read(kernelProvider.notifier)
          .setPluginAutostart('music_source:yandex', enabled: false);
      final after = first
          .read(kernelProvider)
          .requireValue
          .plugins
          .firstWhere((plugin) => plugin.id == 'music_source:yandex');
      expect(after.autostart, isFalse);
      // Autostart is a next-launch preference: current runtime stays untouched.
      expect(after.isMounted, isTrue);
      final saved =
          jsonDecode(prefs.readAsStringSync()) as Map<String, dynamic>;
      expect(saved['autostart']['music_source:yandex'], isFalse);
      first.dispose();

      final second = _container(
        preferences: prefs,
        player: FakePlayerService(),
      );
      addTearDown(second.dispose);
      final secondRuntime = await second.read(kernelProvider.future);
      final yandex = secondRuntime.plugins.firstWhere(
        (plugin) => plugin.id == 'music_source:yandex',
      );
      expect(yandex.autostart, isFalse);
      expect(yandex.isMounted, isFalse);
      expect(
        secondRuntime.plugins
            .firstWhere((plugin) => plugin.id == 'music_source:spotify')
            .isMounted,
        isTrue,
      );
      await firstPlayer.stop();
    },
  );

  test(
    'plugin config changes survive restart and are applied on mount',
    () async {
      final temp = Directory.systemTemp.createTempSync('opendeck_plugin_cfg_');
      addTearDown(() {
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });
      final prefs = File('${temp.path}/prefs.json');
      final first = _container(preferences: prefs, player: FakePlayerService());
      await first.read(kernelProvider.future);
      await first
          .read(kernelProvider.notifier)
          .setSourceAdFilter('music_source:yandex', filterAds: false);
      first.dispose();

      final second = _container(
        preferences: prefs,
        player: FakePlayerService(),
      );
      addTearDown(second.dispose);
      final runtime = await second.read(kernelProvider.future);
      final yandex = runtime.plugins.firstWhere(
        (plugin) => plugin.id == 'music_source:yandex',
      );
      expect(yandex.isMounted, isTrue);
      expect(yandex.config['filterAds'], isFalse);
      expect(runtime.sourceAdFilterStates['music_source:yandex'], isFalse);
    },
  );

  testWidgets(
    'built-ins live in their own tab and autostart is editable in UI',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final temp = Directory.systemTemp.createTempSync('opendeck_plugin_ui_');
      final isar = IsarService.openSync(
        directory: temp.path,
        name: 'plugin_ui_${DateTime.now().microsecondsSinceEpoch}',
      );
      final prefs = File('${temp.path}/prefs.json');
      addTearDown(() async {
        await isar.close(deleteFromDisk: true);
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileYamlLoaderProvider.overrideWithValue(_loadProfile),
            tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
            playerServiceOverrideProvider.overrideWithValue(
              FakePlayerService(),
            ),
            isarServiceProvider.overrideWith((_) async => isar),
            pluginPreferencesFileProvider.overrideWith((ref) async => prefs),
          ],
          child: const OpenDeckMusicApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Плагины'));
      await tester.pumpAndSettle();

      // Main scope intentionally hides all embedded plugins.
      expect(
        find.byKey(const Key('plugin-card-music_source:yandex')),
        findsNothing,
      );
      expect(find.text('Основные плагины не установлены'), findsOneWidget);

      await tester.tap(find.byKey(const Key('plugins-toggle-builtin')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('plugin-card-music_source:yandex')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('plugins-kernel-card')), findsOneWidget);

      final scrollable = find
          .descendant(
            of: find.byKey(const Key('plugins-list-view')),
            matching: find.byType(Scrollable),
          )
          .first;
      final autoSwitch = find.byKey(
        const Key('plugins-autostart-music_source:yandex'),
      );
      await tester.scrollUntilVisible(autoSwitch, 250, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(autoSwitch).value, isTrue);
      await tester.tap(autoSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(autoSwitch).value, isFalse);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(OpenDeckMusicApp)),
      );
      final yandex = container
          .read(kernelProvider)
          .requireValue
          .plugins
          .firstWhere((plugin) => plugin.id == 'music_source:yandex');
      expect(yandex.autostart, isFalse);
      expect(yandex.isMounted, isTrue);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pump();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
