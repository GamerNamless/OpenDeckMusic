import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_integration_streamer_overlay/integration_streamer_overlay.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

import '../../core/audio/equalizer_plugin.dart';
import '../../core/di/database_provider.dart';
import '../../core/di/kernel_provider.dart';
import '../../core/logging/app_logger.dart';
import '../../core/system/background_mode.dart';
import '../../core/system/listening_stats_plugin.dart';
import '../../data/repositories/queue_repository.dart';
import '../../domain/audio/offline_cache_policy.dart';
import '../../domain/usecases/download_track.dart';
import 'playback_session.dart';

export 'playback_session.dart' show PlaybackRepeatMode;

@immutable
class PlayerUiState {
  const PlayerUiState({
    this.queue = const <Track>[],
    this.currentIndex = -1,
    this.status = PlaybackStatus.idle,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.spectrum = const <double>[],
    this.volume = 1.0,
    this.isMuted = false,
    this.speed = 1.0,
    this.isShuffleEnabled = false,
    this.repeatMode = PlaybackRepeatMode.off,
    this.sleepTimerRemaining,
    this.sleepAfterCurrentTrack = false,
    this.isLoadingQueue = false,
    this.isDownloadingCurrent = false,
    this.errorMessage,
  });

  final List<Track> queue;
  final int currentIndex;
  final PlaybackStatus status;
  final Duration position;
  final Duration duration;
  final List<double> spectrum;
  final double volume;
  final bool isMuted;
  final double speed;
  final bool isShuffleEnabled;
  final PlaybackRepeatMode repeatMode;
  final Duration? sleepTimerRemaining;
  final bool sleepAfterCurrentTrack;
  final bool isLoadingQueue;
  final bool isDownloadingCurrent;
  final String? errorMessage;

  Track? get currentTrack => currentIndex >= 0 && currentIndex < queue.length
      ? queue[currentIndex]
      : null;

  bool get isPlaying => status == PlaybackStatus.playing;
  bool get isBuffering =>
      status == PlaybackStatus.loading || status == PlaybackStatus.buffering;
  bool get hasTrack => currentTrack != null;
  bool get canSkipNext =>
      queue.isNotEmpty &&
      (currentIndex + 1 < queue.length ||
          repeatMode == PlaybackRepeatMode.all ||
          (isShuffleEnabled && queue.length > 1));
  bool get canSkipPrevious =>
      queue.isNotEmpty &&
      (currentIndex > 0 ||
          repeatMode == PlaybackRepeatMode.all ||
          position > const Duration(seconds: 3));

  double get progress {
    if (duration.inMilliseconds <= 0) return 0.0;
    return (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  }

  PlayerUiState copyWith({
    List<Track>? queue,
    int? currentIndex,
    PlaybackStatus? status,
    Duration? position,
    Duration? duration,
    List<double>? spectrum,
    double? volume,
    bool? isMuted,
    double? speed,
    bool? isShuffleEnabled,
    PlaybackRepeatMode? repeatMode,
    Duration? sleepTimerRemaining,
    bool clearSleepTimer = false,
    bool? sleepAfterCurrentTrack,
    bool? isLoadingQueue,
    bool? isDownloadingCurrent,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PlayerUiState(
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      status: status ?? this.status,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      spectrum: spectrum ?? this.spectrum,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      speed: speed ?? this.speed,
      isShuffleEnabled: isShuffleEnabled ?? this.isShuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      sleepTimerRemaining: clearSleepTimer
          ? null
          : (sleepTimerRemaining ?? this.sleepTimerRemaining),
      sleepAfterCurrentTrack:
          sleepAfterCurrentTrack ?? this.sleepAfterCurrentTrack,
      isLoadingQueue: isLoadingQueue ?? this.isLoadingQueue,
      isDownloadingCurrent: isDownloadingCurrent ?? this.isDownloadingCurrent,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Coordinates [PlayerService], [QueueRepository], and 60 FPS Rust FFT frames
/// from `dsp:visualizer` (`VisualizerDspService`).
class PlayerController extends Notifier<PlayerUiState> {
  static const int _fftBands = 32;
  static const Duration _prefetchTtl = Duration(minutes: 8);

  StreamSubscription<PlayerSnapshot>? _playerSub;
  PlayerService? _boundPlayer;
  Timer? _sleepTimer;
  int _playRequestId = 0;
  int _handledCompletedRequestId = -1;
  int _statsRecordedRequestId = -1;
  int _statsLastReportedSec = 0;
  bool _awaitingNewTrackPlayback = false;
  String? _prefetchedTrackKey;
  PlaybackSource? _prefetchedSource;
  DateTime? _prefetchedAt;
  String? _prefetchInFlightKey;
  final List<int> _backHistory = <int>[];
  final List<int> _forwardHistory = <int>[];
  DateTime? _lastOverlayPushAt;
  String? _lastOverlayTrackKey;
  bool? _lastOverlayPlaying;
  double _lastNonZeroVolume = 1.0;
  final math.Random _rng = math.Random();
  final List<double> _smoothedBands = List<double>.filled(_fftBands, 0.0);
  PlaybackSessionStore? _sessionStore;
  bool _sessionRestoreStarted = false;
  bool _sessionPersistenceEnabled = false;
  bool _applyingRestoredSession = false;

  @override
  PlayerUiState build() {
    ref.onDispose(_cleanup);
    _sessionStore = ref.read(playbackSessionStoreProvider);
    listenSelf(_handleSessionStateChanged);

    // Listen to the kernel instead of watching it. Hot-reloading a plugin or
    // toggling an ad filter updates kernelProvider, and that must not rebuild
    // this notifier with an empty queue while music is playing.
    final ctx = ref.read(kernelProvider).value?.context;
    if (ctx != null) _handleKernelReady(ctx, duringBuild: true);
    ref.listen(kernelProvider, (_, next) {
      final nextCtx = next.value?.context;
      if (nextCtx != null) _handleKernelReady(nextCtx);
    });

    ref.read(backgroundModeProvider.notifier).bindTrayActionHandler((action) {
      if (action == 'togglePlayPause') {
        unawaited(togglePlayPause());
      } else if (action == 'pause') {
        if (state.isPlaying) unawaited(togglePlayPause());
      } else if (action == 'skipNext') {
        unawaited(skipNext());
      } else if (action == 'skipPrevious') {
        unawaited(skipPrevious());
      } else if (action == 'toggleMute') {
        unawaited(toggleMute());
      }
    });

    return PlayerUiState(
      spectrum: List<double>.unmodifiable(List<double>.filled(_fftBands, 0.0)),
    );
  }

  void _handleKernelReady(AppContext ctx, {bool duringBuild = false}) {
    _bindPlayerFromContext(ctx);
    // `state` is not readable until build() returns. Fresh handlers start with
    // shuffle/repeat off anyway, and a restored session syncs right below.
    if (!duringBuild) _syncMediaControlModes();
    unawaited(_restoreSession());
  }

  void _bindPlayerFromContext(AppContext ctx) {
    final player = ctx.tryGet<PlayerService>(PlayerService.serviceName);
    if (player == null) {
      if (_boundPlayer != null) {
        unawaited(_playerSub?.cancel());
        _playerSub = null;
        _boundPlayer = null;
      }
      return;
    }
    if (identical(player, _boundPlayer)) return;

    _playerSub?.cancel();
    _boundPlayer = player;
    player.setSkipCallbacks(
      onSkipNext: skipNext,
      onSkipPrevious: skipPrevious,
      onToggleShuffle: () async => toggleShuffle(),
      onCycleRepeat: () async => cycleRepeatMode(),
    );

    _playerSub = player.onStateChanged.listen(_handlePlayerSnapshot);
  }

  void _syncMediaControlModes() {
    _boundPlayer?.syncMediaControlModes(
      shuffleEnabled: state.isShuffleEnabled,
      repeatMode: switch (state.repeatMode) {
        PlaybackRepeatMode.off => MediaControlRepeatMode.off,
        PlaybackRepeatMode.all => MediaControlRepeatMode.all,
        PlaybackRepeatMode.one => MediaControlRepeatMode.one,
      },
    );
  }

  void _handleSessionStateChanged(PlayerUiState? previous, PlayerUiState next) {
    if (previous == null ||
        !_sessionPersistenceEnabled ||
        _applyingRestoredSession ||
        next.queue.isEmpty) {
      return;
    }
    final changed =
        !identical(previous.queue, next.queue) ||
        previous.currentIndex != next.currentIndex ||
        previous.volume != next.volume ||
        previous.isMuted != next.isMuted ||
        previous.speed != next.speed ||
        previous.isShuffleEnabled != next.isShuffleEnabled ||
        previous.repeatMode != next.repeatMode;
    if (changed) _persistSession(next);
  }

  void _persistSession(PlayerUiState snapshot) {
    final store = _sessionStore;
    if (store == null || snapshot.queue.isEmpty) return;
    final session = PlaybackSession(
      queue: List<Track>.unmodifiable(snapshot.queue),
      currentIndex: snapshot.currentIndex < 0 ? 0 : snapshot.currentIndex,
      volume: snapshot.volume,
      isMuted: snapshot.isMuted,
      speed: snapshot.speed,
      isShuffleEnabled: snapshot.isShuffleEnabled,
      repeatMode: snapshot.repeatMode,
    );
    unawaited(
      store.save(session).catchError((Object error, StackTrace _) {
        AppLogHub.instance.warning(
          'Player',
          'Не удалось сохранить очередь плеера на диск',
          error: error,
        );
      }),
    );
  }

  Future<void> _restoreSession() async {
    if (_sessionRestoreStarted) return;
    _sessionRestoreStarted = true;
    final store = _sessionStore;
    if (store == null) {
      _sessionPersistenceEnabled = true;
      return;
    }

    var restored = false;
    try {
      final saved = await store.load();
      if (!ref.mounted) return;
      // Do not overwrite a queue the user has already started building while
      // the small session file was being read.
      if (saved != null && saved.queue.isNotEmpty && state.queue.isEmpty) {
        _applyingRestoredSession = true;
        restored = true;
        final track = saved.queue[saved.currentIndex];
        state = state.copyWith(
          queue: saved.queue,
          currentIndex: saved.currentIndex,
          volume: saved.volume,
          isMuted: saved.isMuted,
          speed: saved.speed,
          isShuffleEnabled: saved.isShuffleEnabled,
          repeatMode: saved.repeatMode,
          position: Duration.zero,
          duration: Duration(milliseconds: track.durationMs ?? 0),
          clearError: true,
        );
        _syncMediaControlModes();
        AppLogHub.instance.info(
          'Player',
          'Восстановлена прошлая очередь: ${saved.queue.length} трек(ов).',
        );
      }
    } catch (error) {
      AppLogHub.instance.warning(
        'Player',
        'Не удалось восстановить прошлую очередь',
        error: error,
      );
    } finally {
      _applyingRestoredSession = false;
      _sessionPersistenceEnabled = true;
      if (ref.mounted && !restored && state.queue.isNotEmpty) {
        _persistSession(state);
      }
    }
  }

  void _handlePlayerSnapshot(PlayerSnapshot snapshot) {
    if (!ref.mounted) return;
    // Ignore stale snapshots emitted for the previous track while transitioning.
    if (_awaitingNewTrackPlayback &&
        snapshot.currentTrack != null &&
        state.currentTrack != null &&
        snapshot.currentTrack!.key != state.currentTrack!.key) {
      return;
    }

    final previousStatus = state.status;
    final previousError = state.errorMessage;
    final resolvedDuration = snapshot.duration > Duration.zero
        ? snapshot.duration
        : state.duration;

    // Clear the transition guard once the new track has actually started loading/playing
    if (_awaitingNewTrackPlayback &&
        (snapshot.status == PlaybackStatus.playing ||
            snapshot.status == PlaybackStatus.loading ||
            snapshot.status == PlaybackStatus.buffering)) {
      _awaitingNewTrackPlayback = false;
    }

    state = state.copyWith(
      status: snapshot.status,
      position: snapshot.position,
      duration: resolvedDuration,
      errorMessage: snapshot.errorMessage,
      clearError:
          snapshot.errorMessage == null &&
          snapshot.status != PlaybackStatus.error,
    );

    _pushToStreamerOverlay();

    // Record local listening stats once user listens >= 15s (or >= 50% of short
    // tracks), then accumulate delta seconds without double-counting plays.
    final activeTrack = state.currentTrack;
    if (activeTrack != null && state.isPlaying) {
      final posSec = snapshot.position.inSeconds;
      final durSec = resolvedDuration.inSeconds;
      final threshold = durSec > 0 && durSec < 30 ? (durSec / 2).ceil() : 15;
      if (posSec >= threshold) {
        final statsService = ref
            .read(kernelProvider)
            .value
            ?.context
            .tryGet<ListeningStatsService>(ListeningStatsService.serviceName);
        if (statsService != null) {
          if (_statsRecordedRequestId != _playRequestId) {
            _statsRecordedRequestId = _playRequestId;
            _statsLastReportedSec = posSec;
            unawaited(
              statsService.recordPlay(
                activeTrack,
                listenedSeconds: posSec,
                playSessionId: _playRequestId,
              ),
            );
          } else if (posSec > _statsLastReportedSec) {
            final delta = posSec - _statsLastReportedSec;
            _statsLastReportedSec = posSec;
            if (delta <= 15) {
              unawaited(statsService.addListeningSeconds(delta));
            }
          } else if (posSec < _statsLastReportedSec) {
            _statsLastReportedSec = posSec;
          }
        }
      }
      // Prefetch the next track when >= 70% done or <= 20s remain.
      if (durSec >= 30 &&
          (posSec >= (durSec * 0.7).floor() || durSec - posSec <= 20)) {
        _prefetchNextTrackIfNeeded();
      }
    }

    if (snapshot.errorMessage != null &&
        snapshot.errorMessage != previousError) {
      ref.read(appLogHubProvider).error('Player', snapshot.errorMessage!);
    }

    if (snapshot.status == PlaybackStatus.completed &&
        previousStatus != PlaybackStatus.completed &&
        !_awaitingNewTrackPlayback &&
        _handledCompletedRequestId != _playRequestId) {
      _handledCompletedRequestId = _playRequestId;
      if (state.sleepAfterCurrentTrack) {
        state = state.copyWith(sleepAfterCurrentTrack: false);
        unawaited(_boundPlayer?.pause());
        ref
            .read(appLogHubProvider)
            .info(
              'Player',
              'Таймер сна: воспроизведение остановлено после окончания трека.',
            );
      } else if (state.repeatMode == PlaybackRepeatMode.one && state.hasTrack) {
        unawaited(playAt(state.currentIndex, recordHistory: false));
      } else if (_forwardHistory.isNotEmpty || state.canSkipNext) {
        unawaited(skipNext());
      }
    }
  }

  void _pushToStreamerOverlay({bool force = false}) {
    final track = state.currentTrack;
    final now = DateTime.now();
    final trackChanged = track?.key != _lastOverlayTrackKey;
    final playChanged = state.isPlaying != _lastOverlayPlaying;
    final elapsedOk =
        _lastOverlayPushAt == null ||
        now.difference(_lastOverlayPushAt!).inMilliseconds >= 900;

    if (!force && !trackChanged && !playChanged && !elapsedOk) return;
    _lastOverlayTrackKey = track?.key;
    _lastOverlayPlaying = state.isPlaying;
    _lastOverlayPushAt = now;

    // Always update Windows System Tray mini-player & tooltip regardless of
    // whether `integration:streamer_overlay` is mounted!
    if (trackChanged) {
      final tip = track != null
          ? 'OpenDeck Music — ${track.artist} - ${track.title}'
          : 'OpenDeck Music';
      unawaited(
        ref.read(backgroundModeProvider.notifier).updateTrayTooltip(tip),
      );
    }
    unawaited(
      ref
          .read(backgroundModeProvider.notifier)
          .updateTrayMiniPlayer(
            title: track?.title ?? 'OpenDeck Music',
            artist: track?.artist ?? 'Плеер не активен',
            source: track?.source ?? '',
            isPlaying: state.isPlaying,
            isMuted: state.isMuted,
            progress: state.progress,
            positionMs: state.position.inMilliseconds,
            durationMs: state.duration.inMilliseconds,
          ),
    );

    final ctx = ref.read(kernelProvider).value?.context;
    final overlay = ctx?.tryGet<StreamerOverlayService>(
      StreamerOverlayService.serviceName,
    );
    if (overlay != null) {
      overlay.updatePlayback(
        track: track,
        isPlaying: state.isPlaying,
        position: state.position,
        duration: state.duration,
      );
    }
    final discord = ctx?.tryGet<Object>('integration:discord_rpc');
    if (discord != null) {
      ctx?.emit('player:state_changed', <String, Object?>{
        'title': track?.title ?? '',
        'artist': track?.artist ?? '',
        'album': track?.album ?? '',
        'isPlaying': state.isPlaying,
        'positionMs': state.position.inMilliseconds,
        'durationMs': state.duration.inMilliseconds,
      });
    }
  }

  Future<AppContext?> _ensureContext() async {
    final runtime = await ref.read(kernelProvider.future);
    _bindPlayerFromContext(runtime.context);
    return runtime.context;
  }

  void _clearPrefetch() {
    _prefetchedTrackKey = null;
    _prefetchedSource = null;
    _prefetchedAt = null;
  }

  /// Loads a fresh round-robin queue from all authenticated [MusicSource] plugins.
  Future<void> loadInfiniteMix({int count = 100, bool autoPlay = false}) async {
    state = state.copyWith(isLoadingQueue: true, clearError: true);
    try {
      final ctx = await _ensureContext();
      if (!ref.mounted) return;
      if (ctx == null) {
        state = state.copyWith(isLoadingQueue: false);
        return;
      }

      final sourceErrors = <String>[];
      final tracks = await QueueRepository(ctx)
          .infiniteMix(
            maxTracks: count,
            onSourceError: (sourceId, error, stack) {
              if (!ref.mounted) return;
              ref
                  .read(appLogHubProvider)
                  .error(
                    'Source:$sourceId',
                    'Ошибка загрузки рекомендаций',
                    error: error,
                    stackTrace: stack,
                  );
              sourceErrors.add('$sourceId: $error');
            },
          )
          .toList();
      if (!ref.mounted) return;
      if (tracks.isEmpty) {
        final detail = sourceErrors.isNotEmpty
            ? 'Источники вернули ошибку: ${sourceErrors.join(' | ')}'
            : 'Нет подключённых источников с рекомендациями. Подключите сервис в настройках.';
        state = state.copyWith(isLoadingQueue: false, errorMessage: detail);
        return;
      }

      // The queue is replaced, so indexes from the old queue are meaningless.
      // Clear navigation history and keep a valid index (prefer the track that
      // is already selected if it exists in the freshly loaded mix).
      final currentKey = state.currentTrack?.key;
      final preservedIndex = currentKey == null
          ? -1
          : tracks.indexWhere((track) => track.key == currentKey);
      final nextIndex = autoPlay
          ? 0
          : (preservedIndex >= 0 ? preservedIndex : 0);
      _backHistory.clear();
      _forwardHistory.clear();
      _clearPrefetch();
      state = state.copyWith(
        queue: List<Track>.unmodifiable(tracks),
        currentIndex: nextIndex.clamp(0, tracks.length - 1),
        isLoadingQueue: false,
        clearError: true,
      );
      if (autoPlay) {
        await playAt(0);
      }
    } catch (error, stack) {
      if (!ref.mounted) return;
      ref
          .read(appLogHubProvider)
          .error(
            'Queue',
            'Ошибка загрузки потока',
            error: error,
            stackTrace: stack,
          );
      state = state.copyWith(
        isLoadingQueue: false,
        errorMessage: 'Ошибка загрузки потока: $error',
      );
    }
  }

  /// Replaces the queue with [tracks] and starts playback at [startIndex].
  Future<void> setQueueAndPlay(List<Track> tracks, {int startIndex = 0}) async {
    if (tracks.isEmpty) return;
    _backHistory.clear();
    _forwardHistory.clear();
    _clearPrefetch();
    final clampedIndex = startIndex.clamp(0, tracks.length - 1);
    state = state.copyWith(
      queue: List<Track>.unmodifiable(tracks),
      currentIndex: clampedIndex,
      clearError: true,
    );
    await playAt(clampedIndex, recordHistory: false);
  }

  /// Reorders tracks in the live queue via drag-and-drop while keeping
  /// [currentIndex] and back/forward history pointed at the exact same tracks.
  ///
  /// When [adjustForRemoval] is `false` (used by Flutter's `onReorderItem`),
  /// [newIndex] is already the final target slot index.
  void reorderQueue(
    int oldIndex,
    int newIndex, {
    bool adjustForRemoval = true,
  }) {
    if (state.queue.isEmpty) return;
    if (oldIndex < 0 || oldIndex >= state.queue.length) return;
    var targetIndex = newIndex;
    if (adjustForRemoval && targetIndex > oldIndex) targetIndex -= 1;
    targetIndex = targetIndex.clamp(0, state.queue.length - 1);
    if (oldIndex == targetIndex) return;

    final updated = List<Track>.from(state.queue);
    final moved = updated.removeAt(oldIndex);
    updated.insert(targetIndex, moved);

    int remapIndex(int idx) {
      if (idx == oldIndex) return targetIndex;
      if (oldIndex < idx && targetIndex >= idx) return idx - 1;
      if (oldIndex > idx && targetIndex <= idx) return idx + 1;
      return idx;
    }

    for (var i = 0; i < _backHistory.length; i++) {
      _backHistory[i] = remapIndex(_backHistory[i]);
    }
    for (var i = 0; i < _forwardHistory.length; i++) {
      _forwardHistory[i] = remapIndex(_forwardHistory[i]);
    }

    _clearPrefetch();
    state = state.copyWith(
      queue: List<Track>.unmodifiable(updated),
      currentIndex: state.currentIndex >= 0
          ? remapIndex(state.currentIndex)
          : state.currentIndex,
    );
  }

  /// Removes the track at [index] from the queue while keeping history and
  /// [currentIndex] consistent.
  void removeFromQueue(int index) {
    if (index < 0 || index >= state.queue.length) return;
    final removedActive = state.currentIndex == index;
    final wasPlayingOrBuffering = state.isPlaying || state.isBuffering;
    final updated = List<Track>.from(state.queue)..removeAt(index);
    _clearPrefetch();
    if (updated.isEmpty) {
      _backHistory.clear();
      _forwardHistory.clear();
      unawaited(_boundPlayer?.stop());
      state = state.copyWith(
        queue: const <Track>[],
        currentIndex: -1,
        status: PlaybackStatus.idle,
        position: Duration.zero,
        duration: Duration.zero,
        clearError: true,
      );
      _pushToStreamerOverlay(force: true);
      return;
    }

    int remap(int i) => i > index ? i - 1 : i;
    _backHistory
      ..removeWhere((i) => i == index)
      ..setAll(0, _backHistory.map(remap));
    _forwardHistory
      ..removeWhere((i) => i == index)
      ..setAll(0, _forwardHistory.map(remap));

    final nextCurrent = switch (state.currentIndex) {
      final c when c < 0 => -1,
      final c when c == index => c.clamp(0, updated.length - 1),
      final c when c > index => c - 1,
      final c => c,
    };

    state = state.copyWith(
      queue: List<Track>.unmodifiable(updated),
      currentIndex: nextCurrent,
      status: removedActive && !wasPlayingOrBuffering
          ? PlaybackStatus.idle
          : state.status,
      position: removedActive ? Duration.zero : state.position,
      duration: removedActive && nextCurrent >= 0
          ? Duration(milliseconds: updated[nextCurrent].durationMs ?? 0)
          : state.duration,
    );
    if (removedActive) {
      if (wasPlayingOrBuffering && nextCurrent >= 0) {
        unawaited(playAt(nextCurrent, recordHistory: false));
      } else {
        unawaited(_boundPlayer?.stop());
        _pushToStreamerOverlay(force: true);
      }
    }
  }

  /// Stops playback and clears all queued tracks.
  Future<void> clearQueue() async {
    _backHistory.clear();
    _forwardHistory.clear();
    _clearPrefetch();
    await _boundPlayer?.stop();
    if (!ref.mounted) return;
    state = state.copyWith(
      queue: const <Track>[],
      currentIndex: -1,
      status: PlaybackStatus.idle,
      position: Duration.zero,
      duration: Duration.zero,
      clearError: true,
    );
    _pushToStreamerOverlay(force: true);
  }

  Future<void> playAt(int index, {bool recordHistory = true}) async {
    if (index < 0 || index >= state.queue.length) return;
    if (recordHistory &&
        state.currentIndex >= 0 &&
        state.currentIndex != index) {
      _backHistory.add(state.currentIndex);
      if (_backHistory.length > 64) _backHistory.removeAt(0);
      _forwardHistory.clear();
    }
    final wasPlaying = state.isPlaying;
    final reqId = ++_playRequestId;
    _statsRecordedRequestId = -1;
    _statsLastReportedSec = 0;
    _awaitingNewTrackPlayback = true;

    final ctx = await _ensureContext();
    if (!ref.mounted || reqId != _playRequestId) return;

    final player = _boundPlayer;
    if (ctx == null || player == null) {
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: 'Плагин плеера (player:audio_service) не смонтирован.',
      );
      return;
    }

    final track = state.queue[index];
    state = state.copyWith(
      currentIndex: index,
      status: PlaybackStatus.loading,
      position: Duration.zero,
      duration: Duration(milliseconds: track.durationMs ?? 0),
      clearError: true,
    );

    final logHub = ref.read(appLogHubProvider);
    logHub.info(
      'Player',
      'Запуск: ${track.artist} — ${track.title} [${track.source}]',
    );

    try {
      final playbackSource = await _resolveTrackSource(ctx, track);
      if (!ref.mounted || reqId != _playRequestId) return;

      if (playbackSource is UnavailablePlaybackSource) {
        logHub.error(
          'Player',
          'Поток недоступен для "${track.title}": ${playbackSource.reason}',
        );
      } else if (playbackSource is LocalFileSource) {
        logHub.info(
          'Player',
          'Воспроизведение локального файла: ${track.title}',
        );
      } else if (playbackSource is DirectStreamSource) {
        logHub.info(
          'Player',
          'Поток получен (${playbackSource.url.host}): ${track.title}',
        );
      }

      double liveTargetVol() => state.isMuted ? 0.0 : state.volume;
      final eqService = ctx.tryGet<EqualizerService>(EqualizerService.serviceName);
      final crossfadeSec = eqService?.state.value.crossfadeSeconds ?? 0;
      final shouldCrossfade = crossfadeSec > 0 && liveTargetVol() > 0.05;
      if (shouldCrossfade && wasPlaying) {
        const steps = 4;
        final stepMs = (crossfadeSec * 120).clamp(40, 220);
        for (var i = steps - 1; i >= 1; i--) {
          await player.setVolume(liveTargetVol() * (i / steps));
          await Future<void>.delayed(Duration(milliseconds: stepMs));
          if (!ref.mounted || reqId != _playRequestId) return;
        }
      }
      final startVol = (crossfadeSec > 0 && liveTargetVol() > 0.05)
          ? 0.05
          : liveTargetVol();
      await player.setVolume(startVol);
      await player.setSpeed(state.speed);
      if (eqService != null) {
        await eqService.applyToPlayer();
      }
      if (!ref.mounted || reqId != _playRequestId) return;

      await player.playTrack(track, playbackSource);
      if (!ref.mounted || reqId != _playRequestId) return;
      if (crossfadeSec > 0 && liveTargetVol() > 0.05) {
        const steps = 4;
        final stepMs = (crossfadeSec * 120).clamp(40, 220);
        for (var i = 1; i <= steps; i++) {
          await Future<void>.delayed(Duration(milliseconds: stepMs));
          if (!ref.mounted || reqId != _playRequestId) return;
          await player.setVolume(liveTargetVol() * (i / steps));
        }
      }
    } catch (error, stack) {
      if (!ref.mounted || reqId != _playRequestId) return;
      logHub.error(
        'Player',
        'Ошибка запуска "${track.title}"',
        error: error,
        stackTrace: stack,
      );
      state = state.copyWith(
        status: PlaybackStatus.error,
        errorMessage: 'Ошибка воспроизведения: $error',
      );
    }
  }

  Future<PlaybackSource> _resolveTrackSource(
    AppContext ctx,
    Track track,
  ) async {
    // 1. Offline-first: cached/local file wins when present AND genuinely audio
    // (auto-heals corrupt XML/HTML files saved by older builds).
    final localPath = track.localPath;
    if (OfflineCachePolicy.isValidAudioFile(localPath)) {
      return LocalFileSource(localPath!);
    }
    if (localPath != null && localPath.isNotEmpty) {
      // Self-heal corrupt XML/JSON cache file so playback recovers online.
      try {
        File(localPath).deleteSync();
      } catch (_) {}
      state = state.copyWith(
        queue: List<Track>.unmodifiable([
          for (var i = 0; i < state.queue.length; i++)
            if (i == state.currentIndex && state.queue[i].key == track.key)
              state.queue[i].copyWith(
                clearLocalPath: true,
                clearPlaybackSource: true,
              )
            else
              state.queue[i],
        ]),
      );
      ref
          .read(appLogHubProvider)
          .warning(
            'Cache',
            'Удалён повреждённый кэш-файл для "${track.title}", загружаю поток из сети.',
          );
    }

    // 1.5 Reuse prefetched PlaybackSource if still fresh (signed CDN URLs expire).
    if (_prefetchedTrackKey == track.key && _prefetchedSource != null) {
      final fresh =
          _prefetchedAt != null &&
          DateTime.now().difference(_prefetchedAt!) < _prefetchTtl;
      final cached = _prefetchedSource!;
      _clearPrefetch();
      if (fresh) return cached;
    }

    // 2. Determine primary playback source (pre-attached or resolved by plugin).
    PlaybackSource primary;
    if (track.playbackSource != null) {
      primary = track.playbackSource!;
    } else {
      final source = MusicSourceCatalog(ctx).findById(track.source);
      if (source == null) {
        return UnavailablePlaybackSource(
          'Источник "${track.source}" не подключён.',
        );
      }
      primary = await source.resolvePlayback(track.sourceId);
    }

    // 3. Cross-Source Full-Track Playback Bridge:
    // Spotify Free / Public Links provide 30s previews or Connect URIs rather
    // than direct full streams. When another direct-streaming source (Яндекс,
    // YouTube Music, локальные файлы) is connected, seamlessly resolve the full
    // track there and fall back to the 30s preview / Connect URI otherwise.
    if (primary is ExternalConnectSource ||
        primary is PreviewStreamSource ||
        (track.source == 'spotify' && primary is UnavailablePlaybackSource)) {
      final bridged = await _tryCrossSourceFullStream(ctx, track);
      if (bridged != null) {
        return bridged;
      }
    }

    return primary;
  }

  void _prefetchNextTrackIfNeeded() {
    if (state.isShuffleEnabled || state.repeatMode == PlaybackRepeatMode.one) {
      return;
    }
    final nextIdx = state.currentIndex + 1;
    if (nextIdx < 0 || nextIdx >= state.queue.length) return;
    final nextTrack = state.queue[nextIdx];
    if (_prefetchedTrackKey == nextTrack.key ||
        _prefetchInFlightKey == nextTrack.key ||
        OfflineCachePolicy.isValidAudioFile(nextTrack.localPath)) {
      return;
    }
    final ctx = ref.read(kernelProvider).value?.context;
    if (ctx == null) return;
    _prefetchInFlightKey = nextTrack.key;
    unawaited(
      _resolveTrackSource(ctx, nextTrack)
          .then((resolved) {
            if (!ref.mounted) return;
            if (resolved is DirectStreamSource || resolved is LocalFileSource) {
              _prefetchedTrackKey = nextTrack.key;
              _prefetchedSource = resolved;
              _prefetchedAt = DateTime.now();
            }
          })
          .catchError((Object _) {})
          .whenComplete(() {
            if (_prefetchInFlightKey == nextTrack.key) {
              _prefetchInFlightKey = null;
            }
          }),
    );
  }

  Future<PlaybackSource?> _tryCrossSourceFullStream(
    AppContext ctx,
    Track track,
  ) async {
    final query = '${track.artist} ${track.title}'.trim();
    if (query.isEmpty) return null;

    final catalog = MusicSourceCatalog(ctx);
    final connected = await catalog.authenticatedSources();
    final candidates = connected
        .where(
          (s) =>
              s.id != track.source &&
              (s.capabilities.contains(PluginCapability.directStream) ||
                  s.capabilities.contains(PluginCapability.localFiles)) &&
              s.capabilities.contains(PluginCapability.search),
        )
        .toList();

    // Prefer fast direct-stream providers in deterministic order.
    const priority = <String, int>{'yandex': 0, 'youtube': 1, 'local': 2};
    candidates.sort(
      (a, b) => (priority[a.id] ?? 9).compareTo(priority[b.id] ?? 9),
    );

    final logHub = ref.read(appLogHubProvider);
    final wantTitle = _normalizeMatchToken(track.title);
    final wantArtist = _normalizeMatchToken(track.artist);

    for (final alt in candidates) {
      try {
        final hits = await alt.search(query);
        if (hits.isEmpty) continue;

        Track best = hits.first;
        var bestScore = -1;
        for (final hit in hits.take(6)) {
          final tNorm = _normalizeMatchToken(hit.title);
          final aNorm = _normalizeMatchToken(hit.artist);
          var score = 0;
          if (tNorm == wantTitle) {
            score += 4;
          } else if (tNorm.contains(wantTitle) || wantTitle.contains(tNorm)) {
            score += 2;
          }
          if (wantArtist.isNotEmpty &&
              (aNorm.contains(wantArtist) || wantArtist.contains(aNorm))) {
            score += 3;
          }
          if (score > bestScore) {
            bestScore = score;
            best = hit;
          }
        }

        final resolved = await alt.resolvePlayback(best.sourceId);
        if (resolved is DirectStreamSource || resolved is LocalFileSource) {
          logHub.info(
            'Player',
            'Cross-source (${track.source} → ${alt.id}): найден полный поток "${best.artist} — ${best.title}"',
          );
          return resolved;
        }
      } catch (_) {
        // Isolate errors per fallback provider and try the next one.
      }
    }
    return null;
  }

  static String _normalizeMatchToken(String value) {
    return value
        .toLowerCase()
        .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'[^a-zа-яё0-9]+', unicode: true), ' ')
        .trim();
  }

  Future<void> togglePlayPause() async {
    final player = _boundPlayer;
    if (player == null) {
      await _ensureContext();
    }
    final active = _boundPlayer;
    if (active == null) return;

    if (state.isPlaying || state.isBuffering) {
      await active.pause();
    } else if (state.status == PlaybackStatus.paused) {
      await active.resume();
    } else if (state.hasTrack) {
      await playAt(state.currentIndex);
    } else if (state.queue.isNotEmpty) {
      await playAt(0);
    }
  }

  Future<void> seek(Duration position) async {
    final active = _boundPlayer;
    if (active == null) return;
    final clamped = state.duration > Duration.zero
        ? Duration(
            milliseconds: position.inMilliseconds.clamp(
              0,
              state.duration.inMilliseconds,
            ),
          )
        : position;
    state = state.copyWith(position: clamped);
    await active.seek(clamped);
  }

  Future<void> seekBy(Duration delta) {
    final targetMs = state.position.inMilliseconds + delta.inMilliseconds;
    final maxMs = state.duration.inMilliseconds > 0
        ? state.duration.inMilliseconds
        : targetMs.clamp(0, 36000000);
    return seek(Duration(milliseconds: targetMs.clamp(0, maxMs)));
  }

  Future<void> setSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.0);
    state = state.copyWith(speed: clamped);
    await _boundPlayer?.setSpeed(clamped);
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (duration == null || duration <= Duration.zero) {
      state = state.copyWith(
        clearSleepTimer: true,
        sleepAfterCurrentTrack: false,
      );
      return;
    }
    state = state.copyWith(
      sleepTimerRemaining: duration,
      sleepAfterCurrentTrack: false,
    );
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final remaining = state.sleepTimerRemaining;
      if (remaining == null) {
        timer.cancel();
        return;
      }
      final next = remaining - const Duration(seconds: 1);
      if (next <= Duration.zero) {
        timer.cancel();
        _sleepTimer = null;
        state = state.copyWith(clearSleepTimer: true);
        unawaited(_boundPlayer?.pause());
        ref
            .read(appLogHubProvider)
            .info(
              'Player',
              'Таймер сна завершён: воспроизведение поставлено на паузу.',
            );
      } else {
        state = state.copyWith(sleepTimerRemaining: next);
      }
    });
  }

  void setSleepAfterCurrentTrack(bool enabled) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    state = state.copyWith(
      clearSleepTimer: true,
      sleepAfterCurrentTrack: enabled,
    );
  }

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    if (clamped > 0.0) {
      _lastNonZeroVolume = clamped;
    }
    state = state.copyWith(volume: clamped, isMuted: clamped == 0.0);
    await _boundPlayer?.setVolume(clamped);
    if (ref.mounted) _pushToStreamerOverlay(force: true);
  }

  Future<void> toggleMute() async {
    if (state.isMuted || state.volume == 0.0) {
      final restored = _lastNonZeroVolume > 0.05 ? _lastNonZeroVolume : 0.8;
      await setVolume(restored);
    } else {
      _lastNonZeroVolume = state.volume;
      state = state.copyWith(volume: 0.0, isMuted: true);
      await _boundPlayer?.setVolume(0.0);
      if (ref.mounted) _pushToStreamerOverlay(force: true);
    }
  }

  void toggleShuffle() {
    state = state.copyWith(isShuffleEnabled: !state.isShuffleEnabled);
    _syncMediaControlModes();
  }

  void cycleRepeatMode() {
    final next = switch (state.repeatMode) {
      PlaybackRepeatMode.off => PlaybackRepeatMode.all,
      PlaybackRepeatMode.all => PlaybackRepeatMode.one,
      PlaybackRepeatMode.one => PlaybackRepeatMode.off,
    };
    state = state.copyWith(repeatMode: next);
    _syncMediaControlModes();
  }

  Future<void> skipNext() async {
    if (state.queue.isEmpty) return;

    // If the user previously stepped back 1..N tracks, always replay the exact
    // tracks they stepped back from in order instead of skipping forward!
    while (_forwardHistory.isNotEmpty) {
      final candidate = _forwardHistory.removeLast();
      if (candidate >= 0 &&
          candidate < state.queue.length &&
          candidate != state.currentIndex) {
        if (state.currentIndex >= 0) {
          _backHistory.add(state.currentIndex);
        }
        await playAt(candidate, recordHistory: false);
        return;
      }
    }

    if (state.isShuffleEnabled && state.queue.length > 1) {
      var nextIdx = _rng.nextInt(state.queue.length);
      if (nextIdx == state.currentIndex) {
        nextIdx = (nextIdx + 1) % state.queue.length;
      }
      await playAt(nextIdx);
      return;
    }

    if (state.currentIndex + 1 < state.queue.length) {
      await playAt(state.currentIndex + 1);
    } else if (state.repeatMode == PlaybackRepeatMode.all) {
      await playAt(0);
    }
  }

  Future<void> skipPrevious() async {
    if (state.position > const Duration(seconds: 3)) {
      await seek(Duration.zero);
      return;
    }

    // Check explicit back history first (preserves exact path in Shuffle too)
    while (_backHistory.isNotEmpty) {
      final prevIdx = _backHistory.removeLast();
      if (prevIdx >= 0 &&
          prevIdx < state.queue.length &&
          prevIdx != state.currentIndex) {
        if (state.currentIndex >= 0) {
          _forwardHistory.add(state.currentIndex);
        }
        await playAt(prevIdx, recordHistory: false);
        return;
      }
    }

    if (state.currentIndex > 0) {
      _forwardHistory.add(state.currentIndex);
      await playAt(state.currentIndex - 1, recordHistory: false);
    } else if (state.repeatMode == PlaybackRepeatMode.all &&
        state.queue.isNotEmpty) {
      _forwardHistory.add(state.currentIndex);
      await playAt(state.queue.length - 1, recordHistory: false);
    } else if (state.hasTrack) {
      await seek(Duration.zero);
    }
  }

  /// Downloads the active track to offline cache, analyzes BPM via Rust DSP,
  /// saves to Isar, and updates the active queue item with `localPath` + `bpm`.
  Future<void> downloadCurrentTrack() async {
    final track = state.currentTrack;
    if (track == null || state.isDownloadingCurrent) return;
    if (OfflineCachePolicy.isValidAudioFile(track.localPath)) return;

    state = state.copyWith(isDownloadingCurrent: true, clearError: true);
    try {
      final ctx = await _ensureContext();
      if (!ref.mounted) return;
      if (ctx == null) {
        state = state.copyWith(isDownloadingCurrent: false);
        return;
      }
      final isar = await ref.read(isarServiceProvider.future);
      final cacheDir = await ref.read(cacheDirectoryProvider.future);
      if (!ref.mounted) return;
      final useCase = DownloadTrackUseCase(
        context: ctx,
        isarService: isar,
        cacheDirectory: cacheDir,
      );

      final cached = await useCase.execute(track);
      if (!ref.mounted) return;
      final updatedQueue = [
        for (var i = 0; i < state.queue.length; i++)
          if (state.queue[i].key == track.key) cached else state.queue[i],
      ];
      state = state.copyWith(
        queue: List<Track>.unmodifiable(updatedQueue),
        isDownloadingCurrent: false,
        clearError: true,
      );
    } catch (error, stack) {
      if (!ref.mounted) return;
      ref
          .read(appLogHubProvider)
          .error(
            'Cache',
            'Ошибка скачивания "${track.title}"',
            error: error,
            stackTrace: stack,
          );
      state = state.copyWith(
        isDownloadingCurrent: false,
        errorMessage: '$error',
      );
    }
  }

  /// Toggles like flag on the current track in queue state and dispatches to
  /// its originating [MusicSource] plugin when authenticated.
  Future<void> toggleCurrentLike() async {
    final track = state.currentTrack;
    if (track == null) return;
    final nextLiked = !track.isLiked;

    final updatedQueue = [
      for (var i = 0; i < state.queue.length; i++)
        if (i == state.currentIndex)
          state.queue[i].copyWith(isLiked: nextLiked)
        else
          state.queue[i],
    ];
    state = state.copyWith(queue: List<Track>.unmodifiable(updatedQueue));

    final ctx = ref.read(kernelProvider).value?.context;
    if (ctx == null) return;
    final source = MusicSourceCatalog(ctx).findById(track.source);
    if (source != null) {
      try {
        if (await source.isAuthenticated()) {
          await source.toggleLike(track.sourceId, liked: nextLiked);
        }
      } catch (_) {
        // Offline / transient network errors do not revert UI responsiveness.
      }
    }
  }

  /// Returns a static zeroed spectrum list (beat visualizer removed globally).
  List<double> sampleFftFrame() => List<double>.unmodifiable(_smoothedBands);

  void _cleanup() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _playerSub?.cancel();
    _playerSub = null;
    _boundPlayer?.setSkipCallbacks();
    _boundPlayer = null;
    final store = _sessionStore;
    _sessionStore = null;
    _sessionPersistenceEnabled = false;
    if (store != null) {
      unawaited(store.flush().catchError((Object _) {}));
    }
  }
}

final playerControllerProvider =
    NotifierProvider<PlayerController, PlayerUiState>(PlayerController.new);
