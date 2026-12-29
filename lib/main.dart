import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'core/di/kernel_provider.dart';
import 'core/logging/app_logger.dart';
import 'core/system/backup_scheduler_plugin.dart';
import 'core/system/cache_manager_plugin.dart';
import 'core/update/system_update_plugin.dart';
import 'features/player/playback_session.dart';
import 'features/settings/widgets/onboarding_dialog.dart';
import 'features/wave/playlist_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Route uncaught Flutter UI and platform isolate errors into the in-app log hub.
  final previousFlutterError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    AppLogHub.instance.error(
      'Flutter',
      details.exceptionAsString(),
      stackTrace: details.stack,
    );
    previousFlutterError?.call(details);
  };

  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    AppLogHub.instance.error(
      'Runtime',
      'Неперехваченная ошибка',
      error: error,
      stackTrace: stack,
    );
    return false;
  };

  AppLogHub.instance.info(
    'App',
    'Запуск OpenDeck Music (${defaultTargetPlatform.name})',
  );

  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux)) {
    JustAudioMediaKit.ensureInitialized(windows: true, linux: true);
    AppLogHub.instance.info(
      'Audio',
      'MediaKit (libmpv) инициализирован для desktop',
    );
  }

  PlaybackSessionStore sessionStore = const NoopPlaybackSessionStore();
  File? pluginPreferencesFile;
  File? hiddenPlaylistsFile;
  try {
    final supportDir = await getApplicationSupportDirectory();
    final sessionFile = File(
      '${supportDir.path}${Platform.pathSeparator}opendeck_playback_session.json',
    );
    sessionStore = FilePlaybackSessionStore(sessionFile);
    pluginPreferencesFile = File(
      '${supportDir.path}${Platform.pathSeparator}opendeck_plugin_preferences.json',
    );
    hiddenPlaylistsFile = File(
      '${supportDir.path}${Platform.pathSeparator}opendeck_hidden_playlists.json',
    );
  } catch (error) {
    AppLogHub.instance.warning(
      'Player',
      'Хранилище сессии недоступно — очередь не будет сохраняться между запусками',
      error: error,
    );
  }

  runApp(
    ProviderScope(
      overrides: [
        allowAutoUpdateCheckProvider.overrideWithValue(true),
        allowAutoTempCleanProvider.overrideWithValue(true),
        allowAutoBackupProvider.overrideWithValue(true),
        allowOnboardingProvider.overrideWithValue(true),
        playbackSessionStoreProvider.overrideWithValue(sessionStore),
        if (pluginPreferencesFile != null)
          pluginPreferencesFileProvider.overrideWith(
            (ref) async => pluginPreferencesFile,
          ),
        if (hiddenPlaylistsFile != null)
          hiddenPlaylistsFileProvider.overrideWith(
            (ref) async => hiddenPlaylistsFile,
          ),
      ],
      child: const OpenDeckMusicApp(),
    ),
  );
}
