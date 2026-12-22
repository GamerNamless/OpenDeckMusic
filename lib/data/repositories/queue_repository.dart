import 'dart:async';

import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

/// Infinite multi-source queue aggregator using balanced round-robin interleaving.
///
/// Each connected [MusicSource] already filters promotional/ad items internally
/// via `_filterAds`, so [infiniteMix] receives clean [Track] streams and ensures
/// no single service dominates the playback queue.
class QueueRepository {
  QueueRepository(AppContext context) : _catalog = MusicSourceCatalog(context);

  final MusicSourceCatalog _catalog;

  /// Yields an infinite (or [maxTracks]-bounded) deduplicated round-robin stream
  /// across all authenticated [MusicSource] plugins.
  Stream<Track> infiniteMix({
    int? maxTracks,
    List<MusicSource>? sourcesOverride,
    void Function(String sourceId, Object error, StackTrace stack)?
    onSourceError,
  }) async* {
    final sources = sourcesOverride ?? await _catalog.authenticatedSources();
    final recommendationSources = sources
        .where(
          (source) =>
              source.capabilities.contains(PluginCapability.recommendations),
        )
        .toList();

    if (recommendationSources.isEmpty) return;

    final entries = <({MusicSource source, StreamIterator<Track> iterator})>[
      for (final source in recommendationSources)
        (
          source: source,
          iterator: StreamIterator<Track>(source.getRecommendations()),
        ),
    ];

    final seenKeys = <String>{};
    var emitted = 0;
    var cursor = 0;

    try {
      while (entries.isNotEmpty) {
        if (maxTracks != null && emitted >= maxTracks) break;

        if (cursor >= entries.length) {
          cursor = 0;
        }
        final current = entries[cursor];

        bool hasNext;
        try {
          hasNext = await current.iterator.moveNext();
        } catch (error, stack) {
          // Isolate broken/timed-out source stream without stopping the mix,
          // while surfacing the error to caller/logger for diagnostics.
          onSourceError?.call(current.source.id, error, stack);
          await _safeCancel(current.iterator);
          entries.removeAt(cursor);
          continue;
        }

        if (!hasNext) {
          // StreamIterator is already closed once moveNext() returns false.
          entries.removeAt(cursor);
          continue;
        }

        final track = current.iterator.current;
        if (seenKeys.add(track.key)) {
          yield track;
          emitted++;
          cursor = (cursor + 1) % entries.length;
        }
      }
    } finally {
      for (final entry in entries) {
        await _safeCancel(entry.iterator);
      }
    }
  }

  Future<void> _safeCancel(StreamIterator<Track> iterator) async {
    try {
      await iterator.cancel();
    } catch (_) {
      // Ignore secondary cleanup errors on broken network streams.
    }
  }
}
