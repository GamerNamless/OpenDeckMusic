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
import 'package:opendeck_music/data/local/isar_service.dart';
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
    test('redacts OAuth tokens, Authorization headers, and cookies automatically',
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
    });
  });

  group('Settings: Accent colors, Plugin Manager, and Error Log Viewer', () {
    testWidgets('changes accent color, toggles plugins live, and filters/clears error logs',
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
            playerServiceOverrideProvider.overrideWithValue(FakePlayerService()),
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

      // 2. Toggle dsp:bpm plugin OFF via universal plugin manager -> service unregisters.
      final settingsScrollable = find
          .descendant(
            of: find.byKey(const Key('settings-list-view')),
            matching: find.byType(Scrollable),
          )
          .first;
      final bpmSwitch = find.byKey(const Key('plugin-switch-dsp:bpm'));
      await tester.scrollUntilVisible(
        bpmSwitch,
        250,
        scrollable: settingsScrollable,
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
        find.textContaining('Тестовая ошибка соединения 503', findRichText: true),
        findsOneWidget,
      );

      await tester.ensureVisible(find.byKey(const Key('log-clear-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('log-clear-btn')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Журнал пуст'),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
