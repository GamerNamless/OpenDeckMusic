import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import 'player_service.dart';

export 'player_service.dart';

/// `audio_service` background handler bridging [AudioPlayer] to OS notifications,
/// lockscreen controls, and hardware media buttons.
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
  Future<void> play() => _player.play();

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

/// Production [PlayerService] backed by `just_audio` (+ `media_kit` on desktop)
/// and `audio_service` for background foreground-service notifications.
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
        // Fallback cleanly to standalone AudioPlayer when OS audio service is unavailable.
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
  bool _disposed = false;

  @override
  Duration get currentPosition => _player.position;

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
    try {
      await _player.setAudioSource(
        AudioSource.uri(uri, headers: headers.isEmpty ? null : headers),
      );
      await _player.play();
    } catch (error) {
      _emitError('Не удалось воспроизвести поток: $error');
    }
  }

  @override
  Future<void> playFile(String filePath) async {
    try {
      await _player.setFilePath(filePath);
      await _player.play();
    } catch (error) {
      _emitError('Не удалось открыть локальный файл: $error');
    }
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.play();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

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
    );
    _stateController.add(_snapshot);
  }

  void _emitError(String message) {
    if (_disposed) return;
    _snapshot = _snapshot.copyWith(
      status: PlaybackStatus.error,
      currentTrack: _currentTrack,
      errorMessage: message,
    );
    _stateController.add(_snapshot);
  }
}

/// Plugin `player:audio_service` registering [PlayerService] into [AppContext]
/// with reversible LIFO disposal.
class AudioServicePlayerPlugin implements Plugin {
  AudioServicePlayerPlugin({this._serviceOverride});

  static const pluginId = 'player:audio_service';

  final PlayerService? _serviceOverride;

  @override
  String get id => pluginId;

  @override
  String get version => '0.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final enableBackground = ctx.configValue<bool>('backgroundService', true)!;
    final service =
        _serviceOverride ??
        await AudioServicePlayerService.create(
          enableBackgroundService: enableBackground,
        );

    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<PlayerService>(PlayerService.serviceName, service);
    });
  }

  @override
  Future<void> dispose() async {}
}
