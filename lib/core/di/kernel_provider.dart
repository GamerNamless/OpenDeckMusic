import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_kernel/kernel.dart';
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

import '../../features/auth/secure_token_vault.dart';
import '../audio/equalizer_plugin.dart';
import '../di/database_provider.dart';
import '../logging/app_logger.dart';
import '../lyrics/lyrics_plugin.dart';
import '../plugins/plugin_catalog.dart';
import '../system/backup_scheduler_plugin.dart';
import '../system/cache_manager_plugin.dart';
import '../system/discord_rpc_plugin.dart';
import '../system/global_hotkeys_plugin.dart';
import '../system/listening_stats_plugin.dart';
import '../system/network_proxy_plugin.dart';
import '../update/system_update_plugin.dart';

/// Descriptor of a plugin declared in the active YAML profile for Settings UI.
@immutable
class ManagedPluginInfo {
  const ManagedPluginInfo({
    required this.id,
    required this.isMounted,
    required this.isRegistered,
    required this.version,
    required this.config,
    required this.autostart,
  });

  final String id;
  final bool isMounted;
  final bool isRegistered;
  final String? version;
  final Map<String, Object?> config;
  final bool autostart;
}

/// Immutable snapshot of kernel state for UI diagnostics (Settings screen).
@immutable
class KernelRuntimeState {
  const KernelRuntimeState({
    required this.context,
    required this.profile,
    required this.report,
    required this.mountedPluginIds,
    required this.providedServices,
    required this.plugins,
    required this.stubProbeLabel,
  });

  final AppContext context;
  final ProfileConfig profile;
  final MountProfileReport report;
  final List<String> mountedPluginIds;
  final Set<String> providedServices;
  final List<ManagedPluginInfo> plugins;
  final String? stubProbeLabel;

  bool get isStubMounted => mountedPluginIds.contains(StubProbePlugin.pluginId);

  int get autostartCount => plugins.where((plugin) => plugin.autostart).length;

  /// Live map of pluginId -> `filterAds` flag for all mounted streaming sources.
  Map<String, bool> get sourceAdFilterStates {
    final result = <String, bool>{};
    for (final id in mountedPluginIds) {
      if (!id.startsWith(MusicSourceCatalog.servicePrefix)) continue;
      final source = context.tryGet<MusicSource>(id);
      if (source == null ||
          source.capabilities.contains(PluginCapability.localFiles)) {
        continue;
      }
      result[id] = source.filterAdsEnabled;
    }
    return Map<String, bool>.unmodifiable(result);
  }
}

/// Resolves the platform-appropriate YAML profile asset path.
String resolveProfileAssetPath(TargetPlatform platform) {
  return switch (platform) {
    TargetPlatform.android ||
    TargetPlatform.iOS => 'profiles/profile.mobile.yaml',
    TargetPlatform.windows ||
    TargetPlatform.macOS ||
    TargetPlatform.linux ||
    TargetPlatform.fuchsia => 'profiles/profile.desktop.yaml',
  };
}

/// Asset loader provider so tests can override profile YAML if desired.
final profileYamlLoaderProvider = Provider<Future<String> Function(String)>(
  (ref) => rootBundle.loadString,
);

/// Secure token vault provider (backed by `flutter_secure_storage` in app,
/// overridable with [InMemoryTokenVault] in tests).
final tokenVaultProvider = Provider<TokenVault>((ref) => SecureTokenVault());

/// Optional [PlayerService] override used by headless widget/unit tests so
/// `player:audio_service` does not touch OS audio hardware during tests.
final playerServiceOverrideProvider = Provider<PlayerService?>((ref) => null);

/// Persisted plugin preferences (autostart + per-plugin config overrides).
///
/// Defaults to in-memory/no persistence so tests never touch the real user
/// profile. `main.dart` overrides this with the file in Application Support.
final pluginPreferencesFileProvider = FutureProvider<File?>(
  (ref) async => null,
);

class KernelController extends AsyncNotifier<KernelRuntimeState> {
  PluginManager? _manager;
  ProfileConfig? _profile;
  MountProfileReport? _initialReport;
  PluginRegistry? _registry;
  final Map<String, bool> _autostartOverrides = <String, bool>{};
  Future<void> _opChain = Future<void>.value();

  Future<void> _serialized(Future<void> Function() action) {
    final next = _opChain.then((_) => action());
    _opChain = next.catchError((_) {});
    return next;
  }

  @override
  Future<KernelRuntimeState> build() async {
    final manager = PluginManager();
    _manager = manager;

    final logHub = ref.read(appLogHubProvider);
    manager.rootContext.listen('kernel:plugin:mounted', (id) {
      logHub.info('Kernel', 'Смонтирован плагин: $id');
    });
    manager.rootContext.listen('kernel:plugin:unmounted', (id) {
      logHub.info('Kernel', 'Демонтирован плагин: $id');
    });

    ref.onDispose(() {
      unawaited(manager.disposeAll().catchError((_) {}));
    });

    // Register TokenVault before mounting music source plugins so every
    // source automatically receives secure OS credential storage.
    final vault = ref.read(tokenVaultProvider);
    manager.rootContext.provide<TokenVault>(TokenVault.serviceName, vault);

    final registry = PluginRegistry()
      ..register(StubProbePlugin.pluginId, StubProbePlugin.new)
      ..register(DspBpmPlugin.pluginId, DspBpmPlugin.new)
      ..register(DspVisualizerPlugin.pluginId, DspVisualizerPlugin.new)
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
      ..register(
        AudioServicePlayerPlugin.pluginId,
        () => AudioServicePlayerPlugin(
          serviceOverride: ref.read(playerServiceOverrideProvider),
        ),
      )
      ..register(ZipExporterPlugin.pluginId, ZipExporterPlugin.new)
      ..register(UiThemeDarkPlugin.pluginId, UiThemeDarkPlugin.new)
      ..register(LastFmScrobblerPlugin.pluginId, LastFmScrobblerPlugin.new)
      ..register(StreamerOverlayPlugin.pluginId, StreamerOverlayPlugin.new)
      ..register(
        SystemUpdatePlugin.pluginId,
        () => SystemUpdatePlugin(
          logHub: logHub,
          httpClient: ref.read(updateHttpClientProvider),
          allowBackgroundAutoCheck: ref.read(allowAutoUpdateCheckProvider),
        ),
      )
      ..register(
        CacheManagerPlugin.pluginId,
        () => CacheManagerPlugin(
          logHub: logHub,
          audioCacheDirProvider: () => ref.read(cacheDirectoryProvider.future),
          protectedPathsProvider: ref.read(protectedAudioPathsProvider),
          onAudioCacheFilesRemoved: ref.read(onAudioCacheFilesRemovedProvider),
          allowAutoTempClean: ref.read(allowAutoTempCleanProvider),
        ),
      )
      ..register(
        BackupSchedulerPlugin.pluginId,
        () => BackupSchedulerPlugin(
          logHub: logHub,
          snapshotBuilder: ref.read(backupSnapshotBuilderProvider),
          allowScheduledRuns: ref.read(allowAutoBackupProvider),
        ),
      )
      ..register(
        ListeningStatsPlugin.pluginId,
        () => ListeningStatsPlugin(
          storageFileProvider: ref.read(listeningStatsStorageProvider),
          loadOnStart: ref.read(allowAutoTempCleanProvider),
        ),
      )
      ..register(NetworkPolicyPlugin.pluginId, NetworkPolicyPlugin.new)
      ..register(
        EqualizerPlugin.pluginId,
        () => EqualizerPlugin(
          loadOnStart: ref.read(allowAutoTempCleanProvider),
        ),
      )
      ..register(
        LyricsPlugin.pluginId,
        () => LyricsPlugin(httpClient: ref.read(lyricsHttpClientProvider)),
      )
      ..register(
        GlobalHotkeysPlugin.pluginId,
        () => GlobalHotkeysPlugin(onToggle: ref.read(globalHotkeysToggleProvider)),
      )
      ..register(
        DiscordRpcPlugin.pluginId,
        () => DiscordRpcPlugin(logHub: logHub),
      );
    _registry = registry;

    final assetPath = resolveProfileAssetPath(defaultTargetPlatform);
    final loader = ref.read(profileYamlLoaderProvider);
    final yamlContent = await loader(assetPath);
    final profile = ProfileLoader.parseYaml(yamlContent);
    _profile = profile;
    await _loadPluginPreferences();

    final launchProfile = _buildLaunchProfile(profile, registry);
    final report = await manager.mountProfile(
      launchProfile,
      registry,
      strict: false,
    );
    _initialReport = report;
    logHub.info(
      'Kernel',
      'Профиль "${profile.name}" загружен: ${report.mountedIds.length} активных, '
          '${report.skippedIds.length} пропущено.',
    );

    return _snapshot();
  }

  Future<void> _loadPluginPreferences() async {
    try {
      final file = await ref.read(pluginPreferencesFileProvider.future);
      if (file == null || !file.existsSync()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      final autostart = decoded['autostart'];
      if (autostart is Map) {
        _autostartOverrides.clear();
        for (final entry in autostart.entries) {
          if (entry.value is bool) {
            _autostartOverrides[entry.key.toString()] = entry.value as bool;
          }
        }
      }
      final config = decoded['config'];
      if (config is Map) {
        _configOverrides.clear();
        for (final entry in config.entries) {
          if (entry.value is Map) {
            _configOverrides[entry.key.toString()] = Map<String, Object?>.from(
              entry.value as Map,
            );
          }
        }
      }
    } catch (_) {
      // Corrupt preferences should never prevent the app from starting.
    }
  }

  Future<void> _savePluginPreferences() async {
    try {
      final file = await ref.read(pluginPreferencesFileProvider.future);
      if (file == null) return;
      if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
      // Sync write: data is guaranteed saved before the switch gesture returns
      // and no file handle is left pending when the app exits immediately.
      file.writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'version': 1,
          'autostart': _autostartOverrides,
          'config': _configOverrides,
        }),
        flush: true,
      );
    } catch (_) {
      // Preferences stay active for this session if disk persistence fails.
    }
  }

  bool _isAutostartEnabled(String pluginId) {
    final override = _autostartOverrides[pluginId];
    if (override != null) return override;
    final profile = _profile;
    if (profile == null) return false;
    for (final entry in profile.plugins) {
      if (entry.id == pluginId) return entry.enabled;
    }
    return false;
  }

  /// Applies persisted autostart switches and config overrides to the YAML
  /// profile. All registered built-ins (even ones absent from the platform
  /// profile) become available when the user opts into autostart.
  ProfileConfig _buildLaunchProfile(
    ProfileConfig profile,
    PluginRegistry registry,
  ) {
    final entries = <ProfilePluginEntry>[];
    final seen = <String>{};
    for (final entry in profile.plugins) {
      seen.add(entry.id);
      final autostart = _autostartOverrides[entry.id] ?? entry.enabled;
      final config = <String, Object?>{
        ...entry.config,
        ...?_configOverrides[entry.id],
      };
      entries.add(
        ProfilePluginEntry(
          id: entry.id,
          enabled: autostart,
          config: Map<String, Object?>.unmodifiable(config),
        ),
      );
    }
    for (final id in PluginCatalog.allBuiltInIds) {
      if (seen.contains(id) || !registry.has(id)) continue;
      if (_autostartOverrides[id] != true) continue;
      entries.add(
        ProfilePluginEntry(
          id: id,
          enabled: true,
          config: Map<String, Object?>.unmodifiable(
            _configOverrides[id] ?? const <String, Object?>{},
          ),
        ),
      );
    }
    return ProfileConfig(
      name: profile.name,
      plugins: List<ProfilePluginEntry>.unmodifiable(entries),
    );
  }

  /// Toggles whether a plugin is mounted automatically on the next launch.
  /// It does not start/stop the plugin right now — use [setPluginEnabled]
  /// (the power switch on the Plugins page) for that.
  Future<void> setPluginAutostart(
    String pluginId, {
    required bool enabled,
  }) async {
    final manager = _manager;
    final registry = _registry;
    if (manager == null || registry == null || !registry.has(pluginId)) return;
    _autostartOverrides[pluginId] = enabled;
    // Update the UI immediately; persistence is a tiny JSON write right after.
    state = AsyncData(_snapshot());
    ref
        .read(appLogHubProvider)
        .info(
          'Kernel',
          'Автозапуск $pluginId: ${enabled ? 'включён' : 'выключен'}',
        );
    await _savePluginPreferences();
  }

  Future<void> _remountStreamingSourcesIfProxyChanged(
    PluginManager manager,
    PluginRegistry registry,
    String changedPluginId,
  ) async {
    if (changedPluginId != NetworkPolicyPlugin.pluginId) return;
    for (final sourceId in const <String>[
      YandexMusicSourcePlugin.pluginId,
      SpotifyMusicSourcePlugin.pluginId,
      YouTubeMusicSourcePlugin.pluginId,
    ]) {
      if (manager.isMounted(sourceId)) {
        final srcConfig = _effectiveConfigFor(sourceId);
        await manager.unmount(sourceId);
        await manager.mount(registry.create(sourceId), config: srcConfig);
      }
    }
  }

  /// Mounts or unmounts any registered plugin dynamically from Settings.
  Future<void> setPluginEnabled(
    String pluginId, {
    required bool enabled,
  }) => _serialized(() async {
    final manager = _manager;
    final profile = _profile;
    final registry = _registry;
    if (manager == null || profile == null || registry == null) return;
    if (!registry.has(pluginId)) return;

    final logHub = ref.read(appLogHubProvider);
    try {
      if (enabled) {
        if (!manager.isMounted(pluginId)) {
          final config = _effectiveConfigFor(pluginId);
          final plugin = registry.create(pluginId);
          await manager.mount(plugin, config: config);
        }
      } else {
        if (manager.isMounted(pluginId)) {
          await manager.unmount(pluginId);
        }
      }
      await _remountStreamingSourcesIfProxyChanged(manager, registry, pluginId);
      if (ref.mounted) state = AsyncData(_snapshot());
    } catch (error, stack) {
      logHub.error(
        'Kernel',
        'Ошибка переключения плагина $pluginId',
        error: error,
        stackTrace: stack,
      );
      if (ref.mounted) state = AsyncData(_snapshot());
    }
  });

  /// Hot-reloads a mounted plugin (unmount -> LIFO cleanup -> mount).
  Future<void> reloadPlugin(String pluginId) => _serialized(() async {
    final manager = _manager;
    final registry = _registry;
    if (manager == null || registry == null || !registry.has(pluginId)) return;
    final logHub = ref.read(appLogHubProvider);
    try {
      final config = _effectiveConfigFor(pluginId);
      if (manager.isMounted(pluginId)) {
        await manager.unmount(pluginId);
      }
      await manager.mount(registry.create(pluginId), config: config);
      await _remountStreamingSourcesIfProxyChanged(manager, registry, pluginId);
      if (ref.mounted) state = AsyncData(_snapshot());
    } catch (error, stack) {
      logHub.error(
        'Kernel',
        'Ошибка перезагрузки плагина $pluginId',
        error: error,
        stackTrace: stack,
      );
      if (ref.mounted) state = AsyncData(_snapshot());
    }
  });

  /// Updates runtime config for a plugin and hot-remounts it if currently active.
  Future<void> updatePluginConfig(
    String pluginId,
    Map<String, Object?> patch,
  ) => _serialized(() async {
    final manager = _manager;
    final registry = _registry;
    if (manager == null || registry == null || !registry.has(pluginId)) return;

    final logHub = ref.read(appLogHubProvider);
    final merged = <String, Object?>{
      ..._effectiveConfigFor(pluginId),
      ...patch,
    };
    _configOverrides[pluginId] = Map<String, Object?>.unmodifiable(merged);
    await _savePluginPreferences();

    try {
      if (manager.isMounted(pluginId)) {
        await manager.unmount(pluginId);
        await manager.mount(registry.create(pluginId), config: merged);
      }
      await _remountStreamingSourcesIfProxyChanged(manager, registry, pluginId);
      logHub.info(
        'Kernel',
        'Обновлён конфиг $pluginId: ${patch.keys.join(', ')}',
      );
      if (ref.mounted) state = AsyncData(_snapshot());
    } catch (error, stack) {
      logHub.error(
        'Kernel',
        'Ошибка применения конфига для $pluginId',
        error: error,
        stackTrace: stack,
      );
      if (ref.mounted) state = AsyncData(_snapshot());
    }
  });

  final Map<String, Map<String, Object?>> _configOverrides =
      <String, Map<String, Object?>>{};

  Map<String, Object?> _effectiveConfigFor(String pluginId) {
    if (_configOverrides.containsKey(pluginId)) {
      return _configOverrides[pluginId]!;
    }
    final live = _manager?.getConfig(pluginId);
    if (live != null) return live;
    final profile = _profile;
    if (profile != null) {
      for (final entry in profile.plugins) {
        if (entry.id == pluginId) return entry.config;
      }
    }
    return const <String, Object?>{};
  }

  /// Mounts or unmounts [StubProbePlugin] live to demonstrate reversible
  /// lifecycle and automatic service removal on dispose.
  Future<void> toggleStubPlugin() async {
    final manager = _manager;
    if (manager == null) return;
    await setPluginEnabled(
      StubProbePlugin.pluginId,
      enabled: !manager.isMounted(StubProbePlugin.pluginId),
    );
  }

  /// Dynamically toggles `filterAds` for a mounted `music_source:*` plugin by
  /// hot-unmounting it (LIFO cleanup of HTTP client & old service) and remounting
  /// with updated YAML-equivalent config — zero kernel edits required.
  Future<void> setSourceAdFilter(
    String pluginId, {
    required bool filterAds,
  }) async {
    await updatePluginConfig(pluginId, <String, Object?>{
      'filterAds': filterAds,
    });
  }

  KernelRuntimeState _snapshot() {
    final manager = _manager!;
    final registry = _registry!;
    final probe = manager.rootContext.tryGet<StubProbeService>(
      StubProbePlugin.serviceName,
    );

    final orderedIds = <String>[
      for (final entry in _profile!.plugins) entry.id,
      for (final builtInId in PluginCatalog.allBuiltInIds)
        if (!_profile!.plugins.any((e) => e.id == builtInId)) builtInId,
    ];

    final plugins = [
      for (final id in orderedIds)
        ManagedPluginInfo(
          id: id,
          isMounted: manager.isMounted(id),
          isRegistered: registry.has(id),
          version: manager.getPlugin(id)?.version,
          config: _effectiveConfigFor(id),
          autostart: _isAutostartEnabled(id),
        ),
    ];

    return KernelRuntimeState(
      context: manager.rootContext,
      profile: _profile!,
      report: _initialReport!,
      mountedPluginIds: manager.mountedIds,
      providedServices: manager.rootContext.serviceNames,
      plugins: List<ManagedPluginInfo>.unmodifiable(plugins),
      stubProbeLabel: probe?.label,
    );
  }
}

final kernelProvider =
    AsyncNotifierProvider<KernelController, KernelRuntimeState>(
      KernelController.new,
    );
