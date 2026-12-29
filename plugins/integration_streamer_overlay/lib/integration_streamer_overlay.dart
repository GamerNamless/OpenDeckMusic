import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import 'src/overlay_html.dart';

/// Visual styles available for the OBS Browser Source & live preview alert.
enum StreamerAlertTheme {
  glassNeon('glass_neon', 'Стекло Неон'),
  minimalPill('minimal_pill', 'Минимал Пилюля'),
  cyberCard('cyber_card', 'Кибер-карта'),
  broadcastBar('broadcast_bar', 'Эфирная панель');

  const StreamerAlertTheme(this.id, this.label);
  final String id;
  final String label;

  static StreamerAlertTheme fromId(String? id) => values.firstWhere(
    (t) => t.id == id,
    orElse: () => StreamerAlertTheme.glassNeon,
  );
}

/// Corner anchor positions for the OBS Browser Source alert.
enum StreamerAlertPosition {
  bottomLeft('bottom-left', 'Слева снизу'),
  bottomRight('bottom-right', 'Справа снизу'),
  topLeft('top-left', 'Слева сверху'),
  topRight('top-right', 'Справа сверху');

  const StreamerAlertPosition(this.id, this.label);
  final String id;
  final String label;

  static StreamerAlertPosition fromId(String? id) => values.firstWhere(
    (p) => p.id == id,
    orElse: () => StreamerAlertPosition.bottomLeft,
  );
}

/// Configuration for the standalone Streamer Alert & OBS Overlay plugin.
class StreamerAlertConfig {
  const StreamerAlertConfig({
    this.port = 43830,
    this.autoStart = false,
    this.theme = StreamerAlertTheme.glassNeon,
    this.position = StreamerAlertPosition.bottomLeft,
    this.autoHideSeconds = 8,
    this.showCover = true,
    this.showSourceIcon = true,
    this.showTags = true,
    this.showProgress = true,
    this.accentHex = '#8B5CF6',
    this.writeTxtFile = false,
    this.txtFilePath,
  });

  final int port;
  final bool autoStart;
  final StreamerAlertTheme theme;
  final StreamerAlertPosition position;
  final int autoHideSeconds;
  final bool showCover;
  final bool showSourceIcon;
  final bool showTags;
  final bool showProgress;
  final String accentHex;
  final bool writeTxtFile;
  final String? txtFilePath;

  StreamerAlertConfig copyWith({
    int? port,
    bool? autoStart,
    StreamerAlertTheme? theme,
    StreamerAlertPosition? position,
    int? autoHideSeconds,
    bool? showCover,
    bool? showSourceIcon,
    bool? showTags,
    bool? showProgress,
    String? accentHex,
    bool? writeTxtFile,
    String? txtFilePath,
  }) {
    return StreamerAlertConfig(
      port: port ?? this.port,
      autoStart: autoStart ?? this.autoStart,
      theme: theme ?? this.theme,
      position: position ?? this.position,
      autoHideSeconds: autoHideSeconds ?? this.autoHideSeconds,
      showCover: showCover ?? this.showCover,
      showSourceIcon: showSourceIcon ?? this.showSourceIcon,
      showTags: showTags ?? this.showTags,
      showProgress: showProgress ?? this.showProgress,
      accentHex: accentHex ?? this.accentHex,
      writeTxtFile: writeTxtFile ?? this.writeTxtFile,
      txtFilePath: txtFilePath ?? this.txtFilePath,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'port': port,
    'autoStart': autoStart,
    'theme': theme.id,
    'position': position.id,
    'autoHideSeconds': autoHideSeconds,
    'showCover': showCover,
    'showSourceIcon': showSourceIcon,
    'showTags': showTags,
    'showProgress': showProgress,
    'accentHex': accentHex,
    'writeTxtFile': writeTxtFile,
    if (txtFilePath != null) 'txtFilePath': txtFilePath,
  };

  factory StreamerAlertConfig.fromMap(Map<String, Object?> map) {
    final rawPort = map['port'] is num ? (map['port']! as num).toInt() : 43830;
    final port = rawPort == 0 ? 0 : rawPort.clamp(1024, 65535);
    final rawHide = map['autoHideSeconds'] is num
        ? (map['autoHideSeconds']! as num).toInt()
        : 8;
    return StreamerAlertConfig(
      port: port,
      autoStart: map['autoStart'] is bool ? map['autoStart']! as bool : false,
      theme: StreamerAlertTheme.fromId(
        map['theme'] is String ? map['theme']! as String : null,
      ),
      position: StreamerAlertPosition.fromId(
        map['position'] is String ? map['position']! as String : null,
      ),
      autoHideSeconds: rawHide.clamp(0, 120),
      showCover: map['showCover'] is bool ? map['showCover']! as bool : true,
      showSourceIcon: map['showSourceIcon'] is bool
          ? map['showSourceIcon']! as bool
          : true,
      showTags: map['showTags'] is bool ? map['showTags']! as bool : true,
      showProgress: map['showProgress'] is bool
          ? map['showProgress']! as bool
          : true,
      accentHex: map['accentHex'] is String
          ? map['accentHex']! as String
          : '#8B5CF6',
      writeTxtFile: map['writeTxtFile'] is bool
          ? map['writeTxtFile']! as bool
          : false,
      txtFilePath: map['txtFilePath'] is String
          ? map['txtFilePath']! as String
          : null,
    );
  }
}

/// Snapshot of the currently displayed track pushed to OBS Browser Source & live preview.
class StreamerNowPlaying {
  const StreamerNowPlaying({
    required this.title,
    required this.artist,
    required this.source,
    required this.sourceLabel,
    required this.isPlaying,
    required this.positionMs,
    required this.durationMs,
    required this.alertTriggerId,
    this.album,
    this.coverUrl,
    this.bpm,
    this.year,
    this.tags = const <String>[],
    this.explicit = false,
  });

  final String title;
  final String artist;
  final String? album;
  final String? coverUrl;
  final String source;
  final String sourceLabel;
  final bool isPlaying;
  final int positionMs;
  final int durationMs;
  final double? bpm;
  final int? year;
  final List<String> tags;
  final bool explicit;
  final int alertTriggerId;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'title': title,
    'artist': artist,
    'album': album,
    'coverUrl': coverUrl,
    'source': source,
    'sourceLabel': sourceLabel,
    'isPlaying': isPlaying,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'bpm': bpm,
    'year': year,
    'tags': tags,
    'explicit': explicit,
    'alertTriggerId': alertTriggerId,
  };
}

/// Full state broadcast to Flutter UI & OBS clients.
class StreamerOverlayState {
  const StreamerOverlayState({
    required this.config,
    required this.isRunning,
    this.boundPort,
    this.connectedClients = 0,
    this.nowPlaying,
    this.lastError,
  });

  final StreamerAlertConfig config;
  final bool isRunning;
  final int? boundPort;
  final int connectedClients;
  final StreamerNowPlaying? nowPlaying;
  final String? lastError;

  String get overlayUrl =>
      'http://127.0.0.1:${boundPort ?? config.port}/overlay';
  String get apiUrl =>
      'http://127.0.0.1:${boundPort ?? config.port}/api/now-playing';
}

/// Standalone local HTTP + SSE overlay service powering OBS Browser Source alerts
/// and live in-app preview.
class StreamerOverlayService {
  StreamerOverlayService({StreamerAlertConfig? initialConfig})
    : _config = initialConfig ?? const StreamerAlertConfig();

  static const serviceName = 'integration:streamer_overlay';

  StreamerAlertConfig _config;
  HttpServer? _server;
  int? _boundPort;
  final Set<HttpResponse> _sseClients = <HttpResponse>{};
  Timer? _heartbeatTimer;
  Future<void> _serverOpChain = Future<void>.value();
  StreamerNowPlaying? _nowPlaying;
  String? _lastTrackKey;
  int _triggerCounter = 0;
  String? _lastError;
  bool _disposed = false;

  final StreamController<StreamerOverlayState> _stateController =
      StreamController<StreamerOverlayState>.broadcast();

  StreamerOverlayState get currentState => StreamerOverlayState(
    config: _config,
    isRunning: _server != null,
    boundPort: _boundPort,
    connectedClients: _sseClients.length,
    nowPlaying: _nowPlaying,
    lastError: _lastError,
  );

  Stream<StreamerOverlayState> get onStateChanged => _stateController.stream;

  /// Starts the loopback HTTP + SSE server on `127.0.0.1:<port>`.
  Future<void> startServer({int? portOverride}) {
    final next = _serverOpChain.then((_) => _startServerImpl(portOverride));
    _serverOpChain = next.catchError((_) {});
    return next;
  }

  Future<void> _startServerImpl(int? portOverride) async {
    if (_disposed) return;
    final targetPort = portOverride ?? _config.port;
    if (_server != null && _boundPort == targetPort) return;
    await _stopServerImpl();
    if (_disposed) return;
    try {
      final server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        targetPort,
        shared: true,
      );
      if (_disposed) {
        await server.close(force: true);
        return;
      }
      _server = server;
      _boundPort = server.port;
      _lastError = null;
      server.listen(
        _handleRequest,
        onError: (_) {},
        cancelOnError: false,
      );
      _heartbeatTimer?.cancel();
      _heartbeatTimer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => _sendSseHeartbeat(),
      );
      _emitState();
    } catch (error) {
      _lastError = 'Не удалось запустить сервер на порту $targetPort: $error';
      _emitState();
    }
  }

  /// Stops the HTTP server and closes all active SSE streams cleanly.
  Future<void> stopServer() {
    final next = _serverOpChain.then((_) => _stopServerImpl());
    _serverOpChain = next.catchError((_) {});
    return next;
  }

  Future<void> _stopServerImpl() async {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    for (final client in List<HttpResponse>.from(_sseClients)) {
      try {
        await client.close().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    _sseClients.clear();
    final srv = _server;
    _server = null;
    _boundPort = null;
    if (srv != null) {
      try {
        await srv.close(force: true);
      } catch (_) {}
    }
    _emitState();
  }

  /// Updates alert visual/server configuration and notifies all connected OBS overlays.
  Future<void> updateConfig(StreamerAlertConfig next) async {
    final portChanged = next.port != _config.port;
    _config = next;
    if (portChanged && _server != null) {
      await startServer(portOverride: next.port);
    } else {
      _broadcastSse();
      _emitState();
    }
  }

  /// Pushes live track & playback updates from PlayerController to OBS + preview.
  void updatePlayback({
    required Track? track,
    required bool isPlaying,
    required Duration position,
    required Duration duration,
  }) {
    if (_disposed) return;
    if (track == null) {
      if (_nowPlaying != null) {
        _nowPlaying = null;
        _lastTrackKey = null;
        _broadcastSse();
        _emitState();
      }
      return;
    }

    final trackChanged = track.key != _lastTrackKey;
    if (trackChanged) {
      _lastTrackKey = track.key;
      _triggerCounter++;
    }

    _nowPlaying = StreamerNowPlaying(
      title: track.title,
      artist: track.artist,
      album: track.album,
      coverUrl: track.coverUrl,
      source: track.source,
      sourceLabel: _sourceLabel(track.source),
      isPlaying: isPlaying,
      positionMs: position.inMilliseconds,
      durationMs: duration.inMilliseconds > 0
          ? duration.inMilliseconds
          : (track.durationMs ?? 0),
      bpm: track.bpm,
      year: track.year,
      tags: track.effectiveTags,
      explicit: track.explicit,
      alertTriggerId: _triggerCounter,
    );

    if (trackChanged && _config.writeTxtFile) {
      _writeTxtSnapshot(_nowPlaying!);
    }
    _broadcastSse();
    _emitState();
  }

  /// Forces a fresh pop-in alert animation in OBS & live preview (with sample track if idle).
  void triggerTestAlert() {
    if (_disposed) return;
    _triggerCounter++;
    final current = _nowPlaying;
    if (current != null) {
      _nowPlaying = StreamerNowPlaying(
        title: current.title,
        artist: current.artist,
        album: current.album,
        coverUrl: current.coverUrl,
        source: current.source,
        sourceLabel: current.sourceLabel,
        isPlaying: current.isPlaying,
        positionMs: current.positionMs,
        durationMs: current.durationMs,
        bpm: current.bpm,
        year: current.year,
        tags: current.tags,
        explicit: current.explicit,
        alertTriggerId: _triggerCounter,
      );
    } else {
      _nowPlaying = StreamerNowPlaying(
        title: 'Midnight Neon Drive',
        artist: 'OpenDeck Synthwave',
        album: 'Live Stream OST',
        source: 'yandex',
        sourceLabel: 'Яндекс.Музыка',
        isPlaying: true,
        positionMs: 48000,
        durationMs: 196000,
        bpm: 124,
        year: 2026,
        tags: const ['synthwave', 'драйв', '2020е'],
        alertTriggerId: _triggerCounter,
      );
    }
    _broadcastSse();
    _emitState();
  }

  Map<String, dynamic> buildPayloadJson() => <String, dynamic>{
    'config': _config.toJson(),
    'track': _nowPlaying?.toJson(),
  };

  void _handleRequest(HttpRequest req) {
    final res = req.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Cache-Control', 'no-cache');

    final path = req.uri.path;
    if (path == '/' || path == '/overlay') {
      res.statusCode = HttpStatus.ok;
      res.headers.contentType = ContentType.html;
      res.write(buildStreamerOverlayHtml());
      unawaited(res.close().catchError((_) {}));
      return;
    }

    if (path == '/api/now-playing') {
      res.statusCode = HttpStatus.ok;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(buildPayloadJson()));
      unawaited(res.close().catchError((_) {}));
      return;
    }

    if (path == '/events') {
      res.statusCode = HttpStatus.ok;
      res.headers.set(
        HttpHeaders.contentTypeHeader,
        'text/event-stream; charset=utf-8',
      );
      res.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
      res.bufferOutput = false;
      _sseClients.add(res);
      _emitState();
      try {
        res.write('data: ${jsonEncode(buildPayloadJson())}\n\n');
      } catch (_) {
        _sseClients.remove(res);
        _emitState();
      }
      unawaited(
        res.done.catchError((_) {}).whenComplete(() {
          if (_sseClients.remove(res) && !_disposed) {
            _emitState();
          }
        }),
      );
      return;
    }

    res.statusCode = HttpStatus.notFound;
    res.write('Not found');
    unawaited(res.close().catchError((_) {}));
  }

  void _sendSseHeartbeat() {
    if (_disposed || _sseClients.isEmpty) return;
    for (final client in List<HttpResponse>.from(_sseClients)) {
      try {
        client.write(': keepalive\n\n');
        unawaited(
          client.flush().timeout(const Duration(seconds: 3)).catchError((_) {
            if (_sseClients.remove(client) && !_disposed) {
              _emitState();
            }
          }),
        );
      } catch (_) {
        if (_sseClients.remove(client) && !_disposed) {
          _emitState();
        }
      }
    }
  }

  void _broadcastSse() {
    if (_sseClients.isEmpty) return;
    final payload = 'data: ${jsonEncode(buildPayloadJson())}\n\n';
    var removedAny = false;
    for (final client in List<HttpResponse>.from(_sseClients)) {
      try {
        client.write(payload);
      } catch (_) {
        if (_sseClients.remove(client)) removedAny = true;
      }
    }
    if (removedAny && !_disposed) {
      _emitState();
    }
  }

  void _writeTxtSnapshot(StreamerNowPlaying info) {
    final path = _config.txtFilePath;
    if (path == null || path.trim().isEmpty) return;
    unawaited(
      File(path)
          .writeAsString(
            '${info.artist} — ${info.title} [${info.sourceLabel}]',
            flush: true,
          )
          .catchError((_) => File(path)),
    );
  }

  void _emitState() {
    if (!_disposed && !_stateController.isClosed) {
      _stateController.add(currentState);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stopServer();
    await _stateController.close();
  }

  static String _sourceLabel(String source) => switch (source) {
    'yandex' => 'Яндекс.Музыка',
    'spotify' => 'Spotify',
    'youtube' => 'YouTube Music',
    'local' => 'Локально',
    _ => source,
  };
}

/// Standalone kernel plugin `integration:streamer_overlay` registering
/// [StreamerOverlayService] with automatic LIFO server shutdown on dispose.
class StreamerOverlayPlugin implements Plugin {
  static const pluginId = 'integration:streamer_overlay';

  @override
  String get id => pluginId;

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final config = StreamerAlertConfig.fromMap(ctx.config);
    final service = StreamerOverlayService(initialConfig: config);

    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<StreamerOverlayService>(
        StreamerOverlayService.serviceName,
        service,
      );
    });

    if (config.autoStart) {
      await service.startServer();
    }
  }

  @override
  Future<void> dispose() async {}
}
