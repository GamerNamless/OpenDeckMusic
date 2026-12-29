import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:just_audio/just_audio.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:path_provider/path_provider.dart';

import 'player_service.dart';

export 'player_service.dart';

/// Runs a media_kit operation with an app-owned temporary directory.
///
/// media_kit writes a playlist/list file into [Directory.systemTemp] inside
/// [mk.Player.open]. On locked-down Windows installations `%TEMP%` may reject
/// file creation (`PathAccessException`, errno 5), which used to make every
/// stream fail. Redirecting the Dart temp view to a writable app folder fixes
/// both the load file and media_kit's short-lived cleanup file.
Future<T> runWithMediaTempDirectory<T>(
  Directory? directory,
  Future<T> Function() action,
) {
  if (directory == null) return action();
  return IOOverrides.runZoned(action, getSystemTempDirectory: () => directory);
}

/// Picks a writable media_kit scratch directory, preferring app support data
/// over the shared Windows `%TEMP%` root.
Future<Directory?> resolveMediaTempDirectory() async {
  final candidates = <Directory>[];
  try {
    final cache = await getApplicationCacheDirectory();
    candidates.add(
      Directory('${cache.path}${Platform.pathSeparator}media-temp'),
    );
  } catch (_) {}
  try {
    final support = await getApplicationSupportDirectory();
    candidates.add(
      Directory('${support.path}${Platform.pathSeparator}media-temp'),
    );
  } catch (_) {}
  try {
    final executableDir = File(Platform.resolvedExecutable).parent;
    candidates.add(
      Directory('${executableDir.path}${Platform.pathSeparator}media-temp'),
    );
  } catch (_) {}
  try {
    candidates.add(
      Directory(
        '${Directory.current.path}${Platform.pathSeparator}.opendeck-media-temp',
      ),
    );
  } catch (_) {}
  try {
    candidates.add(
      Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}opendeck_media_temp',
      ),
    );
  } catch (_) {}

  for (final directory in candidates) {
    try {
      await directory.create(recursive: true);
      final probe = File(
        '${directory.path}${Platform.pathSeparator}.write-probe-${DateTime.now().microsecondsSinceEpoch}',
      );
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return directory;
    } catch (_) {}
  }
  return null;
}

/// Direct `libmpv` (`package:media_kit`) [PlayerService] for Windows & Linux.
///
/// Bypasses `just_audio_media_kit`'s `_loadCompleter` deadlock on local files
/// and streams, provides instant non-blocking Play/Pause/Seek/Volume, and
/// preserves real error messages instead of wiping them on idle events.
class DirectMediaKitPlayerService implements PlayerService {
  factory DirectMediaKitPlayerService({Directory? mediaTempDirectory}) {
    mk.Player createPlayer() => mk.Player(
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
    );
    final player = mediaTempDirectory == null
        ? createPlayer()
        : IOOverrides.runZoned(
            createPlayer,
            getSystemTempDirectory: () => mediaTempDirectory,
          );
    return DirectMediaKitPlayerService._(player, mediaTempDirectory);
  }

  DirectMediaKitPlayerService._(this._player, this._mediaTempDirectory) {
    _subscriptions.add(_player.stream.playing.listen(_onPlayingChanged));
    _subscriptions.add(_player.stream.buffering.listen(_onBufferingChanged));
    _subscriptions.add(_player.stream.position.listen(_onPositionChanged));
    _subscriptions.add(_player.stream.duration.listen(_onDurationChanged));
    _subscriptions.add(_player.stream.buffer.listen(_onBufferChanged));
    _subscriptions.add(_player.stream.completed.listen(_onCompletedChanged));
    _subscriptions.add(_player.stream.error.listen(_onError));
  }

  final mk.Player _player;
  final Directory? _mediaTempDirectory;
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
    Future<void> Function()? onToggleShuffle,
    Future<void> Function()? onCycleRepeat,
  }) {
    // Desktop hardware media keys can be hooked here if desired.
  }

  @override
  void syncMediaControlModes({
    required bool shuffleEnabled,
    required MediaControlRepeatMode repeatMode,
  }) {}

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
        await stop();
        _emitError(
          'Полный трек Spotify требует Spotify Connect ($externalUri).',
        );
      case UnavailablePlaybackSource(:final reason):
        await stop();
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
      await runWithMediaTempDirectory(
        _mediaTempDirectory,
        () => _player.open(
          mk.Media(
            uri.toString(),
            httpHeaders: headers.isEmpty ? null : headers,
          ),
          play: true,
        ),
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
      await runWithMediaTempDirectory(
        _mediaTempDirectory,
        () => _player.open(mk.Media(file.absolute.path), play: true),
      );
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
  Future<void> setAudioFilterChain(String filterChain) async {
    if (_disposed) return;
    final platform = _player.platform;
    if (platform is mk.NativePlayer) {
      try {
        await platform.setProperty('af', filterChain);
      } catch (_) {}
    }
  }

  @override
  Future<void> setEqualizer({
    required bool enabled,
    required List<double> gainsDb,
    required double preampDb,
    required bool normalizeLoudness,
  }) async {
    // Desktop libmpv uses `setAudioFilterChain`.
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
        _snapshot.copyWith(status: nextStatus, duration: _fallbackDuration()),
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

AudioServiceRepeatMode toAudioServiceRepeatMode(MediaControlRepeatMode mode) {
  return switch (mode) {
    MediaControlRepeatMode.off => AudioServiceRepeatMode.none,
    MediaControlRepeatMode.all => AudioServiceRepeatMode.all,
    MediaControlRepeatMode.one => AudioServiceRepeatMode.one,
  };
}

const Set<MediaAction> mediaNotificationSystemActions = <MediaAction>{
  MediaAction.seek,
  MediaAction.seekForward,
  MediaAction.seekBackward,
};

/// Compact Android notification shows previous / play-pause / next.
///
/// audio_service builds the compact view from its *native* action list, while
/// custom shuffle/repeat actions live in PlaybackState custom actions. Keeping
/// the three native controls first makes indices valid on every Android
/// version instead of pointing past the native action list.
const List<int> mediaNotificationCompactIndices = <int>[0, 1, 2];

/// Notification actions: standard transport first (valid compact slots), then
/// shuffle/repeat custom actions with distinct active/inactive drawables so
/// Android's media shade always shows clearly whether each toggle is pressed.
List<MediaControl> buildMediaNotificationControls({
  required bool playing,
  required bool shuffleEnabled,
  required MediaControlRepeatMode repeatMode,
}) {
  final shuffleIcon = shuffleEnabled
      ? 'drawable/ic_shuffle_on'
      : 'drawable/ic_shuffle_off';
  final repeatLabel = switch (repeatMode) {
    MediaControlRepeatMode.off => 'Повтор: выкл',
    MediaControlRepeatMode.all => 'Повтор: очередь',
    MediaControlRepeatMode.one => 'Повтор: трек',
  };
  final repeatIcon = switch (repeatMode) {
    MediaControlRepeatMode.off => 'drawable/ic_repeat_off',
    MediaControlRepeatMode.all => 'drawable/ic_repeat_on',
    MediaControlRepeatMode.one => 'drawable/ic_repeat_one',
  };
  return <MediaControl>[
    MediaControl.skipToPrevious,
    if (playing) MediaControl.pause else MediaControl.play,
    MediaControl.skipToNext,
    MediaControl.custom(
      androidIcon: shuffleIcon,
      label: shuffleEnabled ? 'Перемешивание: вкл' : 'Перемешивание: выкл',
      name: 'toggleShuffle',
    ),
    MediaControl.custom(
      androidIcon: repeatIcon,
      label: repeatLabel,
      name: 'cycleRepeat',
    ),
  ];
}

/// `audio_service` background handler bridging [AudioPlayer] to OS notifications,
/// lockscreen controls, and hardware media buttons (Android / iOS / macOS).
class OpenDeckAudioHandler extends BaseAudioHandler with SeekHandler {
  OpenDeckAudioHandler(this._player) {
    _subscriptions.add(_player.playbackEventStream.listen(_broadcastState));
    _subscriptions.add(
      _player.playingStream.listen(
        (_) => _broadcastState(_player.playbackEvent),
      ),
    );
    _subscriptions.add(_player.durationStream.listen(_onDurationChanged));
  }

  final AudioPlayer _player;
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  Future<void> Function()? onSkipNext;
  Future<void> Function()? onSkipPrevious;
  Future<void> Function()? onToggleShuffle;
  Future<void> Function()? onCycleRepeat;
  bool _shuffleEnabled = false;
  MediaControlRepeatMode _repeatMode = MediaControlRepeatMode.off;
  bool _hasActiveTrack = false;

  void clearActiveTrack() {
    _hasActiveTrack = false;
  }

  void updatePlaybackModes({
    required bool shuffleEnabled,
    required MediaControlRepeatMode repeatMode,
  }) {
    _shuffleEnabled = shuffleEnabled;
    _repeatMode = repeatMode;
    _broadcastState(_player.playbackEvent);
  }

  void _onDurationChanged(Duration? duration) {
    if (duration == null || duration <= Duration.zero) return;
    final current = mediaItem.value;
    if (current == null || current.duration == duration) return;
    // The Android seek bar is shown only when MediaItem.duration is known.
    mediaItem.add(current.copyWith(duration: duration));
  }

  void updateCurrentMediaItem(Track track) {
    _hasActiveTrack = true;
    final safeTitle = track.title.trim().isEmpty
        ? 'Без названия'
        : track.title.trim();
    final safeArtist = track.artist.trim().isEmpty
        ? 'OpenDeck Music'
        : track.artist.trim();
    final safeAlbum = track.album?.trim().isNotEmpty == true
        ? track.album!.trim()
        : null;
    Uri? resolvedArtUri;
    final rawCover = track.coverUrl?.trim();
    if (rawCover != null && rawCover.isNotEmpty) {
      resolvedArtUri = rawCover.startsWith('http://') ||
              rawCover.startsWith('https://') ||
              rawCover.startsWith('content://') ||
              rawCover.startsWith('file://')
          ? Uri.tryParse(rawCover)
          : Uri.file(rawCover);
    }

    mediaItem.add(
      MediaItem(
        id: track.key,
        title: safeTitle,
        artist: safeArtist,
        album: safeAlbum,
        displayTitle: safeTitle,
        displaySubtitle: safeArtist,
        displayDescription: safeAlbum,
        duration: track.durationMs != null && track.durationMs! > 0
            ? Duration(milliseconds: track.durationMs!)
            : null,
        artUri: resolvedArtUri,
      ),
    );
    _broadcastState(_player.playbackEvent);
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
  Future<void> fastForward() async {
    final target = _player.position + const Duration(seconds: 10);
    final dur = _player.duration;
    await _player.seek(
      dur != null && target > dur ? dur : target,
    );
  }

  @override
  Future<void> rewind() async {
    final target = _player.position - const Duration(seconds: 10);
    await _player.seek(target < Duration.zero ? Duration.zero : target);
  }

  @override
  Future<void> skipToNext() async => onSkipNext?.call();

  @override
  Future<void> skipToPrevious() async => onSkipPrevious?.call();

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final wantShuffle = shuffleMode != AudioServiceShuffleMode.none;
    if (wantShuffle != _shuffleEnabled) {
      await onToggleShuffle?.call();
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    final desired = switch (repeatMode) {
      AudioServiceRepeatMode.none => MediaControlRepeatMode.off,
      AudioServiceRepeatMode.one => MediaControlRepeatMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => MediaControlRepeatMode.all,
    };
    if (desired == _repeatMode) return;
    // Cycle until matching mode (at most 3 steps) so PlayerController remains source of truth.
    for (var i = 0; i < 3 && _repeatMode != desired; i++) {
      await onCycleRepeat?.call();
    }
  }

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    switch (name) {
      case 'toggleShuffle':
        await onToggleShuffle?.call();
        return null;
      case 'cycleRepeat':
        await onCycleRepeat?.call();
        return null;
    }
    return super.customAction(name, extras);
  }

  @override
  Future<void> stop() async {
    _hasActiveTrack = false;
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
    final controls = buildMediaNotificationControls(
      playing: playing,
      shuffleEnabled: _shuffleEnabled,
      repeatMode: _repeatMode,
    );
    var mappedProcessing = const {
      ProcessingState.idle: AudioProcessingState.idle,
      ProcessingState.loading: AudioProcessingState.loading,
      ProcessingState.buffering: AudioProcessingState.buffering,
      ProcessingState.ready: AudioProcessingState.ready,
      ProcessingState.completed: AudioProcessingState.completed,
    }[_player.processingState]!;
    // Prevent AudioService from tearing down the notification during transient
    // `idle` emissions while switching tracks in just_audio.
    if (_hasActiveTrack && mappedProcessing == AudioProcessingState.idle) {
      mappedProcessing = AudioProcessingState.loading;
    }

    playbackState.add(
      playbackState.value.copyWith(
        controls: controls,
        systemActions: mediaNotificationSystemActions,
        // Expanded notification shows all five actions; compact shows the
        // standard previous / play-pause / next triplet.
        androidCompactActionIndices: mediaNotificationCompactIndices,
        processingState: mappedProcessing,
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        repeatMode: toAudioServiceRepeatMode(_repeatMode),
        shuffleMode: _shuffleEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }
}

/// Lightweight local HTTP streaming relay (`127.0.0.1`) using Dart's native
/// `dart:io` [HttpClient] so Android ExoPlayer never fails with `(0) Source error`
/// on Yandex / YouTube signed URLs, cross-protocol redirects, or custom headers.
class LocalHttpStreamRelay {
  HttpServer? _server;
  final HttpClient _client = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 15);
  final Map<String, ({Uri target, Map<String, String> headers})> _routes = {};
  final math.Random _random = math.Random.secure();

  Future<Uri> register(Uri target, Map<String, String> headers) async {
    _server ??= await _startServer();
    // Unguessable capability URL: other apps on the device must not be able to
    // reuse the user's signed upstream stream by guessing a sequential id.
    final id = List<String>.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    // Keep only the last few routes in memory
    if (_routes.length > 8) {
      _routes.remove(_routes.keys.first);
    }
    _routes[id] = (target: target, headers: Map<String, String>.from(headers));

    // Hint file extension so ExoPlayer selects the exact extractor immediately.
    final pathLower = target.path.toLowerCase();
    final ext = pathLower.endsWith('.m4a') || pathLower.endsWith('.mp4')
        ? 'm4a'
        : (pathLower.endsWith('.ogg') || pathLower.endsWith('.opus'))
        ? 'ogg'
        : (pathLower.endsWith('.flac') ? 'flac' : 'mp3');

    return Uri.parse('http://127.0.0.1:${_server!.port}/stream/$id.$ext');
  }

  Future<HttpServer> _startServer() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handleRequest);
    return server;
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final segments = req.uri.pathSegments;
    if (segments.length < 2 || segments.first != 'stream') {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    final id = segments[1].split('.').first;
    final entry = _routes[id];
    if (entry == null) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }

    try {
      final isHeadRequest = req.method == 'HEAD';
      final upstreamReq = isHeadRequest
          ? await _client.headUrl(entry.target)
          : await _client.getUrl(entry.target);
      upstreamReq.followRedirects = true;
      upstreamReq.maxRedirects = 8;

      entry.headers.forEach((k, v) {
        if (k.toLowerCase() != 'host') {
          upstreamReq.headers.set(k, v);
        }
      });
      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader != null && rangeHeader.isNotEmpty) {
        upstreamReq.headers.set(HttpHeaders.rangeHeader, rangeHeader);
      }

      final upstreamResp = await upstreamReq.close();
      req.response.statusCode = upstreamResp.statusCode;

      final ct = upstreamResp.headers.value(HttpHeaders.contentTypeHeader);
      if (ct != null && ct.isNotEmpty && !ct.contains('octet-stream')) {
        req.response.headers.set(HttpHeaders.contentTypeHeader, ct);
      } else {
        req.response.headers.set(HttpHeaders.contentTypeHeader, 'audio/mpeg');
      }
      if (upstreamResp.contentLength >= 0) {
        req.response.contentLength = upstreamResp.contentLength;
      }
      final acceptRanges = upstreamResp.headers.value(
        HttpHeaders.acceptRangesHeader,
      );
      if (acceptRanges != null) {
        req.response.headers.set(HttpHeaders.acceptRangesHeader, acceptRanges);
      }
      final contentRange = upstreamResp.headers.value(
        HttpHeaders.contentRangeHeader,
      );
      if (contentRange != null) {
        req.response.headers.set(HttpHeaders.contentRangeHeader, contentRange);
      }

      if (isHeadRequest) {
        await upstreamResp.drain<void>();
      } else {
        await req.response.addStream(upstreamResp);
      }
      await req.response.close();
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.badGateway;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    _routes.clear();
    _client.close(force: true);
    await _server?.close(force: true);
    _server = null;
  }
}

/// Mobile/macOS [PlayerService] backed by `just_audio` + `audio_service`.
class AudioServicePlayerService implements PlayerService {
  AudioServicePlayerService._(
    this._player,
    this._handler, [
    this._androidEqualizer,
    this._androidLoudnessEnhancer,
  ]) {
    _subscriptions.add(_player.playerStateStream.listen((_) => _emitState()));
    _subscriptions.add(_player.positionStream.listen((_) => _emitState()));
    _subscriptions.add(
      _player.bufferedPositionStream.listen((_) => _emitState()),
    );
    _subscriptions.add(_player.durationStream.listen((_) => _emitState()));
    _subscriptions.add(_player.errorStream.listen(_onPlayerStreamError));
  }

  static Future<AudioServicePlayerService> create({
    bool enableBackgroundService = true,
  }) async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    } catch (_) {}

    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final androidEq = isAndroid ? AndroidEqualizer() : null;
    final androidLoudness = isAndroid ? AndroidLoudnessEnhancer() : null;
    final player = isAndroid
        ? AudioPlayer(
            audioPipeline: AudioPipeline(
              androidAudioEffects: <AndroidAudioEffect>[
                androidEq!,
                androidLoudness!,
              ],
            ),
          )
        : AudioPlayer();
    OpenDeckAudioHandler? handler;
    if (enableBackgroundService) {
      try {
        handler = await AudioService.init<OpenDeckAudioHandler>(
          builder: () => OpenDeckAudioHandler(player),
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'org.opendeck.music.playback',
            androidNotificationChannelName: 'OpenDeck Music Playback',
            androidNotificationIcon: 'drawable/ic_stat_opendeck',
            notificationColor: Color(0xFF141821),
            artDownscaleWidth: 512,
            artDownscaleHeight: 512,
            androidNotificationClickStartsActivity: true,
            androidResumeOnClick: true,
            androidNotificationOngoing: false,
            androidStopForegroundOnPause: false,
          ),
        );
      } catch (_) {
        handler = null;
      }
    }
    return AudioServicePlayerService._(
      player,
      handler,
      androidEq,
      androidLoudness,
    );
  }

  final AudioPlayer _player;
  final OpenDeckAudioHandler? _handler;
  final AndroidEqualizer? _androidEqualizer;
  final AndroidLoudnessEnhancer? _androidLoudnessEnhancer;
  final LocalHttpStreamRelay _streamRelay = LocalHttpStreamRelay();
  final StreamController<PlayerSnapshot> _stateController =
      StreamController<PlayerSnapshot>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  Track? _currentTrack;
  PlayerSnapshot _snapshot = const PlayerSnapshot();
  double _volume = 1.0;
  double _speed = 1.0;
  String? _stickyError;
  bool _disposed = false;
  int _sourceGeneration = 0;
  Uri? _activeStreamUri;
  Map<String, String> _activeStreamHeaders = const <String, String>{};
  bool _relayActive = false;
  bool _relayFallbackAttempted = false;
  bool _relayFallbackInProgress = false;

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
    Future<void> Function()? onToggleShuffle,
    Future<void> Function()? onCycleRepeat,
  }) {
    _handler?.onSkipNext = onSkipNext;
    _handler?.onSkipPrevious = onSkipPrevious;
    _handler?.onToggleShuffle = onToggleShuffle;
    _handler?.onCycleRepeat = onCycleRepeat;
  }

  @override
  void syncMediaControlModes({
    required bool shuffleEnabled,
    required MediaControlRepeatMode repeatMode,
  }) {
    _handler?.updatePlaybackModes(
      shuffleEnabled: shuffleEnabled,
      repeatMode: repeatMode,
    );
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
    if (_disposed) return;
    final generation = ++_sourceGeneration;
    _activeStreamUri = uri;
    _activeStreamHeaders = Map<String, String>.unmodifiable(headers);
    _relayActive = false;
    _relayFallbackAttempted = false;
    _relayFallbackInProgress = false;
    _stickyError = null;
    final bool isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

    // On Android, Yandex/YouTube signed streams often trigger ExoPlayer
    // `(0) Source error` due to custom headers, TLS/HTTP redirects, or missing
    // MIME/extension hints. Try direct first, then automatically relay through
    // Dart's native HttpClient loopback stream (live progressive streaming!).
    try {
      await _player.setAudioSource(
        AudioSource.uri(uri, headers: headers.isEmpty ? null : headers),
      );
      if (_disposed || generation != _sourceGeneration) return;
      unawaited(_playSafely(generation));
      return;
    } catch (directError) {
      if (_disposed || generation != _sourceGeneration) return;
      if (!isAndroid || (uri.scheme != 'http' && uri.scheme != 'https')) {
        _emitError(
          'Не удалось воспроизвести поток: ${_describePlaybackError(directError)}',
        );
        return;
      }
    }

    await _startRelayFallback(generation, uri, headers);
  }

  @override
  Future<void> playFile(String filePath) async {
    if (_disposed) return;
    final generation = ++_sourceGeneration;
    _activeStreamUri = null;
    _activeStreamHeaders = const <String, String>{};
    _relayActive = false;
    _relayFallbackAttempted = false;
    _relayFallbackInProgress = false;
    _stickyError = null;
    try {
      await _player.setFilePath(filePath);
      if (_disposed || generation != _sourceGeneration) return;
      unawaited(_playSafely(generation));
    } catch (error) {
      if (_disposed || generation != _sourceGeneration) return;
      _emitError(
        'Не удалось открыть локальный файл: ${_describePlaybackError(error)}',
      );
    }
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() async {
    if (_disposed) return;
    _stickyError = null;
    unawaited(_playSafely(_sourceGeneration));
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
  Future<void> setAudioFilterChain(String filterChain) async {
    // Desktop libmpv filter chain; Android uses `setEqualizer`.
  }

  @override
  Future<void> setEqualizer({
    required bool enabled,
    required List<double> gainsDb,
    required double preampDb,
    required bool normalizeLoudness,
  }) async {
    final eq = _androidEqualizer;
    if (eq != null) {
      try {
        await eq.setEnabled(enabled);
        final params = await eq.parameters.timeout(const Duration(seconds: 2));
        final bands = params.bands;
        final minDb = params.minDecibels;
        final maxDb = params.maxDecibels;
        for (var i = 0; i < bands.length; i++) {
          final srcIdx = gainsDb.isEmpty
              ? 0
              : ((i / bands.length) * gainsDb.length)
                    .floor()
                    .clamp(0, gainsDb.length - 1);
          final target = (gainsDb[srcIdx] + preampDb).clamp(minDb, maxDb);
          await bands[i].setGain(target);
        }
      } catch (_) {}
    }
    final loudness = _androidLoudnessEnhancer;
    if (loudness != null) {
      try {
        await loudness.setEnabled(normalizeLoudness || preampDb > 0.5);
        if (normalizeLoudness) {
          await loudness.setTargetGain(2.5);
        } else if (preampDb > 0.5) {
          await loudness.setTargetGain(preampDb.clamp(0.0, 6.0));
        }
      } catch (_) {}
    }
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    // Invalidate any in-flight direct->relay retry for the stopped track.
    _sourceGeneration++;
    _activeStreamUri = null;
    _activeStreamHeaders = const <String, String>{};
    _relayActive = false;
    _relayFallbackAttempted = false;
    _relayFallbackInProgress = false;
    _handler?.clearActiveTrack();
    await _player.stop();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    await _streamRelay.dispose();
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
      duration:
          _player.duration ??
          (_currentTrack?.durationMs != null
              ? Duration(milliseconds: _currentTrack!.durationMs!)
              : Duration.zero),
      currentTrack: _currentTrack,
      errorMessage: _stickyError,
    );
    _stateController.add(_snapshot);
  }

  Future<void> _playSafely(int generation) async {
    try {
      await _player.play();
    } catch (error) {
      if (_disposed || generation != _sourceGeneration) return;
      _handlePlaybackFailure(error);
    }
  }

  Future<void> _startRelayFallback(
    int generation,
    Uri uri,
    Map<String, String> headers,
  ) async {
    if (_disposed ||
        generation != _sourceGeneration ||
        _relayFallbackAttempted) {
      return;
    }
    _relayFallbackAttempted = true;
    _relayFallbackInProgress = true;
    try {
      final relayUri = await _streamRelay.register(uri, headers);
      if (_disposed || generation != _sourceGeneration) return;
      await _player.setAudioSource(AudioSource.uri(relayUri));
      if (_disposed || generation != _sourceGeneration) return;
      _relayActive = true;
      _relayFallbackInProgress = false;
      unawaited(_playSafely(generation));
    } catch (relayError) {
      if (_disposed || generation != _sourceGeneration) return;
      _relayFallbackInProgress = false;
      _relayActive = false;
      _emitError(
        'Не удалось воспроизвести поток: ${_describePlaybackError(relayError)}',
      );
    }
  }

  void _onPlayerStreamError(PlayerException error) {
    if (_disposed || _relayFallbackInProgress) return;
    _handlePlaybackFailure(error);
  }

  void _handlePlaybackFailure(Object error) {
    if (_disposed) return;
    final uri = _activeStreamUri;
    final canRetryOnAndroid =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        !_relayFallbackAttempted &&
        !_relayActive;
    if (canRetryOnAndroid) {
      // ExoPlayer reports most failures asynchronously via errorStream, after
      // setAudioSource() already returned. Retry through the loopback relay
      // here as well, not only for synchronous load exceptions.
      unawaited(
        _startRelayFallback(_sourceGeneration, uri, _activeStreamHeaders),
      );
      return;
    }
    _emitError(
      'Не удалось воспроизвести поток: ${_describePlaybackError(error)}',
    );
  }

  static String _describePlaybackError(Object error) {
    if (error is PlayerException) {
      final message = error.message;
      if (message != null && message.trim().isNotEmpty) return message;
      return 'код ${error.code}';
    }
    return error.toString();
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
      service = DirectMediaKitPlayerService(
        mediaTempDirectory: await resolveMediaTempDirectory(),
      );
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
