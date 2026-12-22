import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/di/database_provider.dart';
import '../../data/local/isar_models/cached_track.dart';

@immutable
class LibraryFilterState {
  const LibraryFilterState({
    this.query = '',
    this.bpmFilterEnabled = false,
    this.minBpm = 90.0,
    this.maxBpm = 130.0,
  });

  final String query;
  final bool bpmFilterEnabled;
  final double minBpm;
  final double maxBpm;

  LibraryFilterState copyWith({
    String? query,
    bool? bpmFilterEnabled,
    double? minBpm,
    double? maxBpm,
  }) {
    return LibraryFilterState(
      query: query ?? this.query,
      bpmFilterEnabled: bpmFilterEnabled ?? this.bpmFilterEnabled,
      minBpm: minBpm ?? this.minBpm,
      maxBpm: maxBpm ?? this.maxBpm,
    );
  }
}

class LibraryFilterNotifier extends Notifier<LibraryFilterState> {
  @override
  LibraryFilterState build() => const LibraryFilterState();

  void setQuery(String query) => state = state.copyWith(query: query);

  void toggleBpmFilter(bool enabled) =>
      state = state.copyWith(bpmFilterEnabled: enabled);

  void setBpmRange(double minBpm, double maxBpm) =>
      state = state.copyWith(minBpm: minBpm, maxBpm: maxBpm);
}

final libraryFilterProvider =
    NotifierProvider<LibraryFilterNotifier, LibraryFilterState>(
      LibraryFilterNotifier.new,
    );

/// Reactive list of cached tracks using Isar's zero-latency synchronous reads
/// (`filterByBpmSync`, `searchTracksSync`) and lazy collection change notifications.
final libraryTracksProvider = FutureProvider<List<Track>>((ref) async {
  final isar = await ref.watch(isarServiceProvider.future);
  final filter = ref.watch(libraryFilterProvider);

  // Re-evaluate automatically whenever cachedTracks changes in Isar.
  ref.watch(_isarTracksChangeSignalProvider);

  final List<CachedTrack> records;
  if (filter.bpmFilterEnabled) {
    records = isar.filterByBpmSync(filter.minBpm, filter.maxBpm);
  } else if (filter.query.trim().isNotEmpty) {
    records = isar.searchTracksSync(filter.query);
  } else {
    records = isar.getAllTracksSync();
  }

  final q = filter.query.trim().toLowerCase();
  final filtered = q.isEmpty || !filter.bpmFilterEnabled
      ? records
      : records.where((r) {
          return r.title.toLowerCase().contains(q) ||
              r.artist.toLowerCase().contains(q) ||
              (r.album?.toLowerCase().contains(q) ?? false);
        }).toList();

  final likes = isar.getLikesSync(onlyLiked: true);
  final likedKeys = likes.map((e) => e.likeKey).toSet();

  return filtered
      .map((rec) => rec.toEntity(isLiked: likedKeys.contains(rec.trackKey)))
      .toList();
});

final _isarTracksChangeSignalProvider = StreamProvider<int>((ref) async* {
  final isar = await ref.watch(isarServiceProvider.future);
  var revision = 0;
  yield revision;
  await for (final _ in isar.watchTracksLazy()) {
    yield ++revision;
  }
});
