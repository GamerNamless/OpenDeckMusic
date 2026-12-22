import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import 'player_service.dart';

export 'player_service.dart';

/// Direct `libmpv` (`package:media_kit`) [PlayerService] for Windows & Linux.
///
/// Bypasses `just_audio_media_kit`'s `_loadCompleter` deadlock on local files
/// and streams, provides instant non-blocking Play/Pause/Seek/Volume, and
/// preserves real error messages instead of wiping them on idle events.
class DirectMediaKitPlayerService implements PlayerService {
  DirectMediaKitPlayerService()
    : _player = mk.Player(
        configuration: const mk.PlayerConfiguration(
          title: 'OpenDeck Music',
          bufferSize: 32 * 1024 * 1024,
          protocolWhitelist: <String>[
            'udp',
            'rtp',
            'tcp',
            'tls',
            'data',
            'file',
            'http',
            'https',
            'crypto',
          ],
        ),
      ) {
    _subscriptions.add(_player.stream.playing.listen(_onPlayingChanged));
    _subscriptions.add(_player.stream.buffering.listen(_onBufferingChanged));
    _subscriptions.add(_player.stream.position.listen(_onPositionChanged));
    _subscriptions.add(_player.stream.duration.listen(_onDurationChanged));
    _subscriptions.add(_player.stream.buffer.listen(_onBufferChanged));
    _subscriptions.add(_player.stream.completed.listen(_onCompletedChanged));
    _subscriptions.add(_player.stream.error.listen(_onError));
  }

  final mk.Player _player;
  final StreamController<PlayerSnapshot> _stateController =
      StreamController<PlayerSnapshot>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  Track? _currentTrack;
  PlayerSnapshot _snapshot = const PlayerSnapshot();
  double _volume = 1.0;
  double _speed = 1.0;
  bool _hasOpenedMedia = false;
  bool _isLoadingMedia = false;
  String? _stickyError;
  bool _disposed = false;

  @override
  Duration get currentPosition => _snapshot.position;

  @override
  double get volume => _volume;

  @override
  double get speed => _speed;

  @override
  PlayerSnapshot get currentState => _snapshot;

  @override
  Stream<PlayerSnapshot> get onStateChanged => _stateController.stream;

  @override
  void setSkipCallbacks({
    Future<void> Function()? onSkipNext,
    Future<void> Function()? onSkipPrevious,
  }) {
    // Desktop hardware media keys can be hooked here if desired.
  }

  @override
  Future<void> playTrack(Track track, PlaybackSource source) async {
    _currentTrack = track;
    _stickyError = null;

    switch (source) {
      case LocalFileSource(:final filePath):
        await playFile(filePath);
      case DirectStreamSource(:final url, :final headers):
        await play(url, headers: headers);
      case PreviewStreamSource(:final previewUrl):
        await play(previewUrl);
      case ExternalConnectSource(:final externalUri):
        _emitError(
          'Полный трек Spotify требует Spotify Connect ($externalUri).',
        );
      case UnavailablePlaybackSource(:final reason):
        _emitError(reason);
    }
  }

  @override
  Future<void> play(Uri uri, {Map<String, String> headers = const {}}) async {
    if (_disposed) return;
    _stickyError = null;
    _isLoadingMedia = true;
    _hasOpenedMedia = true;
    _emit(
      PlayerSnapshot(
        status: PlaybackStatus.loading,
        position: Duration.zero,
        duration: _fallbackDuration(),
        currentTrack: _currentTrack,
      ),
    );
    try {
      await _player.setVolume(_volume * 100.0);
      await _player.open(
        mk.Media(
          uri.toString(),
          httpHeaders: headers.isEmpty ? null : headers,
        ),
        play: true,
      );
      await _player.play();
    } catch (error) {
      _isLoadingMedia = false;
      _emitError('Не удалось воспроизвести поток: $error');
    }
  }

  @override
  Future<void> playFile(String filePath) async {
    if (_disposed) return;
    final file = File(filePath);
    if (!file.existsSync()) {
      _emitError('Локальный аудиофайл не найден: $filePath');
      return;
    }
    _stickyError = null;
    _isLoadingMedia = true;
    _hasOpenedMedia = true;
    _emit(
      PlayerSnapshot(
        status: PlaybackStatus.loading,
        position: Duration.zero,
        duration: _fallbackDuration(),
        currentTrack: _currentTrack,
      ),
    );
    try {
      await _player.setVolume(_volume * 100.0);
      await _player.open(mk.Media(file.absolute.path), play: true);
      await _player.play();
    } catch (error) {
      _isLoadingMedia = false;
      _emitError('Не удалось открыть файл: $error');
    }
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    await _player.pause();
    _emit(_snapshot.copyWith(status: PlaybackStatus.paused));
  }

  @override
  Future<void> resume() async {
    if (_disposed) return;
    _stickyError = null;
    await _player.play();
    _emit(_snapshot.copyWith(status: PlaybackStatus.playing, clearError: true));
  }

  @override
  Future<void> seek(Duration position) async {
    if (_disposed) return;
    await _player.seek(position);
    _emit(_snapshot.copyWith(position: position));
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    if (!_disposed) {
      await _player.setVolume(_volume * 100.0);
    }
  }

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed.clamp(0.25, 3.0);
    if (!_disposed) {
      await _player.setRate(_speed);
    }
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _isLoadingMedia = false;
    _hasOpenedMedia = false;
    await _player.stop();
    _emit(
      PlayerSnapshot(
        status: PlaybackStatus.idle,
        position: Duration.zero,
        duration: _fallbackDuration(),
        currentTrack: _currentTrack,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    await _player.dispose();
    await _stateController.close();
  }

  Duration _fallbackDuration() {
    final mkDur = _player.state.duration;
    if (mkDur > Duration.zero) return mkDur;
    final ms = _currentTrack?.durationMs;
    if (ms != null && ms > 0) return Duration(milliseconds: ms);
    return Duration.zero;
  }

  void _onPlayingChanged(bool playing) {
    if (_disposed) return;
    if (playing) {
      _isLoadingMedia = false;
      _stickyError = null;
      _emit(
        _snapshot.copyWith(
          status: PlaybackStatus.playing,
          duration: _fallbackDuration(),
          clearError: true,
        ),
      );
    } else if (_hasOpenedMedia &&
        !_isLoadingMedia &&
        _stickyError == null &&
        _snapshot.status != PlaybackStatus.completed &&
        _snapshot.status != PlaybackStatus.idle) {
      _emit(_snapshot.copyWith(status: PlaybackStatus.paused));
    }
  }

  void _onBufferingChanged(bool buffering) {
    if (_disposed || _stickyError != null) return;
    if (buffering && _hasOpenedMedia) {
      _emit(_snapshot.copyWith(status: PlaybackStatus.buffering));
    } else if (!buffering && _hasOpenedMedia) {
      _isLoadingMedia = false;
      final nextStatus = _player.state.playing
          ? PlaybackStatus.playing
          : (_snapshot.status == PlaybackStatus.completed
                ? PlaybackStatus.completed
                : PlaybackStatus.paused);
      _emit(
        _snapshot.copyWith(
          status: nextStatus,
          duration: _fallbackDuration(),
        ),
      );
    }
  }

  void _onPositionChanged(Duration pos) {
    if (_disposed || _stickyError != null) return;
    if (pos > Duration.zero && _isLoadingMedia) {
      _isLoadingMedia = false;
    }
    _emit(
      _snapshot.copyWith(
        position: pos,
        duration: _fallbackDuration(),
        status: _player.state.playing ? PlaybackStatus.playing : null,
      ),
    );
  }

  void _onDurationChanged(Duration dur) {
    if (_disposed || dur <= Duration.zero) return;
    _emit(_snapshot.copyWith(duration: dur));
  }

  void _onBufferChanged(Duration buf) {
    if (_disposed) return;
    _emit(_snapshot.copyWith(bufferedPosition: buf));
  }

  void _onCompletedChanged(bool completed) {
    if (_disposed || !completed || !_hasOpenedMedia) return;
    _isLoadingMedia = false;
    _emit(
      _snapshot.copyWith(
        status: PlaybackStatus.completed,
        position: _fallbackDuration(),
      ),
    );
  }

  void _onError(String error) {
    if (_disposed || error.trim().isEmpty) return;
    _isLoadingMedia = false;
    _emitError('Ошибка аудио-движка: $error');
  }

  void _emit(PlayerSnapshot next) {
    if (_disposed) return;
    _snapshot = next;
    _stateController.add(next);
  }

  void _emitError(String message) {
    if (_disposed) return;
    _stickyError = message;
    _snapshot = _snapshot.copyWith(
      status: PlaybackStatus.error,
      currentTrack: _currentTrack,
      duration: _fallbackDuration(),
      errorMessage: message,
    );
    _stateController.add(_snapshot);
  }
}

/// `audio_service` background handler bridging [AudioPlayer] to OS notifications,
/// lockscreen controls, and hardware media buttons (Android / iOS / macOS).
class OpenDeckAudioHandler extends BaseAudioHandler with SeekHandler {
  OpenDeckAudioHandler(this._player) {
    _subscriptions.add(
      _player.playbackEventStream.listen(_broadcastState),
    );
    _subscriptions.add(
      _player.playingStream.listen((_) => _broadcastState(_player.playbackEvent)),
    );
  }

  final AudioPlayer _player;
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  Future<void> Function()? onSkipNext;
  Future<void> Function()? onSkipPrevious;

  void updateCurrentMediaItem(Track track) {
    mediaItem.add(
      MediaItem(
        id: track.key,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration: track.durationMs != null
            ? Duration(milliseconds: track.durationMs!)
            : null,
        artUri: track.coverUrl != null ? Uri.tryParse(track.coverUrl!) : null,
      ),
    );
  }

  @override
  Future<void> play() async {
    unawaited(_player.play());
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToNext() async => onSkipNext?.call();

  @override
  Future<void> skipToPrevious() async => onSkipPrevious?.call();

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  Future<void> disposeHandler() async {
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
  }

  void _broadcastState(PlaybackEvent event) {
    final playing = _player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.stop,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 3],
        processingState: const {
          ProcessingState.idle: AudioProcessingState.idle,
          ProcessingState.loading: AudioProcessingState.loading,
          ProcessingState.buffering: AudioProcessingState.buffering,
          ProcessingState.ready: AudioProcessingState.ready,
          ProcessingState.completed: AudioProcessingState.completed,
        }[_player.processingState]!,
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
      ),
    );
  }
}

/// Mobile/macOS [PlayerService] backed by `just_audio` + `audio_service`.
class AudioServicePlayerService implements PlayerService {
  AudioServicePlayerService._(this._player, this._handler) {
    _subscriptions.add(_player.playerStateStream.listen((_) => _emitState()));
    _subscriptions.add(_player.positionStream.listen((_) => _emitState()));
    _subscriptions.add(
      _player.bufferedPositionStream.listen((_) => _emitState()),
    );
    _subscriptions.add(_player.durationStream.listen((_) => _emitState()));
  }

  static Future<AudioServicePlayerService> create({
    bool enableBackgroundService = true,
  }) async {
    final player = AudioPlayer();
    OpenDeckAudioHandler? handler;
    if (enableBackgroundService) {
      try {
        handler = await AudioService.init<OpenDeckAudioHandler>(
          builder: () => OpenDeckAudioHandler(player),
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'org.opendeck.music.playback',
            androidNotificationChannelName: 'OpenDeck Music Playback',
            androidNotificationOngoing: true,
            androidStopForegroundOnPause: true,
          ),
        );
      } catch (_) {
        handler = null;
      }
    }
    return AudioServicePlayerService._(player, handler);
  }

  final AudioPlayer _player;
  final OpenDeckAudioHandler? _handler;
  final StreamController<PlayerSnapshot> _stateController =
      StreamController<PlayerSnapshot>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  Track? _currentTrack;
  PlayerSnapshot _snapshot = const PlayerSnapshot();
  double _volume = 1.0;
  double _speed = 1.0;
  String? _stickyError;
  bool _disposed = false;

  @override
  Duration get currentPosition => _player.position;

  @override
  double get volume => _volume;

  @override
  double get speed => _speed;

  @override
  PlayerSnapshot get currentState => _snapshot;

  @override
  Stream<PlayerSnapshot> get onStateChanged => _stateController.stream;

  @override
  void setSkipCallbacks({
    Future<void> Function()? onSkipNext,
    Future<void> Function()? onSkipPrevious,
  }) {
    _handler?.onSkipNext = onSkipNext;
    _handler?.onSkipPrevious = onSkipPrevious;
  }

  @override
  Future<void> playTrack(Track track, PlaybackSource source) async {
    _currentTrack = track;
    _stickyError = null;
    _handler?.updateCurrentMediaItem(track);

    switch (source) {
      case LocalFileSource(:final filePath):
        await playFile(filePath);
      case DirectStreamSource(:final url, :final headers):
        await play(url, headers: headers);
      case PreviewStreamSource(:final previewUrl):
        await play(previewUrl);
      case ExternalConnectSource(:final externalUri):
        _emitError(
          'Воспроизведение полного трека Spotify требует Spotify Connect ($externalUri).',
        );
      case UnavailablePlaybackSource(:final reason):
        _emitError(reason);
    }
  }

  @override
  Future<void> play(Uri uri, {Map<String, String> headers = const {}}) async {
    _stickyError = null;
    try {
      await _player.setAudioSource(
        AudioSource.uri(uri, headers: headers.isEmpty ? null : headers),
      );
      // Do NOT await `_player.play()`: in just_audio it resolves only when stopped/paused.
      unawaited(_player.play());
    } catch (error) {
      _emitError('Не удалось воспроизвести поток: $error');
    }
  }

  @override
  Future<void> playFile(String filePath) async {
    _stickyError = null;
    try {
      await _player.setFilePath(filePath);
      unawaited(_player.play());
    } catch (error) {
      _emitError('Не удалось открыть локальный файл: $error');
    }
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() async {
    _stickyError = null;
    unawaited(_player.play());
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    await _player.setVolume(_volume);
  }

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed.clamp(0.25, 3.0);
    await _player.setSpeed(_speed);
  }

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    await _handler?.disposeHandler();
    await _player.dispose();
    await _stateController.close();
  }

  void _emitState() {
    if (_disposed) return;
    if (_stickyError != null &&
        _player.processingState == ProcessingState.idle) {
      // Preserve sticky error state instead of wiping it with idle.
      return;
    }
    if (_player.playing) {
      _stickyError = null;
    }

    final status = switch (_player.processingState) {
      ProcessingState.idle => PlaybackStatus.idle,
      ProcessingState.loading => PlaybackStatus.loading,
      ProcessingState.buffering => PlaybackStatus.buffering,
      ProcessingState.completed => PlaybackStatus.completed,
      ProcessingState.ready =>
        _player.playing ? PlaybackStatus.playing : PlaybackStatus.paused,
    };

    _snapshot = PlayerSnapshot(
      status: status,
      position: _player.position,
      bufferedPosition: _player.bufferedPosition,
      duration: _player.duration ??
          (_currentTrack?.durationMs != null
              ? Duration(milliseconds: _currentTrack!.durationMs!)
              : Duration.zero),
      currentTrack: _currentTrack,
      errorMessage: _stickyError,
    );
    _stateController.add(_snapshot);
  }

  void _emitError(String message) {
    if (_disposed) return;
    _stickyError = message;
    _snapshot = _snapshot.copyWith(
      status: PlaybackStatus.error,
      currentTrack: _currentTrack,
      errorMessage: message,
    );
    _stateController.add(_snapshot);
  }
}

/// Plugin `player:audio_service` registering the optimal [PlayerService] for
/// the current platform (direct `media_kit` on Windows/Linux; `audio_service` +
/// `just_audio` on Android/iOS/macOS) with reversible LIFO disposal.
class AudioServicePlayerPlugin implements Plugin {
  AudioServicePlayerPlugin({this._serviceOverride});

  static const pluginId = 'player:audio_service';

  final PlayerService? _serviceOverride;

  @override
  String get id => pluginId;

  @override
  String get version => '0.2.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final enableBackground = ctx.configValue<bool>('backgroundService', true)!;
    final bool useDirectMediaKit =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);

    final PlayerService service;
    if (_serviceOverride != null) {
      service = _serviceOverride;
    } else if (useDirectMediaKit) {
      service = DirectMediaKitPlayerService();
    } else {
      service = await AudioServicePlayerService.create(
        enableBackgroundService: enableBackground,
      );
    }

    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<PlayerService>(PlayerService.serviceName, service);
    });
  }

  @override
  Future<void> dispose() async {}
}
