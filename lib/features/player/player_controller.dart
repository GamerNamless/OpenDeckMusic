import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_dsp_engine/audio_engine.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_integration_streamer_overlay/integration_streamer_overlay.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

import '../../core/di/database_provider.dart';
import '../../core/di/kernel_provider.dart';
import '../../core/logging/app_logger.dart';
import '../../data/repositories/queue_repository.dart';
import '../../domain/usecases/download_track.dart';

enum PlaybackRepeatMode { off, all, one }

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

  Track? get currentTrack =>
      currentIndex >= 0 && currentIndex < queue.length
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
      (currentIndex > 0 || repeatMode == PlaybackRepeatMode.all || position > const Duration(seconds: 3));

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
  static const int _fftFrameSamples = 1024;

  StreamSubscription<PlayerSnapshot>? _playerSub;
  PlayerService? _boundPlayer;
  Timer? _fftTimer;
  Timer? _sleepTimer;
  int _playRequestId = 0;
  DateTime? _lastOverlayPushAt;
  String? _lastOverlayTrackKey;
  bool? _lastOverlayPlaying;
  double _lastNonZeroVolume = 1.0;
  double _phaseSeconds = 0.0;
  final math.Random _rng = math.Random();
  List<double> _smoothedBands = List<double>.filled(_fftBands, 0.0);
  final Float32List _excitationBuffer = Float32List(_fftFrameSamples);

  @override
  PlayerUiState build() {
    ref.onDispose(_cleanup);

    final kernelAsync = ref.watch(kernelProvider);
    final ctx = kernelAsync.value?.context;
    if (ctx != null) {
      _bindPlayerFromContext(ctx);
    }

    return PlayerUiState(
      spectrum: List<double>.unmodifiable(List<double>.filled(_fftBands, 0.0)),
    );
  }

  void _bindPlayerFromContext(AppContext ctx) {
    final player = ctx.tryGet<PlayerService>(PlayerService.serviceName);
    if (player == null || identical(player, _boundPlayer)) return;

    _playerSub?.cancel();
    _boundPlayer = player;
    player.setSkipCallbacks(
      onSkipNext: skipNext,
      onSkipPrevious: skipPrevious,
    );

    _playerSub = player.onStateChanged.listen(_handlePlayerSnapshot);
  }

  void _handlePlayerSnapshot(PlayerSnapshot snapshot) {
    final previousStatus = state.status;
    final resolvedDuration = snapshot.duration > Duration.zero
        ? snapshot.duration
        : state.duration;

    state = state.copyWith(
      status: snapshot.status,
      position: snapshot.position,
      duration: resolvedDuration,
      errorMessage: snapshot.errorMessage,
      clearError: snapshot.errorMessage == null &&
          snapshot.status != PlaybackStatus.error,
    );

    _pushToStreamerOverlay();

    if (snapshot.errorMessage != null &&
        snapshot.errorMessage != state.errorMessage) {
      ref.read(appLogHubProvider).error('Player', snapshot.errorMessage!);
    }

    if (snapshot.isPlaying) {
      _startFftLoop();
    } else {
      _stopFftLoop(clearBars: snapshot.status == PlaybackStatus.idle);
    }

    if (snapshot.status == PlaybackStatus.completed &&
        previousStatus != PlaybackStatus.completed) {
      if (state.sleepAfterCurrentTrack) {
        state = state.copyWith(sleepAfterCurrentTrack: false);
        unawaited(_boundPlayer?.pause());
        ref.read(appLogHubProvider).info(
          'Player',
          'Таймер сна: воспроизведение остановлено после окончания трека.',
        );
      } else if (state.repeatMode == PlaybackRepeatMode.one && state.hasTrack) {
        unawaited(playAt(state.currentIndex));
      } else if (state.canSkipNext) {
        unawaited(skipNext());
      }
    }
  }

  void _pushToStreamerOverlay({bool force = false}) {
    final ctx = ref.read(kernelProvider).value?.context;
    final overlay = ctx?.tryGet<StreamerOverlayService>(
      StreamerOverlayService.serviceName,
    );
    if (overlay == null) return;

    final track = state.currentTrack;
    final now = DateTime.now();
    final trackChanged = track?.key != _lastOverlayTrackKey;
    final playChanged = state.isPlaying != _lastOverlayPlaying;
    final elapsedOk = _lastOverlayPushAt == null ||
        now.difference(_lastOverlayPushAt!).inMilliseconds >= 900;

    if (!force && !trackChanged && !playChanged && !elapsedOk) return;
    _lastOverlayTrackKey = track?.key;
    _lastOverlayPlaying = state.isPlaying;
    _lastOverlayPushAt = now;

    overlay.updatePlayback(
      track: track,
      isPlaying: state.isPlaying,
      position: state.position,
      duration: state.duration,
    );
  }

  Future<AppContext?> _ensureContext() async {
    final runtime = await ref.read(kernelProvider.future);
    _bindPlayerFromContext(runtime.context);
    return runtime.context;
  }

  /// Loads a fresh round-robin queue from all authenticated [MusicSource] plugins.
  Future<void> loadInfiniteMix({int count = 100, bool autoPlay = false}) async {
    state = state.copyWith(isLoadingQueue: true, clearError: true);
    try {
      final ctx = await _ensureContext();
      if (ctx == null) {
        state = state.copyWith(isLoadingQueue: false);
        return;
      }

      final sourceErrors = <String>[];
      final tracks = await QueueRepository(ctx)
          .infiniteMix(
            maxTracks: count,
            onSourceError: (sourceId, error, stack) {
              ref.read(appLogHubProvider).error(
                'Source:$sourceId',
                'Ошибка загрузки рекомендаций',
                error: error,
                stackTrace: stack,
              );
              sourceErrors.add('$sourceId: $error');
            },
          )
          .toList();
      if (tracks.isEmpty) {
        final detail = sourceErrors.isNotEmpty
            ? 'Источники вернули ошибку: ${sourceErrors.join(' | ')}'
            : 'Нет подключённых источников с рекомендациями. Подключите сервис в настройках.';
        state = state.copyWith(
          isLoadingQueue: false,
          errorMessage: detail,
        );
        return;
      }

      state = state.copyWith(
        queue: List<Track>.unmodifiable(tracks),
        currentIndex:
            autoPlay ? 0 : (state.currentIndex < 0 ? 0 : state.currentIndex),
        isLoadingQueue: false,
        clearError: true,
      );
      if (autoPlay) {
        await playAt(0);
      }
    } catch (error, stack) {
      ref.read(appLogHubProvider).error(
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
    final clampedIndex = startIndex.clamp(0, tracks.length - 1);
    state = state.copyWith(
      queue: List<Track>.unmodifiable(tracks),
      currentIndex: clampedIndex,
      clearError: true,
    );
    await playAt(clampedIndex);
  }

  Future<void> playAt(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    final reqId = ++_playRequestId;

    final ctx = await _ensureContext();
    if (reqId != _playRequestId) return;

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
      if (reqId != _playRequestId) return;

      if (playbackSource is UnavailablePlaybackSource) {
        logHub.error(
          'Player',
          'Поток недоступен для "${track.title}": ${playbackSource.reason}',
        );
      } else if (playbackSource is LocalFileSource) {
        logHub.info('Player', 'Воспроизведение локального файла: ${track.title}');
      } else if (playbackSource is DirectStreamSource) {
        logHub.info(
          'Player',
          'Поток получен (${playbackSource.url.host}): ${track.title}',
        );
      }

      await player.setVolume(state.isMuted ? 0.0 : state.volume);
      await player.setSpeed(state.speed);
      if (reqId != _playRequestId) return;

      await player.playTrack(track, playbackSource);
    } catch (error, stack) {
      if (reqId != _playRequestId) return;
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
    if (localPath != null &&
        localPath.isNotEmpty &&
        File(localPath).existsSync()) {
      if (_isValidAudioFile(File(localPath))) {
        return LocalFileSource(localPath);
      }
      // Self-heal corrupt XML/JSON cache file so playback recovers online.
      try {
        File(localPath).deleteSync();
      } catch (_) {}
      ref.read(appLogHubProvider).warning(
        'Cache',
        'Удалён повреждённый кэш-файл для "${track.title}", загружаю поток из сети.',
      );
    }

    // 2. Pre-resolved playback source attached to the Track entity.
    if (track.playbackSource != null) {
      return track.playbackSource!;
    }

    // 3. Ask the originating MusicSource plugin dynamically.
    final source = MusicSourceCatalog(ctx).findById(track.source);
    if (source == null) {
      return UnavailablePlaybackSource(
        'Источник "${track.source}" не подключён.',
      );
    }
    return source.resolvePlayback(track.sourceId);
  }

  static bool _isValidAudioFile(File file) {
    try {
      final length = file.lengthSync();
      if (length < 128) return false;
      final raf = file.openSync();
      try {
        final head = raf.readSync(32);
        for (final b in head) {
          if (b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09) continue;
          // Starts with '<' (XML/HTML) or '{' (JSON) -> NOT audio!
          if (b == 0x3C || b == 0x7B) return false;
          break;
        }
        return true;
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return false;
    }
  }

  Future<void> togglePlayPause() async {
    final player = _boundPlayer;
    if (player == null) {
      await _ensureContext();
    }
    final active = _boundPlayer;
    if (active == null) return;

    if (state.isPlaying) {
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
        ref.read(appLogHubProvider).info(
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
  }

  Future<void> toggleMute() async {
    if (state.isMuted || state.volume == 0.0) {
      final restored = _lastNonZeroVolume > 0.05 ? _lastNonZeroVolume : 0.8;
      await setVolume(restored);
    } else {
      _lastNonZeroVolume = state.volume;
      state = state.copyWith(volume: 0.0, isMuted: true);
      await _boundPlayer?.setVolume(0.0);
    }
  }

  void toggleShuffle() {
    state = state.copyWith(isShuffleEnabled: !state.isShuffleEnabled);
  }

  void cycleRepeatMode() {
    final next = switch (state.repeatMode) {
      PlaybackRepeatMode.off => PlaybackRepeatMode.all,
      PlaybackRepeatMode.all => PlaybackRepeatMode.one,
      PlaybackRepeatMode.one => PlaybackRepeatMode.off,
    };
    state = state.copyWith(repeatMode: next);
  }

  Future<void> skipNext() async {
    if (state.queue.isEmpty) return;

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
    if (state.currentIndex > 0) {
      await playAt(state.currentIndex - 1);
    } else if (state.repeatMode == PlaybackRepeatMode.all && state.queue.isNotEmpty) {
      await playAt(state.queue.length - 1);
    } else if (state.hasTrack) {
      await seek(Duration.zero);
    }
  }

  /// Downloads the active track to offline cache, analyzes BPM via Rust DSP,
  /// saves to Isar, and updates the active queue item with `localPath` + `bpm`.
  Future<void> downloadCurrentTrack() async {
    final track = state.currentTrack;
    if (track == null || state.isDownloadingCurrent) return;

    state = state.copyWith(isDownloadingCurrent: true, clearError: true);
    try {
      final ctx = await _ensureContext();
      if (ctx == null) {
        state = state.copyWith(isDownloadingCurrent: false);
        return;
      }
      final isar = await ref.read(isarServiceProvider.future);
      final cacheDir = await ref.read(cacheDirectoryProvider.future);
      final useCase = DownloadTrackUseCase(
        context: ctx,
        isarService: isar,
        cacheDirectory: cacheDir,
      );

      final cached = await useCase.execute(track);
      final updatedQueue = [
        for (var i = 0; i < state.queue.length; i++)
          if (i == state.currentIndex) cached else state.queue[i],
      ];
      state = state.copyWith(
        queue: List<Track>.unmodifiable(updatedQueue),
        isDownloadingCurrent: false,
        clearError: true,
      );
    } catch (error, stack) {
      ref.read(appLogHubProvider).error(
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

  /// Computes one FFT frame through the mounted Rust `dsp:visualizer` plugin.
  /// Exposed cleanly for deterministic unit tests.
  List<double> sampleFftFrame() {
    final ctx = ref.read(kernelProvider).value?.context;
    final visualizer = ctx?.tryGet<VisualizerDspService>('dsp:visualizer');
    if (visualizer == null) {
      return _smoothedBands;
    }

    final track = state.currentTrack;
    Float32List rawBands;

    final localPath = track?.localPath;
    if (localPath != null &&
        localPath.isNotEmpty &&
        File(localPath).existsSync()) {
      rawBands = visualizer.computeFileFftAt(
        localPath,
        state.position.inMilliseconds,
      );
    } else {
      _fillBeatSyncedPcm(
        bpm: track?.bpm ?? 120.0,
        timeSec: _phaseSeconds,
      );
      rawBands = visualizer.computeFft(_excitationBuffer, 44100);
    }

    if (rawBands.isEmpty) return _smoothedBands;
    final next = List<double>.filled(rawBands.length, 0.0);
    for (var i = 0; i < rawBands.length; i++) {
      final prev = i < _smoothedBands.length ? _smoothedBands[i] : 0.0;
      final target = rawBands[i].clamp(0.0, 1.0);
      final alpha = target > prev ? 0.55 : 0.22;
      next[i] = prev + (target - prev) * alpha;
    }
    _smoothedBands = next;
    return List<double>.unmodifiable(next);
  }

  void _fillBeatSyncedPcm({required double bpm, required double timeSec}) {
    final beatHz = (bpm / 60.0).clamp(0.8, 3.5);
    final beatPhase = (timeSec * beatHz) % 1.0;
    final kickEnv = math.exp(-beatPhase * 7.0);
    final midEnv = 0.45 + 0.35 * math.sin(timeSec * 3.1).abs();
    final hiEnv = 0.22 + 0.2 * math.cos(timeSec * 6.7).abs();

    const sr = 44100.0;
    for (var i = 0; i < _fftFrameSamples; i++) {
      final t = timeSec + i / sr;
      final kick = 0.72 * kickEnv * math.sin(2 * math.pi * 68.0 * t);
      final bass = 0.35 * math.sin(2 * math.pi * 185.0 * t);
      final mid = 0.30 * midEnv * math.sin(2 * math.pi * 920.0 * t);
      final treble = 0.18 * hiEnv * math.sin(2 * math.pi * 4200.0 * t);
      _excitationBuffer[i] = (kick + bass + mid + treble).clamp(-1.0, 1.0);
    }
  }

  void _startFftLoop() {
    if (_fftTimer != null && _fftTimer!.isActive) return;
    _fftTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      _phaseSeconds += 0.016;
      final frame = sampleFftFrame();
      state = state.copyWith(spectrum: frame);
    });
  }

  void _stopFftLoop({bool clearBars = false}) {
    _fftTimer?.cancel();
    _fftTimer = null;
    if (clearBars) {
      _smoothedBands = List<double>.filled(_fftBands, 0.0);
      state = state.copyWith(
        spectrum: List<double>.unmodifiable(_smoothedBands),
      );
    }
  }

  void _cleanup() {
    _fftTimer?.cancel();
    _fftTimer = null;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _playerSub?.cancel();
    _playerSub = null;
    _boundPlayer = null;
  }
}

final playerControllerProvider =
    NotifierProvider<PlayerController, PlayerUiState>(PlayerController.new);
