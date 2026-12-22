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
  }) async* {
    final sources = sourcesOverride ?? await _catalog.authenticatedSources();
    final recommendationSources = sources
        .where(
          (source) =>
              source.capabilities.contains(PluginCapability.recommendations),
        )
        .toList();

    if (recommendationSources.isEmpty) return;

    final iterators = <StreamIterator<Track>>[
      for (final source in recommendationSources)
        StreamIterator<Track>(source.getRecommendations()),
    ];

    final seenKeys = <String>{};
    var emitted = 0;
    var cursor = 0;

    try {
      while (iterators.isNotEmpty) {
        if (maxTracks != null && emitted >= maxTracks) break;

        if (cursor >= iterators.length) {
          cursor = 0;
        }
        final current = iterators[cursor];

        bool hasNext;
        try {
          hasNext = await current.moveNext();
        } catch (_) {
          // Isolate broken/timed-out source stream without stopping the mix.
          await _safeCancel(current);
          iterators.removeAt(cursor);
          continue;
        }

        if (!hasNext) {
          await _safeCancel(current);
          iterators.removeAt(cursor);
          continue;
        }

        final track = current.current;
        if (seenKeys.add(track.key)) {
          yield track;
          emitted++;
          cursor = (cursor + 1) % iterators.length;
        }
      }
    } finally {
      for (final iterator in iterators) {
        await _safeCancel(iterator);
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
