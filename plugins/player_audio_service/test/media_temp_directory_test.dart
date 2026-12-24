import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

void main() {
  test('media temp override survives awaits and bypasses a blocked system TEMP', () async {
    final root = Directory.systemTemp.createTempSync('opendeck_temp_override_');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final safe = Directory('${root.path}${Platform.pathSeparator}media-temp')
      ..createSync();
    final blocked = File('${root.path}${Platform.pathSeparator}blocked-temp')
      ..writeAsStringSync('this path is a file, not a writable directory');

    final seenPath = await IOOverrides.runZoned(
      () => runWithMediaTempDirectory(safe, () async {
        await Future<void>.delayed(Duration.zero);
        final playlist = File(
          '${Directory.systemTemp.path}${Platform.pathSeparator}playlist-uuid',
        );
        await playlist.writeAsString('https://example.com/stream', flush: true);
        expect(await playlist.readAsString(), 'https://example.com/stream');
        return Directory.systemTemp.path;
      }),
      // Simulates the Windows machine where the shared %TEMP% root denies
      // file creation (media_kit used to fail opening any track there).
      getSystemTempDirectory: () => Directory(blocked.path),
    );

    expect(seenPath, safe.path);
    expect(
      File('${safe.path}${Platform.pathSeparator}playlist-uuid')
          .readAsStringSync(),
      'https://example.com/stream',
    );
  });

  test('null temp directory keeps the operating-system default', () async {
    final expected = Directory.systemTemp.path;
    final actual = await runWithMediaTempDirectory(
      null,
      () async => Directory.systemTemp.path,
    );
    expect(actual, expected);
  });

  test('resolves an app-owned directory that is actually writable', () async {
    final directory = await resolveMediaTempDirectory();
    expect(directory, isNotNull);
    expect(directory!.path, isNot(Directory.systemTemp.path));
    final probe = File('${directory.path}${Platform.pathSeparator}write-check');
    await probe.writeAsString('ok', flush: true);
    expect(await probe.readAsString(), 'ok');
    await probe.delete();
  });
}
