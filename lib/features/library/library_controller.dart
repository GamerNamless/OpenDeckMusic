import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/di/database_provider.dart';
import '../../data/local/isar_models/cached_track.dart';
import '../../domain/audio/offline_cache_policy.dart';
import '../wave/wave_controller.dart';

enum LibrarySortMode {
  recent('Недавние'),
  titleAsc('Название'),
  artistAsc('Артист'),
  bpmAsc('BPM ↑'),
  bpmDesc('BPM ↓'),
  yearDesc('Год ↓');

  const LibrarySortMode(this.label);
  final String label;
}

@immutable
class LibraryFilterState {
  const LibraryFilterState({
    this.query = '',
    this.bpmFilterEnabled = false,
    this.minBpm = 90.0,
    this.maxBpm = 130.0,
    this.selectedSource,
    this.selectedTag,
    this.offlineOnly = false,
    this.likedOnly = false,
    this.sortMode = LibrarySortMode.recent,
  });

  final String query;
  final bool bpmFilterEnabled;
  final double minBpm;
  final double maxBpm;
  final String? selectedSource;
  final String? selectedTag;
  final bool offlineOnly;
  final bool likedOnly;
  final LibrarySortMode sortMode;

  bool get hasActiveFilters =>
      query.trim().isNotEmpty ||
      bpmFilterEnabled ||
      selectedSource != null ||
      selectedTag != null ||
      offlineOnly ||
      likedOnly;

  LibraryFilterState copyWith({
    String? query,
    bool? bpmFilterEnabled,
    double? minBpm,
    double? maxBpm,
    String? selectedSource,
    bool clearSource = false,
    String? selectedTag,
    bool clearTag = false,
    bool? offlineOnly,
    bool? likedOnly,
    LibrarySortMode? sortMode,
  }) {
    return LibraryFilterState(
      query: query ?? this.query,
      bpmFilterEnabled: bpmFilterEnabled ?? this.bpmFilterEnabled,
      minBpm: minBpm ?? this.minBpm,
      maxBpm: maxBpm ?? this.maxBpm,
      selectedSource: clearSource
          ? null
          : (selectedSource ?? this.selectedSource),
      selectedTag: clearTag ? null : (selectedTag ?? this.selectedTag),
      offlineOnly: offlineOnly ?? this.offlineOnly,
      likedOnly: likedOnly ?? this.likedOnly,
      sortMode: sortMode ?? this.sortMode,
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

  void applyBpmMood(double minBpm, double maxBpm) => state = state.copyWith(
    bpmFilterEnabled: true,
    minBpm: minBpm,
    maxBpm: maxBpm,
  );

  void setSource(String? source) => state = source == null
      ? state.copyWith(clearSource: true)
      : state.copyWith(selectedSource: source);

  void setTag(String? tag) => state = tag == null
      ? state.copyWith(clearTag: true)
      : state.copyWith(selectedTag: tag);

  void setOfflineOnly(bool value) => state = state.copyWith(offlineOnly: value);

  void setLikedOnly(bool value) => state = state.copyWith(likedOnly: value);

  void setSortMode(LibrarySortMode mode) =>
      state = state.copyWith(sortMode: mode);

  void clearFilters() => state = const LibraryFilterState();
}

final libraryFilterProvider =
    NotifierProvider<LibraryFilterNotifier, LibraryFilterState>(
      LibraryFilterNotifier.new,
    );

/// Unified pool of ALL tracks known to the app (Isar cached tracks enriched
/// with live loaded liked/wave tracks) before applying user filters.
final libraryAllTracksProvider = FutureProvider<List<Track>>((ref) async {
  final isar = await ref.watch(isarServiceProvider.future);
  ref.watch(_isarTracksChangeSignalProvider);

  final waveFeed = ref.watch(
    waveFeedControllerProvider.select(
      (f) => (likedTracks: f.likedTracks, waveTracks: f.waveTracks),
    ),
  );
  final likes = isar.getLikesSync(onlyLiked: true);
  final likedKeys = likes.map((e) => e.likeKey).toSet();

  final byKey = <String, Track>{};
  for (final rec in isar.getAllTracksSync()) {
    byKey[rec.trackKey] = rec.toEntity(
      isLiked: likedKeys.contains(rec.trackKey),
      validateLocalPath: true,
    );
  }

  void mergeLive(Track live, {bool forceLiked = false}) {
    final existing = byKey[live.key];
    if (existing == null) {
      byKey[live.key] = live.copyWith(
        isLiked: forceLiked || live.isLiked || likedKeys.contains(live.key),
      );
      return;
    }
    final mergedTags = <String>{...existing.tags, ...live.tags};
    byKey[live.key] = existing.copyWith(
      coverUrl: existing.coverUrl ?? live.coverUrl,
      album: existing.album ?? live.album,
      durationMs: existing.durationMs ?? live.durationMs,
      year: existing.year ?? live.year,
      label: existing.label ?? live.label,
      explicit: existing.explicit || live.explicit,
      tags: List<String>.unmodifiable(mergedTags),
      isLiked:
          forceLiked ||
          existing.isLiked ||
          live.isLiked ||
          likedKeys.contains(live.key),
    );
  }

  for (final t in waveFeed.likedTracks) {
    mergeLive(t, forceLiked: true);
  }
  for (final t in waveFeed.waveTracks) {
    mergeLive(t);
  }

  return byKey.values.toList(growable: false);
});

/// Aggregated tag counts across the entire library for the interactive Tag Cloud.
final libraryTagCountsProvider = Provider<List<MapEntry<String, int>>>((ref) {
  final tracks = ref.watch(libraryAllTracksProvider).value ?? const <Track>[];
  final counts = <String, int>{};
  for (final track in tracks) {
    for (final tag in track.effectiveTags) {
      counts[tag] = (counts[tag] ?? 0) + 1;
    }
  }
  final entries = counts.entries.toList()
    ..sort((a, b) {
      final cmp = b.value.compareTo(a.value);
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });
  return entries;
});

/// Filtered & sorted library tracks reactive to Isar + live wave feeds + all filters.
final libraryTracksProvider = FutureProvider<List<Track>>((ref) async {
  final allTracks = await ref.watch(libraryAllTracksProvider.future);
  final filter = ref.watch(libraryFilterProvider);
  final q = filter.query.trim().toLowerCase();

  final filtered = allTracks.where((track) {
    if (filter.selectedSource != null &&
        track.source != filter.selectedSource) {
      return false;
    }
    if (filter.offlineOnly) {
      final hasFile = OfflineCachePolicy.isValidAudioFile(track.localPath);
      if (!hasFile) return false;
    }
    if (filter.likedOnly && !track.isLiked) {
      return false;
    }
    if (filter.bpmFilterEnabled) {
      final bpm = track.bpm;
      if (bpm == null || bpm < filter.minBpm || bpm > filter.maxBpm) {
        return false;
      }
    }
    if (filter.selectedTag != null) {
      if (!track.effectiveTags.contains(filter.selectedTag)) {
        return false;
      }
    }
    if (q.isNotEmpty) {
      final matchTitle = track.title.toLowerCase().contains(q);
      final matchArtist = track.artist.toLowerCase().contains(q);
      final matchAlbum = track.album?.toLowerCase().contains(q) ?? false;
      final matchLabel = track.label?.toLowerCase().contains(q) ?? false;
      final matchYear = track.year?.toString().contains(q) ?? false;
      final matchTag = track.effectiveTags.any((t) => t.contains(q));
      if (!matchTitle &&
          !matchArtist &&
          !matchAlbum &&
          !matchLabel &&
          !matchYear &&
          !matchTag) {
        return false;
      }
    }
    return true;
  }).toList();

  switch (filter.sortMode) {
    case LibrarySortMode.recent:
      break;
    case LibrarySortMode.titleAsc:
      filtered.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
    case LibrarySortMode.artistAsc:
      filtered.sort(
        (a, b) => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()),
      );
    case LibrarySortMode.bpmAsc:
      filtered.sort((a, b) => (a.bpm ?? 999).compareTo(b.bpm ?? 999));
    case LibrarySortMode.bpmDesc:
      filtered.sort((a, b) => (b.bpm ?? -1).compareTo(a.bpm ?? -1));
    case LibrarySortMode.yearDesc:
      filtered.sort((a, b) => (b.year ?? -1).compareTo(a.year ?? -1));
  }

  return filtered;
});

/// Persists custom tags added by the user to a track into Isar.
Future<void> saveCustomTagsForTrack(
  WidgetRef ref,
  Track track,
  List<String> updatedTags,
) async {
  final isar = await ref.read(isarServiceProvider.future);
  final cleaned = updatedTags
      .map((t) => t.trim().toLowerCase())
      .where((t) => t.isNotEmpty)
      .toSet()
      .toList();
  final existing = await isar.getTrack(track.source, track.sourceId);
  final record = existing ?? CachedTrack.fromEntity(track);
  record.tags = cleaned;
  record.cachedAt = DateTime.now().toUtc();
  isar.upsertTrackSync(record);
}

final _isarTracksChangeSignalProvider = StreamProvider<int>((ref) async* {
  final isar = await ref.watch(isarServiceProvider.future);
  var revision = 0;
  yield revision;
  await for (final _ in isar.watchTracksLazy()) {
    yield ++revision;
  }
});
