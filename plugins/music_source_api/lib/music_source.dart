import 'package:opendeck_kernel/kernel.dart';

import 'entities.dart';

/// Unified service contract registered by every `music_source:*` plugin.
///
/// Every plugin is responsible for filtering promotional/ad items inside its own
/// `_filterAds` pipeline before yielding [Track] objects to the kernel.
abstract interface class MusicSource {
  /// Short canonical source key: `'yandex'`, `'youtube'`, `'spotify'`, `'local'`, etc.
  String get id;

  /// Human-readable display name shown in UI badges and settings.
  String get displayName;

  /// Declared capabilities so UI/player adapt cleanly (e.g., Spotify Connect vs direct stream).
  Set<PluginCapability> get capabilities;

  /// Whether ad/promo filtering is currently active (configured via YAML `filterAds`).
  bool get filterAdsEnabled;

  Future<bool> isAuthenticated();
  Future<void> authenticate(AuthPresenter presenter);
  Future<void> logout();

  /// Recommendations / Wave / Mixes — ALREADY cleaned by the plugin's `_filterAds`.
  Stream<Track> getRecommendations();
  Stream<Track> getLiked();
  Future<List<Playlist>> getUserPlaylists();
  Future<Playlist> getPlaylist(String id);
  Future<List<Track>> search(String query);
  Future<Track> getTrack(String id);

  Future<void> toggleLike(String trackId, {required bool liked});
  Future<PlaybackSource> resolvePlayback(String trackId);
}

/// Helper over [AppContext] that dynamically discovers all mounted [MusicSource]
/// plugins without hardcoding any provider list in the kernel or UI.
///
/// Adding a new music source (e.g., Deezer) requires only mounting a new plugin
/// that calls `ctx.provide<MusicSource>('music_source:deezer', ...)` and adding
/// a single line to the YAML profile.
class MusicSourceCatalog {
  const MusicSourceCatalog(this._context);

  static const servicePrefix = 'music_source:';

  final AppContext _context;

  /// Returns all currently mounted [MusicSource] services in deterministic order.
  List<MusicSource> get sources {
    final result = <MusicSource>[];
    for (final name in _context.serviceNames) {
      if (!name.startsWith(servicePrefix)) continue;
      final candidate = _context.tryGet<Object>(name);
      if (candidate is MusicSource) {
        result.add(candidate);
      }
    }
    return List<MusicSource>.unmodifiable(result);
  }

  /// Finds a mounted source by its short [sourceId] (e.g., `'yandex'`, `'spotify'`).
  MusicSource? findById(String sourceId) {
    for (final source in sources) {
      if (source.id == sourceId) return source;
    }
    return null;
  }

  /// Returns only sources that currently report [MusicSource.isAuthenticated] == true.
  Future<List<MusicSource>> authenticatedSources() async {
    final authenticated = <MusicSource>[];
    for (final source in sources) {
      try {
        if (await source.isAuthenticated()) {
          authenticated.add(source);
        }
      } catch (_) {
        // Isolate broken/offline source plugins from the rest of the app.
      }
    }
    return List<MusicSource>.unmodifiable(authenticated);
  }
}
