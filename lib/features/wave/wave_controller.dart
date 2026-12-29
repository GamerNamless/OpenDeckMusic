import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_music_source_yandex/music_source_yandex.dart';

import '../../core/di/database_provider.dart';
import '../../core/di/kernel_provider.dart';
import '../../core/logging/app_logger.dart';
import '../../data/local/isar_models/cached_track.dart';
import '../../data/local/isar_models/playlist_record.dart';
import '../../data/repositories/music_repository.dart';
import '../../data/repositories/queue_repository.dart';
import '../../domain/audio/offline_cache_policy.dart';
import '../../domain/usecases/download_track.dart';
import '../auth/auth_controller.dart';
import '../player/player_controller.dart';

enum WaveFeedTab { wave, liked, playlists }

@immutable
class WaveFeedState {
  const WaveFeedState({
    this.activeTab = WaveFeedTab.wave,
    this.waveTracks = const <Track>[],
    this.likedTracks = const <Track>[],
    this.playlists = const <Playlist>[],
    this.selectedPlaylist,
    this.isLoadingPlaylist = false,
    this.isLoadingLiked = false,
    this.isLoadingMoreWave = false,
    this.searchQuery = '',
    this.searchResults = const <Track>[],
    this.isSearching = false,
    this.isLoading = false,
    this.hasLoadedOnce = false,
    this.downloadingTrackKeys = const <String>{},
    this.errors = const <String>[],
  });

  final WaveFeedTab activeTab;
  final List<Track> waveTracks;
  final List<Track> likedTracks;
  final List<Playlist> playlists;
  final Playlist? selectedPlaylist;
  final bool isLoadingPlaylist;
  final bool isLoadingLiked;
  final bool isLoadingMoreWave;
  final String searchQuery;
  final List<Track> searchResults;
  final bool isSearching;
  final bool isLoading;
  final bool hasLoadedOnce;
  final Set<String> downloadingTrackKeys;
  final List<String> errors;

  bool get isSearchActive => searchQuery.trim().isNotEmpty;

  WaveFeedState copyWith({
    WaveFeedTab? activeTab,
    List<Track>? waveTracks,
    List<Track>? likedTracks,
    List<Playlist>? playlists,
    Playlist? selectedPlaylist,
    bool clearSelectedPlaylist = false,
    bool? isLoadingPlaylist,
    bool? isLoadingLiked,
    bool? isLoadingMoreWave,
    String? searchQuery,
    List<Track>? searchResults,
    bool? isSearching,
    bool? isLoading,
    bool? hasLoadedOnce,
    Set<String>? downloadingTrackKeys,
    List<String>? errors,
  }) {
    return WaveFeedState(
      activeTab: activeTab ?? this.activeTab,
      waveTracks: waveTracks ?? this.waveTracks,
      likedTracks: likedTracks ?? this.likedTracks,
      playlists: playlists ?? this.playlists,
      selectedPlaylist: clearSelectedPlaylist
          ? null
          : (selectedPlaylist ?? this.selectedPlaylist),
      isLoadingPlaylist: isLoadingPlaylist ?? this.isLoadingPlaylist,
      isLoadingLiked: isLoadingLiked ?? this.isLoadingLiked,
      isLoadingMoreWave: isLoadingMoreWave ?? this.isLoadingMoreWave,
      searchQuery: searchQuery ?? this.searchQuery,
      searchResults: searchResults ?? this.searchResults,
      isSearching: isSearching ?? this.isSearching,
      isLoading: isLoading ?? this.isLoading,
      hasLoadedOnce: hasLoadedOnce ?? this.hasLoadedOnce,
      downloadingTrackKeys: downloadingTrackKeys ?? this.downloadingTrackKeys,
      errors: errors ?? this.errors,
    );
  }
}

/// Loads live recommendations ("Моя волна"), ALL liked tracks (streamed
/// progressively with zero 50-track cap), ALL playlists, and multi-source search.
class WaveFeedController extends Notifier<WaveFeedState> {
  String _lastAuthSignature = '';
  int _generation = 0;
  int _openPlaylistGen = 0;

  void _handleAuthStatuses(List<AuthServiceStatus>? statuses) {
    if (statuses == null) return;
    final connectedIds =
        statuses.where((s) => s.isConnected).map((s) => s.sourceId).toList()
          ..sort();
    final signature = connectedIds.join(',');
    if (signature == _lastAuthSignature) return;
    _lastAuthSignature = signature;
    final hasAnyRemote = statuses.any(
      (s) => s.isConnected && !s.isLocalOnly,
    );
    if (hasAnyRemote || connectedIds.isNotEmpty) {
      Future<void>.microtask(() {
        if (ref.mounted) {
          unawaited(refreshFeed());
        }
      });
    }
  }

  @override
  WaveFeedState build() {
    ref.listen<AsyncValue<List<AuthServiceStatus>>>(
      authControllerProvider,
      (_, next) => _handleAuthStatuses(next.value),
    );
    _handleAuthStatuses(ref.read(authControllerProvider).value);
    return const WaveFeedState();
  }

  void setTab(WaveFeedTab tab) {
    state = state.copyWith(activeTab: tab, clearSelectedPlaylist: true);
  }

  /// Refreshes Wave recommendations, ALL Liked tracks (progressive streaming),
  /// and ALL Playlists across every connected [MusicSource] plugin.
  Future<void> refreshFeed() async {
    final gen = ++_generation;
    state = state.copyWith(
      isLoading: true,
      isLoadingLiked: true,
      errors: const <String>[],
    );

    try {
      final runtime = await ref.read(kernelProvider.future);
      if (!ref.mounted || gen != _generation) return;

      final ctx = runtime.context;
      final catalog = MusicSourceCatalog(ctx);
      final sources = await catalog.authenticatedSources();
      if (!ref.mounted || gen != _generation) return;

      if (sources.isEmpty) {
        final customPlaylists = await _loadCustomPlaylists();
        if (!ref.mounted || gen != _generation) return;
        state = state.copyWith(
          waveTracks: const <Track>[],
          likedTracks: const <Track>[],
          playlists: List<Playlist>.unmodifiable(customPlaylists),
          isLoading: false,
          isLoadingLiked: false,
          hasLoadedOnce: true,
          errors: const <String>[],
        );
        return;
      }

      final offlineCache = await _readOfflineCache();
      if (!ref.mounted || gen != _generation) return;
      final logHub = ref.read(appLogHubProvider);
      final errors = <String>[];

      void recordError(
        MusicSource source,
        String action,
        Object error,
        StackTrace stack,
      ) {
        final msg = '${source.displayName} ($action): $error';
        if (!errors.contains(msg)) {
          errors.add(msg);
        }
        logHub.error(
          'Source:${source.id}',
          'Ошибка загрузки ($action)',
          error: error,
          stackTrace: stack,
        );
      }

      // 1. Stream Wave recommendations progressively (initial 120 tracks + auto
      // infinite scroll via loadMoreWave, zero artificial 30/50 ceiling).
      final waveAccum = <Track>[];
      final seenWave = <String>{};
      final waveFuture = () async {
        var sinceFlush = 0;
        await for (final track in QueueRepository(ctx).infiniteMix(
          maxTracks: 120,
          sourcesOverride: sources,
          onSourceError: (sourceId, error, stack) {
            final src = catalog.findById(sourceId);
            final label = src?.displayName ?? sourceId;
            final msg = '$label (волна): $error';
            if (!errors.contains(msg)) errors.add(msg);
            logHub.error(
              'Source:$sourceId',
              'Ошибка загрузки рекомендаций',
              error: error,
              stackTrace: stack,
            );
          },
        )) {
          if (!ref.mounted || gen != _generation) return;
          final enriched = _mergeOfflineTrack(track, offlineCache);
          if (seenWave.add(enriched.key)) {
            waveAccum.add(enriched);
            sinceFlush++;
            if (sinceFlush >= 20) {
              sinceFlush = 0;
              state = state.copyWith(
                waveTracks: List<Track>.unmodifiable(waveAccum),
                isLoading: false,
              );
            }
          }
        }
      }();

      // 2. User, saved & generated playlists (fault-isolated).
      final playlistFuture = Future.wait(
        sources
            .where((s) => s.capabilities.contains(PluginCapability.playlists))
            .map((source) async {
              try {
                return await source.getUserPlaylists();
              } catch (error, stack) {
                recordError(source, 'плейлисты', error, stack);
                return const <Playlist>[];
              }
            }),
      );

      // 3. Stream ALL liked tracks progressively (zero cap) flushing every 40
      // tracks so huge libraries (1,000-10,000+ songs) render immediately!
      final likedMerged = <Track>[];
      final seenLiked = <String>{};
      final likedFuture = Future.wait(
        sources
            .where((s) => s.capabilities.contains(PluginCapability.likes))
            .map((source) async {
              try {
                var sinceFlush = 0;
                await for (final track in source.getLiked()) {
                  if (!ref.mounted || gen != _generation) return;
                  final enriched = _mergeOfflineTrack(track, offlineCache);
                  if (seenLiked.add(enriched.key)) {
                    likedMerged.add(enriched);
                    sinceFlush++;
                    if (sinceFlush >= 40) {
                      sinceFlush = 0;
                      state = state.copyWith(
                        likedTracks: List<Track>.unmodifiable(likedMerged),
                      );
                    }
                  }
                }
              } catch (error, stack) {
                recordError(source, 'любимые', error, stack);
              }
            }),
      );

      await waveFuture;
      final playlistBatches = await playlistFuture;
      if (!ref.mounted || gen != _generation) return;

      final playlistsMerged = <Playlist>[
        ...await _loadCustomPlaylists(),
        for (final batch in playlistBatches) ...batch,
      ];

      state = state.copyWith(
        waveTracks: List<Track>.unmodifiable(waveAccum),
        playlists: List<Playlist>.unmodifiable(playlistsMerged),
        likedTracks: List<Track>.unmodifiable(likedMerged),
        isLoading: false,
        hasLoadedOnce: true,
        errors: List<String>.unmodifiable(errors),
      );

      // Finish streaming all remaining chunks of liked tracks.
      await likedFuture;
      if (!ref.mounted || gen != _generation) return;

      logHub.info(
        'Feed',
        'Загружено: волна=${waveAccum.length}, любимые=${likedMerged.length}, '
            'плейлисты=${playlistsMerged.length}',
      );

      state = state.copyWith(
        likedTracks: List<Track>.unmodifiable(likedMerged),
        isLoadingLiked: false,
        errors: List<String>.unmodifiable(errors),
      );
    } catch (error, stack) {
      if (!ref.mounted || gen != _generation) return;
      ref
          .read(appLogHubProvider)
          .error(
            'Feed',
            'Ошибка обновления ленты',
            error: error,
            stackTrace: stack,
          );
      state = state.copyWith(
        isLoading: false,
        isLoadingLiked: false,
        hasLoadedOnce: true,
        errors: List<String>.unmodifiable(['Ошибка загрузки: $error']),
      );
    }
  }

  /// Appends another batch of deduplicated Wave recommendations on demand.
  Future<void> loadMoreWave() async {
    if (state.isLoadingMoreWave || state.isLoading) return;
    state = state.copyWith(isLoadingMoreWave: true);
    try {
      final runtime = await ref.read(kernelProvider.future);
      if (!ref.mounted) return;
      final ctx = runtime.context;
      final sources = await MusicSourceCatalog(ctx).authenticatedSources();
      if (!ref.mounted || sources.isEmpty) {
        state = state.copyWith(isLoadingMoreWave: false);
        return;
      }

      final more = await QueueRepository(ctx)
          .infiniteMix(maxTracks: 100, sourcesOverride: sources)
          .toList();
      if (!ref.mounted) return;
      final offlineCache = await _readOfflineCache();
      if (!ref.mounted) return;

      final seen = state.waveTracks.map((t) => t.key).toSet();
      final combined = <Track>[...state.waveTracks];
      for (final track in more) {
        final enriched = _mergeOfflineTrack(track, offlineCache);
        if (seen.add(enriched.key)) {
          combined.add(enriched);
        }
      }
      state = state.copyWith(
        waveTracks: List<Track>.unmodifiable(combined),
        isLoadingMoreWave: false,
      );
    } catch (error, stack) {
      if (!ref.mounted) return;
      ref
          .read(appLogHubProvider)
          .error(
            'Feed',
            'Ошибка дозагрузки волны',
            error: error,
            stackTrace: stack,
          );
      state = state.copyWith(isLoadingMoreWave: false);
    }
  }

  /// Searches across all authenticated music sources in parallel.
  Future<void> search(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(
        searchQuery: '',
        searchResults: const <Track>[],
        isSearching: false,
      );
      return;
    }

    state = state.copyWith(searchQuery: trimmed, isSearching: true);
    try {
      final runtime = await ref.read(kernelProvider.future);
      if (!ref.mounted) return;
      final sources = await MusicSourceCatalog(runtime.context)
          .authenticatedSources();
      if (!ref.mounted) return;

      final logHub = ref.read(appLogHubProvider);
      final searchErrors = <String>[];
      final batches = await Future.wait(
        sources
            .where((s) => s.capabilities.contains(PluginCapability.search))
            .map((source) async {
              try {
                return await source.search(trimmed);
              } catch (error, stack) {
                logHub.error(
                  'Search:${source.id}',
                  'Ошибка поиска "$trimmed"',
                  error: error,
                  stackTrace: stack,
                );
                searchErrors.add('${source.displayName} (поиск): $error');
                return const <Track>[];
              }
            }),
      );
      if (!ref.mounted || state.searchQuery != trimmed) return;

      final seen = <String>{};
      final merged = <Track>[];
      final offlineCache = await _readOfflineCache();
      if (!ref.mounted || state.searchQuery != trimmed) return;
      for (final batch in batches) {
        for (final t in batch) {
          final enriched = _mergeOfflineTrack(t, offlineCache);
          if (seen.add(enriched.key)) merged.add(enriched);
        }
      }

      state = state.copyWith(
        searchResults: List<Track>.unmodifiable(merged),
        isSearching: false,
        errors: searchErrors.isEmpty
            ? state.errors
            : List<String>.unmodifiable(searchErrors),
      );
    } catch (error, stack) {
      if (!ref.mounted) return;
      ref
          .read(appLogHubProvider)
          .error(
            'Search',
            'Ошибка поиска "$trimmed"',
            error: error,
            stackTrace: stack,
          );
      state = state.copyWith(
        isSearching: false,
        errors: List<String>.unmodifiable(['Ошибка поиска: $error']),
      );
    }
  }

  void clearSearch() {
    state = state.copyWith(
      searchQuery: '',
      searchResults: const <Track>[],
      isSearching: false,
    );
  }

  Future<Map<String, CachedTrack>> _readOfflineCache() async {
    try {
      final isar = await ref.read(isarServiceProvider.future);
      final result = <String, CachedTrack>{};
      for (final record in isar.getAllTracksSync()) {
        if (OfflineCachePolicy.isValidAudioFile(record.localPath)) {
          result[record.trackKey] = record;
        }
      }
      return result;
    } catch (_) {
      return const <String, CachedTrack>{};
    }
  }

  static Track _mergeOfflineTrack(Track track, Map<String, CachedTrack> cache) {
    final record = cache[track.key];
    final path = record?.localPath;
    if (record == null || path == null) return track;
    return track.copyWith(
      localPath: path,
      bpm: track.bpm ?? record.bpm,
      playbackSource: LocalFileSource(path),
    );
  }

  Future<List<Playlist>> _loadCustomPlaylists() async {
    try {
      final isar = await ref.read(isarServiceProvider.future);
      final records = isar.getPlaylistsSync();
      return records
          .where((r) => r.source == 'custom')
          .map(
            (r) => Playlist(
              id: r.sourceId,
              source: 'custom',
              name: r.name,
              description: (r.description != null && r.description!.isNotEmpty)
                  ? r.description
                  : '${r.trackKeys.length} треков',
              coverUrl: r.coverUrl,
            ),
          )
          .toList();
    } catch (_) {
      return const <Playlist>[];
    }
  }

  /// Creates a new custom multi-source playlist in Isar (or optionally in
  /// Yandex Music cloud when [syncToYandex] is enabled).
  Future<Playlist?> createPlaylist({
    required String name,
    String? description,
    bool syncToYandex = false,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final logHub = ref.read(appLogHubProvider);

    try {
      if (syncToYandex) {
        final runtime = await ref.read(kernelProvider.future);
        final ym = MusicSourceCatalog(runtime.context).findById('yandex');
        if (ym is YandexMusicSource && await ym.isAuthenticated()) {
          final created = await ym.createPlaylist(
            trimmed,
            description: description,
          );
          logHub.info(
            'Playlist:yandex',
            'Создан облачный плейлист: ${created.name}',
          );
          if (ref.mounted) {
            state = state.copyWith(
              playlists: List<Playlist>.unmodifiable([
                created,
                ...state.playlists,
              ]),
            );
          }
          return created;
        }
      }

      final isar = await ref.read(isarServiceProvider.future);
      final sourceId = 'pl_${DateTime.now().microsecondsSinceEpoch}';
      final record = PlaylistRecord()
        ..playlistKey = 'custom:$sourceId'
        ..sourceId = sourceId
        ..source = 'custom'
        ..name = trimmed
        ..description = description
        ..trackKeys = <String>[]
        ..updatedAt = DateTime.now().toUtc();
      isar.upsertPlaylistSync(record);

      final created = Playlist(
        id: sourceId,
        source: 'custom',
        name: trimmed,
        description: (description != null && description.isNotEmpty)
            ? description
            : '0 треков',
      );
      logHub.info('Playlist:custom', 'Создан локальный плейлист: $trimmed');
      if (ref.mounted) {
        state = state.copyWith(
          playlists: List<Playlist>.unmodifiable([created, ...state.playlists]),
        );
      }
      return created;
    } catch (error, stack) {
      logHub.error(
        'Playlist',
        'Ошибка создания плейлиста "$trimmed"',
        error: error,
        stackTrace: stack,
      );
      if (ref.mounted) {
        state = state.copyWith(
          errors: List<String>.unmodifiable([
            ...state.errors,
            'Не удалось создать плейлист "$trimmed": $error',
          ]),
        );
      }
      return null;
    }
  }

  static CachedTrack _mergeTrackForIsar(
    Track track,
    CachedTrack? existing,
  ) {
    final next = CachedTrack.fromEntity(track);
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
    return next;
  }

  /// Batch-adds [tracks] to a custom Isar playlist in a single write pass.
  Future<void> addTracksToPlaylist(
    Playlist playlist,
    List<Track> tracks,
  ) async {
    if (tracks.isEmpty) return;
    if (playlist.source != 'custom') {
      for (final t in tracks) {
        await addTrackToPlaylist(playlist, t);
      }
      return;
    }
    final logHub = ref.read(appLogHubProvider);
    try {
      final isar = await ref.read(isarServiceProvider.future);
      final toUpsert = <CachedTrack>[];
      for (final t in tracks) {
        final existingTrack = await isar.getTrack(t.source, t.sourceId);
        toUpsert.add(_mergeTrackForIsar(t, existingTrack));
      }
      await isar.upsertTracks(toUpsert);
      final key = 'custom:${playlist.id}';
      final existing = isar.getPlaylistByKeySync(key);
      if (existing == null) return;
      final nextKeys = List<String>.from(existing.trackKeys);
      final seen = nextKeys.toSet();
      String? firstCover = existing.coverUrl;
      for (final t in tracks) {
        if (seen.add(t.key)) {
          nextKeys.add(t.key);
        }
        firstCover ??= t.coverUrl;
      }
      existing
        ..trackKeys = nextKeys
        ..coverUrl = firstCover
        ..updatedAt = DateTime.now().toUtc();
      isar.upsertPlaylistSync(existing);

      logHub.info(
        'Playlist:custom',
        'Добавлено ${tracks.length} трек(ов) в "${playlist.name}" (${nextKeys.length} всего)',
      );
      if (!ref.mounted) return;
      final updatedList = [
        for (final pl in state.playlists)
          if (pl.source == 'custom' && pl.id == playlist.id)
            Playlist(
              id: pl.id,
              source: pl.source,
              name: pl.name,
              description: '${nextKeys.length} треков',
              coverUrl: pl.coverUrl ?? firstCover,
            )
          else
            pl,
      ];
      state = state.copyWith(
        playlists: List<Playlist>.unmodifiable(updatedList),
      );
      if (state.selectedPlaylist?.source == 'custom' &&
          state.selectedPlaylist?.id == playlist.id) {
        await openPlaylist(playlist);
      }
    } catch (error, stack) {
      logHub.error(
        'Playlist',
        'Ошибка пакетного добавления в "${playlist.name}"',
        error: error,
        stackTrace: stack,
      );
      if (ref.mounted) {
        state = state.copyWith(
          errors: List<String>.unmodifiable([
            ...state.errors,
            'Не удалось добавить в "${playlist.name}": $error',
          ]),
        );
      }
    }
  }

  /// Adds [track] to a custom Isar playlist or a user-owned Yandex Music playlist.
  Future<void> addTrackToPlaylist(Playlist playlist, Track track) async {
    final logHub = ref.read(appLogHubProvider);
    try {
      if (playlist.source == 'custom') {
        final isar = await ref.read(isarServiceProvider.future);
        final prevTrack = await isar.getTrack(track.source, track.sourceId);
        isar.upsertTrackSync(_mergeTrackForIsar(track, prevTrack));
        final key = 'custom:${playlist.id}';
        final existing = isar.getPlaylistByKeySync(key);
        if (existing == null) return;
        final nextKeys = List<String>.from(existing.trackKeys);
        if (!nextKeys.contains(track.key)) {
          nextKeys.add(track.key);
        }
        existing
          ..trackKeys = nextKeys
          ..coverUrl ??= track.coverUrl
          ..updatedAt = DateTime.now().toUtc();
        isar.upsertPlaylistSync(existing);

        logHub.info(
          'Playlist:custom',
          'Добавлен "${track.title}" в "${playlist.name}" (${nextKeys.length} треков)',
        );
        if (!ref.mounted) return;

        final updatedList = [
          for (final pl in state.playlists)
            if (pl.source == 'custom' && pl.id == playlist.id)
              Playlist(
                id: pl.id,
                source: pl.source,
                name: pl.name,
                description: '${nextKeys.length} треков',
                coverUrl: pl.coverUrl ?? track.coverUrl,
              )
            else
              pl,
        ];
        state = state.copyWith(
          playlists: List<Playlist>.unmodifiable(updatedList),
        );
        if (state.selectedPlaylist?.source == 'custom' &&
            state.selectedPlaylist?.id == playlist.id) {
          await openPlaylist(playlist);
        }
        return;
      }

      if (playlist.source == 'yandex' && track.source == 'yandex') {
        final runtime = await ref.read(kernelProvider.future);
        final ym = MusicSourceCatalog(runtime.context).findById('yandex');
        if (ym is YandexMusicSource) {
          await ym.addTrackToPlaylist(playlist.id, track);
          logHub.info(
            'Playlist:yandex',
            'Добавлен "${track.title}" в облачный плейлист "${playlist.name}"',
          );
          if (!ref.mounted) return;
          if (state.selectedPlaylist?.id == playlist.id) {
            await openPlaylist(playlist);
          }
        }
      }
    } catch (error, stack) {
      logHub.error(
        'Playlist',
        'Ошибка добавления "${track.title}" в "${playlist.name}"',
        error: error,
        stackTrace: stack,
      );
      if (ref.mounted) {
        state = state.copyWith(
          errors: List<String>.unmodifiable([
            ...state.errors,
            'Не удалось добавить в "${playlist.name}": $error',
          ]),
        );
      }
    }
  }

  /// Removes [track] from a custom local playlist.
  Future<void> removeTrackFromPlaylist(Playlist playlist, Track track) async {
    if (playlist.source != 'custom') return;
    final isar = await ref.read(isarServiceProvider.future);
    final existing = isar.getPlaylistByKeySync('custom:${playlist.id}');
    if (existing == null) return;
    final nextKeys = List<String>.from(existing.trackKeys)..remove(track.key);
    existing
      ..trackKeys = nextKeys
      ..updatedAt = DateTime.now().toUtc();
    isar.upsertPlaylistSync(existing);
    if (!ref.mounted) return;
    final updatedList = [
      for (final pl in state.playlists)
        if (pl.source == 'custom' && pl.id == playlist.id)
          Playlist(
            id: pl.id,
            source: pl.source,
            name: pl.name,
            description: '${nextKeys.length} треков',
            coverUrl: pl.coverUrl,
          )
        else
          pl,
    ];
    state = state.copyWith(playlists: List<Playlist>.unmodifiable(updatedList));
    if (state.selectedPlaylist?.source == 'custom' &&
        state.selectedPlaylist?.id == playlist.id) {
      await openPlaylist(playlist);
    }
  }

  /// Deletes a custom local playlist from Isar.
  Future<void> deletePlaylist(Playlist playlist) async {
    if (playlist.source != 'custom') return;
    final isar = await ref.read(isarServiceProvider.future);
    isar.deletePlaylistSync('custom:${playlist.id}');
    if (!ref.mounted) return;
    state = state.copyWith(
      playlists: List<Playlist>.unmodifiable(
        state.playlists.where(
          (p) => !(p.source == 'custom' && p.id == playlist.id),
        ),
      ),
      clearSelectedPlaylist: state.selectedPlaylist?.id == playlist.id,
    );
  }

  Future<void> openPlaylist(Playlist playlist) async {
    final openGen = ++_openPlaylistGen;
    if (playlist.source == 'smart') {
      state = state.copyWith(
        selectedPlaylist: playlist,
        isLoadingPlaylist: false,
      );
      return;
    }
    state = state.copyWith(selectedPlaylist: playlist, isLoadingPlaylist: true);
    try {
      if (playlist.source == 'custom') {
        final isar = await ref.read(isarServiceProvider.future);
        if (!ref.mounted || openGen != _openPlaylistGen) return;
        final rec = isar.getPlaylistByKeySync('custom:${playlist.id}');
        final tracks = rec == null
            ? const <Track>[]
            : isar
                  .getTracksByKeysSync(rec.trackKeys)
                  .map((c) => c.toEntity(validateLocalPath: true))
                  .toList();
        state = state.copyWith(
          selectedPlaylist: Playlist(
            id: playlist.id,
            source: 'custom',
            name: rec?.name ?? playlist.name,
            description: rec?.description ?? playlist.description,
            coverUrl: rec?.coverUrl ?? playlist.coverUrl,
            tracks: tracks,
          ),
          isLoadingPlaylist: false,
        );
        return;
      }

      final runtime = await ref.read(kernelProvider.future);
      if (!ref.mounted || openGen != _openPlaylistGen) return;
      final source = MusicSourceCatalog(runtime.context)
          .findById(playlist.source);
      if (source == null) {
        state = state.copyWith(isLoadingPlaylist: false);
        return;
      }
      final full = await source.getPlaylist(playlist.id);
      if (!ref.mounted || openGen != _openPlaylistGen) return;
      final offlineCache = await _readOfflineCache();
      if (!ref.mounted || openGen != _openPlaylistGen) return;
      final mergedTracks = List<Track>.unmodifiable(
        full.tracks.map((track) => _mergeOfflineTrack(track, offlineCache)),
      );
      ref
          .read(appLogHubProvider)
          .info(
            'Playlist:${playlist.source}',
            'Плейлист "${full.name}": загружено ${full.tracks.length} треков.',
          );
      state = state.copyWith(
        selectedPlaylist: Playlist(
          id: full.id,
          source: full.source,
          name: full.name,
          description: full.description,
          coverUrl: full.coverUrl,
          tracks: mergedTracks,
        ),
        isLoadingPlaylist: false,
      );
    } catch (error, stack) {
      if (!ref.mounted || openGen != _openPlaylistGen) return;
      ref
          .read(appLogHubProvider)
          .error(
            'Playlist:${playlist.source}',
            'Не удалось загрузить плейлист "${playlist.name}"',
            error: error,
            stackTrace: stack,
          );
      state = state.copyWith(
        isLoadingPlaylist: false,
        errors: List<String>.unmodifiable([
          ...state.errors,
          'Плейлист "${playlist.name}": $error',
        ]),
      );
    }
  }

  void closePlaylist() {
    _openPlaylistGen++;
    state = state.copyWith(
      clearSelectedPlaylist: true,
      isLoadingPlaylist: false,
    );
  }

  /// Plays the Wave queue immediately (loading it first if not loaded yet).
  Future<void> playWave() async {
    if (state.waveTracks.isEmpty && state.likedTracks.isEmpty) {
      await refreshFeed();
    }
    if (!ref.mounted) return;
    final tracks = state.waveTracks.isNotEmpty
        ? state.waveTracks
        : state.likedTracks;
    if (tracks.isEmpty) return;
    await ref
        .read(playerControllerProvider.notifier)
        .setQueueAndPlay(tracks, startIndex: 0);
  }

  Future<void> toggleLike(Track track) async {
    final nextLiked = !track.isLiked;
    Track patch(Track item) =>
        item.key == track.key ? item.copyWith(isLiked: nextLiked) : item;
    final nextLikedTracks = nextLiked
        ? (state.likedTracks.any((t) => t.key == track.key)
              ? state.likedTracks.map(patch).toList()
              : <Track>[track.copyWith(isLiked: true), ...state.likedTracks])
        : state.likedTracks.where((t) => t.key != track.key).toList();

    state = state.copyWith(
      waveTracks: List<Track>.unmodifiable(state.waveTracks.map(patch)),
      likedTracks: List<Track>.unmodifiable(nextLikedTracks),
      searchResults: List<Track>.unmodifiable(state.searchResults.map(patch)),
      selectedPlaylist: state.selectedPlaylist == null
          ? null
          : Playlist(
              id: state.selectedPlaylist!.id,
              source: state.selectedPlaylist!.source,
              name: state.selectedPlaylist!.name,
              description: state.selectedPlaylist!.description,
              coverUrl: state.selectedPlaylist!.coverUrl,
              tracks: state.selectedPlaylist!.tracks.map(patch).toList(),
            ),
    );

    try {
      final runtime = await ref.read(kernelProvider.future);
      final isar = await ref.read(isarServiceProvider.future);
      final result = await MusicRepository(
        context: runtime.context,
        isarService: isar,
      ).toggleLike(track, liked: nextLiked);
      if (!ref.mounted) return;
      if (result.remoteError != null) {
        ref
            .read(appLogHubProvider)
            .warning(
              'Likes:${track.source}',
              'Лайк сохранён локально, но API вернул ошибку: ${result.remoteError}',
            );
      }
    } catch (error, stack) {
      if (!ref.mounted) return;
      ref
          .read(appLogHubProvider)
          .error(
            'Likes',
            'Ошибка сохранения лайка',
            error: error,
            stackTrace: stack,
          );
    }
  }

  Future<void> downloadTrack(Track track) async {
    if (state.downloadingTrackKeys.contains(track.key)) return;
    if (OfflineCachePolicy.isValidAudioFile(track.localPath)) return;
    state = state.copyWith(
      downloadingTrackKeys: {...state.downloadingTrackKeys, track.key},
    );
    try {
      final runtime = await ref.read(kernelProvider.future);
      final isar = await ref.read(isarServiceProvider.future);
      final cacheDir = await ref.read(cacheDirectoryProvider.future);
      final cached = await DownloadTrackUseCase(
        context: runtime.context,
        isarService: isar,
        cacheDirectory: cacheDir,
      ).execute(track);

      if (!ref.mounted) return;
      Track patch(Track item) => item.key == track.key ? cached : item;
      state = state.copyWith(
        waveTracks: List<Track>.unmodifiable(state.waveTracks.map(patch)),
        likedTracks: List<Track>.unmodifiable(state.likedTracks.map(patch)),
        searchResults: List<Track>.unmodifiable(state.searchResults.map(patch)),
        selectedPlaylist: state.selectedPlaylist == null
            ? null
            : Playlist(
                id: state.selectedPlaylist!.id,
                source: state.selectedPlaylist!.source,
                name: state.selectedPlaylist!.name,
                description: state.selectedPlaylist!.description,
                coverUrl: state.selectedPlaylist!.coverUrl,
                tracks: state.selectedPlaylist!.tracks.map(patch).toList(),
              ),
      );
      ref
          .read(appLogHubProvider)
          .info(
            'Cache',
            'Трек скачан оффлайн: ${cached.artist} — ${cached.title}'
                '${cached.bpm != null ? ' (${cached.bpm!.round()} BPM)' : ''}',
          );
    } catch (error, stack) {
      ref
          .read(appLogHubProvider)
          .error(
            'Cache',
            'Ошибка скачивания "${track.title}"',
            error: error,
            stackTrace: stack,
          );
    } finally {
      if (ref.mounted) {
        final next = Set<String>.from(state.downloadingTrackKeys)
          ..remove(track.key);
        state = state.copyWith(downloadingTrackKeys: next);
      }
    }
  }
}

final waveFeedControllerProvider =
    NotifierProvider<WaveFeedController, WaveFeedState>(WaveFeedController.new);
