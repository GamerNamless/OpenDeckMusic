import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../local/isar_models/cached_track.dart';
import '../local/isar_service.dart';

/// Outcome of toggling a like across local Isar storage and remote source API.
class LikeSyncResult {
  const LikeSyncResult({
    required this.savedLocally,
    required this.syncedRemotely,
    this.remoteError,
  });

  final bool savedLocally;
  final bool syncedRemotely;
  final Object? remoteError;
}

/// Facade over dynamically mounted [MusicSource] plugins and local [IsarService].
///
/// Notice: this repository contains zero hardcoded service switches — adding a
/// new music source plugin automatically participates in search, likes, and mix!
class MusicRepository {
  MusicRepository({
    required AppContext context,
    required IsarService isarService,
  }) : _catalog = MusicSourceCatalog(context),
       _isar = isarService;

  final MusicSourceCatalog _catalog;
  final IsarService _isar;

  List<MusicSource> get allSources => _catalog.sources;

  Future<List<MusicSource>> connectedSources() =>
      _catalog.authenticatedSources();

  MusicSource? findSource(String sourceId) => _catalog.findById(sourceId);

  /// Searches across all authenticated sources with per-source fault isolation
  /// (if one unofficial API breaks, other sources still return tracks).
  Future<List<Track>> searchAll(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <Track>[];

    final sources = await connectedSources();
    final futures = sources.map((source) async {
      try {
        return await source.search(trimmed);
      } catch (_) {
        return const <Track>[];
      }
    });

    final batches = await Future.wait(futures);
    final seen = <String>{};
    final merged = <Track>[];
    for (final batch in batches) {
      for (final track in batch) {
        if (seen.add(track.key)) {
          merged.add(track);
        }
      }
    }
    return merged;
  }

  /// Duplicates like state into local Isar (for offline & export) and dispatches
  /// `toggleLike` to the originating [MusicSource] plugin.
  Future<LikeSyncResult> toggleLike(Track track, {required bool liked}) async {
    await _isar.upsertLike(
      source: track.source,
      sourceId: track.sourceId,
      liked: liked,
    );

    final source = _catalog.findById(track.source);
    if (source == null) {
      return const LikeSyncResult(savedLocally: true, syncedRemotely: false);
    }

    try {
      if (await source.isAuthenticated()) {
        await source.toggleLike(track.sourceId, liked: liked);
        return const LikeSyncResult(savedLocally: true, syncedRemotely: true);
      }
      return const LikeSyncResult(savedLocally: true, syncedRemotely: false);
    } catch (error) {
      return LikeSyncResult(
        savedLocally: true,
        syncedRemotely: false,
        remoteError: error,
      );
    }
  }

  Future<void> saveTrackMetadata(Track track) async {
    final next = CachedTrack.fromEntity(track);
    final existing = await _isar.getTrack(track.source, track.sourceId);
    if (existing != null) {
      if ((next.localPath == null || next.localPath!.isEmpty) &&
          existing.localPath != null &&
          existing.localPath!.isNotEmpty) {
        next.localPath = existing.localPath;
      }
      next.bpm ??= existing.bpm;
      next.streamUrl ??= existing.streamUrl;
      if (next.tags.isEmpty && existing.tags.isNotEmpty) {
        next.tags = existing.tags;
      }
    }
    return _isar.upsertTrack(next);
  }

  Future<List<Track>> getCachedTracksByBpm(double minBpm, double maxBpm) async {
    final records = await _isar.filterByBpm(minBpm, maxBpm);
    final likes = await _isar.getLikes(onlyLiked: true);
    final likedKeys = likes.map((e) => e.likeKey).toSet();

    return records
        .map(
          (rec) => rec.toEntity(
            isLiked: likedKeys.contains(rec.trackKey),
            validateLocalPath: true,
          ),
        )
        .toList();
  }
}
