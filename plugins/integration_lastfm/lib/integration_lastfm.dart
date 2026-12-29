import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

class ScrobbleEntry {
  const ScrobbleEntry({
    required this.track,
    required this.timestampUtc,
    required this.submittedRemotely,
  });

  final Track track;
  final DateTime timestampUtc;
  final bool submittedRemotely;
}

/// Service exposed by `integration:lastfm_scrobbler` under `'integration:lastfm'`.
class LastFmScrobblerService {
  LastFmScrobblerService({
    required this._http,
    this.apiKey = '',
    this.apiSecret = '',
    this.sessionKey = '',
    this.endpoint = 'https://ws.audioscrobbler.com/2.0/',
  });

  static const serviceName = 'integration:lastfm';

  final http.Client _http;
  final String apiKey;
  final String apiSecret;
  final String sessionKey;
  final String endpoint;

  final List<ScrobbleEntry> _history = <ScrobbleEntry>[];
  String? _lastScrobbledTrackKey;
  int _lastPositionMs = 0;
  int _restartConfirmStreak = 0;

  List<ScrobbleEntry> get history => List<ScrobbleEntry>.unmodifiable(_history);

  bool get isConfigured =>
      apiKey.isNotEmpty && apiSecret.isNotEmpty && sessionKey.isNotEmpty;

  /// Evaluates a [PlayerSnapshot] according to official Last.fm scrobbling rules:
  /// track is scrobbled once when >= 50% played or >= 4 minutes elapsed.
  Future<void> handleSnapshot(PlayerSnapshot snapshot) async {
    final track = snapshot.currentTrack;
    if (track == null || !snapshot.isPlaying) return;

    final positionMs = snapshot.position.inMilliseconds;
    // Allow re-scrobbling if user genuinely restarted the same track from the
    // beginning (require 2 consecutive low-position ticks to ignore transient
    // 0 ms rebuffer glitches).
    if (_lastScrobbledTrackKey == track.key) {
      if (_lastPositionMs >= 30000 && positionMs < 5000) {
        _restartConfirmStreak++;
        if (_restartConfirmStreak >= 2) {
          _lastScrobbledTrackKey = null;
          _restartConfirmStreak = 0;
          _lastPositionMs = positionMs;
        } else {
          return;
        }
      } else {
        _restartConfirmStreak = 0;
        _lastPositionMs = positionMs;
        return;
      }
    } else {
      _restartConfirmStreak = 0;
    }
    _lastPositionMs = positionMs;

    final durationMs = snapshot.duration.inMilliseconds;
    final reachedHalf = durationMs >= 30000 && positionMs >= durationMs ~/ 2;
    final reachedFourMin = positionMs >= 240000;

    if (!reachedHalf && !reachedFourMin) return;

    _lastScrobbledTrackKey = track.key;
    final now = DateTime.now().toUtc();
    var remoteOk = false;

    if (isConfigured) {
      try {
        remoteOk = await _submitScrobble(track, now);
      } catch (_) {
        remoteOk = false;
      }
    }

    _history.add(
      ScrobbleEntry(
        track: track,
        timestampUtc: now,
        submittedRemotely: remoteOk,
      ),
    );
  }

  Future<bool> _submitScrobble(Track track, DateTime timestamp) async {
    final params = <String, String>{
      'method': 'track.scrobble',
      'artist': track.artist,
      'track': track.title,
      if (track.album != null && track.album!.isNotEmpty) 'album': track.album!,
      'timestamp': '${timestamp.millisecondsSinceEpoch ~/ 1000}',
      'api_key': apiKey,
      'sk': sessionKey,
    };

    final sortedKeys = params.keys.toList()..sort();
    final sigInput = StringBuffer();
    for (final k in sortedKeys) {
      sigInput
        ..write(k)
        ..write(params[k]);
    }
    sigInput.write(apiSecret);
    final apiSig = md5.convert(utf8.encode(sigInput.toString())).toString();

    final response = await _http
        .post(
          Uri.parse(endpoint),
          body: <String, String>{...params, 'api_sig': apiSig, 'format': 'json'},
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return false;
    }
    try {
      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is Map) {
        if (decoded.containsKey('error')) return false;
        final scrobbles = decoded['scrobbles'];
        if (scrobbles is Map) {
          final attr = scrobbles['@attr'];
          if (attr is Map && attr['accepted'] == 0) return false;
        }
      }
    } catch (_) {
      return false;
    }
    return true;
  }
}

/// Desktop plugin `integration:lastfm_scrobbler`.
///
/// Uses Cordis reactive `ctx.injectScoped<PlayerService>` so it attaches
/// automatically whenever `player:audio_service` mounts and detaches cleanly
/// whenever either plugin unmounts.
class LastFmScrobblerPlugin implements Plugin {
  LastFmScrobblerPlugin({http.Client? httpClient})
    : _injectedClient = httpClient;

  static const pluginId = 'integration:lastfm_scrobbler';

  final http.Client? _injectedClient;

  @override
  String get id => pluginId;

  @override
  String get version => '0.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final apiKey = ctx.configValue<String>('apiKey', '')!;
    final apiSecret = ctx.configValue<String>('apiSecret', '')!;
    final sessionKey = ctx.configValue<String>('sessionKey', '')!;

    final ownsClient = _injectedClient == null;
    final client = _injectedClient ?? http.Client();

    final service = LastFmScrobblerService(
      http: client,
      apiKey: apiKey,
      apiSecret: apiSecret,
      sessionKey: sessionKey,
    );

    ctx.effect(() {
      if (ownsClient) {
        ctx.onDispose(client.close);
      }
      ctx.provide<LastFmScrobblerService>(
        LastFmScrobblerService.serviceName,
        service,
      );
      ctx.injectScoped<PlayerService>(PlayerService.serviceName, (
        player,
        bindingScope,
      ) {
        bindingScope.trackSubscription(
          player.onStateChanged.listen((snapshot) {
            unawaited(service.handleSnapshot(snapshot));
          }),
        );
      });
    });
  }

  @override
  Future<void> dispose() async {}
}
