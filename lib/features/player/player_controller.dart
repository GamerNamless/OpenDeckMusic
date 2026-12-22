import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_dsp_engine/audio_engine.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

import '../../core/di/database_provider.dart';
import '../../core/di/kernel_provider.dart';
import '../../core/logging/app_logger.dart';
import '../../data/repositories/queue_repository.dart';
import '../../domain/usecases/download_track.dart';

@immutable
class PlayerUiState {
  const PlayerUiState({
    this.queue = const <Track>[],
    this.currentIndex = -1,
    this.status = PlaybackStatus.idle,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.spectrum = const <double>[],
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
  bool get canSkipNext => queue.isNotEmpty && currentIndex + 1 < queue.length;
  bool get canSkipPrevious => queue.isNotEmpty && currentIndex > 0;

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
  double _phaseSeconds = 0.0;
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
    state = state.copyWith(
      status: snapshot.status,
      position: snapshot.position,
      duration: snapshot.duration,
      errorMessage: snapshot.errorMessage,
      clearError: snapshot.errorMessage == null,
    );

    if (snapshot.errorMessage != null) {
      ref.read(appLogHubProvider).error('Player', snapshot.errorMessage!);
    }

    if (snapshot.isPlaying) {
      _startFftLoop();
    } else {
      _stopFftLoop(clearBars: snapshot.status == PlaybackStatus.idle);
    }

    if (snapshot.status == PlaybackStatus.completed &&
        previousStatus != PlaybackStatus.completed &&
        state.canSkipNext) {
      unawaited(skipNext());
    }
  }

  Future<AppContext?> _ensureContext() async {
    final runtime = await ref.read(kernelProvider.future);
    _bindPlayerFromContext(runtime.context);
    return runtime.context;
  }

  /// Loads a fresh round-robin queue from all authenticated [MusicSource] plugins.
  Future<void> loadInfiniteMix({int count = 30, bool autoPlay = false}) async {
    state = state.copyWith(isLoadingQueue: true, clearError: true);
    try {
      final ctx = await _ensureContext();
      if (ctx == null) {
        state = state.copyWith(isLoadingQueue: false);
        return;
      }

      final tracks = await QueueRepository(ctx)
          .infiniteMix(maxTracks: count)
          .toList();
      if (tracks.isEmpty) {
        state = state.copyWith(
          isLoadingQueue: false,
          errorMessage:
              'Нет подключённых источников с рекомендациями. Подключите сервис в настройках.',
        );
        return;
      }

      state = state.copyWith(
        queue: List<Track>.unmodifiable(tracks),
        currentIndex: autoPlay ? 0 : (state.currentIndex < 0 ? 0 : state.currentIndex),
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
    final ctx = await _ensureContext();
    final player = _boundPlayer;
    if (ctx == null || player == null) {
      state = state.copyWith(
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

    final playbackSource = await _resolveTrackSource(ctx, track);
    await player.playTrack(track, playbackSource);
  }

  Future<PlaybackSource> _resolveTrackSource(
    AppContext ctx,
    Track track,
  ) async {
    // 1. Offline-first: cached/local file always wins when present on disk.
    final localPath = track.localPath;
    if (localPath != null && localPath.isNotEmpty && File(localPath).existsSync()) {
      return LocalFileSource(localPath);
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
    await active.seek(position);
    state = state.copyWith(position: position);
  }

  Future<void> skipNext() async {
    if (!state.canSkipNext) return;
    await playAt(state.currentIndex + 1);
  }

  Future<void> skipPrevious() async {
    if (state.position > const Duration(seconds: 3)) {
      await seek(Duration.zero);
      return;
    }
    if (!state.canSkipPrevious) return;
    await playAt(state.currentIndex - 1);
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
    } catch (error) {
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
      // Fast attack, smooth release for pleasing 60 FPS equalizer decay.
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
    _playerSub?.cancel();
    _playerSub = null;
    _boundPlayer = null;
  }
}

final playerControllerProvider =
    NotifierProvider<PlayerController, PlayerUiState>(PlayerController.new);
