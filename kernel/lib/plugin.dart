import 'context.dart';
import 'effect.dart';
import 'profile_loader.dart';

/// Base contract for every modular OpenDeck Music plugin.
///
/// The kernel itself contains zero business logic: music sources, DSP, players,
/// exporters, themes, and integrations all implement [Plugin].
abstract class Plugin {
  String get id;
  String get version;

  /// Mounts the plugin into its isolated [AppContext].
  Future<void> apply(AppContext ctx);

  /// Optional plugin-level teardown invoked before the plugin's [EffectScope]
  /// unwinds in LIFO order.
  Future<void> dispose();
}

typedef PluginFactory = Plugin Function();

class PluginAlreadyMountedException implements Exception {
  PluginAlreadyMountedException(this.pluginId);

  final String pluginId;

  @override
  String toString() =>
      'PluginAlreadyMountedException: plugin "$pluginId" is already mounted.';
}

class UnknownPluginException implements Exception {
  UnknownPluginException(this.pluginId);

  final String pluginId;

  @override
  String toString() =>
      'UnknownPluginException: no factory registered for plugin "$pluginId".';
}

/// Registry mapping profile plugin IDs (e.g. `music_source:yandex`) to factories.
class PluginRegistry {
  final Map<String, PluginFactory> _factories = <String, PluginFactory>{};

  void register(String pluginId, PluginFactory factory) {
    if (_factories.containsKey(pluginId)) {
      throw StateError('Plugin factory for "$pluginId" is already registered.');
    }
    _factories[pluginId] = factory;
  }

  bool has(String pluginId) => _factories.containsKey(pluginId);

  Set<String> get registeredIds => Set<String>.unmodifiable(_factories.keys);

  Plugin create(String pluginId) {
    final factory = _factories[pluginId];
    if (factory == null) {
      throw UnknownPluginException(pluginId);
    }
    return factory();
  }
}

/// Summary returned by [PluginManager.mountProfile].
class MountProfileReport {
  const MountProfileReport({
    required this.profileName,
    required this.mountedIds,
    required this.skippedIds,
    required this.disabledIds,
  });

  final String profileName;
  final List<String> mountedIds;
  final List<String> skippedIds;
  final List<String> disabledIds;
}

class _MountedPluginEntry {
  _MountedPluginEntry({
    required this.plugin,
    required this.context,
    required this.config,
  });

  final Plugin plugin;
  final AppContext context;
  final Map<String, Object?> config;
}

/// Minimal kernel lifecycle coordinator for mounting, unmounting, and loading
/// YAML plugin profiles with atomic rollback on mount failures.
class PluginManager {
  PluginManager({AppContext? rootContext})
    : rootContext = rootContext ?? AppContext(ownerId: 'kernel');

  final AppContext rootContext;
  final Map<String, _MountedPluginEntry> _mounted =
      <String, _MountedPluginEntry>{};
  final Set<String> _mounting = <String>{};
  final List<String> _mountOrder = <String>[];

  /// Mounted plugin IDs in mount order.
  List<String> get mountedIds => List<String>.unmodifiable(_mountOrder);

  bool isMounted(String pluginId) => _mounted.containsKey(pluginId);

  Plugin? getPlugin(String pluginId) => _mounted[pluginId]?.plugin;

  Map<String, Object?>? getConfig(String pluginId) =>
      _mounted[pluginId]?.config;

  /// Mounts [plugin] into a dedicated forked [AppContext].
  ///
  /// If [Plugin.apply] throws, any effects/services registered before the error
  /// are immediately rolled back in LIFO order.
  Future<void> mount(
    Plugin plugin, {
    Map<String, Object?> config = const <String, Object?>{},
  }) async {
    final id = plugin.id;
    if (_mounted.containsKey(id) || !_mounting.add(id)) {
      throw PluginAlreadyMountedException(id);
    }

    final pluginCtx = rootContext.fork(ownerId: id, config: config);
    try {
      await plugin.apply(pluginCtx);
    } catch (_) {
      _mounting.remove(id);
      await pluginCtx.dispose();
      rethrow;
    }

    _mounting.remove(id);
    _mounted[id] = _MountedPluginEntry(
      plugin: plugin,
      context: pluginCtx,
      config: Map<String, Object?>.unmodifiable(config),
    );
    _mountOrder.add(id);
    rootContext.emit('kernel:plugin:mounted', id);
  }

  /// Unmounts [pluginId], invoking [Plugin.dispose] and unwinding its
  /// [EffectScope] in LIFO order. Returns `true` if the plugin was mounted.
  Future<bool> unmount(String pluginId) async {
    final entry = _mounted.remove(pluginId);
    if (entry == null) return false;
    _mountOrder.remove(pluginId);

    Object? pluginError;
    StackTrace? pluginStack;

    try {
      await entry.plugin.dispose();
    } catch (error, stackTrace) {
      pluginError = error;
      pluginStack = stackTrace;
    } finally {
      try {
        await entry.context.dispose();
      } finally {
        rootContext.emit('kernel:plugin:unmounted', pluginId);
      }
    }

    if (pluginError != null) {
      Error.throwWithStackTrace(pluginError, pluginStack!);
    }
    return true;
  }

  /// Mounts all enabled plugins declared in [profile] using [registry].
  ///
  /// When [strict] is `true`, an unregistered plugin ID throws
  /// [UnknownPluginException]. When `false`, unregistered IDs are collected in
  /// [MountProfileReport.skippedIds].
  ///
  /// Transactional: if any plugin fails to mount, all plugins mounted earlier
  /// in this call are unmounted in reverse (LIFO) order.
  Future<MountProfileReport> mountProfile(
    ProfileConfig profile,
    PluginRegistry registry, {
    bool strict = true,
  }) async {
    final newlyMounted = <String>[];
    final skipped = <String>[];
    final disabled = <String>[];

    try {
      for (final entry in profile.plugins) {
        if (!entry.enabled) {
          disabled.add(entry.id);
          continue;
        }
        if (!registry.has(entry.id)) {
          if (strict) {
            throw UnknownPluginException(entry.id);
          }
          skipped.add(entry.id);
          continue;
        }
        final plugin = registry.create(entry.id);
        await mount(plugin, config: entry.config);
        newlyMounted.add(plugin.id);
      }
    } catch (_) {
      for (var i = newlyMounted.length - 1; i >= 0; i--) {
        try {
          await unmount(newlyMounted[i]);
        } catch (_) {
          // Continue rolling back remaining plugins and preserve original error.
        }
      }
      rethrow;
    }

    return MountProfileReport(
      profileName: profile.name,
      mountedIds: List<String>.unmodifiable(newlyMounted),
      skippedIds: List<String>.unmodifiable(skipped),
      disabledIds: List<String>.unmodifiable(disabled),
    );
  }

  /// Unmounts all mounted plugins in reverse mount (LIFO) order and disposes
  /// [rootContext].
  Future<void> disposeAll() async {
    final ids = List<String>.of(_mountOrder.reversed);
    final errors = <Object>[];
    for (final id in ids) {
      try {
        await unmount(id);
      } catch (error) {
        errors.add(error);
      }
    }
    try {
      await rootContext.dispose();
    } catch (error) {
      errors.add(error);
    }
    if (errors.isNotEmpty) {
      throw EffectDisposalException(List<Object>.unmodifiable(errors));
    }
  }
}
