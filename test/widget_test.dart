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

Future<String> _loadRealProfileAsset(String assetPath) async {
  return File(assetPath).readAsStringSync();
}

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
  testWidgets(
    'Desktop layout renders rail, tabs, mini-player and full player',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('opendeck_wt_');
      final isar = IsarService.openSync(
        directory: tempDir.path,
        name: 'wt_${DateTime.now().microsecondsSinceEpoch}',
      );
      addTearDown(() async {
        await isar.close(deleteFromDisk: true);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileYamlLoaderProvider.overrideWithValue(_loadRealProfileAsset),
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

      expect(find.text('Моя волна'), findsOneWidget);
      expect(find.byKey(const Key('desktop-sidebar')), findsOneWidget);
      expect(find.byKey(const Key('mini-player-bar')), findsOneWidget);

      await tester.tap(find.text('Медиатека'));
      await tester.pumpAndSettle();
      expect(find.text('Локальная медиатека и фильтр BPM'), findsOneWidget);

      await tester.tap(find.text('Очередь'));
      await tester.pumpAndSettle();
      expect(find.text('Бесконечная очередь (Round-Robin)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('mini-player-bar')));
      await tester.pumpAndSettle();
      expect(find.text('Сейчас играет'), findsOneWidget);

      await tester.tap(find.byKey(const Key('full-player-close')));
      await tester.pumpAndSettle();
      expect(find.text('Бесконечная очередь (Round-Robin)'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Mobile layout opens Color Wheel customization and mounts/unmounts stub plugin',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('opendeck_wt_');
      final isar = IsarService.openSync(
        directory: tempDir.path,
        name: 'wt_${DateTime.now().microsecondsSinceEpoch}',
      );
      addTearDown(() async {
        await isar.close(deleteFromDisk: true);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileYamlLoaderProvider.overrideWithValue(_loadRealProfileAsset),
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

      expect(find.byKey(const Key('mobile-nav-bar')), findsOneWidget);
      expect(find.byKey(const Key('desktop-sidebar')), findsNothing);
      // Verify "Плагины" tab is directly visible in Android/mobile NavigationBar!
      expect(
        find.descendant(
          of: find.byKey(const Key('mobile-nav-bar')),
          matching: find.text('Плагины'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      expect(find.text('Цветовая палитра'), findsOneWidget);
      expect(find.text('AMOLED-чёрная'), findsNothing);

      // Open circular HSV color wheel picker for accent color
      final accentSlot = find.byKey(const Key('color-slot-accent'));
      await tester.ensureVisible(accentSlot);
      await tester.pumpAndSettle();
      await tester.tap(accentSlot);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('color-wheel-surface')), findsOneWidget);
      await tester.tap(find.byKey(const Key('color-wheel-confirm')));
      await tester.pumpAndSettle();

      // Scroll Settings view to the Kernel & Plugins card on mobile viewport.
      final settingsScrollable = find
          .descendant(
            of: find.byKey(const Key('settings-list-view')),
            matching: find.byType(Scrollable),
          )
          .first;
      final toggleFinder = find.byKey(const Key('kernel-stub-toggle'));
      await tester.scrollUntilVisible(
        toggleFinder,
        250,
        scrollable: settingsScrollable,
      );
      await tester.pumpAndSettle();

      // Verify Stage 0.5 kernel loaded real YAML profile and mounted dev:stub_probe
      expect(find.byKey(const Key('kernel-stub-status')), findsOneWidget);
      expect(find.textContaining('Сервис stub:probe активен'), findsOneWidget);

      // Unmount stub plugin live and confirm service disappears
      await tester.ensureVisible(toggleFinder);
      await tester.pumpAndSettle();
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Сервис stub:probe демонтирован'),
        findsOneWidget,
      );

      // Remount stub plugin cleanly
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(find.textContaining('Сервис stub:probe активен'), findsOneWidget);

      // Dispose app tree and confirm kernel disposeAll cancels periodic timer cleanly
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
