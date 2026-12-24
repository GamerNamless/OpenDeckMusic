import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music/app.dart';
import 'package:opendeck_music/core/di/database_provider.dart';
import 'package:opendeck_music/core/di/kernel_provider.dart';
import 'package:opendeck_music/data/local/isar_models/playlist_record.dart';
import 'package:opendeck_music/data/local/isar_service.dart';
import 'package:opendeck_music/features/wave/playlist_preferences.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

Future<String> _loadProfile(String path) async =>
    '${File(path).readAsStringSync()}\n  - id: music_source:local_files\n';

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

  testWidgets(
    'playlists can be hidden/restored and local deletion requires confirmation',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final temp = Directory.systemTemp.createTempSync('opendeck_playlists_');
      final isar = IsarService.openSync(
        directory: temp.path,
        name: 'playlist_ui_${DateTime.now().microsecondsSinceEpoch}',
      );
      final hiddenFile = File('${temp.path}/hidden.json');
      addTearDown(() async {
        await isar.close(deleteFromDisk: true);
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });
      isar.upsertPlaylistSync(
        PlaylistRecord()
          ..playlistKey = 'custom:pl_one'
          ..sourceId = 'pl_one'
          ..source = 'custom'
          ..name = 'Мой локальный плейлист'
          ..description = 'Любимое'
          ..trackKeys = ['yandex:track1']
          ..updatedAt = DateTime.now().toUtc(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileYamlLoaderProvider.overrideWithValue(_loadProfile),
            tokenVaultProvider.overrideWithValue(InMemoryTokenVault()),
            playerServiceOverrideProvider.overrideWithValue(
              FakePlayerService(),
            ),
            isarServiceProvider.overrideWith((_) async => isar),
            hiddenPlaylistsFileProvider.overrideWith((ref) async => hiddenFile),
          ],
          child: const OpenDeckMusicApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Коллекция'));
      await tester.pumpAndSettle();
      const cardKey = Key('collection-card-custom:pl_one');
      const hideKey = Key('collection-hide-custom:pl_one');
      const deleteKey = Key('collection-delete-custom:pl_one');
      expect(find.byKey(cardKey), findsOneWidget);

      // Hide: disappears from the main collection, can be found in "Скрытые".
      await tester.tap(find.byKey(hideKey));
      await tester.pumpAndSettle();
      expect(find.byKey(cardKey), findsNothing);
      await tester.tap(find.byKey(const Key('collections-show-hidden')));
      await tester.pumpAndSettle();
      expect(find.byKey(cardKey), findsOneWidget);

      // Restore from the hidden tab.
      await tester.tap(find.byKey(hideKey));
      await tester.pumpAndSettle();
      expect(find.byKey(cardKey), findsNothing);
      await tester.tap(find.byKey(const Key('collections-show-hidden')));
      await tester.pumpAndSettle();
      expect(find.byKey(cardKey), findsOneWidget);

      // Delete asks for explicit confirmation and Cancel changes nothing.
      await tester.tap(find.byKey(deleteKey));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('delete-playlist-dialog')), findsOneWidget);
      expect(find.textContaining('останутся в медиатеке'), findsOneWidget);
      await tester.tap(find.byKey(const Key('delete-playlist-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(cardKey), findsOneWidget);
      expect(isar.getPlaylistByKeySync('custom:pl_one'), isNotNull);

      await tester.tap(find.byKey(deleteKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete-playlist-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(cardKey), findsNothing);
      expect(isar.getPlaylistByKeySync('custom:pl_one'), isNull);

      // Let fire-and-forget preference writes finish before deleting temp dir.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
