import 'dart:async';

import 'package:opendeck_music_source_api/music_source_api.dart';

enum PlaybackStatus {
  idle,
  loading,
  buffering,
  playing,
  paused,
  completed,
  error,
}

/// Cross-platform repeat mode used to mirror playback state into the Android
/// media notification / lock-screen controls.
enum MediaControlRepeatMode { off, all, one }

class PlayerSnapshot {
  const PlayerSnapshot({
    this.status = PlaybackStatus.idle,
    this.position = Duration.zero,
    this.bufferedPosition = Duration.zero,
    this.duration = Duration.zero,
    this.currentTrack,
    this.errorMessage,
  });

  final PlaybackStatus status;
  final Duration position;
  final Duration bufferedPosition;
  final Duration duration;
  final Track? currentTrack;
  final String? errorMessage;

  bool get isPlaying => status == PlaybackStatus.playing;
  bool get isBuffering =>
      status == PlaybackStatus.loading || status == PlaybackStatus.buffering;

  double get progress {
    if (duration.inMilliseconds <= 0) return 0.0;
    return (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  }

  PlayerSnapshot copyWith({
    PlaybackStatus? status,
    Duration? position,
    Duration? bufferedPosition,
    Duration? duration,
    Track? currentTrack,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PlayerSnapshot(
      status: status ?? this.status,
      position: position ?? this.position,
      bufferedPosition: bufferedPosition ?? this.bufferedPosition,
      duration: duration ?? this.duration,
      currentTrack: currentTrack ?? this.currentTrack,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Service contract exposed by `player:*` plugins on `AppContext` under `'player:service'`.
abstract interface class PlayerService {
  static const serviceName = 'player:service';

  Duration get currentPosition;
  double get volume;
  double get speed;
  PlayerSnapshot get currentState;
  Stream<PlayerSnapshot> get onStateChanged;

  void setSkipCallbacks({
    Future<void> Function()? onSkipNext,
    Future<void> Function()? onSkipPrevious,
    Future<void> Function()? onToggleShuffle,
    Future<void> Function()? onCycleRepeat,
  });

  /// Keeps notification/lock-screen shuffle and repeat indicators in sync with
  /// the player UI. Desktop implementations may ignore this.
  void syncMediaControlModes({
    required bool shuffleEnabled,
    required MediaControlRepeatMode repeatMode,
  });

  Future<void> playTrack(Track track, PlaybackSource source);
  Future<void> play(Uri uri, {Map<String, String> headers = const {}});
  Future<void> playFile(String filePath);
  Future<void> pause();
  Future<void> resume();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setSpeed(double speed);
  /// Applies optional desktop `libmpv` audio filter chain OR Android EQ bands.
  Future<void> setAudioFilterChain(String filterChain);
  /// Structured equalizer config for cross-platform engines (Android `just_audio` EQ).
  Future<void> setEqualizer({
    required bool enabled,
    required List<double> gainsDb,
    required double preampDb,
    required bool normalizeLoudness,
  });
  Future<void> stop();
  Future<void> dispose();
}

/// Deterministic in-memory [PlayerService] for unit & widget tests (no OS audio device needed).
class FakePlayerService implements PlayerService {
  final StreamController<PlayerSnapshot> _controller =
      StreamController<PlayerSnapshot>.broadcast();
  PlayerSnapshot _state = const PlayerSnapshot();
  double _volume = 1.0;
  double _speed = 1.0;
  bool _disposed = false;

  Future<void> Function()? _onSkipNext;
  Future<void> Function()? _onSkipPrevious;
  Future<void> Function()? _onToggleShuffle;
  Future<void> Function()? _onCycleRepeat;

  final List<PlaybackSource> playedSources = <PlaybackSource>[];

  bool get isDisposed => _disposed;
  bool notificationShuffleEnabled = false;
  MediaControlRepeatMode notificationRepeatMode = MediaControlRepeatMode.off;

  @override
  Duration get currentPosition => _state.position;

  @override
  double get volume => _volume;

  @override
  double get speed => _speed;

  @override
  PlayerSnapshot get currentState => _state;

  @override
  Stream<PlayerSnapshot> get onStateChanged => _controller.stream;

  @override
  void setSkipCallbacks({
    Future<void> Function()? onSkipNext,
    Future<void> Function()? onSkipPrevious,
    Future<void> Function()? onToggleShuffle,
    Future<void> Function()? onCycleRepeat,
  }) {
    _onSkipNext = onSkipNext;
    _onSkipPrevious = onSkipPrevious;
    _onToggleShuffle = onToggleShuffle;
    _onCycleRepeat = onCycleRepeat;
  }

  @override
  void syncMediaControlModes({
    required bool shuffleEnabled,
    required MediaControlRepeatMode repeatMode,
  }) {
    notificationShuffleEnabled = shuffleEnabled;
    notificationRepeatMode = repeatMode;
  }

  Future<void> triggerMediaSkipNext() async => _onSkipNext?.call();
  Future<void> triggerMediaSkipPrevious() async => _onSkipPrevious?.call();
  Future<void> triggerNotificationShuffle() async => _onToggleShuffle?.call();
  Future<void> triggerNotificationCycleRepeat() async => _onCycleRepeat?.call();

  void emitPosition(Duration position) {
    _emit(_state.copyWith(position: position));
  }

  void simulateComplete() {
    _emit(
      _state.copyWith(
        status: PlaybackStatus.completed,
        position: _state.duration,
      ),
    );
  }

  void simulateError(String message) {
    _emit(_state.copyWith(status: PlaybackStatus.error, errorMessage: message));
  }

  @override
  Future<void> playTrack(Track track, PlaybackSource source) async {
    playedSources.add(source);
    final duration = Duration(milliseconds: track.durationMs ?? 180000);
    _emit(
      PlayerSnapshot(
        status: PlaybackStatus.playing,
        position: Duration.zero,
        bufferedPosition: duration,
        duration: duration,
        currentTrack: track,
      ),
    );
  }

  @override
  Future<void> play(Uri uri, {Map<String, String> headers = const {}}) async {
    playedSources.add(DirectStreamSource(uri, headers: headers));
    _emit(
      _state.copyWith(
        status: PlaybackStatus.playing,
        duration: const Duration(minutes: 3),
        clearError: true,
      ),
    );
  }

  @override
  Future<void> playFile(String filePath) async {
    playedSources.add(LocalFileSource(filePath));
    _emit(
      _state.copyWith(
        status: PlaybackStatus.playing,
        duration: const Duration(minutes: 3),
        clearError: true,
      ),
    );
  }

  @override
  Future<void> pause() async {
    _emit(_state.copyWith(status: PlaybackStatus.paused));
  }

  @override
  Future<void> resume() async {
    _emit(_state.copyWith(status: PlaybackStatus.playing));
  }

  @override
  Future<void> seek(Duration position) async {
    _emit(_state.copyWith(position: position));
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
  }

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed.clamp(0.25, 3.0);
  }

  String lastAudioFilterChain = '';

  @override
  Future<void> setAudioFilterChain(String filterChain) async {
    lastAudioFilterChain = filterChain;
  }

  @override
  Future<void> setEqualizer({
    required bool enabled,
    required List<double> gainsDb,
    required double preampDb,
    required bool normalizeLoudness,
  }) async {}

  @override
  Future<void> stop() async {
    _emit(
      _state.copyWith(status: PlaybackStatus.idle, position: Duration.zero),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _controller.close();
  }

  void _emit(PlayerSnapshot next) {
    if (_disposed) return;
    _state = next;
    _controller.add(next);
  }
}
